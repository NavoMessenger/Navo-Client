import 'package:flutter/foundation.dart';

import 'community_badge_models.dart';

typedef CommunityBadgePageLoader =
    Future<CommunityBadgePage> Function(String? cursor);

/// Page-local data: account changes reset it, and generations reject stale work.
class CommunityBadgeCatalog extends ChangeNotifier {
  CommunityBadgeCatalog({required this.loadPage});
  static final changes = ValueNotifier<(int, int)>((0, 0));
  static void changed(int chatId) =>
      changes.value = (chatId, changes.value.$2 + 1);
  final CommunityBadgePageLoader loadPage;
  List<CommunityBadgeCampaign> items = const [];
  String? nextCursor;
  bool loading = false;
  bool failed = false;
  bool loaded = false;
  bool identityVerified = false;
  bool get canVerifyIdentity =>
      loaded && !identityVerified && (!failed || items.isNotEmpty);
  int _generation = 0;
  bool _disposed = false;

  void reset() {
    ++_generation;
    items = const [];
    nextCursor = null;
    loading = failed = loaded = identityVerified = false;
    notifyListeners();
  }

  Future<void> refresh() => _load(append: false);
  Future<void> loadMore() async {
    if (loading || nextCursor == null) return;
    await _load(append: true);
  }

  Future<void> _load({required bool append}) async {
    if (_disposed) return;
    final generation = ++_generation;
    final cursor = append ? nextCursor : null;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      final page = await loadPage(cursor);
      if (_disposed || generation != _generation) return;
      // An expired identity must not leave previously visible targeted awards
      // in an append-only list. Restart from the public first page instead.
      if (append && identityVerified && !page.identityVerified) {
        items = const [];
        nextCursor = null;
        identityVerified = false;
        await refresh();
        return;
      }
      final byId = {
        if (append)
          for (final item in items) item.id: item,
        for (final item in page.items) item.id: item,
      };
      items = byId.values.toList(growable: false);
      nextCursor = page.nextCursor;
      identityVerified = page.identityVerified;
      loaded = true;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      failed = true;
    }
    if (_disposed || generation != _generation) return;
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    super.dispose();
  }
}
