import 'badge_media_view.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../app/bounded_lru_map.dart';
import '../components/desktop.dart';
import '../components/display_image.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

typedef _WearKey = ({int slot, int clientId, int chatId, int userId});

class _WearCacheValue {
  const _WearCacheValue(this.value, this.expiresAt);
  final CommunityBadgeWear? value;
  final DateTime expiresAt;
}

/// Coalesces all visible sender lookups into one request per chat/frame.
class CommunityBadgeWearResolver extends ChangeNotifier {
  CommunityBadgeWearResolver._() : lookup = null, owner = null, owns = null;
  @visibleForTesting
  CommunityBadgeWearResolver.forTesting({
    required this.lookup,
    required this.owner,
    required this.owns,
  });
  static final shared = CommunityBadgeWearResolver._();

  final Future<List<CommunityBadgeWear>> Function(int chatId, List<int> users)?
  lookup;
  final ({int slot, int clientId}) Function()? owner;
  final bool Function(int slot, int clientId)? owns;
  final _cache = BoundedLruMap<_WearKey, _WearCacheValue>(maximumSize: 2048);
  final Map<_WearKey, Completer<CommunityBadgeWear?>> _pending = {};
  final Set<_WearKey> _queued = {};
  Timer? _flushTimer;
  bool _flushing = false;
  bool _disposed = false;
  int _revision = 0;
  int get cachedCount => _cache.length;
  int get pendingCount => _pending.length;

  ({int slot, int clientId}) get _owner =>
      owner?.call() ??
      (
        slot: TdClient.shared.activeSlot,
        clientId: TdClient.shared.requestClientId,
      );
  bool _owns(int slot, int clientId) =>
      owns?.call(slot, clientId) ??
      TdClient.shared.isClientActiveForSlot(slot, clientId);

  Future<CommunityBadgeWear?> resolve({
    required int chatId,
    required int userId,
  }) {
    if (_disposed || userId <= 0) return Future.value();
    final current = _owner;
    final key = (
      slot: current.slot,
      clientId: current.clientId,
      chatId: chatId,
      userId: userId,
    );
    final now = DateTime.now();
    _cache.removeWhere((_, value) => !value.expiresAt.isAfter(now));
    final cached = _cache[key];
    if (cached != null) return Future.value(cached.value);
    final existing = _pending[key];
    if (existing != null) return existing.future;
    if (_pending.length >= 4096) return Future.value();
    final completer = Completer<CommunityBadgeWear?>();
    _pending[key] = completer;
    _queued.add(key);
    if (!_flushing) {
      _flushTimer ??= Timer(const Duration(milliseconds: 16), _flush);
    }
    return completer.future;
  }

  void invalidateCurrentAccount([int? slot]) {
    clearSlot(slot ?? _owner.slot);
    notifyListeners();
  }

  void clearSlot(int slot) {
    _revision++;
    _cache.removeWhere((key, _) => key.slot == slot);
    for (final key in _pending.keys.where((key) => key.slot == slot).toList()) {
      _queued.remove(key);
      _pending.remove(key)?.complete(null);
    }
  }

