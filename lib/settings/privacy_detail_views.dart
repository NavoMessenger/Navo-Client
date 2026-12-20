//
//  privacy_detail_views.dart
//
//  Real-TDLib detail screens behind 隐私与安全: a privacy-rule chooser
//  (getUserPrivacySettingRules / setUserPrivacySettingRules), active sessions
//  (getActiveSessions / terminateSession) and the block list
//  (getBlockedMessageSenders / setMessageSenderBlockList).
//

import 'package:navo/components/section_label.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'qr_login_scanner_view.dart';

export 'privacy_rule_editor.dart';

// Privacy rule chooser / Phone / Calls / Messages live in privacy_rule_editor.dart

// MARK: - Active sessions

class ActiveSessionsView extends StatefulWidget {
  const ActiveSessionsView({super.key});

  @override
  State<ActiveSessionsView> createState() => _ActiveSessionsViewState();
}

class _ActiveSessionsViewState extends State<ActiveSessionsView> {
  final TdClient _client = TdClient.shared;
  Map<String, dynamic>? _current;
  List<Map<String, dynamic>> _others = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final res = await _client.query({'@type': 'getActiveSessions'});
      final sessions =
          res.objects('sessions') ?? const <Map<String, dynamic>>[];
      _current = null;
      _others = [];
      for (final s in sessions) {
        if (s.boolean('is_current') ?? false) {
          _current = s;
        } else {
          _others.add(s);
        }
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _terminate(Map<String, dynamic> session) async {
    final id = session.int64('id');
    if (id == null) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.privacyTerminateSessionQuestion,
      message: AppStrings.t(AppStringKeys.privacyTerminateSessionMessage, {
        'value1': _sessionTitle(session),
      }),
      confirmText: AppStringKeys.privacyTerminateSession,
      destructive: true,
    );
    if (!ok) return;
    try {
      await _client.query({'@type': 'terminateSession', 'session_id': id});
      if (mounted) {
        setState(() => _others.removeWhere((s) => s.int64('id') == id));
      }
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    }
  }

