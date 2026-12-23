import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/gif_store.dart';
import 'package:navo/chat/sticker_store.dart';
import 'package:navo/tdlib/td_client.dart';

Map<String, dynamic> animation(int id) => {
  'width': 100,
  'height': 100,
  'animation': {'id': id},
};
Map<String, dynamic> sticker(int id) => {
  'width': 100,
  'height': 100,
  'emoji': '🙂',
  'sticker': {'id': id},
  'format': {'@type': 'stickerFormatWebp'},
  'full_type': {'@type': 'stickerFullTypeRegular'},
};
Map<String, dynamic> update(String type, String field, List<int> ids) => {
  '@client_id': 10,
  '@type': type,
  field: ids,
};

void main() {
  testWidgets('saved GIF retains completed animation file metadata', (
    tester,
  ) async {
    final td = TdClient.forTesting(
      clients: {0: 10},
      query: (_, _) async => {
        'animations': [
          {
            'width': 100,
            'height': 100,
            'animation': {
              'id': 1,
              'local': {
                'path': '/cached/gif.mp4',
                'is_downloading_completed': true,
              },
            },
          },
        ],
      },
    );
    final store = GifStore.forTesting(td);
    store.loadSavedIfNeeded();
    await tester.pump();
    final file = store.saved.single.file;
    expect(file?.localPath, '/cached/gif.mp4');
    expect(file?.localIsCompleted, isTrue);
    store.dispose();
  });

  testWidgets(
    'saved GIF reorder/removal is subscription-only; unknown detail fetched once',
    (tester) async {
      var calls = 0;
      var ids = [1, 2];
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          expect(r['@type'], 'getSavedAnimations');
          calls++;
          return {'animations': ids.map(animation).toList()};
        },
      );
      final store = GifStore.forTesting(td);
      store.loadSavedIfNeeded();
      await tester.pump();
      expect(store.saved.map((g) => g.id), [1, 2]);
      expect(calls, 1);
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', [2, 1]),
      );
      await tester.pump();
      expect(store.saved.map((g) => g.id), [2, 1]);
      expect(calls, 1);
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', []),
      );
      await tester.pump();
      expect(store.saved, isEmpty);
      expect(calls, 1);
      ids = [3, 2];
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', [3, 2]),
      );
      await tester.pump();
      expect(store.saved.map((g) => g.id), [3, 2]);
      expect(calls, 2);
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', [2, 3]),
      );
      await tester.pump();
      expect(calls, 2);
      store.dispose();
    },
  );
  testWidgets(
    'failed saved GIF detail lookup keeps known data without repeated retries',
    (tester) async {
      var calls = 0;
      var fail = false;
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          calls++;
          if (fail) throw StateError('offline');
          return {
            'animations': [animation(1)],
          };
        },
      );
      final store = GifStore.forTesting(td);
      store.loadSavedIfNeeded();
      await tester.pump();
      fail = true;
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', [2, 1]),
      );
      await tester.pump();
      expect(calls, 2);
      expect(store.saved.map((g) => g.id), [1]);
      td.applyUpdateForTesting(
        update('updateSavedAnimations', 'animation_ids', [2, 1]),
      );
      await tester.pump(const Duration(seconds: 30));
      expect(calls, 2);
      await store.reloadSaved();
      expect(calls, 3);
      store.dispose();
    },
  );
  testWidgets(
    'favorites and recent IDs reuse sticker metadata and installed sets reuse packs',
    (tester) async {
      final calls = <String, int>{};
      final td = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          final type = r['@type'] as String;
          calls[type] = (calls[type] ?? 0) + 1;
          return switch (type) {
            'getFavoriteStickers' || 'getRecentStickers' => {
              'stickers': [sticker(1), sticker(2)],
            },
            'getInstalledStickerSets' => {'sets': <Map<String, dynamic>>[]},
            'getStickerSet' => {
              'id': 9,
              'title': 'New pack',
              'stickers': [sticker(3)],
            },
            _ => {},
          };
        },
      );
      final store = StickerStore.forTesting(td);
      store.loadIfNeeded();
      await tester.pump();
      final initial = Map<String, int>.of(calls);
      td.applyUpdateForTesting(
        update('updateFavoriteStickers', 'sticker_ids', [2, 1]),
      );
      td.applyUpdateForTesting({
        ...update('updateRecentStickers', 'sticker_ids', [1]),
        'is_attached': false,
      });
      await tester.pump();
      expect(store.favorites.map((s) => s.id), [2, 1]);
      expect(calls, initial);
      td.applyUpdateForTesting({
        ...update('updateInstalledStickerSets', 'sticker_set_ids', [9]),
        'sticker_type': {'@type': 'stickerTypeRegular'},
      });
      await tester.pump();
      expect(calls['getInstalledStickerSets'], 1);
      expect(calls['getStickerSet'], 1);
      expect(store.packs.where((p) => p.id == 9).single.title, 'New pack');
      td.applyUpdateForTesting({
        ...update('updateInstalledStickerSets', 'sticker_set_ids', [9]),
        'sticker_type': {'@type': 'stickerTypeRegular'},
      });
      await tester.pump();
      expect(calls['getStickerSet'], 1);
      td.applyUpdateForTesting(
        update('updateFavoriteStickers', 'sticker_ids', []),
      );
      await tester.pump();
      expect(store.favorites, isEmpty);
      store.dispose();
    },
  );
}
