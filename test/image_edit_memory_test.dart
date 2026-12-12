import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:navo/chat/image_edit_view.dart';

void main() {
  test('preview decode size stays within its fixed pixel budget', () {
    final square = imageEditBoundedPreviewSize(12000, 12000);
    expect(square.width * square.height, lessThanOrEqualTo(4 * 1024 * 1024));
    expect(square.longestSide, lessThanOrEqualTo(2560));

    final panorama = imageEditBoundedPreviewSize(20000, 1000);
    expect(
      panorama.width * panorama.height,
      lessThanOrEqualTo(4 * 1024 * 1024),
    );
    expect(panorama.longestSide, lessThanOrEqualTo(2560));

    expect(imageEditBoundedPreviewSize(320, 240), const Size(320, 240));
  });

  test('source orientation follows the decoded preview aspect', () {
    expect(
      imageEditOrientedSourceSize(
        encodedWidth: 4032,
        encodedHeight: 3024,
        previewWidth: 1512,
        previewHeight: 2016,
      ),
      const Size(3024, 4032),
    );
    expect(
      imageEditOrientedSourceSize(
        encodedWidth: 4032,
        encodedHeight: 3024,
        previewWidth: 2016,
        previewHeight: 1512,
      ),
      const Size(4032, 3024),
    );
  });

  test('rotated crop maps back to the source without losing resolution', () {
    final crop = imageEditResolveSourceCrop(
      sourceWidth: 400,
      sourceHeight: 300,
      rotationTurns: 1,
      left: 0.1,
      top: 0.2,
      width: 0.5,
      height: 0.25,
    );
    expect(crop.rotatedCanvasWidth, 300);
    expect(crop.rotatedCanvasHeight, 400);
    expect(crop.rotatedX, 30);
    expect(crop.rotatedY, 80);
    expect(crop.rotatedWidth, 150);
    expect(crop.rotatedHeight, 100);
    expect(crop.sourceX, 80);
    expect(crop.sourceY, 120);
    expect(crop.sourceWidth, 100);
    expect(crop.sourceHeight, 150);
  });

  test('worker exports the full-resolution rotated crop', () async {
    final dir = await Directory.systemTemp.createTemp('navo-image-edit-test-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final source = img.Image(width: 400, height: 300);
    img.fillRect(
      source,
      x1: 0,
      y1: 0,
      x2: 399,
      y2: 299,
      color: img.ColorRgb8(80, 120, 160),
    );
    final sourcePath = '${dir.path}/source.png';
    final outputPath = '${dir.path}/output.png';
    await File(sourcePath).writeAsBytes(img.encodePng(source));

    await imageEditExportBaseForTesting(
      sourcePath: sourcePath,
      outputPath: outputPath,
      rotationTurns: 1,
      cropLeft: 0.1,
      cropTop: 0.2,
      cropWidth: 0.5,
      cropHeight: 0.25,
    );

    final output = await img.decodeImageFile(outputPath);
    expect(output, isNotNull);
    expect(output!.width, 150);
    expect(output.height, 100);
  });

  test('worker exports a decodable jpeg for regular photo editing', () async {
    final dir = await Directory.systemTemp.createTemp('navo-image-edit-jpeg-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final source = img.Image(width: 64, height: 48);
    img.fillRect(
      source,
      x1: 0,
      y1: 0,
      x2: 63,
      y2: 47,
      color: img.ColorRgb8(220, 120, 80),
    );
    final sourcePath = '${dir.path}/source.png';
    final outputPath = '${dir.path}/output.jpg';
    await File(sourcePath).writeAsBytes(img.encodePng(source));

    await imageEditExportBaseForTesting(
      sourcePath: sourcePath,
      outputPath: outputPath,
      rotationTurns: 0,
      cropLeft: 0,
      cropTop: 0,
      cropWidth: 1,
      cropHeight: 1,
      png: false,
    );

    final output = await img.decodeImageFile(outputPath);
    expect(output, isNotNull);
    expect(output!.width, 64);
    expect(output.height, 48);
    expect(await File(outputPath).length(), greaterThan(0));
  });
}
