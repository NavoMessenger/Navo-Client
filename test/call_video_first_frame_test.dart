import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_video_view.dart';
import 'package:navo/call/tgcalls_media_engine.dart';
import 'package:navo/components/media_loading_backdrop.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/call_media');

  setUp(() {
    TgcallsMediaEngine.remoteVideoSize.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'createVideoTexture') return 41;
          return null;
        });
  });

  tearDown(() {
    TgcallsMediaEngine.remoteVideoSize.value = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'call texture stays hidden until native reports a frame size',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: CallVideoView(role: 'remote')),
      );
      await tester.pump();

      expect(find.byType(Texture), findsNothing);

      TgcallsMediaEngine.remoteVideoSize.value = const Size(640, 480);
      await tester.pump();

      expect(find.byType(Texture), findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets('loading backdrop is non-black and keeps its status content', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaLoadingBackdrop(seed: 7, child: Text('loading')),
      ),
    );

    expect(find.text('loading'), findsOneWidget);
    final boxes = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox));
    expect(
      boxes.any(
        (box) =>
            box.decoration is BoxDecoration &&
            (box.decoration as BoxDecoration).gradient != null,
      ),
      isTrue,
    );
  });
}
