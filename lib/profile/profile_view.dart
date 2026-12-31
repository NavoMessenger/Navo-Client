//
//  profile_view.dart
//
//  Adaptive account panel. Keeps profile modules and account switching while
//  presenting them as restrained liquid-glass sections.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:navo/components/section_label.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../app/transition_idle_work.dart';
import '../auth/account_backup_service.dart';
import '../auth/account_store.dart';
import '../auth/auth_manager.dart';
import '../auth/me_profile_cache.dart';
import '../chat/chat_invite.dart';
import '../chat/shared_media_view.dart';
import '../chats/saved_messages_tab_root.dart';
import '../community_passport/badge_nft_notices.dart';
import '../community_passport/community_passport_views.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/drawer_controller.dart' as dc;
import '../components/entity_name_line.dart';
import '../components/glass_popup_menu.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../read_later/read_later_inbox_view.dart';
import '../read_later/read_later_store.dart';
import '../settings/edit_profile_view.dart';
import '../settings/settings_split_shell.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'emoji_status_picker.dart';
import 'qr_code_view.dart';

class ProfileViewModel extends ChangeNotifier {
  CurrentUser? user;
  int? savedChatId;

  /// Seeded local avatar path until TDLib photo is ready.
  String? avatarFallbackPath;
  bool _loaded = false;
  bool _disposed = false;
  StreamSubscription? _sub;
  AccountStore? _accounts;

  void onAppear(AccountStore accounts) {
    if (_loaded) return;
    _loaded = true;
    _accounts = accounts;
    _seedFromCache(accounts);
    // Keep the profile (and the "我" drawer, which is this same view) live: when
    // our own user changes — e.g. after editing the name — TDLib emits updateUser
    // for us, so re-parse instead of waiting for an app restart.
    _sub = TdClient.shared.subscribe().listen((u) {
      if (u.type != 'updateUser') return;
      final usr = u.obj('user');
      if (usr != null && usr.int64('id') == user?.id) _applyUser(usr);
    });
    if (user == null) {
      unawaited(_getMe());
    } else {
      final slot = accounts.activeSlot;
      TransitionIdleWork.shared.enqueue(
        () => unawaited(_getMe()),
        isCurrent: () => !_disposed && accounts.activeSlot == slot,
      );
    }
  }

  void _seedFromCache(AccountStore accounts) {
    final slot = accounts.activeSlot;
    var cached = MeProfileCache.load(accounts.prefs, slot);
    AccountSummary? summary;
    for (final s in accounts.summaries) {
      if (s.slot == slot) {
        summary = s;
        break;
      }
    }
    if (summary != null &&
        summary.userId > 0 &&
        cached?.userId != summary.userId) {
      cached = null;
    }
    final name = (summary != null && summary.name.trim().isNotEmpty)
        ? summary.name.trim()
        : (cached?.name.trim() ?? '');
    if (name.isEmpty) return;

    final usernames = cached?.usernames ?? const <String>[];
    // Rendering validates stale paths through PhotoAvatar's error recovery;
    // cached profile seeding must not perform synchronous filesystem I/O.
    final avatarPath = summary?.avatarPath?.isNotEmpty == true
        ? summary!.avatarPath
        : cached?.avatarPath;
    avatarFallbackPath = avatarPath;
    user = CurrentUser(
      id: summary?.userId ?? cached?.userId ?? 0,
      name: name,
      phoneNumber: summary?.phone ?? '',
      usernames: usernames,
      photo: user?.photo,
    );
    notifyListeners();
  }

  void _applyUser(Map<String, dynamic> me) {
    final emoji = TDParse.peerEmojiStatus(me);
    user = CurrentUser(
      id: me.int64('id') ?? user?.id ?? 0,
      name: TDParse.userName(me),
      phoneNumber: TDParse.formatPhone(me.str('phone_number')),
      usernames: TDParse.allActiveUsernames(me),
      photo: TDParse.smallPhoto(me.obj('profile_photo')),
      emojiStatusId: emoji.customEmojiId,
      emojiStatusGiftName: emoji.giftName,
      emojiStatusIsCollectible: emoji.isCollectible,
      isPremium: me.boolean('is_premium') ?? false,
    );
    final photoId = user?.photo?.id;
    if (photoId != null && photoId > 0) {
      final slot = _accounts?.activeSlot ?? TdClient.shared.activeSlot;
      final cached = TdFileCenter.shared.peekCompletedPath(
        photoId,
        accountSlot: slot,
      );
      if (cached != null) {
        avatarFallbackPath = cached;
      }
    }
    _persistMeCache();
    notifyListeners();
  }

