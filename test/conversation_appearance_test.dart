import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/conversation_appearance.dart';

Map<String, dynamic> fillBackground(int rgb) => {
  '@type': 'background',
  'id': '$rgb',
  'type': {
    '@type': 'backgroundTypeFill',
    'fill': {'@type': 'backgroundFillSolid', 'color': rgb},
  },
};

void main() {
  final catalog = [
    {
      'name': '☃',
      'light_settings': {'background': fillBackground(0xEEEEFF)},
      'dark_settings': {'background': fillBackground(0x222233)},
    },
  ];

  test(
    'TDLib theme selects the matching brightness and explicit wallpaper wins',
    () {
      const selected = ConversationAppearance(
        theme: {'@type': 'chatThemeEmoji', 'name': '☃️'},
      );
      expect(selected.effectiveBackground(catalog, Brightness.light)?.fills, [
        0xEEEEFF,
      ]);
      expect(selected.effectiveBackground(catalog, Brightness.dark)?.fills, [
        0x222233,
      ]);
      final overridden = ConversationAppearance(
        theme: selected.theme,
        background: {'background': fillBackground(0x998844)},
      );
      expect(overridden.effectiveBackground(catalog, Brightness.dark)?.fills, [
        0x998844,
      ]);
    },
  );

  test(
    'group theme wallpaper resolves the server theme name in either mode',
    () {
      final selected = ConversationAppearance(
        background: {
          'background': {
            '@type': 'background',
            'id': '1',
            'type': {'@type': 'backgroundTypeChatTheme', 'theme_name': '☃️'},
          },
        },
      );
      expect(selected.effectiveBackground(catalog, Brightness.dark)?.fills, [
        0x222233,
      ]);
      expect(selected.effectiveBackground(const [], Brightness.dark), isNull);
    },
  );

  test(
    'private and secret users qualify while saved, deleted, and group chats do not',
    () {
      bool allowed(
        String type,
        int id, {
        bool saved = false,
        bool deleted = false,
      }) => ConversationWallpaperPermissions.isPeer(
        {
          'type': {'@type': type, 'user_id': id},
        },
        savedMessages: saved,
        deletedPeer: deleted,
        sponsored: false,
      );
      expect(allowed('chatTypePrivate', 3), isTrue);
      expect(allowed('chatTypeSecret', 3), isTrue);
      expect(allowed('chatTypeBasicGroup', 3), isFalse);
      expect(allowed('chatTypeSupergroup', 3), isFalse);
      expect(allowed('chatTypePrivate', 3, saved: true), isFalse);
      expect(allowed('chatTypePrivate', 3, deleted: true), isFalse);
      expect(allowed('chatTypePrivate', 777000), isFalse);
      expect(const ConversationWallpaperPermissions().canChange, isFalse);
      expect(
        const ConversationWallpaperPermissions(
          themeBackgroundCount: 1,
        ).canChange,
        isTrue,
      );
      expect(
        const ConversationWallpaperPermissions(
          customGroupBackground: true,
        ).canChange,
        isTrue,
      );
    },
  );

  test(
    'wallpaper updates are isolated to the chat and reset to theme wallpaper',
    () {
      final model = ChatViewModel(
        chatId: 5,
        title: 'Chat',
        markReadOnOpen: false,
      );
      addTearDown(model.dispose);
      model.applyConversationUpdateForTesting({
        '@type': 'updateChatBackground',
        'chat_id': 6,
        'background': {'background': fillBackground(1)},
      });
      expect(model.appearance.background, isNull);
      model.applyConversationUpdateForTesting({
        '@type': 'updateChatBackground',
        'chat_id': 5,
        'background': {'background': fillBackground(2)},
      });
      expect(
        model.appearance.effectiveBackground(catalog, Brightness.light)?.fills,
        [2],
      );
      model.applyConversationUpdateForTesting({
        '@type': 'updateChatTheme',
        'chat_id': 5,
        'theme': {'@type': 'chatThemeEmoji', 'name': '☃'},
      });
      model.applyConversationUpdateForTesting({
        '@type': 'updateChatBackground',
        'chat_id': 5,
      });
      expect(
        model.appearance.effectiveBackground(catalog, Brightness.light)?.fills,
        [0xEEEEFF],
      );
    },
  );

  test(
    'outgoing theme color and gradient are installed only on the scoped ThemeData',
    () {
      final original = ThemeData(extensions: [AppColors.light]);
      final scoped = withConversationTheme(original, {
        'accent_color': 0x123456,
        'outgoing_message_fill': {
          '@type': 'backgroundFillFreeformGradient',
          'colors': [0xF0F0FF, 0xDAF9FF, 0xF4FFD2],
        },
      });
      expect(original.extension<ConversationBubbleFill>(), isNull);
      expect(
        scoped.extension<AppColors>()?.outgoingBubble.fill,
        const Color(0xFFF0F0FF),
      );
      expect(
        scoped.extension<ConversationBubbleFill>()?.gradient?.colors,
        hasLength(3),
      );
    },
  );

  testWidgets(
    'outgoing theme motion triggers painting without replacing the decoration',
    (tester) async {
      final motion = AnimationController(vsync: tester, value: 0);
      final original = ThemeData(extensions: [AppColors.light]);
      final settings = {
        'animate_outgoing_message_fill': true,
        'outgoing_message_fill': {
          '@type': 'backgroundFillGradient',
          'top_color': 0xEEEEFF,
          'bottom_color': 0xFFEEDD,
          'rotation_angle': 90,
        },
      };
      final themed = withConversationTheme(original, settings, motion: motion);
      final fill = themed.extension<ConversationBubbleFill>()!;
      final decoration = fill.decorate(const BoxDecoration());
      var paintInvalidations = 0;
      final painter = decoration.createBoxPainter(() => paintInvalidations++);
      final picture = ui.PictureRecorder();
      final canvas = Canvas(picture);
      const config = ImageConfiguration(size: Size(120, 36));
      painter.paint(canvas, Offset.zero, config);
      motion.value = .5;
      painter.paint(canvas, Offset.zero, config);
      expect(paintInvalidations, 1);
      painter.dispose();
      motion.value = 1;
      expect(paintInvalidations, 1);
      picture.endRecording().dispose();
      motion.dispose();
    },
  );

  test(
    'only a successful send with a known pending row triggers theme motion',
    () {
      final model = ChatViewModel(
        chatId: 5,
        title: 'Chat',
        markReadOnOpen: false,
      );
      addTearDown(model.dispose);
      Map<String, dynamic> raw(int id, {bool pending = false}) => {
        '@type': 'message',
        'id': id,
        'chat_id': 5,
        'date': 456,
        'is_outgoing': true,
        'sender_id': {'@type': 'messageSenderUser', 'user_id': 22},
        'content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'sent', 'entities': []},
        },
        if (pending) 'sending_state': {'@type': 'messageSendingStatePending'},
      };
      model.mergeHistoryPageForTesting({
        'messages': [raw(8, pending: true)],
      });
      model.applyConversationUpdateForTesting({
        '@type': 'updateMessageSendSucceeded',
        'old_message_id': 8,
        'message': raw(9),
      });
      expect(model.outgoingThemeMotion.value, 1);
      model.applyConversationUpdateForTesting({
        '@type': 'updateMessageSendSucceeded',
        'old_message_id': 8,
        'message': raw(9),
      });
      expect(model.outgoingThemeMotion.value, 1);
    },
  );
}
