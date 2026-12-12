import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/message_delete_options_sheet.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

void main() {
  ChatSummary chat({
    ChatKind kind = ChatKind.privateChat,
    int? peerUserId = 42,
    bool peerIsBot = false,
    bool isSavedMessages = false,
  }) => ChatSummary(
    id: 1,
    title: 'Peer',
    lastMessage: '',
    lastMessageId: 0,
    date: 0,
    unreadCount: 0,
    order: 0,
    isMuted: false,
    kind: kind,
    peerUserId: peerUserId,
    peerIsBot: peerIsBot,
    isSavedMessages: isSavedMessages,
  );

  test('revoke option is limited to ordinary private chats', () {
    expect(canRevokeChatHistoryForBoth(chat()), isTrue);
    expect(canRevokeChatHistoryForBoth(chat(kind: ChatKind.group)), isFalse);
    expect(canRevokeChatHistoryForBoth(chat(peerIsBot: true)), isFalse);
    expect(canRevokeChatHistoryForBoth(chat(isSavedMessages: true)), isFalse);
    expect(canRevokeChatHistoryForBoth(chat(peerUserId: 777000)), isFalse);
  });

  Widget harness({
    required bool canRevoke,
    required ValueChanged<bool?> result,
  }) {
    return glass.LiquidGlassWidgets.wrap(
      theme: buildGlassThemeData(
        GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
      ),
      child: MaterialApp(
        theme: ThemeData(extensions: [AppColors.light]),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result(
                await showClearHistoryConfirm(
                  context,
                  canRevokeForBoth: canRevoke,
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
  }

  testWidgets('private chat can clear history for both participants', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      harness(canRevoke: true, result: (value) => result = value),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(AppStrings.t(AppStringKeys.chatInfoClearForEveryone)),
    );
    await tester.tap(find.text(AppStrings.t(AppStringKeys.chatInfoClear)));
    await tester.pumpAndSettle();

    expect(result, isTrue);
  });

  testWidgets('non-private chat does not show revoke option', (tester) async {
    bool? result;
    await tester.pumpWidget(
      harness(canRevoke: false, result: (value) => result = value),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.t(AppStringKeys.chatInfoClearForEveryone)),
      findsNothing,
    );
    await tester.tap(find.text(AppStrings.t(AppStringKeys.chatInfoClear)));
    await tester.pumpAndSettle();

    expect(result, isFalse);
  });
}