  Future<void> _terminateAll() async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.privacyTerminateAllOtherSessions,
      confirmText: AppStringKeys.privacyTerminateAllOtherSessions,
      destructive: true,
    );
    if (!ok) return;
    try {
      await _client.query({'@type': 'terminateAllOtherSessions'});
      if (mounted) setState(() => _others = []);
    } catch (error) {
      if (mounted) showToast(context, error.toString());
    }
  }

  Future<void> _showSessionDetails(
    Map<String, dynamic> session, {
    required bool current,
  }) async {
    final terminate = await showGlassDialog<bool>(
      context: context,
      title: AppStringKeys.privacySessionDetails,
      content: _sessionDetails(session, current: current),
      actions: (dialogContext) => [
        glassDialogAction(
          label: AppStringKeys.confirmOk.l10n(dialogContext),
          emphasized: current,
          onTap: () => Navigator.of(dialogContext).pop(false),
        ),
        if (!current)
          glassDialogAction(
            label: AppStringKeys.privacyTerminateSession.l10n(dialogContext),
            destructive: true,
            onTap: () => Navigator.of(dialogContext).pop(true),
          ),
      ],
    );
    if (terminate == true && mounted) await _terminate(session);
  }

  Future<void> _scanLoginQr() async {
    final accepted = await NavoRouter.pushPage<bool>(
      context,
      const QrLoginScannerView(),
    );
    if (accepted == true && mounted) {
      await _load();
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
              title: AppStrings.t(AppStringKeys.privacyLoggedInDevices),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _scanLoginQr,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: AppIcon(
                    HeroAppIcons.qrcode,
                    size: 24,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ),
            if (_loading)
              const Expanded(
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  ),
                ),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.xxl,
                      14,
                      AppSpacing.xxl,
                      24,
                    ),
                    children: [
                      _card([
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _scanLoginQr,
                          child: SizedBox(
                            height: 54,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Row(
                                children: [
                                  AppIcon(
                                    HeroAppIcons.qrcode,
                                    size: 22,
                                    color: context.colors.action,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      AppStrings.t(
                                        AppStringKeys.privacyScanLoginQr,
                                      ),
                                      style: AppTextStyle.bodyLarge(
                                        c.textPrimary,
                                        weight: AppTextWeight.medium,
                                      ),
                                    ),
                                  ),
                                  AppIcon(
                                    HeroAppIcons.chevronRight,
                                    size: 14,
                                    color: c.textTertiary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 14),
                      if (_current != null) ...[
                        _sectionLabel(
                          AppStrings.t(AppStringKeys.privacyCurrentDevice),
                        ),
                        _card([_sessionRow(_current!, current: true)]),
                        const SizedBox(height: 14),
                      ],
                      if (_others.isNotEmpty) ...[
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _terminateAll,
                          child: _card([
                            SizedBox(
                              height: 50,
                              child: Center(
                                child: Text(
                                  AppStrings.t(
                                    AppStringKeys
                                        .privacyTerminateAllOtherSessions,
                                  ),
                                  style: AppTextStyle.bodyLarge(
                                    context.colors.danger,
                                  ),
                                ),
                              ),
                            ),
                          ]),
                        ),
                        const SizedBox(height: 14),
                        _sectionLabel(
                          AppStrings.t(AppStringKeys.privacyOtherDevices),
                        ),
                        _card([
                          for (var i = 0; i < _others.length; i++) ...[
                            _sessionRow(_others[i]),
                            if (i < _others.length - 1)
                              const InsetDivider(leadingInset: 16),
                          ],
                        ]),
                      ] else ...[
                        _sectionLabel(
                          AppStrings.t(AppStringKeys.privacyOtherDevices),
                        ),
                        _card([
                          SizedBox(
                            height: 74,
                            child: Center(
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.privacyNoOtherDevices,
                                ),
                                style: AppTextStyle.callout(c.textSecondary),
                              ),
                            ),
                          ),
                        ]),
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

  Widget _sectionLabel(String t) => NavoSectionLabel(
    title: Text(t),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _card(List<Widget> children) => SettingsCard.rows(children: children);

  Widget _sessionRow(Map<String, dynamic> s, {bool current = false}) {
    final c = context.colors;
    final app = _sessionTitle(s);
    final device = s.str('device_model') ?? '';
    final platform = s.str('platform') ?? '';
    final location = s.str('location') ?? '';
    final subtitle = [
      device,
      platform,
      location,
    ].where((e) => e.isNotEmpty).join(' · ');
    final lastActive = formatActiveSessionTimestamp(
      s.integer('last_active_date'),
      Localizations.localeOf(context).toString(),
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showSessionDetails(s, current: current),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app,
                    style: AppTextStyle.bodyLarge(
                      c.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                  if (lastActive.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      AppStrings.t(AppStringKeys.privacySessionLastActive, {
                        'value1': lastActive,
                      }),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            AppIcon(HeroAppIcons.chevronRight, size: 14, color: c.textTertiary),
          ],
        ),
      ),
    );
  }

  Widget _sessionDetails(
    Map<String, dynamic> session, {
    required bool current,
  }) {
    final locale = Localizations.localeOf(context).toString();
    final appName = _sessionTitle(session);
    final appVersion = session.str('application_version') ?? '';
    final platform = session.str('platform') ?? '';
    final systemVersion = session.str('system_version') ?? '';
    final rows = <(String, String)>[
      (
        AppStrings.t(AppStringKeys.privacySessionApplication),
        [appName, appVersion].where((e) => e.isNotEmpty).join(' '),
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionDevice),
        session.str('device_model') ?? '',
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionSystem),
        [platform, systemVersion].where((e) => e.isNotEmpty).join(' '),
      ),
      (
        AppStrings.t(AppStringKeys.profileDetailLocation),
        session.str('location') ?? '',
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionIpAddress),
        session.str('ip_address') ?? '',
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionLoggedIn),
        formatActiveSessionTimestamp(session.integer('log_in_date'), locale),
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionLastActiveLabel),
        formatActiveSessionTimestamp(
          session.integer('last_active_date'),
          locale,
        ),
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionOfficialApplication),
        _yesNo(session.boolean('is_official_application') ?? false),
      ),
      (
        AppStrings.t(AppStringKeys.privacyCalls),
        _yesNo(session.boolean('can_accept_calls') ?? false),
      ),
      (
        AppStrings.t(AppStringKeys.privacySessionSecretChats),
        _yesNo(session.boolean('can_accept_secret_chats') ?? false),
      ),
    ];
    if (current) {
      rows.insert(0, (
        AppStrings.t(AppStringKeys.privacySessionStatus),
        AppStrings.t(AppStringKeys.privacyCurrentDevice),
      ));
    }
    final visibleRows = rows.where((row) => row.$2.isNotEmpty).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < visibleRows.length; i++) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 130,
                  child: Text(
                    visibleRows[i].$1,
                    style: AppTextStyle.footnote(context.colors.textTertiary),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    visibleRows[i].$2,
                    textAlign: TextAlign.end,
                    style: AppTextStyle.footnote(
                      context.colors.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (i < visibleRows.length - 1) const Divider(height: 1),
        ],
      ],
    );
  }

  String _yesNo(bool value) => AppStrings.t(
    value ? AppStringKeys.privacySessionYes : AppStringKeys.privacySessionNo,
  );

  String _sessionTitle(Map<String, dynamic> session) {
    final app = session.str('application_name') ?? '';
    return app.isEmpty ? AppStrings.t(AppStringKeys.privacyDeviceApp) : app;
  }
}

