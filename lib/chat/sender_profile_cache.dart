import '../app/bounded_lru_map.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

/// Process-lifetime sender profile cache (name + photo), keyed by account slot.
///
/// Survives [ChatViewModel] dispose so re-entering a group can paint avatars
/// immediately while role titles continue to resolve asynchronously.
class SenderProfileCache {
  SenderProfileCache._();
  static final SenderProfileCache shared = SenderProfileCache._();

  static const int _maxEntries = 4096;
  final BoundedLruMap<(int, int), SenderProfile> _profiles =
      BoundedLruMap<(int, int), SenderProfile>(maximumSize: _maxEntries);

  /// Privacy-safe process counters. They expose no account or user IDs.
  int get entryCount => _profiles.length;

  SenderProfile? get(int userId) {
    if (userId <= 0) return null;
    return _profiles[(_slot, userId)];
  }

  void put(int userId, SenderProfile profile) {
    if (userId <= 0) return;
    _profiles[(_slot, userId)] = profile;
  }

  /// Keeps hot sender rows while bounding the process-lifetime singleton.
  void trimForMemoryPressure() => _profiles.trimTo(_maxEntries ~/ 4);

  void clearSlot(int slot) {
    _profiles.removeWhere((key, _) => key.$1 == slot);
  }

  void clearAll() => _profiles.clear();

  int get _slot => TdClient.shared.activeSlot;
}

class SenderProfile {
  const SenderProfile({
    required this.name,
    this.photo,
    this.isPremium = false,
    this.accentColorId = -1,
    this.emojiStatusId = 0,
  });

  final String name;
  final TdFileRef? photo;
  final bool isPremium;
  final int accentColorId;
  final int emojiStatusId;
}
