//
//  contact_edit_models.dart
//
//  Contact editing aligned with official Android `ContactAddActivity` and the
//  TDLib 1.8.65 methods it maps to: addContact (name + note, same-phone
//  re-import edits), removeContacts, suggestUserProfilePhoto and
//  suggestUserBirthdate. Phones are read-only in official clients — editing a
//  contact never changes its number.
//

import '../tdlib/json_helpers.dart';

/// Contact note from `userFullInfo.note` (plain text of the formattedText).
String contactNote(Map<String, dynamic>? full) =>
    full?.obj('note')?.str('text') ?? '';

/// A user's birthday as set in `userFullInfo.birthdate`; null when unset.
class ContactBirthdate {
  const ContactBirthdate({
    required this.day,
    required this.month,
    required this.year,
  });

  final int day;
  final int month;
  final int year;
}

ContactBirthdate? userBirthdate(Map<String, dynamic>? full) {
  final birthdate = full?.obj('birthdate');
  if (birthdate == null) return null;
  final day = birthdate.integer('day') ?? 0;
  final month = birthdate.integer('month') ?? 0;
  if (day <= 0 || month <= 0 || month > 12) return null;
  return ContactBirthdate(
    day: day,
    month: month,
    year: birthdate.integer('year') ?? 0,
  );
}

/// True when addContact needs an explicit "share my phone number" allowance.
bool needPhoneException(Map<String, dynamic>? full) =>
    full?.boolean('need_phone_number_privacy_exception') ?? false;

Map<String, dynamic> removeContactsRequest(int userId) =>
    {'@type': 'removeContacts', 'user_ids': [userId]};

Map<String, dynamic> suggestUserProfilePhotoRequest(
  int userId,
  String localPath,
) => {
  '@type': 'suggestUserProfilePhoto',
  'user_id': userId,
  'photo': {
    '@type': 'inputChatPhotoStatic',
    'photo': {'@type': 'inputFileLocal', 'path': localPath},
  },
};

Map<String, dynamic> suggestUserBirthdateRequest(
  int userId, {
  required int day,
  required int month,
  required int year,
}) => {
  '@type': 'suggestUserBirthdate',
  'user_id': userId,
  'birthdate': {
    '@type': 'birthdate',
    'day': day,
    'month': month,
    'year': year,
  },
};