  void _persistMeCache() {
    final accounts = _accounts;
    final current = user;
    if (accounts == null || current == null || current.name.trim().isEmpty) {
      return;
    }
    unawaited(
      MeProfileCache.save(
        accounts.prefs,
        accounts.activeSlot,
        MeProfileSeed(
          userId: current.id,
          name: current.name,
          usernames: current.usernames,
          avatarPath: avatarFallbackPath,
        ),
      ),
    );
  }

  Future<void> _getMe() async {
    final slot = _accounts?.activeSlot ?? TdClient.shared.activeSlot;
    final clientId = TdClient.shared.clientId(slot);
    if (clientId == null) return;
    bool current() =>
        !_disposed &&
        _accounts?.activeSlot == slot &&
        TdClient.shared.clientId(slot) == clientId;
    try {
      final me = await TdClient.shared.queryTo({'@type': 'getMe'}, clientId);
      if (!current()) return;
      _applyUser(me);
      final chat = await TdClient.shared.queryTo({
        '@type': 'createPrivateChat',
        'user_id': user?.id ?? me.int64('id') ?? 0,
        'force': false,
      }, clientId);
      if (!current()) return;
      savedChatId = chat.int64('id') ?? user?.id;
      notifyListeners();
      // Resolve avatar path for cache once the photo download finishes.
      final photoId = user?.photo?.id;
      if (photoId != null && photoId > 0) {
        final path = await TdFileCenter.shared.path(photoId, accountSlot: slot);
        if (!current()) return;
        final existing = path;
        if (existing != null && existing != avatarFallbackPath) {
          avatarFallbackPath = existing;
          _persistMeCache();
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }

  /// Default emoji-status suggestions (custom_emoji_ids), resolved on demand
  /// for the status picker.
  Future<List<int>> statusOptions() async {
    final ids = <int>[];
    for (final type in const [
      'getThemedEmojiStatuses',
      'getDefaultEmojiStatuses',
    ]) {
      try {
        final res = await TdClient.shared.query({'@type': type});
        // Newer TDLib: { emoji_statuses: [emojiStatusTypeCustomEmoji{custom_emoji_id}] };
        // older: { custom_emoji_ids: [int64] }.
        for (final s
            in res.objects('emoji_statuses') ??
                const <Map<String, dynamic>>[]) {
          final id =
              s.int64('custom_emoji_id') ??
              s.obj('type')?.int64('custom_emoji_id');
          if (id != null && id != 0) ids.add(id);
        }
        for (final id in res.int64Array('custom_emoji_ids') ?? const <int>[]) {
          if (id != 0) ids.add(id);
        }
      } catch (_) {}
      if (ids.isNotEmpty) break;
    }
    return ids.toSet().toList();
  }

  /// Sets (id != 0) or clears (id == 0) the current user's emoji status.
  Future<bool> setEmojiStatus(int id) async {
    try {
      await TdClient.shared.query({
        '@type': 'setEmojiStatus',
        // Current TDLib: emojiStatus.type = emojiStatusTypeCustomEmoji{...}.
        // (Sending custom_emoji_id at the top level is silently ignored, so the
        // status never actually changes.)
        'emoji_status': id == 0
            ? null
            : {
                '@type': 'emojiStatus',
                'type': {
                  '@type': 'emojiStatusTypeCustomEmoji',
                  'custom_emoji_id': id,
                },
                'expiration_date': 0,
              },
      });
      user?.emojiStatusId = id;
      user?.emojiStatusGiftName = '';
      user?.emojiStatusIsCollectible = false;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Sends account-drawer pages to the owning app shell. Drawer navigation is a
/// push on every platform; only bottom-tab selection may switch shell branches.
typedef ProfileOpenPage = void Function(Widget page, {String? pageKey});
typedef ProfileOpenUser = void Function(int userId, String name);

class ProfileView extends StatefulWidget {
  const ProfileView({
    super.key,
    required this.onOpenPage,
    required this.onOpenUser,
  });

  final ProfileOpenPage onOpenPage;
  final ProfileOpenUser onOpenUser;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  final _vm = ProfileViewModel();
  int? _switchingAccountSlot;

  @override
  void initState() {
    super.initState();
    final accounts = context.read<AccountStore>();
    _vm.onAppear(accounts);
    final slot = accounts.activeSlot;
    TransitionIdleWork.shared.enqueue(
      () => unawaited(accounts.refresh()),
      isCurrent: () => mounted && accounts.activeSlot == slot,
    );
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  void _closeDrawer() => context.read<dc.DrawerController>().close();

  void _openPage(Widget page, {String? pageKey}) {
    widget.onOpenPage(page, pageKey: pageKey);
  }

  void _openSaved() {
    _openPage(
      const SavedMessagesTabRoot(showBackButton: true),
      pageKey: 'drawer-saved-messages',
    );
  }

  void _openReadLater() {
    _openPage(const ReadLaterInboxView(), pageKey: 'drawer-read-later');
  }

  void _openSettings() {
    _openPage(
      const SettingsShell(showBackButton: true),
      pageKey: 'drawer-settings',
    );
  }

  void _openStatusPicker() {
    showEmojiStatusPicker(
      context,
      currentStatusId: _vm.user?.emojiStatusId ?? 0,
    );
  }

  void _openMyProfile() {
    final user = _vm.user;
    if (user == null || user.id <= 0) return;
    widget.onOpenUser(user.id, user.name);
  }

  void _openEditProfile() {
    _openPage(const EditProfileView(showBackButton: true));
  }

  Future<void> _switchAccount(AccountStore accounts, int slot) async {
    if (slot == accounts.activeSlot || _switchingAccountSlot != null) return;
    final auth = context.read<AuthManager>();
    setState(() => _switchingAccountSlot = slot);
    try {
      await accounts.switchTo(slot, auth);
      if (!mounted) return;
      if (accounts.activeSlot == slot) {
        _closeDrawer();
      } else {
        showToast(context, AppStringKeys.profileAccountSwitchIncomplete);
      }
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.profileAccountSwitchIncomplete);
      }
    } finally {
      if (mounted) setState(() => _switchingAccountSlot = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListenableBuilder(
          listenable: _vm,
          builder: (context, _) => _banner(context),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 20),
            children: [
              ListenableBuilder(
                listenable: BadgeNftInbox.shared,
                builder: (context, _) {
                  final user = context
                      .read<AccountStore>()
                      .activeSummary
                      ?.userId;
                  final count = BadgeNftInbox.shared.unread(user ?? 0).length;
                  final label = AppStrings.t('badgeCenter');
                  return glassCard(
                    child: _row(
                      context,
                      HeroAppIcons.star,
                      context.colors.action,
                      count > 0 ? '$label · $count' : label,
                      () => _openPage(
                        const BadgeCenterView(showReceived: true),
                        pageKey: 'drawer-badge-center',
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              _sectionLabel(AppStrings.t(AppStringKeys.savedMessagesTitle)),
              Builder(builder: _rowsCard),
              const SizedBox(height: 12),
              _sectionLabel(AppStrings.t(AppStringKeys.profileAddAccount)),
              Builder(builder: _accountsCard),
              const SizedBox(height: 12),
              _sectionLabel(AppStrings.t(AppStringKeys.profileSettings)),
              Builder(builder: _settingsCard),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(String label) => NavoSectionLabel(
    title: Text(label.toUpperCase()),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  // MARK: - Profile identity

  Widget _banner(BuildContext context) {
    final user = _vm.user;
    final hidePhone = context.watch<ThemeController>().hideSidebarPhone;
    final names = user?.usernames ?? const <String>[];
    final username = names.isNotEmpty
        ? [
            ChatInvite.public(names.first).display,
            if (names.length > 1) TDParse.usernameLabel(names.sublist(1)),
          ].join('\n')
        : (hidePhone ? '' : (user?.phoneNumber ?? ''));
    final c = context.colors;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        0,
        math.max(MediaQuery.paddingOf(context).top, 8),
        0,
        4,
      ),
      child: glassSurface(
        semantic: GlassSemantic.control,
        enableBlur: false,
        padding: const EdgeInsets.fromLTRB(16, 12, 10, 14),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.editProfileTitle),
                    style: AppTextStyle.footnote(
                      c.textSecondary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                _headerAction(
                  context,
                  HeroAppIcons.qrcode,
                  () => _openPage(
                    QRCodeView(
                      invite: names.isEmpty
                          ? null
                          : ChatInvite.public(names.first),
                      profilePhoto: user?.photo,
                      name:
                          user?.name ?? AppStrings.t(AppStringKeys.chatMeLabel),
                    ),
                    pageKey: 'drawer-qr-code',
                  ),
                ),
                _headerAction(
                  context,
                  HeroAppIcons.xmark,
                  () => context.read<dc.DrawerController>().close(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openMyProfile,
              child: Row(
                children: [
                  PhotoAvatar(
                    title:
                        user?.name ?? AppStrings.t(AppStringKeys.chatMeLabel),
                    photo: user?.photo,
                    fallbackPath: _vm.avatarFallbackPath,
                    size: 64,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: EntityNameLine(
                                name:
                                    user?.name ??
                                    AppStrings.t(AppStringKeys.contactsLoading),
                                nameStyle: AppTextStyle.display(
                                  c.textPrimary,
                                  weight: AppTextWeight.semibold,
                                ).copyWith(fontSize: AppTextSize.sectionTitle),
                                isPremium: user?.isPremium ?? false,
                                emojiStatusId: user?.emojiStatusId ?? 0,
                                badgeSize: 18,
                                emojiStatusSize: 22,
                                animateEmojiStatus: true,
                                emojiStatusIsGift:
                                    user?.emojiStatusIsCollectible ?? false,
                                trailing: _nameStatusIcon(context, user),
                              ),
                            ),
                          ],
                        ),
                        if (username.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            username,
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                        ],
                      ],
                    ),
                  ),
                  _headerAction(
                    context,
                    HeroAppIcons.penToSquare,
                    _openEditProfile,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _headerAction(
    BuildContext context,
    AppIconData icon,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 38,
        height: 38,
        child: Center(child: AppIcon(icon, size: 19, color: c.textSecondary)),
      ),
    );
  }

  Widget _nameStatusIcon(BuildContext context, CurrentUser? user) {
    final hasStatus = (user?.emojiStatusId ?? 0) != 0;
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _openStatusPicker,
        child: hasStatus
            ? AppIcon(
                HeroAppIcons.penToSquare,
                size: 16,
                color: context.colors.textTertiary,
              )
            : Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.action.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: context.colors.action.withValues(alpha: 0.20),
                  ),
                ),
                child: AppIcon(
                  HeroAppIcons.plus,
                  size: 16,
                  color: context.colors.action,
                ),
              ),
      ),
    );
  }

  // MARK: - custom vertical rows

  Widget _rowsCard(BuildContext context) {
    return glassCard(
      child: Column(
        children: [
          _row(
            context,
            HeroAppIcons.thumbtack,
            context.colors.action,
            AppStrings.t(AppStringKeys.savedMessagesTitle),
            _openSaved,
          ),
          _row(
            context,
            HeroAppIcons.clock,
            context.colors.action,
            AppStrings.t(AppStringKeys.readLaterTitle),
            _openReadLater,
            badge: context.watch<ReadLaterStore>().unreadCount,
          ),
          _row(
            context,
            HeroAppIcons.folder,
            context.colors.action,
            telegramText(AppStringKeys.sharedMediaChatFiles),
            () => _openPage(
              SharedMediaView(
                chatId: 0,
                title: telegramText(AppStringKeys.sharedMediaChatFiles),
                initialTab: 1,
                showBackButton: true,
              ),
              pageKey: 'drawer-chat-files',
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    AppIconData icon,
    Color color,
    String label,
    VoidCallback onTap, {
    int badge = 0,
  }) {
    final c = context.colors;
    return NavigationRow(
      onTap: onTap,
      minHeight: 54,
      padding: const EdgeInsetsDirectional.only(start: 8, end: 18),
      leading: SizedBox(
        width: 42,
        height: 32,
        child: Center(child: AppIcon(icon, size: 20, color: color)),
      ),
      title: Text(label, style: AppTextStyle.body(c.textPrimary)),
      trailing: badge <= 0
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: context.colors.action,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                badge > 99 ? '99+' : '$badge',
                style: AppTextStyle.tiny(
                  context.colors.onAction,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
    );
  }

  // MARK: - Account switcher

  Widget _accountsCard(BuildContext context) {
    final accounts = context.watch<AccountStore>();
    final theme = context.watch<ThemeController>();
    final hidePhone = theme.hideSidebarPhone;
    final badgeMode = theme.unreadBadgeMode;
    return glassCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final s in accounts.summaries) ...[
            _SwipeAccountRow(
              onTap: () => _switchAccount(accounts, s.slot),
              onLongPress: () => _confirmRemoveAccount(accounts, s),
              onRemove: () => _confirmRemoveAccount(accounts, s),
              onLogout: () => _confirmLogOutAccount(accounts, s),
              child: _accountRow(
                context,
                s.name,
                hidePhone ? '' : s.phone,
                s.avatarPath,
                selected: s.slot == accounts.activeSlot,
                switching: s.slot == _switchingAccountSlot,
                unread: s.countFor(badgeMode),
                onRemove: () => _confirmRemoveAccount(accounts, s),
                onLogout: () => _confirmLogOutAccount(accounts, s),
              ),
            ),
            const InsetDivider(leadingInset: 64),
          ],
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.read<AccountStore>().addAccount(
              context.read<AuthManager>(),
            ),
            child: SizedBox(
              height: 54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: context.colors.action.withValues(alpha: 0.12),
                      ),
                      child: AppIcon(
                        HeroAppIcons.plus,
                        size: 18,
                        color: context.colors.action,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      AppStrings.t(AppStringKeys.profileAddAccount),
                      style: AppTextStyle.body(context.colors.action),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _accountLabel(AccountSummary s) =>
      s.phone.isNotEmpty ? '${s.name}（${s.phone}）' : s.name;

  /// Long-press or swipe an account row to remove it from this device only.
  Future<void> _confirmRemoveAccount(
    AccountStore accounts,
    AccountSummary s,
  ) async {
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.profileRemoveAccount),
      message: AppStrings.t(AppStringKeys.profileRemoveAccountConfirm, {
        'value1': _accountLabel(s),
      }),
      confirmText: AppStrings.t(AppStringKeys.chatInfoRemove),
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await accounts.removeAccount(
        s.slot,
        context.read<AuthManager>(),
        iCloudAuthenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
      );
    } on AccountRemovalBackupException catch (error) {
      if (!mounted) return;
      final force = await confirmDialog(
        context,
        title: AppStringKeys.settingsRemoveWithoutBackupTitle,
        message: AppStrings.t(
          AppStringKeys.settingsRemoveWithoutBackupMessage,
          {'value1': error.result.failureMessage},
        ),
        confirmText: AppStringKeys.settingsRemoveWithoutBackupAction,
        destructive: true,
      );
      if (!force || !mounted) return;
      try {
        await accounts.removeAccount(
          s.slot,
          context.read<AuthManager>(),
          allowWithoutBackup: true,
        );
      } catch (removeError) {
        if (mounted) {
          showToast(
            context,
            AccountBackupService.formatBackupError(removeError),
          );
        }
      }
    } catch (error) {
      if (mounted) {
        showToast(context, AccountBackupService.formatBackupError(error));
      }
    }
  }

  Future<void> _confirmLogOutAccount(
    AccountStore accounts,
    AccountSummary s,
  ) async {
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.profileLogOutAccount),
      message: AppStrings.t(AppStringKeys.profileLogOutAccountConfirm, {
        'value1': _accountLabel(s),
      }),
      confirmText: AppStrings.t(AppStringKeys.profileLogOutAccount),
      destructive: true,
    );
    if (!ok || !mounted) return;
    try {
      await accounts.logOutAccount(
        s.slot,
        context.read<AuthManager>(),
        iCloudAuthenticationReason: AppStrings.t(
          AppStringKeys.accountBackupICloudAuthReason,
        ),
      );
    } catch (error) {
      if (mounted) {
        showToast(context, AccountBackupService.formatBackupError(error));
      }
    }
  }

  Widget _accountRow(
    BuildContext context,
    String name,
    String phone,
    String? avatarPath, {
    required bool selected,
    required bool switching,
    required VoidCallback onRemove,
    required VoidCallback onLogout,
    int unread = 0,
  }) {
    final c = context.colors;
    return SizedBox(
      height: 56,
      child: Container(
        decoration: selected
            ? BoxDecoration(
                color: Color.alphaBlend(
                  c.selectedRow.withValues(alpha: 0.55),
                  surfaceFill(context),
                ),
                borderRadius: BorderRadius.circular(AppRadius.control),
              )
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              PhotoAvatar(title: name, fallbackPath: avatarPath, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                    if (phone.isNotEmpty)
                      Text(phone, style: AppTextStyle.caption(c.textSecondary)),
                  ],
                ),
              ),
              if (unread > 0) ...[
                UnreadBadge(count: unread),
                const SizedBox(width: 8),
              ],
              if (switching)
                const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (selected)
                MotionCue(
                  initial: true,
                  child: AppIcon(
                    HeroAppIcons.check,
                    size: 16,
                    color: context.colors.action,
                  ),
                ),
              if (_switchingAccountSlot == null)
                GlassPopupMenu<VoidCallback>(
                  trigger: const Icon(NavoGlyph.ellipsis),
                  tooltip: MaterialLocalizations.of(context).showMenuTooltip,
                  onSelected: (action) => action(),
                  items: [
                    NavoMenuItem(
                      value: onRemove,
                      title: AppStrings.t(AppStringKeys.chatInfoRemove),
                    ),
                    NavoMenuItem(
                      value: onLogout,
                      title: AppStrings.t(AppStringKeys.profileLogOutAccount),
                    ),
                  ],
                )
              else
                const NavoGlassIconButton.compact(
                  onPressed: null,
                  icon: Icon(NavoGlyph.ellipsis),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // MARK: - Settings

  Widget _settingsCard(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final isDark =
        theme.mode == AppearanceMode.dark ||
        (theme.mode == AppearanceMode.system &&
            MediaQuery.platformBrightnessOf(context) == Brightness.dark);
    return glassCard(
      child: Column(
        children: [
          _row(
            context,
            HeroAppIcons.gear,
            context.colors.textSecondary,
            AppStrings.t(AppStringKeys.profileSettings),
            _openSettings,
          ),
          const InsetDivider(leadingInset: 62),
          _row(
            context,
            isDark ? HeroAppIcons.sun : HeroAppIcons.moon,
            context.colors.textSecondary,
            isDark
                ? AppStrings.t(AppStringKeys.profileDayMode)
                : AppStrings.t(AppStringKeys.profileNightMode),
            () => theme.mode = isDark
                ? AppearanceMode.light
                : AppearanceMode.dark,
          ),
        ],
      ),
    );
  }
}

class _SwipeAccountRow extends StatefulWidget {
  const _SwipeAccountRow({
    required this.child,
    required this.onTap,
    required this.onLongPress,
    required this.onRemove,
    required this.onLogout,
  });

  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRemove;
  final VoidCallback onLogout;

  @override
  State<_SwipeAccountRow> createState() => _SwipeAccountRowState();
}

class _SwipeAccountRowState extends State<_SwipeAccountRow> {
  static const double _actionWidth = 78;
  static const double _actionsWidth = _actionWidth * 2;
  double _offset = 0;

  void _close() {
    if (_offset == 0) return;
    setState(() => _offset = 0);
  }

  void _run(VoidCallback action) {
    _close();
    action();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final showActions = _offset.abs() > 0.5;
    // card is translucent glass — blend to an opaque cover so actions stay hidden.
    final cover = Color.alphaBlend(
      surfaceFill(context, thick: true),
      c.background,
    );
    return SizedBox(
      height: 56,
      child: Stack(
        children: [
          if (showActions)
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SwipeActionButton(
                      label: AppStrings.t(AppStringKeys.chatInfoRemove),
                      color: c.warning,
                      onTap: () => _run(widget.onRemove),
                    ),
                    _SwipeActionButton(
                      label: AppStrings.t(AppStringKeys.profileLogOutAccount),
                      color: c.danger,
                      onTap: () => _run(widget.onLogout),
                    ),
                  ],
                ),
              ),
            ),
          AnimatedPositioned(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            curve: Curves.easeOutCubic,
            left: _offset,
            right: -_offset,
            top: 0,
            bottom: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _offset < 0 ? _close : widget.onTap,
              onLongPress: widget.onLongPress,
              onSecondaryTap: widget.onLongPress,
              onHorizontalDragUpdate: isDesktopPlatform
                  ? null
                  : (details) {
                      final next = (_offset + details.delta.dx).clamp(
                        -_actionsWidth,
                        0.0,
                      );
                      if (next != _offset) setState(() => _offset = next);
                    },
              onHorizontalDragEnd: isDesktopPlatform
                  ? null
                  : (_) {
                      setState(() {
                        _offset = _offset.abs() > _actionsWidth * 0.35
                            ? -_actionsWidth
                            : 0;
                      });
                    },
              child: ColoredBox(color: cover, child: widget.child),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeActionButton extends StatelessWidget {
  const _SwipeActionButton({
    required this.label,
    required this.color,
    required this.onTap,
  });

  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: _SwipeAccountRowState._actionWidth,
        height: double.infinity,
        alignment: Alignment.center,
        color: color,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.footnote(
            readableForeground(color),
            weight: AppTextWeight.semibold,
          ),
        ),
      ),
    );
  }
}
