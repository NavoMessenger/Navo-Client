import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('messageContact keeps structured contact fields', () {
    final message = TDParse.message({
      '@type': 'message',
      'id': 1,
      'chat_id': 2,
      'date': 3,
      'is_outgoing': false,
      'content': {
        '@type': 'messageContact',
        'contact': {
          '@type': 'contact',
          'phone_number': '+8613800000000',
          'first_name': 'Ada',
          'last_name': 'Lovelace',
          'vcard': 'BEGIN:VCARD\nEND:VCARD',
          'user_id': 42,
        },
      },
    });

    expect(message, isNotNull);
    expect(message!.contentType, 'messageContact');
    expect(message.text, isNot(contains('+8613800000000')));
    expect(message.contact?.name, 'Ada Lovelace');
    expect(message.contact?.phoneNumber, '+8613800000000');
    expect(message.contact?.vcard, 'BEGIN:VCARD\nEND:VCARD');
    expect(message.contact?.userId, 42);
  });

  test('contact display name falls back without exposing raw vCard', () {
    final contact = MessageContact(
      firstName: '',
      lastName: '',
      phoneNumber: '+1 202 555 0198',
      vcard: 'SECRET VCARD FIELD',
      userId: 0,
    );
    expect(contact.displayName, contact.formattedPhone);
    expect(contact.displayName, isNot(contains('SECRET')));
  });

  testWidgets('contact card renders on a narrow surface and opens user', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final contact = MessageContact(
      firstName: 'A very long contact first name',
      lastName: 'with a very long family name',
      phoneNumber: '+8613800000000',
      vcard: '',
      userId: 99,
    );
    MessageContact? opened;

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: Scaffold(
            body: SizedBox(
              width: 240,
              child: MessageBubble(
                message: ChatMessage(
                  id: 7,
                  isOutgoing: false,
                  text: 'Contact',
                  date: 1,
                  contentType: 'messageContact',
                  contact: contact,
                ),
                peerTitle: 'Chat',
                isGroup: false,
                onOpenContact: (value) => opened = value,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text(contact.displayName), findsOneWidget);
    expect(find.text(contact.formattedPhone), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text(contact.displayName));
    await tester.pump();
    expect(opened, same(contact));
  });
}
