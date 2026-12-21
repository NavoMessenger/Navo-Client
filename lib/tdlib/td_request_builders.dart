abstract final class TdRequestBuilders {
  static Map<String, dynamic> inputMessagePoll({
    required String question,
    required List<String> options,
    int? correctAnswer,
  }) => {
    '@type': 'inputMessagePoll',
    'question': {
      '@type': 'formattedText',
      'text': question,
      'entities': <Map<String, dynamic>>[],
    },
    'options': [
      for (final option in options)
        {
          '@type': 'inputPollOption',
          'text': {
            '@type': 'formattedText',
            'text': option,
            'entities': <Map<String, dynamic>>[],
          },
          'media': null,
        },
    ],
    'description': null,
    'media': null,
    'is_anonymous': true,
    'allows_multiple_answers': false,
    'allows_revoting': false,
    'members_only': false,
    'country_codes': <String>[],
    'shuffle_options': false,
    'hide_results_until_closes': false,
    'type': correctAnswer == null
        ? {'@type': 'inputPollTypeRegular', 'allow_adding_options': false}
        : {
            '@type': 'inputPollTypeQuiz',
            'correct_option_ids': [correctAnswer],
          },
    'open_period': 0,
    'close_date': 0,
    'is_closed': false,
  };

  static Map<String, dynamic> addContact({
    required int userId,
    required String phoneNumber,
    required String firstName,
    required String lastName,
    bool sharePhoneNumber = false,
    String? note,
  }) => {
    '@type': 'addContact',
    'user_id': userId,
    'contact': {
      '@type': 'importedContact',
      'phone_number': phoneNumber,
      'first_name': firstName,
      'last_name': lastName,
      // 本 fork 的 importedContact 携带 note（formattedText）；非 null 时提交
      // 备注，空文本即清除（官方 ContactsController.addContact 同语义）。
      'note': note == null
          ? null
          : {'@type': 'formattedText', 'text': note, 'entities': []},
    },
    'share_phone_number': sharePhoneNumber,
  };

  static Map<String, dynamic> notificationSettingsWithMute(
    Map<String, dynamic> current, {
    required bool muted,
    int? muteForSeconds,
  }) => Map<String, dynamic>.of(current)
    ..remove('@extra')
    ..['@type'] = 'chatNotificationSettings'
    ..['use_default_mute_for'] = false
    ..['mute_for'] = muted ? (muteForSeconds ?? 2147483647) : 0
    // Pins must follow ordinary unread-message mute policy. Mentions/replies
    // retain their independently configured exception.
    ..addAll(
      muted
          ? {
              'use_default_disable_pinned_message_notifications': false,
              'disable_pinned_message_notifications': true,
            }
          : const {},
    );

  static Map<String, dynamic> chatNotificationSettingsWithOverrides(
    Map<String, dynamic> current, {
    bool? useDefaultMuteFor,
    int? muteFor,
    bool? useDefaultSound,
    int? soundId,
    bool? useDefaultShowPreview,
    bool? showPreview,
    bool? useDefaultMuteStories,
    bool? muteStories,
    bool? useDefaultStorySound,
    int? storySoundId,
    bool? useDefaultShowStoryPoster,
    bool? showStoryPoster,
    bool? useDefaultDisablePinned,
    bool? disablePinned,
    bool? useDefaultDisableMention,
    bool? disableMention,
  }) {
    final next = Map<String, dynamic>.of(current)
      ..remove('@extra')
      ..['@type'] = 'chatNotificationSettings';
    void set(String key, Object? value) {
      if (value != null) next[key] = value;
    }

    set('use_default_mute_for', useDefaultMuteFor);
    set('mute_for', muteFor);
    set('use_default_sound', useDefaultSound);
    set('sound_id', soundId);
    set('use_default_show_preview', useDefaultShowPreview);
    set('show_preview', showPreview);
    set('use_default_mute_stories', useDefaultMuteStories);
    set('mute_stories', muteStories);
    set('use_default_story_sound', useDefaultStorySound);
    set('story_sound_id', storySoundId);
    set('use_default_show_story_poster', useDefaultShowStoryPoster);
    set('show_story_poster', showStoryPoster);
    set(
      'use_default_disable_pinned_message_notifications',
      useDefaultDisablePinned,
    );
    set('disable_pinned_message_notifications', disablePinned);
    set('use_default_disable_mention_notifications', useDefaultDisableMention);
    set('disable_mention_notifications', disableMention);
    return next;
  }

  static Map<String, dynamic> scopeNotificationSettingsWithOverrides(
    Map<String, dynamic> current, {
    int? muteFor,
    int? soundId,
    bool? showPreview,
    bool? useDefaultMuteStories,
    bool? muteStories,
    int? storySoundId,
    bool? showStoryPoster,
    bool? disablePinned,
    bool? disableMention,
  }) {
    final next = Map<String, dynamic>.of(current)
      ..remove('@extra')
      ..['@type'] = 'scopeNotificationSettings';
    void set(String key, Object? value) {
      if (value != null) next[key] = value;
    }

    set('mute_for', muteFor);
    set('sound_id', soundId);
    set('show_preview', showPreview);
    set('use_default_mute_stories', useDefaultMuteStories);
    set('mute_stories', muteStories);
    set('story_sound_id', storySoundId);
    set('show_story_poster', showStoryPoster);
    set('disable_pinned_message_notifications', disablePinned);
    set('disable_mention_notifications', disableMention);
    return next;
  }

  static Map<String, dynamic> chatPermissionsWithValue(
    Map<String, dynamic> current, {
    required String key,
    required bool value,
  }) => Map<String, dynamic>.of(current)
    ..remove('@extra')
    ..['@type'] = 'chatPermissions'
    ..[key] = value;
}
