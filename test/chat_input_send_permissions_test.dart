import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_send_permissions.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('private attachment panel allows voice without enabling video', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final vm = ChatViewModel(chatId: 1, title: 'Private', markReadOnOpen: false)
      ..meId = 2
      ..peerUserId = 1;
    vm.applyConversationUpdateForTesting({
      '@type': 'updateUserFullInfo',
      'user_id': 1,
      'user_full_info': {'can_be_called': true, 'supports_video_calls': false},
    });
    final calls = <bool>[];
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: ChatInputBar(vm: vm, onStartCall: calls.add),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is AppIcon && widget.icon == HeroAppIcons.circlePlus,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.t(AppStringKeys.composerVideoCall)),
      findsNothing,
    );
    await tester.tap(find.text(AppStrings.t(AppStringKeys.composerVoiceCall)));
    await tester.pumpAndSettle();
    expect(calls, [false]);
    expect(
      find.text(AppStrings.t(AppStringKeys.composerVoiceCall)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    theme.dispose();
  });

  testWidgets('composer exposes only independently allowed message types', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final vm = ChatViewModel(chatId: 1, title: 'Chat', markReadOnOpen: false)
      ..canSendMessages = true
      ..sendPermissions = const ChatSendPermissions(
        basicMessages: false,
        audios: false,
        documents: false,
        photos: false,
        videos: false,
        videoNotes: false,
        voiceNotes: false,
        polls: false,
        otherMessages: true,
        linkPreviews: false,
      );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: ChatInputBar(vm: vm, onStartCall: (_) {}),
          ),
        ),
      ),
    );
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.readOnly, isTrue);
    expect(
      field.decoration?.hintText,
      AppStrings.t(AppStringKeys.composerTextNotAllowed),
    );
    expect(
      find.byWidgetPredicate(
        (widget) => widget is AppIcon && widget.icon == HeroAppIcons.microphone,
      ),
      findsNothing,
    );

    await tester.tap(
      find.byWidgetPredicate(
        (widget) => widget is AppIcon && widget.icon == HeroAppIcons.circlePlus,
      ),
    );
    await tester.pump();

    expect(
      find.text(AppStrings.t(AppStringKeys.composerVoiceCall)),
      findsNothing,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.composerVideoCall)),
      findsNothing,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.composerPickerStickers)),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.composerLocation)),
      findsNothing,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.composerChecklist)),
      findsNothing,
    );
    expect(find.text(AppStrings.t(AppStringKeys.composerImage)), findsNothing);
    expect(find.text(AppStrings.t(AppStringKeys.composerPoll)), findsNothing);
    expect(
      find.text(AppStrings.t(AppStringKeys.composerRichText)),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    vm.dispose();
    theme.dispose();
  });
}
