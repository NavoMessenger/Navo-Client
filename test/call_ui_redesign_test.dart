import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_action_control.dart';
import 'package:navo/call/call_duration_text.dart';
import 'package:navo/call/call_manager.dart';
import 'package:navo/call/call_media_engine.dart';
import 'package:navo/call/call_screen.dart';
import 'package:navo/call/call_session_coordinator.dart';
import 'package:navo/call/group/group_call_manager.dart';
import 'package:navo/call/group/group_call_ui.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'group_call_test.dart' show FakeEngine, participant;
import 'navo_review_theme.dart';

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  final render =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('docs/validation/call-ui/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    Future<void> load(String family, File file) async {
      if (!await file.exists()) return;
      final loader = FontLoader(family);
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }

    await load(
      'NavoReview',
      File('/System/Library/Fonts/Supplemental/Arial.ttf'),
    );
    // Resolve the same bundled glyphs on every Flutter host. The test
    // runner executable is not necessarily inside the Flutter SDK.
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final entry in manifest) {
      final family = entry['family'] as String;
      if (family != 'MaterialIcons' &&
          !family.startsWith('packages/heroicons_flutter/')) {
        continue;
      }
      final loader = FontLoader(family);
      for (final asset in entry['fonts'] as List) {
        loader.addFont(rootBundle.load(asset['asset'] as String));
      }
      await loader.load();
    }
  });

  testWidgets(
    'group voice defaults to participant focus and video can reveal list',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = FakeEngine();
      final manager = GroupCallManager(
        engine: engine,
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {'first_name': 'Test'},
      );
      manager.phase = GroupCallPhase.connected;
      manager.title = 'Test call';
      manager.store.updateCall({'loaded_all_participants': true});
      manager.store.updateParticipant(participant(7, 'a', self: true));
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          theme: navoReviewTheme(Brightness.light),
          home: RepaintBoundary(
            key: boundary,
            child: ListenableBuilder(
              listenable: manager,
              builder: (_, _) => GroupCallScreen(manager: manager),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-participants')), findsOneWidget);
      expect(find.byType(CallActionControl), findsWidgets);
      await capture(tester, boundary, 'group-voice-light');
      manager.store.updateParticipant(participant(8, 'screen', screen: true));
      manager.changed();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-participants')), findsNothing);
      await capture(tester, boundary, 'group-video-light');
      await tester.tap(find.byIcon(NavoGlyph.users));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-participants')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      manager.phase = GroupCallPhase.ended;
      manager.dispose();
      await engine.stream.close();
    },
  );

  testWidgets('RTMP uses a clear viewer layout with no publishing actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = FakeEngine();
    final manager = GroupCallManager(
      engine: engine,
      coordinator: CallSessionCoordinator(),
      query: (_, _) async => {},
    );
    manager.phase = GroupCallPhase.connected;
    manager.title = 'Live stream';
    manager.store.updateCall({
      'is_rtmp_stream': true,
      'loaded_all_participants': true,
    });
    final boundary = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        theme: navoReviewTheme(Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(1280, 800),
            highContrast: true,
            disableAnimations: true,
            textScaler: TextScaler.linear(1.5),
          ),
          child: RepaintBoundary(
            key: boundary,
            child: ListenableBuilder(
              listenable: manager,
              builder: (_, _) => GroupCallScreen(manager: manager),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-participants')), findsNothing);
    expect(find.byIcon(Icons.mic_off), findsNothing);
    expect(find.byIcon(Icons.videocam_off), findsNothing);
    expect(find.byIcon(Icons.front_hand_outlined), findsNothing);
    expect(tester.takeException(), isNull);
    await capture(tester, boundary, 'channel-live-dark');
    await tester.pumpWidget(const SizedBox());
    manager.phase = GroupCallPhase.ended;
    manager.dispose();
    await engine.stream.close();
  });

  testWidgets(
    'private incoming actions and connecting status remain distinct',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final manager = CallManager(
        engine: NoopCallMediaEngine(),
        coordinator: CallSessionCoordinator(),
        query: (_, _) async => {},
      )..mediaAvailable = true;
      manager.call = ActiveCall(
        callId: 42,
        peerUserId: 7,
        peerName: 'Test peer',
        isOutgoing: false,
        isVideo: false,
        phase: CallPhase.ringingIncoming,
      );
      final boundary = GlobalKey();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: navoReviewTheme(Brightness.light),
            home: RepaintBoundary(
              key: boundary,
              child: ListenableBuilder(
                listenable: manager,
                builder: (_, _) => CallScreen(manager: manager),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.t(AppStringKeys.callAccept)), findsOneWidget);
      expect(
        find.text(AppStrings.t(AppStringKeys.callDecline)),
        findsOneWidget,
      );
      void checkCallAction(Color fill) {
        final control = find.byWidgetPredicate(
          (w) => w is NavoGlassButton && w.tint == fill,
        );
        expect(control, findsOneWidget);
        expect(tester.widget<NavoGlassButton>(control).prominent, isTrue);
        final icon = find.descendant(of: control, matching: find.byType(Icon));
        final foreground = IconTheme.of(tester.element(icon)).color!;
        expect(contrastRatio(foreground, fill), greaterThanOrEqualTo(4.5));
      }

      checkCallAction(AppTheme.dangerFill);
      checkCallAction(AppColors.light.success);
      await capture(tester, boundary, 'private-incoming-light');
      manager.call!.phase = CallPhase.connecting;
      manager.notifyListeners();
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.callConnecting)),
        findsOneWidget,
      );
      expect(find.byType(CallActionControl), findsNWidgets(3));
      checkCallAction(AppTheme.dangerFill);
      await capture(tester, boundary, 'private-controls-light');
      manager.call!.phase = CallPhase.active;
      manager.call!.startedAt = DateTime.now().subtract(
        const Duration(seconds: 65),
      );
      manager.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byType(CallActionControl), findsNWidgets(4));
      expect(
        find.text(AppStrings.t(AppStringKeys.callScreenShare)),
        findsOneWidget,
      );
      expect(
        find.text(AppStrings.t(AppStringKeys.callSpeakerphone)),
        findsOneWidget,
      );
      final control = tester.widget<CallActionControl>(
        find.byType(CallActionControl).first,
      );
      final duration = find.descendant(
        of: find.byType(CallDurationText),
        matching: find.byType(Text),
      );
      final previousLabel = tester.widget<Text>(duration);
      await tester.pump(const Duration(seconds: 1));
      expect(
        tester.widget<CallActionControl>(find.byType(CallActionControl).first),
        same(control),
      );
      expect(identical(tester.widget<Text>(duration), previousLabel), isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      manager.dispose();
      theme.dispose();
    },
  );
}
