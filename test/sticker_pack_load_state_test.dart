import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/sticker_store.dart';

void main() {
  test('sticker packs expose explicit loading states', () {
    final pack = StickerPack(id: 1, title: 'Pack');
    expect(pack.loadState, StickerPackLoadState.unloaded);
    expect(pack.loaded, isFalse);

    pack.loadState = StickerPackLoadState.loading;
    expect(pack.loading, isTrue);
    pack.loadState = StickerPackLoadState.failed;
    expect(pack.failed, isTrue);
    pack.loadState = StickerPackLoadState.loaded;
    expect(pack.loaded, isTrue);
  });

  test('already populated special packs start loaded', () {
    final pack = StickerPack(id: -1, title: 'Recent', loaded: true);
    expect(pack.loadState, StickerPackLoadState.loaded);
  });
}
