//
//  video_player_host_test.dart
//
//  Guards the app-level video player host: single fullscreen panel with
//  in-place session replacement, single PiP overlay with session replacement,
//  and idempotent closeAll.
//

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_navigator.dart';
import 'package:navo/app/video_player_host.dart';
import 'package:navo/app/video_split_controller.dart';
import 'package:navo/chat/video_player_view.dart';
import 'package:navo/chat/chat_picker_view.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Widget hostApp() {
    return ChangeNotifierProvider<ThemeController>.value(
      value: ThemeController(prefs),
      child: MaterialApp(
        navigatorKey: appNavigatorKey,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const Scaffold(body: SizedBox()),
      ),
    );
  }

  VideoSplitSession session(int id) {
    return VideoSplitSession(
      chatId: 100 + id,
      title: 'video $id',
      video: TdFileRef(id: id),
      width: 1920,
      height: 1080,
      messageId: id,
    );
  }

  setUp(() {
    VideoPlayerHost.instance.closeAll();
    VideoPiPController.instance.close();
    VideoSplitController.instance.close();
  });

  tearDown(() {
    VideoPlayerHost.instance.closeAll();
    VideoPiPController.instance.close();
    VideoSplitController.instance.close();
  });

  testWidgets('showFullscreen opens a single panel and replaces the session', (
    tester,
  ) async {
    await tester.pumpWidget(hostApp());
    final host = VideoPlayerHost.instance;

    await host.showFullscreen(session(1));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(host.isFullscreenOpen, isTrue);
    expect(host.fullscreenSession?.video.id, 1);
    expect(find.byType(VideoPlayerView), findsOneWidget);
    expect(find.byType(NavoGlassSlider), findsNothing);
    expect(find.byType(Slider), findsWidgets);

    // The chooser must open above the root fullscreen surface, not behind it
    // on the chat branch navigator. Cancelling must keep the player open.
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byIcon(HeroAppIcons.share.data));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ChatPickerView), findsOneWidget);
    final pickerContext = tester.element(find.byType(ChatPickerView));
    expect(ModalRoute.of(pickerContext)!.isCurrent, isTrue);
    Navigator.of(pickerContext).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.byType(ChatPickerView), findsNothing);
    expect(host.isFullscreenOpen, isTrue);


    // 面板已开时再次打开另一视频：原地替换，不重复推路由。
    await host.showFullscreen(session(2));
    await tester.pump();
    expect(host.isFullscreenOpen, isTrue);
    expect(host.fullscreenSession?.video.id, 2);
    expect(find.byType(VideoPlayerView), findsOneWidget);

    host.closeAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(host.isFullscreenOpen, isFalse);
    expect(host.fullscreenSession, isNull);
    expect(find.byType(VideoPlayerView), findsNothing);

    // 让加载失败的 toast 定时器（1400ms）走完，避免测试收尾残留 Timer。
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('showPictureInPicture keeps one overlay and replaces the session', (
    tester,
  ) async {
    await tester.pumpWidget(hostApp());
    final host = VideoPlayerHost.instance;
    final pip = VideoPiPController.instance;

    host.showPictureInPicture(session(1));
    await tester.pump();
    expect(host.isPictureInPictureOpen, isTrue);
    expect(pip.isOpen, isTrue);
    expect(pip.session?.video.id, 1);
    expect(find.byType(VideoPlayerView), findsOneWidget);

    host.showPictureInPicture(session(2));
    await tester.pump();
    expect(host.isPictureInPictureOpen, isTrue);
    expect(pip.session?.video.id, 2);
    expect(find.byType(VideoPlayerView), findsOneWidget);

    host.closeAll();
    await tester.pump();
    expect(host.isPictureInPictureOpen, isFalse);
    expect(pip.isOpen, isFalse);
    expect(find.byType(VideoPlayerView), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('showFullscreen closes an open PiP and closeAll is idempotent', (
    tester,
  ) async {
    await tester.pumpWidget(hostApp());
    final host = VideoPlayerHost.instance;

    host.showPictureInPicture(session(1));
    await host.showFullscreen(session(2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(host.isFullscreenOpen, isTrue);
    expect(host.isPictureInPictureOpen, isFalse);

    host.closeAll();
    host.closeAll();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(host.isFullscreenOpen, isFalse);
    expect(host.isPictureInPictureOpen, isFalse);
    expect(find.byType(VideoPlayerView), findsNothing);

    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('closeAll is idempotent for PiP', (tester) async {
    await tester.pumpWidget(hostApp());
    final host = VideoPlayerHost.instance;

    host.showPictureInPicture(session(1));
    await tester.pump();
    expect(host.isPictureInPictureOpen, isTrue);

    host.closeAll();
    host.closeAll();
    await tester.pump();
    expect(host.isPictureInPictureOpen, isFalse);
    expect(VideoPiPController.instance.isOpen, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
