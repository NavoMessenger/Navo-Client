//
//  contact_edit_models_test.dart
//
//  Guards the contact-editing request builders and parsers
//  (lib/contacts/contact_edit_models.dart + TdRequestBuilders.addContact).
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/contacts/contact_edit_models.dart';
import 'package:navo/tdlib/td_request_builders.dart';

void main() {
  const userId = 12345;

  group('addContact', () {
    Map<String, dynamic> request({String? note}) => TdRequestBuilders.addContact(
      userId: userId,
      phoneNumber: '+8613800000000',
      firstName: 'A',
      lastName: 'B',
      note: note,
    );

    test('without note keeps contact.note null', () {
      expect(request().contact!['note'], isNull);
    });

    test('with note wraps it in formattedText', () {
      final note = request(note: 'work');
      expect(note.contact!['note'], {
        '@type': 'formattedText',
        'text': 'work',
        'entities': <dynamic>[],
      });
    });

    test('empty note still submits formattedText (clears note)', () {
      final note = request(note: '');
      expect(note.contact!['note'], {
        '@type': 'formattedText',
        'text': '',
        'entities': <dynamic>[],
      });
    });

    test('keeps top-level shape required by this TDLib fork', () {
      final req = request(note: 'x');
      expect(req['@type'], 'addContact');
      expect(req['user_id'], userId);
      expect(req['share_phone_number'], isFalse);
      expect((req['contact'] as Map)['phone_number'], '+8613800000000');
      expect((req['contact'] as Map)['first_name'], 'A');
      expect((req['contact'] as Map)['last_name'], 'B');
    });
  });

  group('contact edit requests', () {
    test('removeContacts', () {
      expect(removeContactsRequest(userId), {
        '@type': 'removeContacts',
        'user_ids': [userId],
      });
    });

    test('suggestUserProfilePhoto', () {
      expect(suggestUserProfilePhotoRequest(userId, '/tmp/a.jpg'), {
        '@type': 'suggestUserProfilePhoto',
        'user_id': userId,
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': '/tmp/a.jpg'},
        },
      });
    });

    test('suggestUserBirthdate', () {
      expect(
        suggestUserBirthdateRequest(userId, day: 7, month: 12, year: 1990),
        {
          '@type': 'suggestUserBirthdate',
          'user_id': userId,
          'birthdate': {
            '@type': 'birthdate',
            'day': 7,
            'month': 12,
            'year': 1990,
          },
        },
      );
    });
  });

  group('contact parsers', () {
    test('contactNote reads userFullInfo.note.text', () {
      expect(
        contactNote({
          'note': {
            '@type': 'formattedText',
            'text': 'colleague',
            'entities': <dynamic>[],
          },
        }),
        'colleague',
      );
      expect(contactNote(null), '');
      expect(contactNote(const {}), '');
    });

    test('userBirthdate parses valid dates and rejects missing ones', () {
      final b = userBirthdate({
        'birthdate': {'day': 7, 'month': 12, 'year': 1990},
      });
      expect(b, isNotNull);
      expect(b!.day, 7);
      expect(b.month, 12);
      expect(b.year, 1990);
      expect(userBirthdate(null), isNull);
      expect(userBirthdate(const {}), isNull);
      expect(
        userBirthdate({
          'birthdate': {'month': 0},
        }),
        isNull,
      );
    });

    test('needPhoneException reads the privacy flag', () {
      expect(
        needPhoneException({'need_phone_number_privacy_exception': true}),
        isTrue,
      );
      expect(
        needPhoneException({'need_phone_number_privacy_exception': false}),
        isFalse,
      );
      expect(needPhoneException(null), isFalse);
    });
  });
}

extension on Map<String, dynamic> {
  Map<String, dynamic>? get contact => this['contact'] as Map<String, dynamic>?;
}