  Future<void> _flush() async {
    _flushTimer = null;
    if (_flushing || _disposed) return;
    _flushing = true;
    try {
      while (_queued.isNotEmpty && !_disposed) {
        final first = _queued.first;
        final keys = _queued
            .where(
              (key) =>
                  key.slot == first.slot &&
                  key.clientId == first.clientId &&
                  key.chatId == first.chatId,
            )
            .take(100)
            .toList();
        final waiters = {for (final key in keys) key: _pending[key]!};
        _queued.removeAll(keys);
        final revision = _revision;
        List<CommunityBadgeWear> values = const [];
        var succeeded = false;
        try {
          if (_owns(first.slot, first.clientId)) {
            values =
                await (lookup?.call(
                      first.chatId,
                      keys.map((key) => key.userId).toList(),
                    ) ??
                    CommunityPassportApi.resolveCommunityBadgeWear(
                      chatId: first.chatId,
                      userIds: keys.map((key) => key.userId),
                    ));
            succeeded = true;
          }
        } catch (_) {
          /* An unavailable badge must never block the chat. */
        }
        final byUser = {for (final value in values) value.userId: value};
        final current =
            !_disposed &&
            revision == _revision &&
            _owns(first.slot, first.clientId);
        for (final key in keys) {
          if (!identical(_pending[key], waiters[key])) continue;
          final completer = _pending.remove(key)!;
          final value = current ? byUser[key.userId] : null;
          if (current) {
            _cache[key] = _WearCacheValue(
              value,
              DateTime.now().add(
                succeeded
                    ? const Duration(minutes: 5)
                    : const Duration(seconds: 15),
              ),
            );
          }
          completer.complete(value);
        }
      }
    } finally {
      _flushing = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    for (final completer in _pending.values) {
      completer.complete(null);
    }
    _pending.clear();
    _queued.clear();
    _cache.clear();
    super.dispose();
  }
}

class CommunityBadgeWearChip extends StatefulWidget {
  const CommunityBadgeWearChip({
    super.key,
    required this.chatId,
    required this.userId,
    this.compact = false,
    this.onTap,
  });

  final int chatId;
  final int userId;
  final bool compact;
  final ValueChanged<CommunityBadgeWear>? onTap;

  @override
  State<CommunityBadgeWearChip> createState() => _CommunityBadgeWearChipState();
}

class _CommunityBadgeWearChipState extends State<CommunityBadgeWearChip> {
  late Future<CommunityBadgeWear?> _future;

  @override
  void initState() {
    super.initState();
    CommunityBadgeWearResolver.shared.addListener(_reload);
    _future = CommunityBadgeWearResolver.shared.resolve(
      chatId: widget.chatId,
      userId: widget.userId,
    );
  }

  @override
  void didUpdateWidget(covariant CommunityBadgeWearChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId != widget.chatId ||
        oldWidget.userId != widget.userId) {
      _reload();
    }
  }

  void _reload() {
    _future = CommunityBadgeWearResolver.shared.resolve(
      chatId: widget.chatId,
      userId: widget.userId,
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    CommunityBadgeWearResolver.shared.removeListener(_reload);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CommunityBadgeWear?>(
      future: _future,
      builder: (context, snapshot) {
        final wear = snapshot.data;
        if (wear == null) return const SizedBox.shrink();
        final image = wear.artworkUrl.isEmpty
            ? Icon(
                Icons.workspace_premium_rounded,
                size: 12,
                color: context.colors.action,
              )
            : ClipOval(
                child: BadgeMediaView(
                  wear.artworkUrl,
                  compact: true,
                  fallback: DisplayImage.network(
                    wear.artworkUrl,
                    width: 14,
                    height: 14,
                    errorBuilder: (_, _, _) => Icon(
                      Icons.workspace_premium_rounded,
                      size: 12,
                      color: context.colors.action,
                    ),
                  ),
                ),
              );
        final content = Container(
          constraints: const BoxConstraints(minHeight: 18),
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 2 : 5),
          decoration: BoxDecoration(
            color: context.colors.action.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(AppRadius.small),
            border: Border.all(
              color: context.colors.action.withValues(alpha: .24),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              image,
              if (!widget.compact) ...[
                const SizedBox(width: 3),
                Text(
                  wear.serialNumber.toString().padLeft(4, '0'),
                  style: TextStyle(
                    color: context.colors.action,
                    fontSize: 9,
                    height: 1,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ],
          ),
        );
        return Tooltip(
          message:
              '${wear.badgeTitle} · ${wear.chatTitle} '
              '#${wear.serialNumber.toString().padLeft(4, '0')}',
          child: DesktopClickable(
            borderRadius: BorderRadius.circular(AppRadius.small),
            onTap: widget.onTap == null ? null : () => widget.onTap!(wear),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: content,
            ),
          ),
        );
      },
    );
  }
}
