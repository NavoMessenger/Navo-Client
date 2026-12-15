import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:navo/chat/message_text_content.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const digits = '1234567890123456789012345';
  const prefix = 'Order:\n';
  const emoji = 'Apple Color Emoji';
  final menlo = File('/System/Library/Fonts/Menlo.ttc');
  final emojiPath = Platform.environment['NAVO_TEST_EMOJI_FONT'];

  setUpAll(() async {
    Future<void> load(String family, File file) async {
      final loader = FontLoader(family)
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }

    if (menlo.existsSync()) await load('Menlo', menlo);
    if (emojiPath != null) await load(emoji, File(emojiPath));
  });

  testWidgets(
    'selectable order number uses compact code digits and preserves text',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(
              fontFamilyFallback: const [emoji],
              extensions: [AppColors.dark],
            ),
            home: const Scaffold(
              body: SizedBox(
                width: 270,
                child: MessageTextContent(
                  text: prefix + digits,
                  selectable: true,
                  color: Colors.white,
                  linkColor: Colors.blue,
                  entities: [
                    MessageTextEntity(
                      offset: prefix.length,
                      length: digits.length,
                      type: 'textEntityTypeCode',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final rich = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .textSpan!;
      expect(rich.toPlainText(), prefix + digits);
      expect((rich.children!.last as TextSpan).style!.fontFamily, 'Menlo');
      if (menlo.existsSync()) {
        final state = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        final boxes = state.renderEditable.getBoxesForSelection(
          const TextSelection(
            baseOffset: prefix.length,
            extentOffset: prefix.length + digits.length,
          ),
        );
        expect(boxes, hasLength(1));
        expect(
          boxes.single.right - boxes.single.left,
          inInclusiveRange(230, 250),
        );
      }
    },
  );

  testWidgets(
    'unavailable custom code font falls back to platform mono before emoji',
    (tester) async {
      const body = TextStyle(fontFamily: 'Body', fontFamilyFallback: [emoji]);
      final style = AppMonospaceFontChoice.custom.applyTextStyle(
        body,
        customFamily: 'Missing Mono',
      );
      expect(style.fontFamily, 'Missing Mono');
      final families = style.fontFamilyFallback!;
      final platform = AppMonospaceFontChoice.system.fontFamily;
      expect(families, containsAllInOrder([platform, 'Body', emoji]));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('composer, inline code and code blocks use the chosen family', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'monospaceFontChoice': 'courierNew',
    });
    final theme = ThemeController(await SharedPreferences.getInstance());
    final controller = EmojiTextEditingController()
      ..insertFormattedText(digits, type: 'textEntityTypeCode');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: Column(
              children: [
                TextField(controller: controller),
                for (final type in [
                  'textEntityTypeCode',
                  'textEntityTypePreCode',
                ])
                  MessageTextContent(
                    text: digits,
                    color: Colors.black,
                    linkColor: Colors.blue,
                    entities: [
                      MessageTextEntity(
                        offset: 0,
                        length: digits.length,
                        type: type,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final span = tester
        .state<EditableTextState>(find.byType(EditableText))
        .buildTextSpan();
    expect(
      (span.children!.single as TextSpan).style!.fontFamily,
      'Courier New',
    );
    final labels = tester.widgetList<Text>(
      find.byWidgetPredicate((w) => w is Text && w.data == digits),
    );
    expect(labels.map((w) => w.style?.fontFamily), [
      'Courier New',
      'Courier New',
    ]);
    expect(controller.toFormatted().$1, digits);
    final messenger = tester.binding.defaultBinaryMessenger;
    String? copied;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.byWidget(labels.first));
    await tester.pump();
    expect(copied, digits);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
