import 'package:Kelivo/core/models/chat_message.dart';
import 'package:Kelivo/features/chat/widgets/quote_interaction_scope.dart';
import 'package:Kelivo/features/chat/widgets/select_copy_sheet.dart';
import 'package:Kelivo/l10n/app_localizations.dart' as ai;
import 'package:Kelivo/shared/widgets/app_selection_area.dart';
import 'package:Kelivo/shared/widgets/ios_text_selection_toolbar.dart';
import 'package:Kelivo/shared/widgets/selection_scroll_container.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final inThread in [true, false]) {
    testWidgets(
      'Long press shows copy and quote in ${inThread ? "reply" : "select-copy view"}',
      (tester) async {
        // Like Navo, only the inner navigator provides the assistant catalog.
        const text = 'alpha beta gamma delta';
        final message = ChatMessage(
          role: inThread ? 'assistant' : 'user',
          content: text,
          conversationId: 'local',
        );
        String? quoted;
        String? copied;
        final quotes = QuoteInteractionController(
          onQuote: (q) async {
            quoted = q.text;
          },
          onJump: (_) async => false,
          sourceExists: (_) async => true,
        );
        addTearDown(quotes.dispose);
        IosTextSelectionToolbar.resetAvailabilityForTesting();
        final messenger = tester.binding.defaultBinaryMessenger;
        // Neither of the optional platform menus is registered by the host.
        for (final channel in const [
          MethodChannel('app.ios_selection_menu'),
          MethodChannel('app.android_selection_menu'),
        ]) {
          messenger.setMockMethodCallHandler(
            channel,
            (_) async => throw MissingPluginException(),
          );
        }
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String?;
          }
          return null;
        });
        final area = AppSelectionArea(
          message: message,
          sourceText: text,
          child: const Text(text, style: TextStyle(fontSize: 16)),
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Builder(
              builder: (host) => Localizations.override(
                context: host,
                locale: const Locale('en'),
                delegates: const [ai.AppLocalizations.delegate],
                child: Navigator(
                  onGenerateRoute: (_) => MaterialPageRoute<void>(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: QuoteInteractionScope(
                          controller: quotes,
                          child: inThread
                              ? SelectionScrollScope(
                                  handleViewportInsets: EdgeInsets.zero,
                                  readDragRevision: () => 0,
                                  child: area,
                                )
                              : Builder(
                                  builder: (context) => TextButton(
                                    onPressed: () => showSelectCopySheet(
                                      context,
                                      message: message,
                                    ),
                                    child: const Text('Open'),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (!inThread) {
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(find.byType(DraggableScrollableSheet), findsOneWidget);
        }
        Future<void> select({bool extend = false}) async {
          final start = tester.getTopLeft(find.text(text));
          final point = start + const Offset(32, 9);
          if (extend) {
            final gesture = await tester.startGesture(point);
            await tester.pump(
              kLongPressTimeout + const Duration(milliseconds: 10),
            );
            // Extend into the next word before releasing the finger.
            await gesture.moveTo(start + const Offset(122, 9));
            await tester.pump();
            await gesture.up();
          } else {
            await tester.longPressAt(point);
          }
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
        }

        await select();
        final labels = ai.AppLocalizations.of(tester.element(find.text(text)))!;
        final material = MaterialLocalizations.of(
          tester.element(find.text(text)),
        );
        await tester.tap(find.text(material.copyButtonLabel).first);
        await tester.pumpAndSettle();
        expect(copied, 'alpha');
        await tester.tapAt(
          tester.getBottomLeft(find.text(text)) + const Offset(8, 25),
        );
        await tester.pumpAndSettle();
        await select(extend: true);
        await tester.tap(find.text(labels.selectionQuote).first);
        await tester.pumpAndSettle();
        expect(quoted, 'alpha beta');
        if (!inThread) {
          expect(find.byType(DraggableScrollableSheet), findsNothing);
        }
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
  }
}
