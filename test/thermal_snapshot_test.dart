import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/thermal_snapshot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/thermal');
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  test('unsupported thermal data is absent, not nominal', () async {
    final snapshot = await ThermalSnapshot.sample();
    expect(snapshot.supported, isFalse);
    expect(snapshot.status, isNull);
  });
  test(
    'native thermal labels are preserved without guessing a temperature',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {
              'supported': true,
              'status': 'fair',
              'device_model': 'iPhone11,6',
              'os_version': '18.7.10',
            },
          );
      final snapshot = await ThermalSnapshot.sample();
      expect(snapshot.supported, isTrue);
      expect(snapshot.status, 'fair');
      expect(snapshot.deviceModel, 'iPhone11,6');
      expect(snapshot.osVersion, '18.7.10');
    },
  );
}
