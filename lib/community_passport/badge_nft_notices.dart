import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/account_store.dart';
import '../resource/resource_api.dart';
import 'badge_ton.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

/// The server owns eligibility. Remember banner delivery separately from
/// opening the collection so a missed banner leaves the drawer indicator.
class BadgeNftInbox extends ChangeNotifier {
  static final shared = BadgeNftInbox();
  final _unread = <int, Set<String>>{};
  final _busy = <int>{};
  final _checked = <int, Stopwatch>{};
  final _opened = <int, Set<String>>{};

  Set<String> unread(int user) => _unread[user] ?? const {};

  String _key(int user, String kind) => 'navo.ton.testnet.$kind.$user';

  Future<Set<String>> check(
    int user, {
    Future<Object?> Function()? load,
  }) async {
    if (user <= 0 || !_busy.add(user)) return const {};
    try {
      final timer = _checked[user];
      if (timer != null && timer.elapsed < const Duration(seconds: 30)) {
        return const {};
      }
      final ids =
          await (load?.call() ??
              ResourceApi.callRpc('get_badge_ton_notices', {
                'p_tg_user_id': user,
              }));
      if (ids is! List) return const {};
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getStringList(_key(user, 'seen')) ?? const [];
      final shown = prefs.getStringList(_key(user, 'shown')) ?? const [];
      final gifts = <String>[];
      if (load == null && badgeTestnetOrigin != null) {
        try {
          gifts.addAll(await CommunityPassportApi.giftNotices(user));
        } catch (_) {
          gifts.addAll(
            unread(user).where(
              (id) => id.startsWith('gift:') || id.startsWith('transfer:'),
            ),
          );
        }
      }
      final pending = {...ids.whereType<String>(), ...gifts}
        ..removeAll(seen)
        ..removeAll(_opened[user] ?? const {});
      _checked[user] = Stopwatch()..start();
      if (pending.length != unread(user).length ||
          !pending.containsAll(unread(user))) {
        _unread[user] = pending;
        notifyListeners();
      }
      return {...pending}..removeAll(shown);
    } catch (_) {
      // A transient outage must neither interrupt chat nor acknowledge notices.
      return const {};
    } finally {
      _busy.remove(user);
    }
  }

  Future<void> _remember(int user, String kind, Set<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _key(user, kind);
      final previous = prefs.getStringList(key) ?? const <String>[];
      await prefs.setStringList(key, {...previous, ...ids}.toList());
    } catch (_) {
      // Keep the in-process read state when local storage is unavailable.
    }
  }

  Future<void> presented(int user, Set<String> ids) =>
      _remember(user, 'shown', ids);

  void opened(int user, Set<String> ids) {
    if (ids.isEmpty || (_opened[user]?.containsAll(ids) ?? false)) return;
    (_opened[user] ??= {}).addAll(ids);
    _unread[user]?.removeAll(ids);
    notifyListeners();
    unawaited(_remember(user, 'seen', ids));
  }
}

/// Only the test build installs this foreground inbox. A just-signed-in or
/// re-used slot cannot inherit another Telegram account's notification.
class BadgeNftNoticeHost extends StatelessWidget {
  const BadgeNftNoticeHost({
    super.key,
    required this.child,
    required this.open,
    this.openTransfers,
  });
  final Widget child;
  final VoidCallback open;
  final VoidCallback? openTransfers;
  @override
  Widget build(BuildContext context) {
    if (badgeTestnetOrigin == null) return child;
    final id = context.select<AccountStore?, int>(
      (store) => store?.activeSummary?.userId ?? 0,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (id > 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _UpgradeAlert(
              key: ValueKey(id),
              user: id,
              open: open,
              openTransfers: openTransfers,
            ),
          ),
      ],
    );
  }
}

class _UpgradeAlert extends StatefulWidget {
  const _UpgradeAlert({
    super.key,
    required this.user,
    required this.open,
    this.openTransfers,
  });
  final int user;
  final VoidCallback open;
  final VoidCallback? openTransfers;
  @override
  State<_UpgradeAlert> createState() => _UpgradeAlertState();
}

class _UpgradeAlertState extends State<_UpgradeAlert> {
  Timer? _poll, _hide;
  late final AppLifecycleListener _lifecycle;
  Set<String> _ids = const {};
  final inbox = BadgeNftInbox.shared;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _start, onInactive: _stop);
    _poll = Timer(const Duration(seconds: 3), _start);
  }

  void _stop() {
    _poll?.cancel();
  }

  void _start() {
    _stop();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    unawaited(_check());
    _poll = Timer.periodic(const Duration(minutes: 3), (_) => _check());
  }

  bool get _visible =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      context.read<AccountStore>().activeSummary?.userId == widget.user &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  Future<void> _check() async {
    if (!_visible) return;
    final ids = await inbox.check(widget.user);
    if (!_visible || ids.isEmpty) return;
    setState(() => _ids = ids);
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 12), _close);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_visible && identical(ids, _ids)) {
        unawaited(inbox.presented(widget.user, ids));
      }
    });
  }

  void _close() {
    _hide?.cancel();
    if (mounted) setState(() => _ids = const {});
  }

  @override
  void dispose() {
    _stop();
    _hide?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_ids.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: inbox,
      builder: (context, _) {
        final visible = _ids.intersection(inbox.unread(widget.user));
        final count = visible.length;
        final invites = visible
            .where((key) => key.startsWith('transfer:'))
            .toList();
        final gifts = visible.where((id) => id.startsWith('gift:')).length;
        if (count == 0) return const SizedBox.shrink();
        return SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 490),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: Material(
                  elevation: 5,
                  borderRadius: BorderRadius.circular(20),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(
                      Icons.workspace_premium_rounded,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    title: Text(
                      invites.isNotEmpty
                          ? transferNoticeTitle(invites)
                          : gifts > 0
                          ? badgeTonText(
                              '收到 $gifts 枚 NFT 徽章',
                              'Received NFT badges · $gifts',
                            )
                          : badgeTonText(
                              '有 $count 枚已领徽章可升级 NFT',
                              'NFT upgrades available · $count',
                            ),
                    ),
                    subtitle: Text(
                      invites.isNotEmpty
                          ? badgeTonText(
                              'TON 测试网 · 查看转赠记录',
                              'TON testnet · View transfers',
                            )
                          : badgeTonText(
                              'TON 测试网 · 查看我的徽章',
                              'TON testnet · View my collection',
                            ),
                    ),
                    trailing: CloseButton(onPressed: _close),
                    onTap: () {
                      if (!_visible) return;
                      _close();
                      if (invites.isNotEmpty && widget.openTransfers != null) {
                        widget.openTransfers!();
                      } else {
                        widget.open();
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

String transferNoticeTitle(List<String> keys) {
  if (keys.length > 1) {
    return badgeTonText(
      '有 ${keys.length} 条 NFT 转赠动态',
      'NFT transfers · ${keys.length} updates',
    );
  }
  return switch (keys.single.split(':')[1]) {
    'ready' => badgeTonText(
      '对方已准备接收，请确认转赠',
      'Recipient ready. Confirm transfer',
    ),
    'binding' => badgeTonText('绑定钱包以接收 NFT', 'Link a wallet to receive an NFT'),
    'declined' => badgeTonText('对方已拒绝转赠邀请', 'Transfer invitation declined'),
    _ => badgeTonText('收到一份 NFT 转赠邀请', 'New NFT transfer invitation'),
  };
}
