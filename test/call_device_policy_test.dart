import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/call/call_device_policy.dart';
import 'package:navo/call/call_media_devices.dart';
import 'package:permission_handler/permission_handler.dart';

void main() {
  for (final platform in TargetPlatform.values) {
    test('$platform device capabilities and suspension rules', () {
      final policy = CallDevicePolicy(platform);
      final mobile =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      final desktop =
          platform == TargetPlatform.macOS ||
          platform == TargetPlatform.windows;
      expect(policy.nativeMedia, mobile || desktop);
      expect(policy.cameraFlip, mobile);
      expect(policy.speakerToggle, mobile);
      expect(policy.screenSharing, mobile || desktop);
      expect(policy.cameraSelection, desktop);
      expect(policy.remoteVideoLimit, desktop ? 9 : 4);
      expect(policy.backgroundFor(AppLifecycleState.inactive), isNull);
      expect(
        policy.backgroundFor(AppLifecycleState.paused),
        mobile ? true : null,
      );
      expect(
        policy.backgroundFor(AppLifecycleState.resumed),
        mobile ? false : null,
      );
      final web = CallDevicePolicy(platform, web: true);
      expect(web.nativeMedia, false);
      expect(web.screenSharing, false);
      expect(web.backgroundFor(AppLifecycleState.hidden), isNull);
    });
  }
  test('capture bridge failures become permission denial', () async {
    expect(
      await requestCallCapturePermission(
        Permission.camera,
        policy: const CallDevicePolicy(TargetPlatform.macOS),
        nativeRequest: (_) async => throw StateError('bridge unavailable'),
      ),
      false,
    );
  });
  test(
    'Windows does not confuse permission plugin status with opening capture',
    () async {
      expect(
        await requestCallCapturePermission(
          Permission.microphone,
          policy: const CallDevicePolicy(TargetPlatform.windows),
          nativeRequest: (_) async => throw StateError('unsupported bridge'),
        ),
        true,
      );
    },
  );
  test(
    'device parsing rejects unusable entries and preserves native source IDs',
    () {
      const raw = [
        null,
        {'id': 9, 'name': 'Invalid'},
        {'id': '', 'name': 'Empty'},
        {'id': 'camera', 'name': 'Camera'},
        {'id': 'camera', 'name': 'Duplicate'},
        {'id': '{"id":123,"screen":true}', 'name': 'Screen', 'isDisplay': true},
      ];
      expect(callMediaDevices(raw), [
        {'id': 'camera', 'name': 'Camera'},
        {'id': '{"id":123,"screen":true}', 'name': 'Screen'},
      ]);
      expect(callMediaDevices(raw, screens: true).last['isDisplay'], true);
    },
  );
}
