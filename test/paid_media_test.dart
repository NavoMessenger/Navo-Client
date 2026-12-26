import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/full_image_viewer.dart';
import 'package:navo/chat/media_send_sheet.dart';
import 'package:navo/chat/outgoing_media_queue.dart';
import 'package:navo/chat/outgoing_send_context.dart';
import 'package:navo/components/confirm_dialog.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/desktop_aux/desktop_aux_window_protocol.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/miniapp/mini_app_checkout.dart';
import 'package:navo/miniapp/telegram_invoice_checkout.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'selling requires an eligible broadcast channel and current post rights',
    () {
      final vm = ChatViewModel(
        chatId: -1001,
        title: 'Test',
        markReadOnOpen: false,
      );
      addTearDown(vm.dispose);
      vm.applyChatHeaderForTesting({
        'id': -1001,
        'title': 'Test',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 1,
          'is_channel': true,
        },
      });
      void admin(bool post) => vm.applyConversationUpdateForTesting({
        '@type': 'updateSupergroup',
        'supergroup': {
          'id': 1,
          'is_channel': true,
          'status': {
            '@type': 'chatMemberStatusAdministrator',
            'rights': {'can_post_messages': post},
          },
        },
      });
      void allow(bool value) => vm.applyConversationUpdateForTesting({
        '@type': 'updateSupergroupFullInfo',
        'supergroup_id': 1,
        'supergroup_full_info': {'has_paid_media_allowed': value},
      });
      admin(true);
      expect(vm.mediaSendPermissions.canSellMedia, isFalse);
      allow(true);
      expect(vm.mediaSendPermissions.canSellMedia, isTrue);
      admin(false);
      expect(vm.mediaSendPermissions.canSellMedia, isFalse);
      admin(true);
      allow(false);
      expect(vm.mediaSendPermissions.canSellMedia, isFalse);
      allow(true);
      vm.isChannel = false;
      expect(vm.mediaSendPermissions.canSellMedia, isFalse);
    },
  );
  final photo = MediaSendItem(
    path: 'image',
    kind: ComposerLocalMediaKind.photo,
  );
  final video = MediaSendItem(path: 'clip', kind: ComposerLocalMediaKind.video);
  final requests = <Map<String, dynamic>>[];
  const caption = {
    '@type': 'formattedText',
    'text': 'hello',
    'entities': [
      {
        'offset': 0,
        'length': 5,
        'type': {'@type': 'textEntityTypeBold'},
      },
    ],
  };
  final queue = OutgoingMediaQueue(
    isClientAvailable: (id) => id == 7,
    prepare: (path, _, _, _, _) async => path,
    submit: (request, _) => requests.add(request),
    buildContent: (path, kind, _, _) async {
      final v = kind == ComposerLocalMediaKind.video;
      final name = v ? 'video' : 'photo';
      return {
        '@type': v ? 'inputMessageVideo' : 'inputMessagePhoto',
        name: {
          '@type': v ? 'inputVideo' : 'inputPhoto',
          name: {'@type': 'inputFileLocal', 'path': path},
          'width': 120,
          'height': 160,
          if (v) ...{'duration': 8, 'supports_streaming': true},
        },
      };
    },
  );
  OutgoingMediaJob job(
    List<MediaSendItem> items, {
    int stars = 15,
    bool file = false,
    int sender = 0,
  }) => OutgoingMediaJob(
    context: OutgoingSendContext(
      clientId: 7,
      chatId: -123,
      topicKind: OutgoingMessageTopicKind.none,
      sendingId: 1,
      reply: const OutgoingReplySnapshot(messageId: 99),
      scheduleDate: 987654321,
      paidMessageStarCount: sender,
    ),
    items: items,
    unlockStars: stars,
    sendAsFile: file,
    nextSendingId: () => 6,
    caption: caption,
  );
  setUp(requests.clear);
  test(
    'single or mixed selection is sold as one post with a public formatted caption',
    () async {
      for (final items in [
        [photo],
        [video],
        [photo, video],
        List.filled(10, photo),
      ]) {
        requests.clear();
        await queue.enqueue(job(items));
        final request = requests.single;
        expect(request['@type'], 'sendMessage');
        expect(request['reply_to']['message_id'], 99);
        expect(request['options']['scheduling_state']['send_date'], 987654321);
        expect(request['options']['paid_message_star_count'], isNull);
        final content = request['input_message_content'];
        expect(content['@type'], 'inputMessagePaidMedia');
        expect(content['star_count'], 15);
        expect(content['caption'], caption);
        final media = content['paid_media'] as List;
        expect(media, hasLength(items.length));
        for (var i = 0; i < items.length; i++) {
          final v = items[i] == video;
          expect(
            media[i]['type']['@type'],
            v ? 'inputPaidMediaTypeVideo' : 'inputPaidMediaTypePhoto',
          );
          expect(media[i]['media']['path'], items[i].path);
          expect(media[i]['width'], 120);
          expect(media[i]['height'], 160);
          expect(media[i]['type']['duration'], v ? 8 : null);
          expect(media[i]['caption'], isNull);
        }
      }
    },
  );
  test('invalid paid batches cannot submit partial or free messages', () async {
    for (final work in [
      job(List.filled(11, photo)),
      job([photo], file: true),
      job([video], stars: -1),
      job([video], sender: 1),
      for (final kind in [
        ComposerLocalMediaKind.animation,
        ComposerLocalMediaKind.document,
      ])
        job([photo, MediaSendItem(path: 'extra', kind: kind)]),
    ]) {
      await expectLater(
        queue.enqueue(work),
        throwsA(isA<MediaSendPermissionException>()),
      );
      queue.cancel(work);
    }
    expect(requests, isEmpty);
  });
  test('checkout requires the exact one-time Stars price for this message', () {
    bool matches(String type, int stars) => telegramInvoicePriceMatches(
      {'@type': 'inputInvoiceMessage'},
      {
        'type': {'@type': type, 'star_count': stars},
      },
      expectedUnlockStars: 15,
    );
    expect(matches('paymentFormTypeStars', 15), isTrue);
    expect(matches('paymentFormTypeStars', 16), isFalse);
    expect(matches('paymentFormTypeStarSubscription', 15), isFalse);
    expect(matches('paymentFormTypeRegular', 15), isFalse);
  });
  test(
    'preview stays out of viewer, purchased video uses original file even without a poster',
    () {
      ChatMessage parse(List<Map<String, dynamic>> media) => TDParse.message({
        '@type': 'message',
        'id': 42,
        'chat_id': -12,
        'date': 123,
        'content': {
          '@type': 'messagePaidMedia',
          'star_count': 15,
          'media': media,
          'caption': caption,
        },
      })!;
      final locked = parse([
        {'@type': 'paidMediaPreview', 'width': 40, 'height': 60, 'duration': 3},
      ]);
      expect(locked.product!.locked, isTrue);
      expect(locked.product!.media.single.videoDuration, 3);
      expect(locked.captionText, 'hello');
      expect(
        MediaViewerSequence.fromMessages([locked], selected: locked).isEmpty,
        isTrue,
      );
      final paid = parse([
        {
          '@type': 'paidMediaPhoto',
          'photo': {
            'sizes': [
              {
                'width': 80,
                'height': 90,
                'photo': {'id': 101},
              },
            ],
          },
        },
        {
          '@type': 'paidMediaVideo',
          'video': {
            'duration': 8,
            'video': {'id': 102},
          },
        },
      ]);
      expect(paid.product!.locked, isFalse);
      final sequence = MediaViewerSequence.fromMessages(
        [paid],
        selected: paid,
        selectedImage: paid.product!.media.last.video,
      );
      expect(sequence.items.first.id, 101);
      expect(sequence.startIndex, 1);
      expect(sequence.videos.last!.file.id, 102);
      expect(sequence.messages, [paid, paid]);
      final desktop = FullImageViewer(
        items: sequence.items,
        videos: sequence.videos,
        messages: sequence.messages,
        startIndex: 1,
      ).desktopMediaRequest();
      for (final entry in desktop.items) {
        expect(entry.canSave, isFalse);
        expect(
          DesktopMediaItem.fromJson(entry.copyWith().toJson()).canSave,
          isFalse,
        );
      }
      expect(desktop.items.last.fileId, 102);
    },
  );
  testWidgets(
    'opening and cancelling are free, confirmation calls the mock once',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      var calls = 0;
      String? result;
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showGlassDialog<String>(
                      context: context,
                      title: AppStringKeys.paidMediaLabel,
                      content: MiniAppCheckout(
                        paidMedia: true,
                        slug: '',
                        form: const {
                          'id': '42',
                          'type': {
                            '@type': 'paymentFormTypeStars',
                            'star_count': 15,
                          },
                          'seller': 'Example channel',
                        },
                        external: (_) async => false,
                        call: (action, args) async {
                          expect(action, 'pay');
                          expect(args['id'], '42');
                          calls++;
                          return {'status': 'paid'};
                        },
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.text('Example channel'), findsOneWidget);
      await t.tap(find.byType(TextButton).last);
      await t.pumpAndSettle();
      expect(result, 'cancelled');
      expect(calls, 0);
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(calls, 0);
      await t.tap(find.text(AppStrings.t('paidMediaUnlock', {'value1': 15})));
      await t.pumpAndSettle();
      expect(result, 'paid');
      expect(calls, 1);
    },
  );

  testWidgets(
    'price editor enforces the server limit and supports explicit removal',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      int? result;
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    result = await showGlassDialog<int>(
                      context: context,
                      title: AppStringKeys.paidMediaLabel,
                      content: PaidMediaPriceEditor(
                        initial: result ?? 0,
                        maximum: 42,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      for (final value in ['0', '43', '42']) {
        await t.enterText(find.byType(EditableText), value);
        await t.pump();
        expect(
          t
                  .widget<NavoGlassButton>(find.byType(NavoGlassButton).first)
                  .onPressed !=
              null,
          value == '42',
        );
      }
      await t.tap(find.text(AppStrings.t('broadcastSave')));
      await t.pumpAndSettle();
      expect(result, 42);
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text(AppStrings.t('paidMediaRemove')));
      await t.pumpAndSettle();
      expect(result, 0);
    },
  );
}
