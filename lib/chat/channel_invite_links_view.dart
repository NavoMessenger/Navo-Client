//
//  channel_invite_links_view.dart
//
//  Official-style channel invite links: primary/public link, additional links,
//  create-link form (name / expire / member limit / join request), and links
//  created by other admins.
//

import 'package:navo/components/page_layout.dart';
import 'package:navo/components/section_label.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import '../components/navo_feedback.dart';
import '../components/share_text.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/presentation_change_set.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../profile/qr_code_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'chat_invite.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class ChannelInviteLinksView extends StatefulWidget {
  const ChannelInviteLinksView({
    super.key,
    required this.chatId,
    required this.title,
    this.isGroup = false,
    this.changeTracker,
  });

  final int chatId;
  final String title;

  /// 群模式（群管理入口）：简介文案用群组版，其余复用。
  final bool isGroup;
  final PresentationChangeTracker<Object>? changeTracker;

  @override
  State<ChannelInviteLinksView> createState() => _ChannelInviteLinksViewState();
}

class _InviteLinkRow {
  const _InviteLinkRow({
    required this.link,
    required this.name,
    required this.isPrimary,
    required this.memberCount,
    this.expirationDate = 0,
    this.memberLimit = 0,
    this.createsJoinRequest = false,
    this.date = 0,
  });

  final String link;
  final String name;
  final bool isPrimary;
  final int memberCount;
  final int expirationDate;
  final int memberLimit;
  final bool createsJoinRequest;
  final int date;
}

class _AdminLinkCount {
  const _AdminLinkCount({
    required this.userId,
    required this.name,
    required this.count,
    this.photo,
  });

  final int userId;
  final String name;
  final int count;
  final TdFileRef? photo;
}

class _ChannelInviteLinksViewState extends State<ChannelInviteLinksView> {
  final _client = TdClient.shared;
  late final PresentationChangeTracker<Object> _changes;

  bool _loading = true;
  int? _meId;
  ChatInvite? _primaryLink;
  List<ChatInvite> _aliases = const [];
  TdFileRef? _chatPhoto;
  List<_InviteLinkRow> _additional = const [];
  List<_AdminLinkCount> _otherAdmins = const [];

