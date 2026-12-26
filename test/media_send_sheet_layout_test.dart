import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/gallery/gallery_permission.dart';
import 'package:navo/chat/gallery/in_app_gallery_page.dart';
import 'package:navo/chat/gallery/live_photo_files.dart';
import 'package:navo/chat/media_send_sheet.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('photo preview decode uses stable bounded device-pixel buckets', () {
    expect(mediaPreviewDecodeWidth(390, 3), 1280);
    expect(mediaPreviewDecodeWidth(393, 3), 1280);
    expect(mediaPreviewDecodeWidth(3000, 4), 2048);
    expect(mediaPreviewDecodeWidth(1, 1), 256);
  });
  late ThemeController theme;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    theme = ThemeController(await SharedPreferences.getInstance());
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.physicalSize = const Size(360, 500);
    view.devicePixelRatio = 1;
  });

  tearDown(() {
    theme.dispose();
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.views.first;
    view.resetPhysicalSize();
    view.resetDevicePixelRatio();
  });

  Widget host({List<MediaSendItem>? items}) =>
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: Scaffold(
            body: MediaSendSheet(
              items:
                  items ??
                  [
                    MediaSendItem(
                      path: '/tmp/one.tar.gz',
                      kind: ComposerLocalMediaKind.document,
                    ),
                    MediaSendItem(
                      path: '/tmp/two.pdf',
                      kind: ComposerLocalMediaKind.document,
                    ),
                  ],
            ),
          ),
        ),
      );

  testWidgets(
    'channel pricing stays attached when incompatible files are pasted',
    (tester) async {
      final scope = MediaSendPermissions(
        clientId: 7,
        chatId: -123,
        threadId: null,
        photos: true,
        videos: true,
        animations: true,
        documents: true,
        loadUnlockLimit: (id) async {
          expect(id, 7);
          return 50;
        },
      );
      await tester.pumpWidget(
        host(
          items: [
            MediaSendItem(
              path: '/tmp/test.jpg',
              kind: ComposerLocalMediaKind.photo,
              permissions: scope,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final price = find.text(AppStrings.t(AppStringKeys.paidMediaLabel));
      expect(price, findsOneWidget);
      await tester.ensureVisible(price);
      await tester.tap(price);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(PaidMediaPriceEditor),
          matching: find.byType(EditableText),
        ),
        '25',
      );
      await tester.pump();
      await tester.tap(find.text(AppStrings.t('broadcastSave')));
      await tester.pumpAndSettle();
      expect(find.text('⭐ 25'), findsOneWidget);
      expect(
        MediaSendSheetHost.tryAppendItems([
          MediaSendItem(
            path: '/tmp/file.txt',
            kind: ComposerLocalMediaKind.document,
            permissions: scope,
          ),
        ]),
        isTrue,
      );
      await tester.pump();
      expect(find.text('⭐ 25'), findsOneWidget);
      expect(find.textContaining('· ⭐ 25'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'restricted media selection requires explicit file mode without dropping items',
    (tester) async {
      const permissions = MediaSendPermissions(
        clientId: 1,
        chatId: 2,
        threadId: null,
        photos: true,
        videos: false,
        animations: false,
        documents: true,
      );
      await tester.pumpWidget(
        host(
          items: [
            MediaSendItem(
              path: '/tmp/restricted-video.mp4',
              kind: ComposerLocalMediaKind.video,
              permissions: permissions,
            ),
            MediaSendItem(
              path: '/tmp/retained.pdf',
              kind: ComposerLocalMediaKind.document,
              permissions: permissions,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      final sendLabel = find.text(
        AppStrings.t(AppStringKeys.mediaSendSendCount, {'value1': '2'}),
      );
      NavoGlassButton button() => tester.widget<NavoGlassButton>(
        find
            .ancestor(of: sendLabel, matching: find.byType(NavoGlassButton))
            .first,
      );
      expect(button().onPressed, isNull);
      expect(
        find.text(AppStrings.t('mediaPermissionSelection')),
        findsOneWidget,
      );
      await tester.tap(find.text(AppStrings.t(AppStringKeys.mediaSendAsFile)));
      await tester.pumpAndSettle();
      expect(button().onPressed, isNotNull);
      expect(find.text(AppStrings.t('mediaPermissionSelection')), findsNothing);
      expect(sendLabel, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'document preview uses a selection title and one actual Send action',
    (tester) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(
        find.text(
          AppStrings.t(AppStringKeys.mediaSendSelectedCount, {'value1': '2'}),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          AppStrings.t(AppStringKeys.mediaSendSendCount, {'value1': '2'}),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('gallery selection confirms instead of claiming to send', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('gallery-label-');
    final file = File('${directory.path}/photo.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          theme: ThemeData(extensions: [AppColors.light]),
          home: InAppGalleryPage(
            access: GalleryAccess.limited,
            localOnly: true,
            showCameraCell: false,
            initialPaths: [file.path],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        AppStrings.t(AppStringKeys.mediaSelectConfirmCount, {'value1': 1}),
      ),
      findsOneWidget,
    );
    expect(
      find.text(AppStrings.t(AppStringKeys.mediaSendSendCount, {'value1': 1})),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (await directory.exists()) await directory.delete(recursive: true);
    });
  });

  testWidgets(
    'live export survives caption focus changes and is released on cancel',
    (tester) async {
      final file = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'live_composer_',
        );
        return File('${directory.path}/motion.mp4').writeAsBytes([1, 2, 3]);
      }))!;
      LivePhotoFiles.register(file.path);
      await tester.pumpWidget(
        host(
          items: [
            MediaSendItem(
              path: file.path,
              kind: ComposerLocalMediaKind.document,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(EditableText).first);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(LivePhotoFiles.owns(file.path), isTrue);
      expect(await tester.runAsync(file.exists), isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(LivePhotoFiles.owns(file.path), isFalse);
      // Drain the asynchronous cancellation and filesystem operations started
      // by dispose; each continuation belongs to the test's fake async zone.
      for (var i = 0; i < 6; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      expect(await tester.runAsync(file.exists), isFalse);
    },
  );

  testWidgets(
    'desktop preview uses available height instead of leaving an empty lower half',
    (tester) async {
      tester.view.physicalSize = const Size(720, 580);
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byType(NavoGlassButton)).dy,
        greaterThan(530),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keyboard image in caption appends to the existing preview', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'navo-caption-paste-',
    );
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => directory.path);
    try {
      await tester.pumpWidget(host());
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField).first);
      expect(field.contentInsertionConfiguration, isNotNull);
      expect(
        field.contentInsertionConfiguration!.allowedMimeTypes,
        contains('image/*'),
      );
      await tester.runAsync(() async {
        field.contentInsertionConfiguration!.onContentInserted(
          KeyboardInsertedContent(
            mimeType: 'image/png',
            uri: 'content://keyboard/new-photo',
            data: base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
            ),
          ),
        );
        for (
          var attempt = 0;
          attempt < 100 && directory.listSync().isEmpty;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(
        find.text(
          AppStrings.t(AppStringKeys.mediaSendSendCount, {'value1': '3'}),
        ),
        findsWidgets,
      );
      expect(find.byType(MediaSendSheet), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, null);
      directory.deleteSync(recursive: true);
    }
  });

  testWidgets('document caption follows the Enter-to-send setting', (
    tester,
  ) async {
    theme.enterToSend = true;
    await tester.pumpWidget(host());
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.textInputAction, TextInputAction.send);
    expect(field.onEditingComplete, isNotNull);

    theme.enterToSend = false;
    await tester.pump();
    final multilineField = tester.widget<TextField>(
      find.byType(TextField).first,
    );
    expect(multilineField.textInputAction, TextInputAction.newline);
    expect(multilineField.onEditingComplete, isNull);
  });

  testWidgets('short document sheet and emoji picker remain scrollable', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pump();
    expect(tester.takeException(), isNull);
    final fileIcons = tester
        .widgetList<AppIcon>(find.byType(AppIcon))
        .where((icon) => identical(icon.icon, HeroAppIcons.file))
        .toList();
    expect(fileIcons, isNotEmpty);
    expect(
      fileIcons.every((icon) => icon.color == AppColors.light.textPrimary),
      isTrue,
      reason: 'document placeholders must remain visible on a light surface',
    );

    await tester.tap(find.byIcon(Icons.emoji_emotions_outlined));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.byType(NavoGlassButton),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(NavoGlassButton), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Unmount process-lifetime picker listeners and allow StickerStore's one
    // bounded transient retry to complete before FakeAsync verifies timers.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('document caption field acquires mobile focus', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();
    final field = find.byType(TextField).first;
    await tester.tap(field);
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode?.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('document caption caret is vertically centered', (tester) async {
    await tester.pumpWidget(host());
    await tester.pump();

    final fieldFinder = find.byType(TextField).first;
    await tester.tap(fieldFinder);
    await tester.pump();

    final field = tester.widget<TextField>(fieldFinder);
    expect(field.textAlignVertical, TextAlignVertical.center);
    expect(field.strutStyle?.forceStrutHeight, isTrue);
    final editable = tester
        .state<EditableTextState>(
          find.descendant(of: fieldFinder, matching: find.byType(EditableText)),
        )
        .renderEditable;
    final caret = editable.getLocalRectForCaret(const TextPosition(offset: 0));
    final caretCenter = editable.localToGlobal(caret.center).dy;
    final fieldRect = tester.getRect(
      find.descendant(of: fieldFinder, matching: find.byType(InputDecorator)),
    );
    expect(
      (caretCenter - fieldRect.center.dy).abs(),
      lessThanOrEqualTo(1),
      reason: 'caret=$caretCenter field=$fieldRect localCaret=$caret',
    );
    for (final text in ['然后去引流', 'Hello world', '中文 English']) {
      await tester.enterText(fieldFinder, text);
      await tester.pump();
      final rect = editable.getLocalRectForCaret(const TextPosition(offset: 0));
      final bounds = tester.getRect(
        find.descendant(of: fieldFinder, matching: find.byType(InputDecorator)),
      );
      expect(
        (editable.localToGlobal(rect.center).dy - bounds.center.dy).abs(),
        lessThanOrEqualTo(1),
      );
    }
  });
}