@visibleForTesting
String formatActiveSessionTimestamp(int? unixTime, String locale) {
  if (unixTime == null || unixTime <= 0) return '';
  final value = DateTime.fromMillisecondsSinceEpoch(unixTime * 1000);
  return DateFormat.yMMMd(locale).add_jm().format(value);
}

// MARK: - Block list

class BlockedUsersView extends StatefulWidget {
  const BlockedUsersView({super.key});

  @override
  State<BlockedUsersView> createState() => _BlockedUsersViewState();
}

class _BlockedUsersViewState extends State<BlockedUsersView> {
  final TdClient _client = TdClient.shared;
  List<Contact> _blocked = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _loadMoreFailed = false;
  int _offset = 0;
  static const _pageSize = 100;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = true}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    if (reset) {
      setState(() {
        _loading = true;
        _blocked = [];
        _offset = 0;
        _hasMore = true;
        _loadMoreFailed = false;
      });
    } else {
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }
    try {
      final res = await _client.query({
        '@type': 'getBlockedMessageSenders',
        'block_list': {'@type': 'blockListMain'},
        'offset': reset ? 0 : _offset,
        'limit': _pageSize,
      });
      final senders = res.objects('senders') ?? const <Map<String, dynamic>>[];
      final loaded = <Contact>[];
      for (final s in senders) {
        final uid = s.int64('user_id');
        if (uid == null) continue;
        try {
          final user = await _client.query({
            '@type': 'getUser',
            'user_id': uid,
          });
          loaded.add(
            Contact(
              id: uid,
              name: TDParse.userName(user),
              usernames: TDParse.allActiveUsernames(user),
              statusText: '',
              photo: TDParse.smallPhoto(user.obj('profile_photo')),
            ),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        final known = {for (final contact in _blocked) contact.id};
        _blocked = reset
            ? loaded
            : [
                ..._blocked,
                for (final contact in loaded)
                  if (known.add(contact.id)) contact,
              ];
        _offset = (reset ? 0 : _offset) + senders.length;
        _hasMore =
            senders.isNotEmpty &&
            (senders.length == _pageSize ||
                _offset < (res.int64('total_count') ?? 0));
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = true;
      });
    }
  }

  Future<void> _unblock(Contact u) async {
    try {
      await _client.query({
        '@type': 'setMessageSenderBlockList',
        'sender_id': {'@type': 'messageSenderUser', 'user_id': u.id},
        'block_list': null,
      });
      if (!mounted) return;
      setState(() {
        _blocked.removeWhere((x) => x.id == u.id);
        if (_offset > 0) _offset--;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.privacyBlockedUsers)),
            if (_loading)
              const Expanded(
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  ),
                ),
              )
            else if (_blocked.isEmpty && !_hasMore)
              Expanded(
                child: Center(
                  child: Text(
                    AppStrings.t(AppStringKeys.privacyBlockedUsersEmpty),
                    style: AppTextStyle.callout(c.textSecondary),
                  ),
                ),
              )
            else
              Expanded(
                child: NavoPageContent(
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    itemCount:
                        _blocked.length +
                        ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
                    itemBuilder: (context, i) => i < _blocked.length
                        ? _row(_blocked[i])
                        : AutoPaginationTrigger(
                            hasMore: _hasMore,
                            loading: _loadingMore,
                            failed: _loadMoreFailed,
                            pageKey: _offset,
                            onLoadMore: () => _load(reset: false),
                            onRetry: () => unawaited(_load(reset: false)),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(Contact u) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.background,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          PhotoAvatar(title: u.name, photo: u.photo, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              u.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.bodyLarge(c.textPrimary),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _unblock(u),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                border: Border.all(color: context.colors.action),
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                AppStrings.t(AppStringKeys.privacyUnblock),
                style: AppTextStyle.footnote(context.colors.action),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
