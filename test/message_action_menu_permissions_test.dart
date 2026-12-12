import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/message_action_menu.dart';
import 'package:navo/settings/translation_controller.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final message = ChatMessage(
    id: 1,
    isOutgoing: false,
    text: 'restricted message',
    date: 1,
    contentType: 'messageText',
  );

  test('denied message capabilities are absent from the action menu', () {
    final menu = MessageActionMenu(
      message: message,
      isPinned: false,
      onSelect: (_) {},
      showCopyLink: true,
      showCommentActions: true,
      permissions: const MessageActionPermissions(
        canCopy: false,
        canGetLink: false,
        canEdit: false,
        canReply: false,
        canOpenReplies: false,
        canForward: false,
        canPin: false,
        canSave: false,
        canDelete: false,
      ),
    );

    expect(menu.layout(false).actions, [
      MessageAction.multiSelect,
      MessageAction.readLater,
    ]);
  });

  test('report follows the per-message TDLib capability', () {
    MessageActionMenu menuFor(ChatMessage value, {required bool canReport}) =>
        MessageActionMenu(
          message: value,
          isPinned: false,
          onSelect: (_) {},
          permissions: MessageActionPermissions(
            canDelete: false,
            canReport: canReport,
          ),
        );

    expect(
      menuFor(message, canReport: false).layout(false).actions,
      isNot(contains(MessageAction.report)),
    );
    expect(
      menuFor(message, canReport: true).layout(false).actions,
      contains(MessageAction.report),
    );
  });

  test('AI draft follows the AI assistant master switch', () {
    MessageActionMenu menuFor({required bool enabled}) => MessageActionMenu(
      message: message,
      isPinned: false,
      onSelect: (_) {},
      aiDraftEnabled: enabled,
    );

    expect(
      menuFor(enabled: false).layout(false).actions,
      isNot(contains(MessageAction.aiDraft)),
    );
    expect(
      menuFor(enabled: true).layout(false).actions,
      contains(MessageAction.aiDraft),
    );
  });

  test(
    'repeat appears only when the chat enables it for a regular message',
    () {
      MessageActionMenu menuFor(ChatMessage value, {required bool enabled}) =>
          MessageActionMenu(
            message: value,
            isPinned: false,
            onSelect: (_) {},
            canRepeat: enabled,
          );

      expect(
        menuFor(message, enabled: false).layout(false).actions,
        isNot(contains(MessageAction.repeat)),
      );
      expect(
        menuFor(message, enabled: true).layout(false).actions,
        contains(MessageAction.repeat),
      );
      expect(
        menuFor(message, enabled: true).layout(false).actions.last,
        MessageAction.repeat,
      );
      final service = ChatMessage(
        id: 7,
        isOutgoing: false,
        text: 'service',
        date: 1,
        contentType: 'messageChatAddMembers',
        isService: true,
      );
      expect(
        menuFor(service, enabled: true).layout(false).actions,
        isNot(contains(MessageAction.repeat)),
      );
    },
  );

  test(
    'report is available for service and call rows when TDLib allows it',
    () {
      for (final value in [
        ChatMessage(
          id: 2,
          isOutgoing: false,
          text: 'service',
          date: 1,
          contentType: 'messageChatAddMembers',
          isService: true,
        ),
        ChatMessage(
          id: 3,
          isOutgoing: false,
          text: 'call',
          date: 1,
          contentType: 'messageCall',
          isCall: true,
        ),
      ]) {
        final menu = MessageActionMenu(
          message: value,
          isPinned: false,
          onSelect: (_) {},
          permissions: const MessageActionPermissions(
            canDelete: false,
            canReport: true,
          ),
        );
        expect(menu.layout(false).actions, contains(MessageAction.report));
      }
    },
  );

  test('save to device is offered for full video without a thumbnail', () {
    final video = ChatMessage(
      id: 4,
      isOutgoing: false,
      text: '',
      date: 1,
      contentType: 'messageVideo',
      video: TdFileRef(id: 77),
    );
    final menu = MessageActionMenu(
      message: video,
      isPinned: false,
      onSelect: (_) {},
    );
    expect(menu.layout(false).actions, contains(MessageAction.saveToDevice));
  });

  test('save to device remains hidden for sticker previews', () {
    final sticker = ChatMessage(
      id: 5,
      isOutgoing: false,
      text: '',
      date: 1,
      image: TdFileRef(id: 8),
      stickerFileId: 9,
    );
    final menu = MessageActionMenu(
      message: sticker,
      isPinned: false,
      onSelect: (_) {},
    );
    expect(
      menu.layout(false).actions,
      isNot(contains(MessageAction.saveToDevice)),
    );
  });

  testWidgets('English action labels wrap instead of being truncated', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'translation.enabled': true});
    final prefs = await SharedPreferences.getInstance();
    final mediaMessage = ChatMessage(
      id: 6,
      isOutgoing: false,
      text: 'Message with an attachment',
      date: 1,
      contentType: 'messagePhoto',
      image: TdFileRef(id: 88),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => TranslationController(prefs),
        child: MaterialApp(
          locale: const Locale('en'),
          home: Scaffold(
            body: Center(
              child: MessageActionMenu(
                message: mediaMessage,
                isPinned: false,
                onSelect: (_) {},
                showCopyLink: true,
                maxWidth: 380,
              ),
            ),
          ),
        ),
      ),
    );

    final layout = MessageActionMenu(
      message: mediaMessage,
      isPinned: false,
      onSelect: (_) {},
      showCopyLink: true,
      maxWidth: 380,
    ).layout(true);
    expect(layout.width, lessThanOrEqualTo(380));
    expect(layout.itemWidth, greaterThan(58));

    for (final label in <String>[
      'Copy Message Link',
      'Select multiple',
      'Saved Messages',
      'Save to Device',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
    }
  });
}