  @override
  void initState() {
    super.initState();
    _changes = widget.changeTracker ?? PresentationChangeTracker<Object>();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    ChatInvite? primary;
    List<ChatInvite> aliases = const [];
    TdFileRef? photo;
    final additional = <_InviteLinkRow>[];
    final admins = <_AdminLinkCount>[];
    String? loadError;

    try {
      final me = await _client.query({'@type': 'getMe'});
      _meId = me.int64('id');

      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      photo = TDParse.smallPhoto(chat.obj('photo'));
      final type = chat.obj('type');
      final sgid = type?.int64('supergroup_id');

      // Public username is the permanent primary entry (official).
      if (sgid != null) {
        try {
          final sg = await _client.query({
            '@type': 'getSupergroup',
            'supergroup_id': sgid,
          });
          final names = TDParse.allActiveUsernames(sg);
          if (names.isNotEmpty) {
            primary = ChatInvite.public(names.first);
            aliases = names
                .skip(1)
                .map(ChatInvite.public)
                .toList(growable: false);
          }
        } catch (e) {
          debugPrint('[invite] getSupergroup failed: $e');
        }

        // Permanent invite from full info when there is no public username.
        try {
          final full = await _client.query({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': sgid,
          });
          final fullLink = ChatInvite.originalUrl(full);
          if (primary?.isPublic != true &&
              fullLink != null &&
              fullLink.isNotEmpty) {
            primary = ChatInvite.original(fullLink);
          }
        } catch (e) {
          debugPrint('[invite] getSupergroupFullInfo failed: $e');
        }
      }

      // Own invite links (primary + additional).
      final meId = _meId;
      if (meId != null) {
        try {
          final mine = await _fetchInviteLinks(meId);
          debugPrint(
            '[invite] own links: ${mine.length} '
            '(primary=${mine.where((e) => e.isPrimary).length}, '
            'extra=${mine.where((e) => !e.isPrimary).length})',
          );
          for (final row in mine) {
            if (row.isPrimary) {
              if (primary?.isPublic != true) {
                // Private channel: primary invite is the top card.
                primary = ChatInvite.original(row.link);
                continue;
              }
              // Public username is already the top card — still list the
              // admin's primary t.me/+ link under 额外链接 (official does).
              additional.add(row);
              continue;
            }
            additional.add(row);
          }
          if (primary == null) {
            for (final row in mine) {
              if (row.isPrimary) {
                primary = ChatInvite.original(row.link);
                break;
              }
            }
            primary ??= mine.isNotEmpty
                ? ChatInvite.original(mine.first.link)
                : null;
          }
        } catch (e) {
          debugPrint('[invite] getChatInviteLinks(self) failed: $e');
          loadError = e.toString();
        }
      }

      // Other admins: prefer counts API, then probe remaining administrators so
      // we don't miss admins who only have a primary invite link.
      try {
        final counts = await _client.query({
          '@type': 'getChatInviteLinkCounts',
          'chat_id': widget.chatId,
        });
        final rawCounts =
            counts.objects('invite_link_counts') ??
            const <Map<String, dynamic>>[];
        debugPrint('[invite] link counts entries: ${rawCounts.length}');
        for (final raw in rawCounts) {
          final uid = raw.int64('user_id');
          final count = raw.integer('invite_link_count') ?? 0;
          if (uid == null) continue;
          if (meId != null && uid == meId) continue;
          if (count <= 0) continue;
          admins.add(await _resolveAdmin(uid, count));
        }
      } catch (e) {
        debugPrint('[invite] getChatInviteLinkCounts failed: $e');
      }

      try {
        final adminIds = await _listAdministratorIds();
        debugPrint('[invite] administrators: $adminIds');
        for (final uid in adminIds) {
          if (meId != null && uid == meId) continue;
          if (admins.any((a) => a.userId == uid)) continue;
          try {
            final links = await _fetchInviteLinks(uid);
            debugPrint('[invite] admin $uid links=${links.length}');
            if (links.isEmpty) continue;
            admins.add(await _resolveAdmin(uid, links.length));
          } catch (e) {
            debugPrint('[invite] links for admin $uid failed: $e');
          }
        }
      } catch (e) {
        debugPrint('[invite] admin list failed: $e');
      }
    } catch (e) {
      debugPrint('[invite] load failed: $e');
      loadError ??= e.toString();
    }

    if (!mounted) return;
    setState(() {
      _primaryLink = primary;
      _aliases = aliases;
      _chatPhoto = photo;
      _additional = additional;
      _otherAdmins = admins;
      _loading = false;
    });
    if (loadError != null &&
        additional.isEmpty &&
        admins.isEmpty &&
        primary == null) {
      showToast(context, AppStringKeys.channelManagementInviteLoadFailed);
    }
  }

  Future<List<_InviteLinkRow>> _fetchInviteLinks(int creatorUserId) async {
    final byLink = <String, _InviteLinkRow>{};
    var offsetDate = 0;
    var offsetLink = '';
    final visited = <(int, String)>{};
    final slot = _client.activeSlot;
    final owner = _client.requestClientId;
    while (mounted &&
        _client.isClientActiveForSlot(slot, owner) &&
        visited.add((offsetDate, offsetLink))) {
      final active = await _client.query({
        '@type': 'getChatInviteLinks',
        'chat_id': widget.chatId,
        'creator_user_id': creatorUserId,
        'is_revoked': false,
        'offset_date': offsetDate,
        'offset_invite_link': offsetLink,
        'limit': 50,
      });
      final batch = _parseInviteLinks(active);
      final total = active.integer('total_count');
      final raw =
          active.objects('invite_links') ?? const <Map<String, dynamic>>[];
      if (raw.isEmpty) break;
      for (final row in batch) {
        byLink[row.link] = row;
      }
      if (total != null && total > 0 && byLink.length >= total) break;
      offsetDate = raw.last.integer('date') ?? 0;
      offsetLink = raw.last.str('invite_link') ?? '';
      if (offsetDate == 0 && offsetLink.isEmpty) break;
    }
    final list = byLink.values.toList()
      ..sort((a, b) {
        // Primary first, then newest.
        if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
        return b.date.compareTo(a.date);
      });
    return list;
  }

