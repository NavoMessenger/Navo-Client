import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/app/window_chat_wallpaper.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/theme/background_store.dart';
import 'package:navo/theme/chat_wallpaper.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> chatBackground(int rgb) => {
  '@type': 'chatBackground',
  'background': {
    '@type': 'background',
    'id': '$rgb',
    'type': {
      '@type': 'backgroundTypeFill',
      'fill': {'@type': 'backgroundFillSolid', 'color': rgb},
    },
  },
};

Future<List<Color>?> sampleWallpaper(
  WidgetTester tester,
  GlobalKey key,
  List<Offset> points,
) => tester.runAsync(() async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage();
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    return [
      for (final point in points)
        Color.fromARGB(
          bytes.getUint8(
            (point.dy.toInt() * image.width + point.dx.toInt()) * 4 + 3,
          ),
          bytes.getUint8(
            (point.dy.toInt() * image.width + point.dx.toInt()) * 4,
          ),
          bytes.getUint8(
            (point.dy.toInt() * image.width + point.dx.toInt()) * 4 + 1,
          ),
          bytes.getUint8(
            (point.dy.toInt() * image.width + point.dx.toInt()) * 4 + 2,
          ),
        ),
    ];
  } finally {
    image.dispose();
  }
});

void main() {
  testWidgets(
    'the split backdrop covers window insets, sidebar gap and chat with one wallpaper',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance())
        ..useBuiltinWallpaper('gradient');
      final paintKey = GlobalKey();
      const slot = 25;
      final store = ChatStateStore.shared;
      VisibleNavigationSnapshot route(String location) =>
          VisibleNavigationSnapshot.fromUri(Uri.parse(location));
      final navigation = ValueNotifier(route('/app/messages/chat/51'));
      addTearDown(navigation.dispose);
      addTearDown(theme.dispose);
      addTearDown(() => store.clearSlot(slot));

      const blue = Color(0xFF2467AD);
      const pink = Color(0xFFC97098);
      store.seedChat({
        'id': 51,
        'background': chatBackground(0x2467AD),
      }, accountSlot: slot);
      store.seedChat({
        'id': 52,
        'background': chatBackground(0xC97098),
      }, accountSlot: slot);
      final stalePaneWallpaper = TdBackground.fromJson(
        chatBackground(0xAA3322)['background'],
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: RepaintBoundary(
              key: paintKey,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  WindowChatWallpaper(
                    accountSlot: slot,
                    navigation: navigation,
                    split: true,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 32, 16, 16),
                    child: Row(
                      children: [
                        const SizedBox(width: 240),
                        const SizedBox(width: 20),
                        Expanded(
                          child: EmbeddedWallpaperScope(
                            showWallpaper: false,
                            managesConversationWallpaper: true,
                            child: ChatWallpaperLayer(
                              serverWallpaper: stalePaneWallpaper,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      const points = [
        Offset(3, 95), // outer margin next to the sidebar
        Offset(300, 8), // window title inset
        Offset(260, 130), // gap between sidebar and chat
        Offset(360, 180), // inside the chat
        Offset(500, 595), // bottom inset below the composer
      ];
      expect(
        await sampleWallpaper(tester, paintKey, points),
        everyElement(blue),
      );

      navigation.value = route('/app/messages/chat/52');
      await tester.pumpAndSettle();
      expect(
        await sampleWallpaper(tester, paintKey, points),
        everyElement(pink),
      );

      navigation.value = route('/app/messages/chat/52/info');
      await tester.pumpAndSettle();
      expect(
        await sampleWallpaper(tester, paintKey, points),
        everyElement(pink),
      );

      store.applyUpdateForTesting({
        '@type': 'updateChatBackground',
        'chat_id': 52,
        'background': chatBackground(0x2467AD),
      }, accountSlot: slot);
      await tester.pumpAndSettle();
      expect(
        await sampleWallpaper(tester, paintKey, points),
        everyElement(blue),
      );

      store.applyUpdateForTesting({
        '@type': 'updateChatBackground',
        'chat_id': 52,
      }, accountSlot: slot);
      await tester.pumpAndSettle();
      expect(find.byType(BuiltinWallpaperFill), findsOneWidget);

      navigation.value = route('/app/messages/chat/51');
      await tester.pumpAndSettle();
      expect(
        await sampleWallpaper(tester, paintKey, points),
        everyElement(blue),
      );

      navigation.value = route('/app/contacts');
      await tester.pumpAndSettle();
      expect(find.byType(BuiltinWallpaperFill), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
