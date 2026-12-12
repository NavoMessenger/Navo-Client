import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/conversation_bottom_mode_host.dart';

void main() {
  testWidgets('switching bottom modes keeps one stable extent and state', (
    tester,
  ) async {
    final mode = ValueNotifier<int>(0);
    final composerKey = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.bottomCenter,
          child: ValueListenableBuilder<int>(
            valueListenable: mode,
            builder: (context, index, _) => ConversationBottomModeHost(
              index: index,
              children: [
                SizedBox(key: composerKey, height: 72, width: 320),
                const SizedBox(height: 58, width: 320),
                const SizedBox(height: 52, width: 320),
              ],
            ),
          ),
        ),
      ),
    );

    final host = find.byType(ConversationBottomModeHost);
    expect(tester.getSize(host).height, 72);
    final composerElement = composerKey.currentContext;

    mode.value = 2;
    await tester.pump();

    expect(tester.getSize(host).height, 72);
    expect(composerKey.currentContext, same(composerElement));
    expect(tester.takeException(), isNull);
  });
}
