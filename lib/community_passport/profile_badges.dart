import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart' show NavoGlassButton;
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../resource/owner_binding_sheet.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'badge_ton.dart' show badgeTonText;
import 'community_badge_claim_actions.dart';
import 'community_badge_collection_grid.dart';
import 'community_badge_collection_tile.dart';
import 'community_badge_models.dart';
import 'community_badge_wear.dart';
import 'community_passport_api.dart';
import 'community_passport_views.dart';

export 'community_badge_collection_tile.dart'
    show ProfileBadgeImage, ProfileBadgeCollectionTile;

class ProfileBadgeStrip extends StatefulWidget {
  const ProfileBadgeStrip({super.key, required this.userId});
  final int userId;
  @override
  State<ProfileBadgeStrip> createState() => _ProfileBadgeStripState();
}

class _ProfileBadgeStripState extends State<ProfileBadgeStrip> {
  List<CommunityBadgeWear> _wears = const [];
  int _revision = 0;
  StreamSubscription<int>? _accounts;
  @override
  void initState() {
    super.initState();
    CommunityBadgeWearResolver.shared.addListener(_reload);
    _accounts = TdClient.shared.onActiveClientChanged.listen((_) {
      _wears = const [];
      _reload();
    });
    _reload();
  }

  @override
  void didUpdateWidget(covariant ProfileBadgeStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _wears = const [];
      _reload();
    }
  }

  Future<void> _reload() async {
    final revision = ++_revision;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.clientId(slot);
    if (mounted) setState(() {});
    try {
      final wears = await CommunityPassportApi.profileWears(widget.userId);
      if (!mounted ||
          revision != _revision ||
          client == null ||
          !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      setState(() => _wears = wears.take(5).toList());
    } catch (_) {
      /* Header remains usable when the badge service is offline. */
    }
  }

  @override
  void dispose() {
    ++_revision;
    _accounts?.cancel();
    CommunityBadgeWearResolver.shared.removeListener(_reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_wears.isEmpty) return const SizedBox.shrink();
    // Five equipped badges stay on one line so the fixed profile header never grows.
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final wear in _wears)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                child: Tooltip(
                  message:
                      '${wear.badgeTitle} · ${wear.chatTitle} #${wear.serialNumber.toString().padLeft(4, '0')}',
                  child: InkWell(
                    onTap: () => openCommunityBadgeWearDetails(context, wear),
                    customBorder: const CircleBorder(),
                    child: ProfileBadgeImage(url: wear.artworkUrl),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// Use the authenticated, account-scoped inventory, never a badge title or
// original claimant. Only active orders belonging to this seller are actionable.
Map<String, String> profileSaleActions(Map<String, dynamic> data) {
  if (data['wallet'] == null) return const {};
  final actions = <String, String>{};
  if (data['write'] == true) {
    for (final item in (data['items'] as List? ?? const []).whereType<Map>()) {
      if (item['claim'] is String &&
          item['active'] != true &&
          item['transferPending'] != true) {
        actions[item['claim'] as String] = badgeTonText('出售', 'Sell');
      }
    }
  }
  for (final row in (data['sales'] as List? ?? const []).whereType<Map>()) {
    if (row['mine'] != true ||
        row['claim'] is! String ||
        ['returned', 'sold', 'obsolete'].contains(row['stage'])) {
      continue;
    }
    final key = row['claim'] as String;
    if (row['recovery'] == true) {
      actions[key] = badgeTonText('取回 NFT', 'Recover NFT');
    } else if (row['pending'] == true ||
        ['delivering', 'returning'].contains(row['stage'])) {
      actions[key] = badgeTonText('正在核对', 'Checking');
    } else if (row['stage'] == 'listed') {
      actions[key] = badgeTonText('管理挂单', 'Manage sale');
    } else if (data['write'] == true) {
      actions[key] = badgeTonText('继续挂牌', 'Resume sale');
    }
  }
  return actions;
}

class ProfileBadgesTab extends StatefulWidget {
  const ProfileBadgesTab({super.key, required this.userId, required this.isMe});
  final int userId;
  final bool isMe;
  @override
  State<ProfileBadgesTab> createState() => _ProfileBadgesTabState();
}

class _ProfileBadgesTabState extends State<ProfileBadgesTab> {
  List<CommunityBadgeClaim> _claims = const [];
  Set<String> _worn = const {};
  bool _loading = true;
  bool _failed = false;
  bool _managing = false;
  Map<String, String> _sales = const {};
  late final AppLifecycleListener _life;
  Timer? _timer;
  int _revision = 0;
  StreamSubscription<int>? _accounts;
  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _reloadVisible);
    if (badgeMarketEnabled) {
      _timer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _reloadVisible(),
      );
    }
    _accounts = TdClient.shared.onActiveClientChanged.listen((_) {
      _claims = const [];
      _sales = const {};
      _worn = const {};
      _load();
    });
    CommunityBadgeWearResolver.shared.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(covariant ProfileBadgesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId || oldWidget.isMe != widget.isMe) {
      _claims = const [];
      _sales = const {};
      _worn = const {};
      _load();
    }
  }

  void _reloadVisible() {
    if (mounted &&
        badgeMarketEnabled &&
        widget.isMe &&
        !_loading &&
        !_managing &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true &&
        TickerMode.valuesOf(context).enabled) {
      unawaited(_load());
    }
  }

  Future<void> _sell(CommunityBadgeClaim claim) async {
    if (!badgeMarketEnabled ||
        !widget.isMe ||
        !claim.held ||
        !claim.onChain ||
        !_sales.containsKey(claim.id) ||
        _managing) {
      return;
    }
    final td = TdClient.shared;
    final slot = td.activeSlot, client = td.clientId(td.activeSlot);
    if (client == null) return;
    final user = widget.userId;
    setState(() => _managing = true);
    try {
      final me = await td.queryTo({'@type': 'getMe'}, client);
      if (!mounted ||
          !td.isClientActiveForSlot(slot, client) ||
          user != widget.userId ||
          !widget.isMe ||
          me.int64('id') != user) {
        return;
      }
      await openBadgeSale(context, claim: claim, expectedUser: user);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) {
        setState(() => _managing = false);
        await _load();
      }
    }
  }

  Future<void> _load() async {
    final revision = ++_revision;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.clientId(slot);
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final values = await Future.wait([
        CommunityPassportApi.passport(widget.userId),
        CommunityPassportApi.profileWears(widget.userId),
      ]);
      if (!mounted ||
          revision != _revision ||
          client == null ||
          !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      final worn = (values[1] as List<CommunityBadgeWear>)
          .map((w) => w.claimId)
          .toSet();
      var claims = values[0] as List<CommunityBadgeClaim>;
      Map<String, String> sales = const {};
      if (widget.isMe && badgeTestnetOrigin != null) {
        final market = badgeMarketEnabled
            ? CommunityPassportApi.market(
                widget.userId,
                'browse',
              ).then(profileSaleActions).catchError((_) => <String, String>{})
            : Future.value(<String, String>{});
        try {
          claims = (await CommunityPassportApi.wallet(
            widget.userId,
          )).merge(claims);
        } catch (_) {}
        sales = await market;
        if (!mounted ||
            revision != _revision ||
            !TdClient.shared.isClientActiveForSlot(slot, client)) {
          return;
        }
      }
      // Stable collection order within each section.
      setState(() {
        _worn = worn;
        _sales = sales;
        _claims = [
          ...claims.where((c) => worn.contains(c.id)),
          ...claims.where((c) => !worn.contains(c.id)),
        ];
        _loading = false;
      });
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() {
          _sales = const {};
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _manage(CommunityBadgeClaim claim) async {
    if (_managing) return;
    final slot = TdClient.shared.activeSlot;
    final client = TdClient.shared.clientId(slot);
    if (client == null) return;
    setState(() => _managing = true);
    try {
      final me = await TdClient.shared.queryTo({'@type': 'getMe'}, client);
      if (!mounted ||
          !TdClient.shared.isClientActiveForSlot(slot, client) ||
          me.int64('id') != widget.userId) {
        return;
      }
      await showCommunityBadgeClaimCelebration(context, claim);
      if (mounted && TdClient.shared.isClientActiveForSlot(slot, client)) {
        await _load();
      }
    } on CommunityPassportException catch (error) {
      if (!mounted || !TdClient.shared.isClientActiveForSlot(slot, client)) {
        return;
      }
      if (error.code == 'identity_required') {
        final bound = await showTelegramIdentityBindingSheet(context);
        if (mounted &&
            bound == true &&
            TdClient.shared.isClientActiveForSlot(slot, client)) {
          _managing = false;
          await _manage(claim);
        }
      } else {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } catch (_) {
      if (mounted && TdClient.shared.isClientActiveForSlot(slot, client)) {
        showToast(context, AppStringKeys.communityPassportActionFailed);
      }
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  @override
  void dispose() {
    ++_revision;
    _timer?.cancel();
    _life.dispose();
    _accounts?.cancel();
    CommunityBadgeWearResolver.shared.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _claims.isEmpty) {
      return const Center(child: NavoBusyIndicator());
    }
    if (_claims.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: scheme.primaryContainer,
                child: Icon(
                  _failed
                      ? Icons.cloud_off_rounded
                      : Icons.workspace_premium_outlined,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(
                  AppStrings.t(
                    _failed
                        ? AppStringKeys.communityPassportActionFailed
                        : AppStringKeys.communityPassportEmpty,
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              if (_failed) ...[
                const SizedBox(height: 12),
                NavoGlassButton(
                  onPressed: _load,
                  icon: const Icon(NavoGlyph.arrowsRotate),
                  label: AppStrings.t(AppStringKeys.resourceCatalogRetry),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: CommunityBadgeCollectionGrid(
        itemCount: _claims.length,
        itemBuilder: (context, index) {
          final claim = _claims[index];
          final campaign = claim.campaign;
          return ProfileBadgeCollectionTile(
            claim: claim,
            worn: _worn.contains(claim.id),
            saleLabel:
                badgeMarketEnabled && widget.isMe && claim.held && claim.onChain
                ? _sales[claim.id]
                : null,
            onSale: _managing ? null : () => _sell(claim),
            onOpen: () => showCommunityBadgeDetailsSheet(
              context,
              campaign: campaign,
              claim: claim,
              isOwnClaim: widget.isMe,
            ),
            onManage: widget.isMe && !_managing ? () => _manage(claim) : null,
            showManage: widget.isMe && claim.canWear,
          );
        },
      ),
    );
  }
}
