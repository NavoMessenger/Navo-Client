import 'dart:async';

enum ProfileLoadPart { me, user, full, photos, chat, gifts }

typedef ProfilePartRequest = Future<Map<String, dynamic>?> Function();

/// Primary parts settle independently; slow decorations never gate the shell.
/// The caller owns account validation and the route's idle scheduling policy.
class ProfileLoadCoordinator {
  ProfileLoadCoordinator({required this.isCurrent, required this.schedule});
  final bool Function() isCurrent;
  final void Function(Object key, void Function() work) schedule;
  int _generation = 0;
  bool _disposed = false;

  Future<void> load({
    required Map<ProfileLoadPart, ProfilePartRequest> primary,
    required Map<ProfileLoadPart, ProfilePartRequest> supplementary,
    required void Function(ProfileLoadPart part, Map<String, dynamic>? result)
    onResult,
    required void Function() onPrimaryComplete,
  }) async {
    final generation = ++_generation;
    bool current() => !_disposed && generation == _generation && isCurrent();
    Future<void> run(ProfileLoadPart part, ProfilePartRequest request) async {
      if (!current()) return;
      Map<String, dynamic>? result;
      try {
        result = await request();
      } catch (_) {
        /* Keep cached data. */
      }
      if (current()) onResult(part, result);
    }

    final pending = [
      for (final entry in primary.entries) run(entry.key, entry.value),
    ];
    for (final entry in supplementary.entries) {
      schedule(entry.key, () {
        if (current()) unawaited(run(entry.key, entry.value));
      });
    }
    await Future.wait(pending);
    if (current()) onPrimaryComplete();
  }

  void dispose() {
    _disposed = true;
    _generation++;
  }
}