  List<_InviteLinkRow> _parseInviteLinks(Map<String, dynamic> res) {
    final out = <_InviteLinkRow>[];
    final rawList = res['invite_links'];
    if (rawList is! List) return out;
    for (final entry in rawList) {
      if (entry is! Map) continue;
      final raw = Map<String, dynamic>.from(entry);
      final link = raw.str('invite_link') ?? '';
      if (link.isEmpty) continue;
      if (raw.boolean('is_revoked') ?? false) continue;
      out.add(
        _InviteLinkRow(
          link: link,
          name: raw.str('name') ?? '',
          isPrimary: raw.boolean('is_primary') ?? false,
          memberCount: raw.integer('member_count') ?? 0,
          expirationDate: raw.integer('expiration_date') ?? 0,
          memberLimit: raw.integer('member_limit') ?? 0,
          createsJoinRequest: raw.boolean('creates_join_request') ?? false,
          date: raw.integer('date') ?? 0,
        ),
      );
    }
    return out;
  }

  Future<_AdminLinkCount> _resolveAdmin(int uid, int count) async {
    String name = '$uid';
    TdFileRef? photo;
    try {
      final user = await _client.query({'@type': 'getUser', 'user_id': uid});
      name = TDParse.userName(user);
      photo = TDParse.smallPhoto(user.obj('profile_photo'));
    } catch (_) {}
    return _AdminLinkCount(userId: uid, name: name, count: count, photo: photo);
  }

  Future<List<int>> _listAdministratorIds() async {
    final ids = <int>[];
    try {
      final res = await _client.query({
        '@type': 'getChatAdministrators',
        'chat_id': widget.chatId,
      });
      for (final a in res.objects('administrators') ?? const []) {
        final uid = a.int64('user_id');
        if (uid != null) ids.add(uid);
      }
      if (ids.isNotEmpty) return ids;
    } catch (_) {}

    try {
      final chat = await _client.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      final sgid = chat.obj('type')?.int64('supergroup_id');
      if (sgid == null) return ids;
      final res = await _client.query({
        '@type': 'getSupergroupMembers',
        'supergroup_id': sgid,
        'filter': {'@type': 'supergroupMembersFilterAdministrators'},
        'offset': 0,
        'limit': 100,
      });
      for (final m in res.objects('members') ?? const []) {
        final uid = m.obj('member_id')?.int64('user_id');
        if (uid != null) ids.add(uid);
      }
    } catch (_) {}
    return ids;
  }

  Future<void> _openCreateLink() async {
    final created = await NavoRouter.pushPage<_InviteLinkRow>(
      context,
      _CreateInviteLinkPage(chatId: widget.chatId, channelTitle: widget.title),
    );
    if (!mounted) return;
    if (created != null) {
      _changes.record(
        PresentationMutationKind.created,
        created.link,
        value: created,
      );
      setState(() {
        _additional = [
          created,
          ..._additional.where((e) => e.link != created.link),
        ];
      });
    }
  }

  Future<void> _openLinkDetail(_InviteLinkRow row) async {
    final before = _changes.snapshot.mutations.length;
    await NavoRouter.pushPage<void>(
      context,
      _InviteLinkDetailPage(
        chatId: widget.chatId,
        channelTitle: widget.title,
        row: row,
        title: row.name.isNotEmpty
            ? row.name
            : AppStrings.t(AppStringKeys.channelManagementInviteLinks),
        subtitle: row.memberCount > 0
            ? AppStrings.t(AppStringKeys.channelManagementInviteJoinedCount, {
                'value1': row.memberCount,
              })
            : AppStrings.t(AppStringKeys.channelManagementInviteNobodyJoined),
        footer: AppStrings.t(AppStringKeys.channelManagementInviteDetailHint, {
          'value1': widget.title,
        }),
        canRevoke: true,
        changeTracker: _changes,
      ),
    );
    if (!mounted || _changes.snapshot.mutations.length == before) return;
    setState(
      () => _additional = _additional.where((e) => e.link != row.link).toList(),
    );
  }

