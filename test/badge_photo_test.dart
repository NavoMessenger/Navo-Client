import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:lottie/lottie.dart';
import 'package:navo/community_passport/badge_motion.dart';
import 'package:navo/community_passport/badge_motion_player.dart';
import 'package:navo/community_passport/badge_photo.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/resource/resource_api.dart';

Future<Uint8List> png(bool transparent) async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  if (!transparent) c.drawColor(const ui.Color(0xffff0000), ui.BlendMode.src);
  c.drawCircle(
    const ui.Offset(64, 64),
    46,
    ui.Paint()..color = const ui.Color(0xff00ff00),
  );
  final pic = rec.endRecording();
  final image = await pic.toImage(128, 128);
  final b = (await image.toByteData(
    format: ui.ImageByteFormat.png,
  ))!.buffer.asUint8List();
  image.dispose();
  pic.dispose();
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'An opaque photo can be framed before local inference finishes',
    () async {
      final edit = await identifyPhoto(await png(false), deferSubject: true);
      expect(edit.pending, isTrue);
      expect(edit.keep, isTrue);
      expect(edit.copy().pending, isTrue);
      final transparent = await identifyPhoto(
        await png(true),
        deferSubject: true,
      );
      expect(transparent.pending, isFalse);
    },
  );
  test(
    'Local photo cache is account, draft and artwork scoped and removed on discard',
    () async {
      final dir = await Directory.systemTemp.createTemp('badge-photo-test-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await dir.delete(recursive: true);
      });
      final edit = PhotoEdit(await png(false))
        ..keep = false
        ..mask = await png(true)
        ..offset = const Offset(.2, -.25);
      const id = '11111111-1111-4000-8000-111111111111';
      await rememberPhoto(1, 10, id, edit);
      expect(await recallPhoto(2, 10, id), isNull);
      expect(await recallPhoto(1, 11, id), isNull);
      expect(await recallPhoto(1, 10, '../' + id), isNull);
      final restored = await recallPhoto(1, 10, id);
      expect(restored?.mask, edit.mask);
      expect(restored?.offset, edit.offset);
      await removePhotoCache(1, 10);
      expect(await recallPhoto(1, 10, id), isNull);
    },
  );
  testWidgets(
    'Small phone keeps the completion control reachable in repair mode',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final edit = await tester.runAsync(
        () async => PhotoEdit(await png(false))
          ..mask = await png(true)
          ..keep = false,
      );
      PhotoEdit? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await editBadgePhoto(context, edit!);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Open'));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Retouch'));
      await tester.tap(find.text('Retouch'));
      await tester.pumpAndSettle();
      expect(find.text('Restore'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(find.text('Done'), findsNothing);
      expect(result, isNotNull);
      expect(tester.takeException(), isNull);
    },
  );
  test('Reject uniform masks and keep existing transparent artwork', () async {
    expect(usableSubject(Uint8List(102400)), false);
    expect(usableSubject(Uint8List.fromList(List.filled(102400, 255))), false);
    final existing = await identifyPhoto(await png(true));
    expect(existing.transparent, true);
    expect(existing.keep, false);
  });
  test(
    'Large cutout keeps full-resolution, straight-alpha RGBA8 pixels',
    () async {
      const side = 768;
      final input = img.Image(width: side, height: side, numChannels: 4);
      final random = math.Random(31);
      final mask = img.Image(width: side, height: side, numChannels: 4);
      for (final px in input) {
        px
          ..r = random.nextInt(256)
          ..g = random.nextInt(256)
          ..b = random.nextInt(256)
          ..a = 255;
        if (px.x > 80 && px.x < side - 80) {
          mask.setPixelRgba(px.x, px.y, 0, 0, 0, px.x < 110 ? 130 : 255);
        }
      }
      final edit = PhotoEdit(img.encodePng(input))
        ..keep = false
        ..mask = img.encodePng(mask);
      final product = await photoProduct(edit);
      final bytes = product.mediaBytes!;
      expect(bytes.length, greaterThan(512 * 1024));
      expect(product.bytes.length, lessThanOrEqualTo(512 * 1024));
      expect(bytes.sublist(24, 29), [8, 6, 0, 0, 0]);
      final decoded = img.decodePng(bytes)!;
      expect(decoded.width, side);
      expect(decoded.getPixel(0, 0).a, 0);
      expect(decoded.getPixel(side ~/ 2, side ~/ 2).a, 255);
      expect(decoded.any((p) => p.a > 0 && p.a < 255), isTrue);

      FlutterSecureStorage.setMockInitialValues({});
      ResourceApi.configure(
        baseUrl: 'https://example.invalid',
        anonKey: 'test',
      );
      ResourceApi.configureDevice(deviceId: 'test', deviceSecret: 'mock');
      addTearDown(ResourceApi.configureDevice);
      await OwnerSessionStore.save(123, 'mock', '', 4102444800);
      const key = '00000000-0000-4000-8000-000000000007';
      final job = await http.runWithClient(
        () => const BadgeStudioServices().upload(0, 123, key, product),
        () => MockClient((request) async {
          expect(request.url.path, endsWith('/artwork-media-v1'));
          final body = request.bodyBytes;
          final end = 4 + ByteData.sublistView(body).getUint32(0);
          expect(jsonDecode(utf8.decode(body.sublist(4, end))), {
            'owner_tg_user_id': 123,
            'idempotency_key': key,
            'binding': 'none',
            'photo_fit': 2,
            'media_kind': 'hd',
          });
          expect(Uint8List.sublistView(body, end), orderedEquals(bytes));
          return http.Response(
            '{"ok":true,"job_id":"test","status":"completed"}',
            200,
          );
        }),
      );
      expect(job.status, 'completed');
    },
  );
  test(
    'A cutout strips the background from the preview and the uploaded PNG',
    () async {
      final input = await png(false);
      final edit = PhotoEdit(input)
        ..keep = false
        ..mask = await png(true);
      final product = await photoProduct(edit);
      expect(product.photoFit, true);
      expect(product.mediaKind, 'hd');
      for (final bytes in [product.bytes, product.mediaBytes!]) {
        final codec = await ui.instantiateImageCodec(bytes);
        final i = (await codec.getNextFrame()).image;
        final rgba = (await i.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        ))!.buffer.asUint8List();
        expect(rgba.sublist(0, 4), [0, 0, 0, 0]);
        expect(rgba.sublist(4 * (128 * 64 + 64), 4 * (128 * 64 + 65)), [
          0,
          255,
          0,
          255,
        ]);
        i.dispose();
        codec.dispose();
      }
      expect(
        photoProduct(PhotoEdit(input)..keep = false),
        throwsFormatException,
      );
    },
  );
  test(
    'Photo templates keep the center artwork visible at three animation times',
    () async {
      final photo = await photoProduct(PhotoEdit(await png(false)));
      final codec = await ui.instantiateImageCodec(photo.mediaBytes!);
      final source = (await codec.getNextFrame()).image;
      final rec = ui.PictureRecorder(), canvas = ui.Canvas(rec);
      var count = 0;
      for (final key in badgeEffects.keys.where((v) => v != 'original')) {
        final scene = await badgeComposition(
          badgeLook('https://example.test/artwork.photo.png', key),
          source,
        );
        final draw = LottieDrawable(scene);
        for (final frame in [0, 72, 179]) {
          draw.setProgress(frame / 180);
          canvas.save();
          canvas.translate(96.0 * (count % 6), 96.0 * (count ~/ 6));
          draw.draw(canvas, const ui.Rect.fromLTWH(0, 0, 96, 96));
          canvas.restore();
          count++;
        }
      }
      expect(count, 54);
      final sheet = await rec.endRecording().toImage(576, 864);
      final rgba = (await sheet.toByteData())!.buffer.asUint8List();
      for (int i = 0; i < count; i++) {
        var green = 0;
        for (int y = 0; y < 96; y++) {
          for (int x = 0; x < 96; x++) {
            final p = ((y + i ~/ 6 * 96) * 576 + x + i % 6 * 96) * 4;
            if (rgba[p + 1] > 170 && rgba[p] < 120 && rgba[p + 2] < 135)
              green++;
          }
        }
        expect(
          green,
          greaterThan(110),
          reason: 'template ${i ~/ 3} frame ${i % 3}',
        );
      }
      source.dispose();
      sheet.dispose();
      codec.dispose();
    },
  );
}
