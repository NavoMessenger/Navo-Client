import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/resource/resource_api.dart';
import 'package:navo/resource/resource_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late String? previousUrl, previousKey, previousId, previousSecret;

  setUp(() {
    previousUrl = ResourceApi.baseUrl;
    previousKey = ResourceApi.anonKey;
    previousId = ResourceApi.deviceId;
    previousSecret = ResourceApi.deviceSecret;
    ResourceApi.configureDevice();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    ResourceApi.configure(baseUrl: previousUrl, anonKey: previousKey);
    ResourceApi.configureDevice(
      deviceId: previousId,
      deviceSecret: previousSecret,
    );
  });

  test(
    'device can restore without loading resource plaza or contacting backend',
    () async {
      ResourceApi.configure();
      SharedPreferences.setMockInitialValues({
        'navo.resource.deviceId.v1': 'stored-device',
        'navo.resource.deviceSecret.v1': 'stored-secret',
      });
      final controller = ResourceController.forTesting(
        prefs: await SharedPreferences.getInstance(),
        activeSlot: () => 0,
      );
      try {
        expect(await controller.ensureDevice(), isTrue);
        expect(ResourceApi.deviceId, 'stored-device');
        expect(ResourceApi.deviceSecret, 'stored-secret');
      } finally {
        controller.dispose();
      }
    },
  );

  test(
    'concurrent registration is shared and a failure remains retryable',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        ResourceApi.configure(
          baseUrl: 'http://127.0.0.1:${server.port}',
          anonKey: 'test-key',
        );
        final prefs = await SharedPreferences.getInstance();
        final controller = ResourceController.forTesting(
          prefs: prefs,
          activeSlot: () => 0,
        );
        var calls = 0;
        final fingerprints = <String>[];
        server.listen((request) async {
          calls++;
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          fingerprints.add(body['fingerprint'] as String);
          request.response.headers.contentType = ContentType.json;
          request.response.statusCode = calls == 1 ? 502 : 200;
          request.response.write(
            jsonEncode(
              calls == 1
                  ? {'ok': false, 'error': 'register_failed'}
                  : {
                      'ok': true,
                      'device_id': 'new-device',
                      'device_secret': 'new-secret',
                    },
            ),
          );
          await request.response.close();
        });
        try {
          expect(
            await Future.wait([
              controller.ensureDevice(),
              controller.ensureDevice(),
            ]),
            [false, false],
          );
          expect(calls, 1);
          expect(ResourceApi.hasDevice, isFalse);
          expect(await controller.ensureDevice(), isTrue);
          expect(calls, 2);
          expect(fingerprints[0], fingerprints[1]);
          expect(prefs.getString('navo.resource.deviceId.v1'), 'new-device');
          expect(
            prefs.getString('navo.resource.deviceSecret.v1'),
            'new-secret',
          );
          expect(await controller.ensureDevice(), isTrue);
          expect(calls, 2);
        } finally {
          controller.dispose();
          await server.close(force: true);
        }
      }, _RealHttp());
    },
  );

  test('incomplete registration is not persisted or used', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      ResourceApi.configure(
        baseUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'test-key',
      );
      final prefs = await SharedPreferences.getInstance();
      final controller = ResourceController.forTesting(
        prefs: prefs,
        activeSlot: () => 0,
      );
      server.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({'ok': true, 'device_id': 'incomplete'}),
        );
        await request.response.close();
      });
      try {
        expect(await controller.ensureDevice(), isFalse);
        expect(ResourceApi.hasDevice, isFalse);
        expect(prefs.getString('navo.resource.deviceId.v1'), isNull);
      } finally {
        controller.dispose();
        await server.close(force: true);
      }
    }, _RealHttp());
  });

  test(
    'direct badge upload bootstraps device then forwards both device headers',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        ResourceApi.configure(
          baseUrl: 'http://127.0.0.1:${server.port}',
          anonKey: 'test-key',
        );
        FlutterSecureStorage.setMockInitialValues({
          'navo.resource.owner.session.42': jsonEncode({
            'access_token': 'test-owner-token',
            'refresh_token': 'test-refresh',
            'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
        });
        final paths = <String>[];
        server.listen((request) async {
          paths.add(request.uri.path);
          if (request.uri.path.endsWith('/artwork-media-v1')) {
            expect(
              request.headers.contentType?.mimeType,
              'application/octet-stream',
            );
            final bytes = await request.fold<BytesBuilder>(
              BytesBuilder(),
              (b, x) => b..add(x),
            );
            final raw = bytes.takeBytes();
            final end = 4 + ByteData.sublistView(raw).getUint32(0);
            expect(
              jsonDecode(utf8.decode(raw.sublist(4, end)))['media_kind'],
              'gif',
            );
            expect(raw.sublist(end), [1, 2, 3, 255]);
          } else {
            await request.drain<void>();
          }
          request.response.headers.contentType = ContentType.json;
          if (request.uri.path.endsWith('/register')) {
            request.response.write(
              jsonEncode({
                'ok': true,
                'device_id': 'badge-device',
                'device_secret': 'badge-secret',
              }),
            );
          } else {
            expect(request.headers.value('x-device-id'), 'badge-device');
            expect(request.headers.value('x-device-secret'), 'badge-secret');
            expect(
              request.headers.value('authorization'),
              'Bearer test-owner-token',
            );
            request.response.write(
              jsonEncode({
                'ok': true,
                'job_id': 'test-job',
                'status': 'completed',
                'drafts': [],
              }),
            );
          }
          await request.response.close();
        });
        try {
          final job = await CommunityPassportApi.uploadArtwork(
            chatId: -1001,
            ownerTgUserId: 42,
            idempotencyKey: '11111111-1111-4111-8111-111111111111',
            artwork: 'data:image/png;base64,fixture',
          );
          expect(job.id, 'test-job');
          await CommunityPassportApi.uploadArtwork(
            chatId: -1001,
            ownerTgUserId: 42,
            idempotencyKey: '11111111-1111-4111-8111-111111111112',
            artwork: 'data:image/png;base64,fixture',
            mediaKind: 'gif',
            media: Uint8List.fromList([1, 2, 3, 255]),
          );

          expect(paths, [
            '/functions/v1/device/register',
            '/functions/v1/community-badge-ai/artwork-v3',
            '/functions/v1/community-badge-ai/artwork-media-v1',
          ]);
        } finally {
          FlutterSecureStorage.setMockInitialValues({});
          await server.close(force: true);
        }
      }, _RealHttp());
    },
  );
}
