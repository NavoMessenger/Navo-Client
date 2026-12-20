import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/theme/navo_motion.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'conversation_chat_page_test.dart' show PageModel, conversationTestHost;

void main() {
  testWidgets(
    'only a live local send animates, pending -> final keeps its identity',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel(messageCount: 2)..canSendMessages = true;
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'Chat', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      final sends = find.byWidgetPredicate(
        (widget) => widget is MotionCue && widget.kind == MotionKind.send,
      );
      expect(sends, findsNothing);
      const pending = 3 << 20;
      const finalId = 4 << 20;
      const body = '@one https://t.me/one';
      Map<String, dynamic> message(int id) => {
        '@type': 'message',
        'id': id,
        'chat_id': 1,
        'date': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'is_outgoing': true,
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 1},
        if (id == pending)
          'sending_state': {
            '@type': 'messageSendingStatePending',
            'sending_id': 44,
          },
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': body, 'entities': []},
        },
      };
      vm.liveMotion.dispatch(44, origin: const Offset(100, 520));
      vm.applyConversationUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': message(pending),
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(sends, findsOneWidget);
      final flight = tester.state(sends);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageSendSucceeded',
        'old_message_id': pending,
        'message': message(finalId),
      });
      await tester.pumpAndSettle();
      expect(vm.rowIdentityFor(finalId), pending);
      expect(tester.state(sends), same(flight));
      expect(
        tester
            .widgetList<MessageBubble>(find.byType(MessageBubble))
            .where((w) => w.message.text == body)
            .length,
        1,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      vm.liveMotion.dispatch(45);
      final other = message(5 << 20)
        ..['sending_state'] = {
          '@type': 'messageSendingStatePending',
          'sending_id': 45,
        };
      vm.applyConversationUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': other,
      });
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(sends, findsOneWidget);
      expect(tester.state(sends), same(flight));
      expect(vm.messages.any((m) => m.id == (5 << 20)), isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