  Future<void> _openAdminLinks(_AdminLinkCount admin) async {
    List<_InviteLinkRow> links;
    try {
      links = await _fetchInviteLinks(admin.userId);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementInviteLoadFailed);
      }
      return;
    }
    if (!mounted) return;

    if (links.isEmpty) {
      showToast(context, AppStringKeys.channelManagementInviteEmpty);
      return;
    }

    if (links.length == 1) {
      final row = links.first;
      final before = _changes.snapshot.mutations.length;
      await NavoRouter.pushPage<void>(
        context,
        _InviteLinkDetailPage(
          chatId: widget.chatId,
          channelTitle: widget.title,
          row: row,
          title: admin.name,
          subtitle: AppStrings.t(
            AppStringKeys.channelManagementInviteAdminCount,
            {'value1': 1},
          ),
          footer: AppStrings.t(
            AppStringKeys.channelManagementInviteAdminCanSee,
            {'value1': admin.name, 'value2': widget.title},
          ),
          canRevoke: true,
          changeTracker: _changes,
        ),
      );
      if (mounted && _changes.snapshot.mutations.length != before) {
        await _load();
      }
    } else {
      final before = _changes.snapshot.mutations.length;
      await NavoRouter.pushPage<void>(
        context,
        _AdminInviteLinksPage(
          chatId: widget.chatId,
          channelTitle: widget.title,
          admin: admin,
          links: links,
          changeTracker: _changes,
        ),
      );
      if (mounted && _changes.snapshot.mutations.length != before) {
        await _load();
      }
    }
  }

  Future<void> _copy(String link) async {
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    showToast(context, AppStringKeys.channelManagementInviteCopied);
  }

  Future<void> _share(String link) async {
    await shareTextLink(context, link);
  }

  void _openQr(ChatInvite link) {
    NavoRouter.pushPage<void>(
      context,
      QRCodeView(
        name: widget.title,
        chatId: widget.chatId,
        isGroup: widget.isGroup,
        isChannel: !widget.isGroup,
        invite: link,
        profilePhoto: _chatPhoto,
      ),
    );
  }

  Future<void> _revokePrimary() async {
    if (_primaryLink?.isPublic == true) {
      showToast(context, AppStringKeys.channelManagementInvitePublicNoRevoke);
      return;
    }
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.channelManagementInviteRevokePrimary,
      message: AppStringKeys.channelManagementInviteRevokeConfirm,
      confirmText: AppStringKeys.channelManagementInviteRevokePrimary,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await _client.query({
        '@type': 'replacePrimaryChatInviteLink',
        'chat_id': widget.chatId,
      });
      await _load();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementInviteRevokeFailed);
      }
    }
  }

  Future<void> _showPrimaryMenu(ChatInvite link) async {
    final action = await showNavoGlassActionSheet<String>(
      context: context,
      actions: [
        const NavoGlassAction(
          label: AppStringKeys.channelManagementInviteCopy,
          value: 'copy',
        ),
        const NavoGlassAction(
          label: AppStringKeys.channelManagementInviteShare,
          value: 'share',
        ),
        const NavoGlassAction(
          label: AppStringKeys.groupManagementInviteLinkQr,
          value: 'qr',
        ),
        if (!link.isPublic)
          const NavoGlassAction(
            label: AppStringKeys.channelManagementInviteRevokePrimary,
            value: 'revoke',
            destructive: true,
          ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        await _copy(link.url);
      case 'share':
        await _share(link.url);
      case 'qr':
        _openQr(link);
      case 'revoke':
        await _revokePrimary();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.channelManagementInviteLinks),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: NavoBusyIndicator())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                        children: [
                          _hero(c),
                          if (_primaryLink != null) ...[
                            const SizedBox(height: 18),
                            _sectionLabel(
                              c,
                              AppStrings.t(
                                AppStringKeys.channelManagementInviteLinks,
                              ),
                            ),
                            _primaryCard(c, _primaryLink!),
                          ],
                          const SizedBox(height: 20),
                          _sectionLabel(
                            c,
                            AppStrings.t(
                              AppStringKeys.channelManagementInviteAdditional,
                            ),
                          ),
                          SettingsCard(
                            children: [
                              _createRow(c),
                              for (final row in _additional) ...[
                                const InsetDivider(leadingInset: 58),
                                _additionalRow(c, row),
                              ],
                            ],
                          ),
                          if (_otherAdmins.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            _sectionLabel(
                              c,
                              AppStrings.t(
                                AppStringKeys.channelManagementInviteByAdmins,
                              ),
                            ),
                            SettingsCard(
                              children: [
                                for (
                                  var i = 0;
                                  i < _otherAdmins.length;
                                  i++
                                ) ...[
                                  if (i > 0)
                                    const InsetDivider(leadingInset: 70),
                                  _adminRow(c, _otherAdmins[i]),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hero(AppColors c) {
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(
            color: c.linkBlue.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: AppIcon(HeroAppIcons.link, size: 40, color: c.linkBlue),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            AppStrings.t(
              widget.isGroup
                  ? AppStringKeys.groupManagementInviteIntro
                  : AppStringKeys.channelManagementInviteIntro,
            ),
            textAlign: TextAlign.center,
            style: AppTextStyle.callout(c.textSecondary).copyWith(height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(AppColors c, String text) => NavoSectionLabel(
    title: Text(text),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _primaryCard(AppColors c, ChatInvite link) {
    return SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 4, 8),
          child: Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: c.searchFill,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                  ),
                  child: Text(
                    link.display,
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                ),
              ),
              NavoGlassIconButton(
                onPressed: () => _showPrimaryMenu(link),
                icon: AppIcon(
                  HeroAppIcons.ellipsis,
                  size: 20,
                  color: c.textTertiary,
                ),
              ),
            ],
          ),
        ),
        for (final alias in _aliases)
          NavigationRow(
            title: Text(alias.display, style: AppTextStyle.body(c.linkBlue)),
            onTap: () => _showPrimaryMenu(alias),
            onLongPress: () => _copy(alias.url),
            showChevron: false,
            trailing: NavoGlassIconButton(
              onPressed: () => _copy(alias.url),
              icon: AppIcon(HeroAppIcons.copy, size: 18, color: c.textTertiary),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: _solidButton(
                  c,
                  AppStrings.t(AppStringKeys.channelManagementInviteCopy),
                  () => _copy(link.url),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _solidButton(
                  c,
                  AppStrings.t(AppStringKeys.channelManagementInviteShare),
                  () => _share(link.url),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _solidButton(AppColors c, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.linkBlue,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Text(
          label,
          style: AppTextStyle.body(
            readableForeground(c.linkBlue),
            weight: AppTextWeight.semibold,
          ),
        ),
      ),
    );
  }

  Widget _createRow(AppColors c) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openCreateLink,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(CupertinoIcons.plus, size: 22, color: c.linkBlue),
              const SizedBox(width: 12),
              Text(
                AppStrings.t(AppStringKeys.channelManagementInviteCreateNew),
                style: AppTextStyle.body(
                  c.linkBlue,
                  weight: AppTextWeight.medium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _additionalRow(AppColors c, _InviteLinkRow row) {
    final joined = row.memberCount > 0
        ? AppStrings.t(AppStringKeys.channelManagementInviteJoinedCount, {
            'value1': row.memberCount,
          })
        : AppStrings.t(AppStringKeys.channelManagementInviteNobodyJoined);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openLinkDetail(row),
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.linkBlue.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: AppIcon(HeroAppIcons.link, size: 18, color: c.linkBlue),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.name.isNotEmpty ? row.name : row.link,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (row.isPrimary)
                          AppStrings.t(
                            AppStringKeys.channelManagementInvitePrimary,
                          ),
                        joined,
                      ].join(' · '),
                      style: AppTextStyle.caption(c.textTertiary),
                    ),
                  ],
                ),
              ),
              AppIcon(HeroAppIcons.ellipsis, size: 18, color: c.textTertiary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _adminRow(AppColors c, _AdminLinkCount admin) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openAdminLinks(admin),
      child: SizedBox(
        height: 60,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              PhotoAvatar(title: admin.name, photo: admin.photo, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      admin.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      AppStrings.t(
                        AppStringKeys.channelManagementInviteAdminCount,
                        {'value1': admin.count},
                      ),
                      style: AppTextStyle.caption(c.textTertiary),
                    ),
                  ],
                ),
              ),
              AppIcon(
                HeroAppIcons.next(context),
                size: 14,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Create invite link (official form)
// ---------------------------------------------------------------------------

class _CreateInviteLinkPage extends StatefulWidget {
  const _CreateInviteLinkPage({
    required this.chatId,
    required this.channelTitle,
  });

  final int chatId;
  final String channelTitle;

  @override
  State<_CreateInviteLinkPage> createState() => _CreateInviteLinkPageState();
}

class _CreateInviteLinkPageState extends State<_CreateInviteLinkPage> {
  final _nameController = TextEditingController();
  bool _busy = false;
  bool _requestApproval = false;
  int _expireSeconds = 0; // 0 = never
  int _memberLimit = 0; // 0 = unlimited

  static const _expireOptions = <(String, int)>[
    ('1h', 3600),
    ('1d', 86400),
    ('1w', 604800),
    ('∞', 0),
  ];

  static const _limitOptions = <(String, int)>[
    ('1', 1),
    ('10', 10),
    ('50', 50),
    ('100', 100),
    ('∞', 0),
  ];

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _expireLabel() {
    if (_expireSeconds == 0) {
      return AppStrings.t(AppStringKeys.channelManagementInviteExpireNever);
    }
    final when = DateTime.now().add(Duration(seconds: _expireSeconds));
    return '${when.year}/${when.month.toString().padLeft(2, '0')}/${when.day.toString().padLeft(2, '0')}';
  }

  String _limitLabel() {
    if (_memberLimit == 0) {
      return AppStrings.t(AppStringKeys.channelManagementInviteLimitNone);
    }
    return '$_memberLimit';
  }

  Future<void> _create() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final expiration = _expireSeconds == 0
          ? 0
          : DateTime.now().millisecondsSinceEpoch ~/ 1000 + _expireSeconds;
      final created = await TdClient.shared.query({
        '@type': 'createChatInviteLink',
        'chat_id': widget.chatId,
        'name': _nameController.text.trim(),
        'expiration_date': expiration,
        'member_limit': _requestApproval ? 0 : _memberLimit,
        'creates_join_request': _requestApproval,
      });
      final link = created.str('invite_link') ?? '';
      if (link.isEmpty) {
        throw StateError('empty invite link');
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        _InviteLinkRow(
          link: link,
          name: created.str('name') ?? _nameController.text.trim(),
          isPrimary: created.boolean('is_primary') ?? false,
          memberCount: created.integer('member_count') ?? 0,
          expirationDate: created.integer('expiration_date') ?? expiration,
          memberLimit: created.integer('member_limit') ?? _memberLimit,
          createsJoinRequest:
              created.boolean('creates_join_request') ?? _requestApproval,
          date:
              created.integer('date') ??
              DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      );
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementInviteCreateFailed);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(
                AppStringKeys.channelManagementInviteCreateTitle,
              ),
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    SettingsCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                          child: TextField(
                            controller: _nameController,
                            decoration: InputDecoration(
                              border: InputBorder.none,
                              hintText: AppStrings.t(
                                AppStringKeys.channelManagementInviteNameHint,
                              ),
                              hintStyle: TextStyle(color: c.textTertiary),
                            ),
                            style: AppTextStyle.bodyLarge(c.textPrimary),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Text(
                            AppStrings.t(
                              AppStringKeys.channelManagementInviteNameHelp,
                            ),
                            style: AppTextStyle.caption(c.textTertiary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys
                                .channelManagementInviteRequestApproval,
                          ),
                          value: _requestApproval,
                          onChanged: (v) =>
                              setState(() => _requestApproval = v),
                          height: 52,
                          leadingInset: 14,
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.channelManagementInviteRequestHelp,
                        ),
                        style: AppTextStyle.caption(c.textTertiary),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _sliderCard(
                      c,
                      title: AppStrings.t(
                        AppStringKeys.channelManagementInviteExpire,
                      ),
                      valueLabel: _expireLabel(),
                      help: AppStrings.t(
                        AppStringKeys.channelManagementInviteExpireHelp,
                      ),
                      options: _expireOptions,
                      selected: _expireSeconds,
                      onSelect: (v) => setState(() => _expireSeconds = v),
                    ),
                    if (!_requestApproval) ...[
                      const SizedBox(height: 16),
                      _sliderCard(
                        c,
                        title: AppStrings.t(
                          AppStringKeys.channelManagementInviteLimit,
                        ),
                        valueLabel: _limitLabel(),
                        help: AppStrings.t(
                          AppStringKeys.channelManagementInviteLimitHelp,
                        ),
                        options: _limitOptions,
                        selected: _memberLimit,
                        onSelect: (v) => setState(() => _memberLimit = v),
                      ),
                    ],
                    const SizedBox(height: 28),
                    GestureDetector(
                      onTap: _busy ? null : _create,
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.linkBlue,
                          borderRadius: BorderRadius.circular(
                            AppRadius.control,
                          ),
                        ),
                        child: _busy
                            ? CupertinoActivityIndicator(
                                color: readableForeground(c.linkBlue),
                              )
                            : Text(
                                AppStrings.t(
                                  AppStringKeys.channelManagementInviteCreate,
                                ),
                                style: AppTextStyle.bodyLarge(
                                  readableForeground(c.linkBlue),
                                  weight: AppTextWeight.semibold,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sliderCard(
    AppColors c, {
    required String title,
    required String valueLabel,
    required String help,
    required List<(String, int)> options,
    required int selected,
    required ValueChanged<int> onSelect,
  }) {
    return SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Row(
            children: [
              Text(title, style: AppTextStyle.body(c.textPrimary)),
              const Spacer(),
              Text(valueLabel, style: AppTextStyle.callout(c.textSecondary)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: Row(
            children: [
              for (final o in options)
                Expanded(
                  child: GestureDetector(
                    onTap: () => onSelect(o.$2),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: selected == o.$2
                            ? c.linkBlue.withValues(alpha: 0.15)
                            : c.searchFill,
                        borderRadius: BorderRadius.circular(AppRadius.small),
                        border: Border.all(
                          color: selected == o.$2 ? c.linkBlue : c.divider,
                        ),
                      ),
                      child: Text(
                        o.$1,
                        style: AppTextStyle.footnote(
                          selected == o.$2 ? c.linkBlue : c.textPrimary,
                          weight: AppTextWeight.medium,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          child: Text(help, style: AppTextStyle.caption(c.textTertiary)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Link detail (official copy/share card)
// ---------------------------------------------------------------------------

class _InviteLinkDetailPage extends StatefulWidget {
  const _InviteLinkDetailPage({
    required this.chatId,
    required this.channelTitle,
    required this.row,
    required this.title,
    required this.subtitle,
    required this.footer,
    required this.canRevoke,
    required this.changeTracker,
  });

  final int chatId;
  final String channelTitle;
  final _InviteLinkRow row;
  final String title;
  final String subtitle;
  final String footer;
  final bool canRevoke;
  final PresentationChangeTracker<Object> changeTracker;

  @override
  State<_InviteLinkDetailPage> createState() => _InviteLinkDetailPageState();
}

class _InviteLinkDetailPageState extends State<_InviteLinkDetailPage> {
  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.row.link));
    if (!mounted) return;
    showToast(context, AppStringKeys.channelManagementInviteCopied);
  }

  Future<void> _share() async {
    await shareTextLink(context, widget.row.link);
  }

  Future<void> _revoke() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.channelManagementInviteRevoke,
      message: AppStringKeys.channelManagementInviteRevokeConfirm,
      confirmText: AppStringKeys.channelManagementInviteRevoke,
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await TdClient.shared.query({
        '@type': 'revokeChatInviteLink',
        'chat_id': widget.chatId,
        'invite_link': widget.row.link,
      });
      if (!mounted) return;
      widget.changeTracker.record(
        PresentationMutationKind.removed,
        widget.row.link,
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementInviteRevokeFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final joined = widget.row.memberCount > 0
        ? AppStrings.t(AppStringKeys.channelManagementInviteJoinedCount, {
            'value1': widget.row.memberCount,
          })
        : AppStrings.t(AppStringKeys.channelManagementInviteNobodyJoined);
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(c),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    _sectionLabel(
                      c,
                      AppStrings.t(AppStringKeys.channelManagementInviteLinks),
                    ),
                    SettingsCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 4, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 13,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.searchFill,
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.control,
                                    ),
                                  ),
                                  child: Text(
                                    widget.row.link,
                                    style: AppTextStyle.body(c.textPrimary),
                                  ),
                                ),
                              ),
                              if (widget.canRevoke)
                                NavoGlassIconButton(
                                  onPressed: _revoke,
                                  icon: AppIcon(
                                    HeroAppIcons.ellipsis,
                                    size: 20,
                                    color: c.textTertiary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: _solid(
                                  c,
                                  AppStrings.t(
                                    AppStringKeys.channelManagementInviteCopy,
                                  ),
                                  _copy,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _solid(
                                  c,
                                  AppStrings.t(
                                    AppStringKeys.channelManagementInviteShare,
                                  ),
                                  _share,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                          child: Text(
                            joined,
                            textAlign: TextAlign.center,
                            style: AppTextStyle.footnote(c.textTertiary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        widget.footer,
                        textAlign: TextAlign.center,
                        style: AppTextStyle.footnote(
                          c.textSecondary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(AppColors c) {
    return NavoPageHeader(
      height: AppMetric.navHeaderHeight,
      leading: NavoGlassIconButton(
        onPressed: () => Navigator.of(context).pop(),
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        icon: AppIcon(HeroAppIcons.back(context), size: 20),
      ),
      title: Text(widget.title),
      subtitle: Text(widget.subtitle),
    );
  }

  Widget _sectionLabel(AppColors c, String text) => NavoSectionLabel(
    title: Text(text),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _solid(AppColors c, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.linkBlue,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Text(
          label,
          style: AppTextStyle.body(
            readableForeground(c.linkBlue),
            weight: AppTextWeight.semibold,
          ),
        ),
      ),
    );
  }
}

class _AdminInviteLinksPage extends StatelessWidget {
  const _AdminInviteLinksPage({
    required this.chatId,
    required this.channelTitle,
    required this.admin,
    required this.links,
    required this.changeTracker,
  });

  final int chatId;
  final String channelTitle;
  final _AdminLinkCount admin;
  final List<_InviteLinkRow> links;
  final PresentationChangeTracker<Object> changeTracker;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: admin.name,
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: links.length,
                  separatorBuilder: (_, _) =>
                      const InsetDivider(leadingInset: 16),
                  itemBuilder: (context, i) {
                    final row = links[i];
                    return ListTile(
                      shape: DesktopRowStyle.shape,
                      title: Text(row.link),
                      subtitle: Text(
                        row.memberCount > 0
                            ? AppStrings.t(
                                AppStringKeys
                                    .channelManagementInviteJoinedCount,
                                {'value1': row.memberCount},
                              )
                            : AppStrings.t(
                                AppStringKeys
                                    .channelManagementInviteNobodyJoined,
                              ),
                      ),
                      onTap: () {
                        NavoRouter.pushPage<void>(
                          context,
                          _InviteLinkDetailPage(
                            chatId: chatId,
                            channelTitle: channelTitle,
                            row: row,
                            title: admin.name,
                            subtitle: AppStrings.t(
                              AppStringKeys.channelManagementInviteAdminCount,
                              {'value1': links.length},
                            ),
                            footer: AppStrings.t(
                              AppStringKeys.channelManagementInviteAdminCanSee,
                              {'value1': admin.name, 'value2': channelTitle},
                            ),
                            canRevoke: true,
                            changeTracker: changeTracker,
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
