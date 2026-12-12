//
//  composer_paste_test.dart
//
//  Guards the composer context-menu paste behavior: on mobile the stock
//  framework paste item must pass through untouched (single Clipboard read +
//  framework insert), while desktop wraps it with the media-first handler.
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_format_menu.dart';

void main() {
  test('mobile keeps the stock paste item unchanged', () {
    var stockPressed = false;
    final stock = ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      label: 'Paste',
      onPressed: () => stockPressed = true,
    );

    final mapped = composerPasteItem(
      stock,
      desktop: false,
      onDesktopPaste: () {},
    );

    // Identical instance → the framework's default onPressed is preserved.
    expect(identical(mapped, stock), isTrue);
    mapped.onPressed?.call();
    expect(stockPressed, isTrue);
  });

  test('desktop wraps paste with the custom media-first handler', () {
    var customCalled = false;
    final stock = ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      label: 'Paste',
      onPressed: () {},
    );

    final mapped = composerPasteItem(
      stock,
      desktop: true,
      onDesktopPaste: () => customCalled = true,
    );

    expect(identical(mapped, stock), isFalse);
    expect(mapped.type, ContextMenuButtonType.paste);
    mapped.onPressed?.call();
    expect(customCalled, isTrue);
  });

  test('non-paste items pass through unchanged on every platform', () {
    for (final desktop in <bool>[false, true]) {
      final copy = ContextMenuButtonItem(
        type: ContextMenuButtonType.copy,
        label: 'Copy',
        onPressed: () {},
      );
      final mapped = composerPasteItem(
        copy,
        desktop: desktop,
        onDesktopPaste: () {},
      );
      expect(identical(mapped, copy), isTrue);
    }
  });
}
