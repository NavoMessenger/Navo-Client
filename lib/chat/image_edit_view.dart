import 'outgoing_media_files.dart';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../theme/app_theme.dart';
import 'package:navo/components/navo_glass_components.dart';

enum _EditTool { crop, mask, draw, text }

enum _CropDrag { none, move, topLeft, topRight, bottomLeft, bottomRight }

const int _maxPreviewDimension = 2560;
const int _maxPreviewPixels = 4 * 1024 * 1024;
const int _maxSourceDimension = 32768;
const int _maxSourcePixels = 160 * 1024 * 1024;
const int _maxEncodedBytes = 256 * 1024 * 1024;
const int _maxTextLabels = 128;
const int _maxStrokes = 2048;
const int _maxStrokePoints = 250000;
const int _maxTextOverlayDimension = 8192;
const int _maxTextOverlayPixels = 32 * 1024 * 1024;
const int _maxTextOverlayBytes = 64 * 1024 * 1024;

@visibleForTesting
Size imageEditBoundedPreviewSize(int width, int height) {
  if (width <= 0 || height <= 0) return Size.zero;
  final dimensionScale = _maxPreviewDimension / math.max(width, height);
  final pixelScale = math.sqrt(_maxPreviewPixels / (width * height));
  final scale = math.min(1.0, math.min(dimensionScale, pixelScale));
  return Size(
    math.max(1, (width * scale).round()).toDouble(),
    math.max(1, (height * scale).round()).toDouble(),
  );
}

@visibleForTesting
Size imageEditOrientedSourceSize({
  required int encodedWidth,
  required int encodedHeight,
  required int previewWidth,
  required int previewHeight,
}) {
  if (encodedWidth <= 0 || encodedHeight <= 0) return Size.zero;
  if (previewWidth <= 0 || previewHeight <= 0) {
    return Size(encodedWidth.toDouble(), encodedHeight.toDouble());
  }
  final previewAspect = previewWidth / previewHeight;
  final encodedAspect = encodedWidth / encodedHeight;
  final directError = (math.log(previewAspect / encodedAspect)).abs();
  final swappedError = (math.log(previewAspect * encodedAspect)).abs();
  return swappedError + 0.0001 < directError
      ? Size(encodedHeight.toDouble(), encodedWidth.toDouble())
      : Size(encodedWidth.toDouble(), encodedHeight.toDouble());
}

class _DecodedImagePreview {
  const _DecodedImagePreview({
    required this.image,
    required this.previewSize,
    required this.orientedSourceSize,
    required this.encodedWidth,
    required this.encodedHeight,
    required this.encodedBytes,
  });

  final ui.Image image;
  final Size previewSize;
  final Size orientedSourceSize;
  final int encodedWidth;
  final int encodedHeight;
  final int encodedBytes;
}

Future<_DecodedImagePreview> _decodeBoundedPreview(String path) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? candidate;
  try {
    final file = File(path);
    final encodedBytes = await file.length();
    if (encodedBytes <= 0 || encodedBytes > _maxEncodedBytes) {
      throw const _ImageEditLimitException('encoded image is too large');
    }
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final encodedWidth = descriptor.width;
    final encodedHeight = descriptor.height;
    final pixels = encodedWidth * encodedHeight;
    if (encodedWidth <= 0 ||
        encodedHeight <= 0 ||
        encodedWidth > _maxSourceDimension ||
        encodedHeight > _maxSourceDimension ||
        pixels > _maxSourcePixels) {
      throw const _ImageEditLimitException('image dimensions are too large');
    }
    final target = imageEditBoundedPreviewSize(encodedWidth, encodedHeight);
    codec = await descriptor.instantiateCodec(
      targetWidth: target.width.round(),
      targetHeight: target.height.round(),
    );
    final frame = await codec.getNextFrame();
    candidate = frame.image;
    final previewSize = Size(
      candidate.width.toDouble(),
      candidate.height.toDouble(),
    );
    final result = _DecodedImagePreview(
      image: candidate,
      previewSize: previewSize,
      orientedSourceSize: imageEditOrientedSourceSize(
        encodedWidth: encodedWidth,
        encodedHeight: encodedHeight,
        previewWidth: candidate.width,
        previewHeight: candidate.height,
      ),
      encodedWidth: encodedWidth,
      encodedHeight: encodedHeight,
      encodedBytes: encodedBytes,
    );
    candidate = null;
    return result;
  } finally {
    try {
      candidate?.dispose();
    } catch (_) {}
    try {
      codec?.dispose();
    } catch (_) {}
    try {
      descriptor?.dispose();
    } catch (_) {}
    try {
      buffer?.dispose();
    } catch (_) {}
  }
}

Future<ui.Image> _decodeFullUiImage(String path) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? candidate;
  try {
    final encodedBytes = await File(path).length();
    if (encodedBytes <= 0 || encodedBytes > _maxEncodedBytes) {
      throw const _ImageEditLimitException('encoded image is too large');
    }
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final pixels = descriptor.width * descriptor.height;
    if (descriptor.width <= 0 ||
        descriptor.height <= 0 ||
        descriptor.width > _maxSourceDimension ||
        descriptor.height > _maxSourceDimension ||
        pixels > _maxSourcePixels) {
      throw const _ImageEditLimitException('image dimensions are too large');
    }
    codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    candidate = frame.image;
    final result = candidate;
    candidate = null;
    return result;
  } finally {
    try {
      candidate?.dispose();
    } catch (_) {}
    try {
      codec?.dispose();
    } catch (_) {}
    try {
      descriptor?.dispose();
    } catch (_) {}
    try {
      buffer?.dispose();
    } catch (_) {}
  }
}

class ImageEditResult {
  const ImageEditResult({required this.path, this.caption = ''});

  final String path;
  final String caption;
}

/// Opens the shared image editor route used by media, gallery and avatar
/// flows.  Keeping the route in one place prevents avatar editors from
/// falling back to a transparent [MaterialPageRoute] on mobile.
Future<ImageEditResult?> openImageEditorRoute(
  BuildContext context,
  String sourcePath, {
  bool avatar = false,
  bool includeCaption = true,
}) {
  return showAdaptiveMediaRoute<ImageEditResult>(
    context: context,
    barrierDismissible: false,
    maxWidth: 780,
    maxHeightFraction: 0.9,
    builder: (_) => ImageEditView(
      sourcePath: sourcePath,
      avatar: avatar,
      includeCaption: includeCaption,
    ),
  );
}

Future<String?> openAvatarImageEditor(
  BuildContext context,
  String sourcePath,
) async {
  final result = await openImageEditorRoute(
    context,
    sourcePath,
    avatar: true,
    includeCaption: false,
  );
  return result?.path;
}

class ImageEditView extends StatefulWidget {
  const ImageEditView({
    super.key,
    required this.sourcePath,
    this.avatar = false,
    this.includeCaption = true,
  });

  final String sourcePath;
  final bool avatar;

  /// When false (opened from MediaSendSheet), caption is owned by the sheet.
  final bool includeCaption;

  @override
  State<ImageEditView> createState() => _ImageEditViewState();
}

class _ImageEditViewState extends State<ImageEditView> {
  ui.Image? _image;
  Size? _editSize;
  Size? _orientedSourceSize;
  Rect? _crop;
  Rect? _imageRect;
  _EditTool _tool = _EditTool.crop;
  _CropDrag _drag = _CropDrag.none;
  Offset? _lastImagePoint;
  final List<_Stroke> _strokes = [];
  final List<_TextLabel> _labels = [];
  final _captionController = TextEditingController();
  _Stroke? _activeStroke;
  double _drawSize = 8;
  double _maskSize = 34;
  bool _saving = false;
  bool _disposed = false;
  int _loadGeneration = 0;
  int _rotationTurns = 0;
  int _encodedWidth = 0;
  int _encodedHeight = 0;
  int _encodedBytes = 0;

  @override
  void dispose() {
    _disposed = true;
    _loadGeneration++;
    final image = _image;
    _image = null;
    try {
      image?.dispose();
    } catch (_) {}
    _captionController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ImageEditView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourcePath != widget.sourcePath) {
      final oldImage = _image;
      setState(() {
        _image = null;
        _editSize = null;
        _orientedSourceSize = null;
        _crop = null;
        _imageRect = null;
      });
      if (oldImage != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          try {
            oldImage.dispose();
          } catch (_) {}
        });
      }
      _load();
    } else if (oldWidget.avatar != widget.avatar) {
      final size = _editSize;
      if (size != null) setState(() => _crop = _defaultCrop(size));
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    _DecodedImagePreview? decoded;
    try {
      decoded = await _decodeBoundedPreview(widget.sourcePath);
      if (_disposed || !mounted || generation != _loadGeneration) {
        try {
          decoded.image.dispose();
        } catch (_) {}
        return;
      }

      final oldImage = _image;
      final next = decoded;
      setState(() {
        _image = next.image;
        _editSize = next.previewSize;
        _orientedSourceSize = next.orientedSourceSize;
        _encodedWidth = next.encodedWidth;
        _encodedHeight = next.encodedHeight;
        _encodedBytes = next.encodedBytes;
        _rotationTurns = 0;
        _crop = _defaultCrop(next.previewSize);
        _imageRect = null;
        _strokes.clear();
        _labels.clear();
      });
      if (oldImage != null && !identical(oldImage, next.image)) {
        // RawImage can still reference the previous frame until this rebuild
        // has painted. It remains bounded because both images are previews.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          try {
            oldImage.dispose();
          } catch (_) {}
        });
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'image editor',
          context: ErrorDescription('while decoding a bounded image preview'),
        ),
      );
      if (!_disposed && mounted && generation == _loadGeneration) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatImageSaveFailed, {
            'value1': error.toString(),
          }),
        );
      }
    }
  }

  Rect _defaultCrop(Size size) {
    final full = Offset.zero & size;
    if (!widget.avatar) return full;
    final side = math.min(full.width, full.height);
    return Rect.fromLTWH(
      (full.width - side) / 2,
      (full.height - side) / 2,
      side,
      side,
    );
  }

  Rect _fitRect(Size box) {
    final size = _editSize;
    if (size == null) return Rect.zero;
    final iw = size.width;
    final ih = size.height;
    final scale = math.min(box.width / iw, box.height / ih);
    final w = iw * scale;
    final h = ih * scale;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  Offset? _toImagePoint(Offset local) {
    final rect = _imageRect;
    final size = _editSize;
    if (rect == null || size == null || !rect.contains(local)) return null;
    return Offset(
      ((local.dx - rect.left) / rect.width) * size.width,
      ((local.dy - rect.top) / rect.height) * size.height,
    );
  }

  Offset _toScreenPoint(Offset point) {
    final rect = _imageRect!;
    final size = _editSize!;
    return Offset(
      rect.left + point.dx / size.width * rect.width,
      rect.top + point.dy / size.height * rect.height,
    );
  }

  Rect _toScreenRect(Rect rect) {
    final a = _toScreenPoint(rect.topLeft);
    final b = _toScreenPoint(rect.bottomRight);
    return Rect.fromPoints(a, b);
  }

  void _onPanStart(DragStartDetails details) {
    final point = _toImagePoint(details.localPosition);
    if (point == null) return;
    _lastImagePoint = point;
    if (_tool == _EditTool.crop) {
      _drag = _hitCrop(details.localPosition);
      return;
    }
    if (_tool == _EditTool.text) {
      _addText(point);
      return;
    }
    final rect = _imageRect;
    final size = _editSize;
    final imageScale = rect == null || size == null
        ? 1.0
        : size.width / rect.width;
    _activeStroke = _Stroke(
      tool: _tool,
      color: _tool == _EditTool.mask ? Colors.black : AppTheme.tagRed,
      width: (_tool == _EditTool.mask ? _maskSize : _drawSize) * imageScale,
      points: [point],
    );
    setState(() => _strokes.add(_activeStroke!));
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final point = _toImagePoint(details.localPosition);
    if (point == null) return;
    final last = _lastImagePoint;
    _lastImagePoint = point;

    if (_tool == _EditTool.crop) {
      if (last == null || _drag == _CropDrag.none) return;
      _updateCrop(point - last);
      return;
    }

    final active = _activeStroke;
    if (active == null) return;
    setState(() => active.points.add(point));
  }

  void _onPanEnd(DragEndDetails details) {
    _drag = _CropDrag.none;
    _lastImagePoint = null;
    _activeStroke = null;
  }

  _CropDrag _hitCrop(Offset local) {
    final crop = _crop;
    if (crop == null || _imageRect == null) return _CropDrag.none;
    final screen = _toScreenRect(crop);
    const hit = 28.0;
    if ((local - screen.topLeft).distance <= hit) return _CropDrag.topLeft;
    if ((local - screen.topRight).distance <= hit) return _CropDrag.topRight;
    if ((local - screen.bottomLeft).distance <= hit) {
      return _CropDrag.bottomLeft;
    }
    if ((local - screen.bottomRight).distance <= hit) {
      return _CropDrag.bottomRight;
    }
    return screen.contains(local) ? _CropDrag.move : _CropDrag.none;
  }

  void _updateCrop(Offset delta) {
    final size = _editSize;
    final crop = _crop;
    if (size == null || crop == null) return;
    final bounds = Offset.zero & size;
    const minSide = 90.0;
    var next = crop;
    switch (_drag) {
      case _CropDrag.move:
        next = crop.shift(delta);
        next = next.shift(
          Offset(
            next.left < bounds.left
                ? bounds.left - next.left
                : next.right > bounds.right
                ? bounds.right - next.right
                : 0,
            next.top < bounds.top
                ? bounds.top - next.top
                : next.bottom > bounds.bottom
                ? bounds.bottom - next.bottom
                : 0,
          ),
        );
      case _CropDrag.topLeft:
        next = Rect.fromLTRB(
          crop.left + delta.dx,
          crop.top + delta.dy,
          crop.right,
          crop.bottom,
        );
      case _CropDrag.topRight:
        next = Rect.fromLTRB(
          crop.left,
          crop.top + delta.dy,
          crop.right + delta.dx,
          crop.bottom,
        );
      case _CropDrag.bottomLeft:
        next = Rect.fromLTRB(
          crop.left + delta.dx,
          crop.top,
          crop.right,
          crop.bottom + delta.dy,
        );
      case _CropDrag.bottomRight:
        next = Rect.fromLTRB(
          crop.left,
          crop.top,
          crop.right + delta.dx,
          crop.bottom + delta.dy,
        );
      case _CropDrag.none:
        return;
    }

    if (_drag != _CropDrag.move && widget.avatar) {
      final side = math.max(
        minSide,
        math.min(next.width.abs(), next.height.abs()),
      );
      next = switch (_drag) {
        _CropDrag.topLeft => Rect.fromLTRB(
          crop.right - side,
          crop.bottom - side,
          crop.right,
          crop.bottom,
        ),
        _CropDrag.topRight => Rect.fromLTRB(
          crop.left,
          crop.bottom - side,
          crop.left + side,
          crop.bottom,
        ),
        _CropDrag.bottomLeft => Rect.fromLTRB(
          crop.right - side,
          crop.top,
          crop.right,
          crop.top + side,
        ),
        _CropDrag.bottomRight => Rect.fromLTWH(crop.left, crop.top, side, side),
        _ => next,
      };
    }

    if (next.width < minSide || next.height < minSide) return;
    next = Rect.fromLTRB(
      next.left.clamp(bounds.left, bounds.right - minSide),
      next.top.clamp(bounds.top, bounds.bottom - minSide),
      next.right.clamp(bounds.left + minSide, bounds.right),
      next.bottom.clamp(bounds.top + minSide, bounds.bottom),
    );
    if (widget.avatar) {
      final side = math.min(next.width, next.height);
      next = Rect.fromLTWH(next.left, next.top, side, side);
      if (next.right > bounds.right) {
        next = next.shift(Offset(bounds.right - next.right, 0));
      }
      if (next.bottom > bounds.bottom) {
        next = next.shift(Offset(0, bounds.bottom - next.bottom));
      }
    }
    setState(() => _crop = next);
  }

  Future<void> _done() async {
    final image = _image;
    final editSize = _editSize;
    final sourceSize = _orientedSourceSize;
    final crop = _crop;
    if (image == null ||
        editSize == null ||
        sourceSize == null ||
        crop == null) {
      return;
    }
    if (_saving) return;
    final avatar = widget.avatar;
    final sourcePath = widget.sourcePath;
    final editGeneration = _loadGeneration;
    final caption = widget.includeCaption ? _captionController.text.trim() : '';
    String? outputPath;
    var delivered = false;
    setState(() => _saving = true);
    try {
      _validateExportBudget();
      final labels = List<_TextLabel>.of(_labels, growable: false);
      final strokes = [
        for (final stroke in _strokes)
          _ExportStroke.fromStroke(stroke, editSize),
      ];
      final dir = avatar
          ? await getTemporaryDirectory()
          : await OutgoingMediaFiles.root();
      await dir.create(recursive: true);
      outputPath =
          '${dir.path}/navo_edit_${DateTime.now().microsecondsSinceEpoch}'
          '.${avatar ? 'png' : 'jpg'}';
      final rotatedSourceSize = _rotationTurns.isOdd
          ? Size(sourceSize.height, sourceSize.width)
          : sourceSize;
      final normalizedCrop = _NormalizedRect.fromRect(crop, editSize);
      final overlays = <_ExportTextOverlay>[];
      var overlayBytes = 0;
      for (final label in labels) {
        if (_disposed || !mounted || editGeneration != _loadGeneration) {
          throw const _ImageEditCancelled();
        }
        final overlay = await _renderTextOverlay(
          label,
          editSize: editSize,
          rotatedSourceSize: rotatedSourceSize,
        );
        overlayBytes += overlay.png.length;
        if (overlayBytes > _maxTextOverlayBytes) {
          throw const _ImageEditLimitException('text overlays are too large');
        }
        overlays.add(overlay);
      }
      final request = _ImageEditExportRequest(
        sourcePath: sourcePath,
        outputPath: outputPath,
        rotationTurns: _rotationTurns,
        crop: normalizedCrop,
        strokes: strokes,
        textOverlays: overlays,
        png: avatar,
      );
      late String completedPath;
      try {
        completedPath = await _runImageEditExport(request);
      } catch (_) {
        // Some iOS image providers and older desktop codecs cannot be used
        // from a worker isolate. Retry on the UI isolate before reporting a
        // failure to the caller.
        completedPath = await _exportWithUiFallback(
          request,
          labels: labels,
          editSize: editSize,
        );
      }
      await _validateExportedImage(completedPath, request);
      if (_disposed || !mounted || editGeneration != _loadGeneration) return;
      if (!avatar) OutgoingMediaFiles.register(completedPath);
      delivered = true;
      Navigator.of(
        context,
      ).pop(ImageEditResult(path: completedPath, caption: caption));
    } on _ImageEditCancelled {
      // Route closed while an export was being prepared.
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'image editor',
          context: ErrorDescription('while exporting an edited image'),
        ),
      );
      if (!_disposed && mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.chatImageSaveFailed, {
            'value1': error.toString(),
          }),
        );
      }
    } finally {
      if (!delivered && outputPath != null) {
        try {
          final partial = File(outputPath);
          if (await partial.exists()) await partial.delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _validateExportedImage(
    String path,
    _ImageEditExportRequest request,
  ) async {
    final file = File(path);
    if (!await file.exists()) throw StateError('edited image was not created');
    final length = await file.length();
    if (length <= 0 || length > _maxEncodedBytes) {
      throw StateError('edited image is empty or too large');
    }
    // package:image decodes synchronously even though decodeImageFile returns
    // a Future. Validate the full exported raster off the Flutter isolate so
    // tapping Done cannot stall the route while a large JPEG is decoded for a
    // second time.
    final dimensions = await Isolate.run(
      () => _decodeImageDimensions(path),
      debugName: 'NavoImageEditValidation',
    );
    if (dimensions == null || dimensions.$1 <= 0 || dimensions.$2 <= 0) {
      throw StateError('edited image cannot be decoded');
    }
    final turns = request.rotationTurns % 4;
    final expected = imageEditResolveSourceCrop(
      sourceWidth: _encodedWidth,
      sourceHeight: _encodedHeight,
      rotationTurns: turns,
      left: request.crop.left,
      top: request.crop.top,
      width: request.crop.width,
      height: request.crop.height,
    );
    final exactSize =
        dimensions.$1 == expected.rotatedWidth &&
        dimensions.$2 == expected.rotatedHeight;
    // A few platform decoders bake EXIF orientation into the exported frame;
    // accept the corresponding transposed dimensions while still rejecting a
    // corrupt or unrelated file.
    final transposedSize =
        dimensions.$1 == expected.rotatedHeight &&
        dimensions.$2 == expected.rotatedWidth;
    if (!exactSize && !transposedSize) {
      throw StateError('edited image dimensions are invalid');
    }
  }

  void _validateExportBudget() {
    final sourcePixels = _encodedWidth * _encodedHeight;
    if (_encodedWidth <= 0 ||
        _encodedHeight <= 0 ||
        _encodedWidth > _maxSourceDimension ||
        _encodedHeight > _maxSourceDimension ||
        sourcePixels > _maxSourcePixels ||
        _encodedBytes > _maxEncodedBytes) {
      throw const _ImageEditLimitException('image dimensions are too large');
    }
    if (_labels.length > _maxTextLabels || _strokes.length > _maxStrokes) {
      throw const _ImageEditLimitException('too many edit operations');
    }
    var pointCount = 0;
    for (final stroke in _strokes) {
      pointCount += stroke.points.length;
      if (pointCount > _maxStrokePoints) {
        throw const _ImageEditLimitException('too many drawing points');
      }
    }
  }

  Future<_ExportTextOverlay> _renderTextOverlay(
    _TextLabel label, {
    required Size editSize,
    required Size rotatedSourceSize,
  }) async {
    final scale = rotatedSourceSize.width / editSize.width;
    if (!scale.isFinite || scale <= 0) {
      throw const _ImageEditLimitException('invalid image scale');
    }
    // Keep desktop exports bounded when a large source image is edited in a
    // small window. Unbounded source-to-preview scaling can otherwise create
    // a huge paragraph/texture and fail during Picture.toImage.
    final fontSize = (label.size * scale).clamp(8.0, 512.0).toDouble();
    // These were source-pixel constants in the original full-resolution
    // canvas exporter. Keep them unscaled so wrapping/background geometry is
    // unchanged after moving the coordinate model to a bounded preview.
    const maxWidth = 360.0;
    const paddingX = 6.0;
    const paddingY = 4.0;
    const shadowPadding = 5.0;
    final painter = TextPainter(
      text: TextSpan(
        text: label.text,
        style: TextStyle(
          color: Colors.white,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          shadows: const [Shadow(blurRadius: 3, offset: Offset(0, 1))],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 4,
    );
    ui.Picture? picture;
    ui.Image? image;
    final recorder = ui.PictureRecorder();
    try {
      painter.layout(maxWidth: maxWidth);
      final width = (painter.width + 2 * (paddingX + shadowPadding)).ceil();
      final height = (painter.height + 2 * (paddingY + shadowPadding)).ceil();
      if (width <= 0 ||
          height <= 0 ||
          width > _maxTextOverlayDimension ||
          height > _maxTextOverlayDimension ||
          width * height > _maxTextOverlayPixels) {
        throw const _ImageEditLimitException('text overlay is too large');
      }
      final canvas = Canvas(recorder);
      const textOrigin = Offset(
        shadowPadding + paddingX,
        shadowPadding + paddingY,
      );
      final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          shadowPadding,
          shadowPadding,
          painter.width + 2 * paddingX,
          painter.height + 2 * paddingY,
        ),
        const Radius.circular(6),
      );
      canvas.drawRRect(
        bg,
        Paint()..color = Colors.black.withValues(alpha: 0.38),
      );
      painter.paint(canvas, textOrigin);
      picture = recorder.endRecording();
      image = await picture.toImage(width, height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('text overlay encoding failed');
      final png = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final pointX = label.position.dx / editSize.width;
      final pointY = label.position.dy / editSize.height;
      return _ExportTextOverlay(
        png: png,
        left: pointX - (paddingX + shadowPadding) / rotatedSourceSize.width,
        top: pointY - (paddingY + shadowPadding) / rotatedSourceSize.height,
        width: width / rotatedSourceSize.width,
        height: height / rotatedSourceSize.height,
      );
    } finally {
      try {
        image?.dispose();
      } catch (_) {}
      if (picture == null && recorder.isRecording) {
        try {
          picture = recorder.endRecording();
        } catch (_) {}
      }
      try {
        picture?.dispose();
      } catch (_) {}
      painter.dispose();
    }
  }

  Future<String> _exportWithUiFallback(
    _ImageEditExportRequest request, {
    required List<_TextLabel> labels,
    required Size editSize,
  }) async {
    ui.Image? source;
    ui.Image? output;
    ui.Picture? picture;
    final recorder = ui.PictureRecorder();
    try {
      source = await _decodeFullUiImage(request.sourcePath);
      if (_disposed || !mounted) throw const _ImageEditCancelled();
      final resolved = imageEditResolveSourceCrop(
        sourceWidth: source.width,
        sourceHeight: source.height,
        rotationTurns: request.rotationTurns,
        left: request.crop.left,
        top: request.crop.top,
        width: request.crop.width,
        height: request.crop.height,
      );
      final canvas = Canvas(recorder);
      canvas.save();
      canvas.translate(
        -resolved.rotatedX.toDouble(),
        -resolved.rotatedY.toDouble(),
      );
      _applyImageRotation(
        canvas,
        sourceWidth: source.width,
        sourceHeight: source.height,
        turns: request.rotationTurns,
      );
      canvas.drawImage(
        source,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.high,
      );
      canvas.restore();

      canvas.save();
      canvas.translate(
        -resolved.rotatedX.toDouble(),
        -resolved.rotatedY.toDouble(),
      );
      for (final stroke in request.strokes) {
        _drawFallbackStroke(canvas, stroke, resolved);
      }
      for (final label in labels) {
        _drawFallbackText(canvas, label, editSize, resolved);
      }
      canvas.restore();

      picture = recorder.endRecording();
      output = await picture.toImage(
        resolved.rotatedWidth,
        resolved.rotatedHeight,
      );
      picture.dispose();
      picture = null;
      source.dispose();
      source = null;
      final ownedOutput = output;
      output = null;
      return await _writeUiExport(ownedOutput, request);
    } finally {
      try {
        source?.dispose();
      } catch (_) {}
      try {
        output?.dispose();
      } catch (_) {}
      if (picture == null && recorder.isRecording) {
        try {
          picture = recorder.endRecording();
        } catch (_) {}
      }
      try {
        picture?.dispose();
      } catch (_) {}
    }
  }

  void _applyImageRotation(
    Canvas canvas, {
    required int sourceWidth,
    required int sourceHeight,
    required int turns,
  }) {
    switch (turns % 4) {
      case 0:
        return;
      case 1:
        canvas
          ..translate(sourceHeight.toDouble(), 0)
          ..rotate(math.pi / 2);
      case 2:
        canvas
          ..translate(sourceWidth.toDouble(), sourceHeight.toDouble())
          ..rotate(math.pi);
      case 3:
        canvas
          ..translate(0, sourceWidth.toDouble())
          ..rotate(-math.pi / 2);
    }
  }

  void _drawFallbackStroke(
    Canvas canvas,
    _ExportStroke stroke,
    ImageEditResolvedCrop crop,
  ) {
    if (stroke.points.length < 2) return;
    final argb = stroke.argb;
    final paint = Paint()
      ..color = Color.fromARGB(
        (argb >> 24) & 0xff,
        (argb >> 16) & 0xff,
        (argb >> 8) & 0xff,
        argb & 0xff,
      )
      ..strokeWidth = math.max(1, stroke.width * crop.rotatedCanvasWidth)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    Offset pointAt(int index) => Offset(
      stroke.points[index] * crop.rotatedCanvasWidth,
      stroke.points[index + 1] * crop.rotatedCanvasHeight,
    );
    final first = pointAt(0);
    if (stroke.points.length == 2) {
      canvas.drawCircle(first, paint.strokeWidth / 2, paint);
      return;
    }
    final path = Path()..moveTo(first.dx, first.dy);
    for (var i = 2; i + 1 < stroke.points.length; i += 2) {
      final point = pointAt(i);
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, paint);
  }

  void _drawFallbackText(
    Canvas canvas,
    _TextLabel label,
    Size editSize,
    ImageEditResolvedCrop crop,
  ) {
    final scale = crop.rotatedCanvasWidth / editSize.width;
    final painter = TextPainter(
      text: TextSpan(
        text: label.text,
        style: TextStyle(
          color: Colors.white,
          fontSize: label.size * scale,
          fontWeight: FontWeight.w600,
          shadows: const [Shadow(blurRadius: 3, offset: Offset(0, 1))],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 4,
    );
    try {
      painter.layout(maxWidth: 360);
      final position = Offset(
        label.position.dx / editSize.width * crop.rotatedCanvasWidth,
        label.position.dy / editSize.height * crop.rotatedCanvasHeight,
      );
      final bg = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          position.dx - 6,
          position.dy - 4,
          painter.width + 12,
          painter.height + 8,
        ),
        const Radius.circular(6),
      );
      canvas.drawRRect(
        bg,
        Paint()..color = Colors.black.withValues(alpha: 0.38),
      );
      painter.paint(canvas, position);
    } finally {
      painter.dispose();
    }
  }

  Future<String> _writeUiExport(
    ui.Image image,
    _ImageEditExportRequest request,
  ) async {
    var disposed = false;
    void disposeImage() {
      if (disposed) return;
      disposed = true;
      try {
        image.dispose();
      } catch (_) {}
    }

    try {
      if (request.png) {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('PNG encoding failed');
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        disposeImage();
        await File(request.outputPath).writeAsBytes(bytes, flush: true);
        return request.outputPath;
      }
      final width = image.width;
      final height = image.height;
      final data = await image.toByteData();
      if (data == null) throw StateError('RGBA extraction failed');
      disposeImage();
      final transferable = TransferableTypedData.fromList([
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ]);
      final encodeRequest = _RgbaJpegEncodeRequest(
        rgba: transferable,
        width: width,
        height: height,
        outputPath: request.outputPath,
      );
      return await _runRgbaJpegEncode(encodeRequest);
    } finally {
      disposeImage();
    }
  }

  void _undo() {
    if (_labels.isNotEmpty) {
      setState(_labels.removeLast);
      return;
    }
    if (_strokes.isNotEmpty) setState(_strokes.removeLast);
  }

  void _resetCrop() {
    final size = _editSize;
    if (size == null) return;
    setState(() => _crop = _defaultCrop(size));
  }

  void _rotateRight() {
    final size = _editSize;
    if (size == null || _saving) return;
    final rotatedSize = Size(size.height, size.width);
    setState(() {
      _rotationTurns = (_rotationTurns + 1) % 4;
      _editSize = rotatedSize;
      _crop = _defaultCrop(rotatedSize);
      _imageRect = null;
      _strokes.clear();
      _labels.clear();
    });
  }

  Future<void> _addText(Offset point) async {
    var draft = '';
    final text = await showGlassDialog<String>(
      context: context,
      title: AppStringKeys.imageEditAddText,
      content: TextField(
        autofocus: true,
        maxLines: 3,
        onChanged: (value) => draft = value,
        style: AppTextStyle.body(context.colors.textPrimary),
        decoration: InputDecoration(
          hintText: AppStrings.t(
            AppStringKeys.imageEditCaptionInputPlaceholder,
          ),
          hintStyle: AppTextStyle.body(context.colors.textTertiary),
        ),
      ),
      actions: (ctx) => [
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.countryPickerCancel),
          onTap: () => Navigator.of(ctx).pop(),
        ),
        glassDialogAction(
          label: AppStrings.t(AppStringKeys.imageEditAdd),
          emphasized: true,
          onTap: () => Navigator.of(ctx).pop(draft),
        ),
      ],
    );
    if (!mounted || text == null || text.trim().isEmpty) return;
    final rect = _imageRect;
    final size = _editSize;
    final imageScale = rect == null || size == null
        ? 1.0
        : size.width / rect.width;
    setState(() {
      _labels.add(
        _TextLabel(text: text.trim(), position: point, size: 22 * imageScale),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return EscDismissible(
      onEscape: () => Navigator.of(context).maybePop(),
      child: Scaffold(
        // The editor is also opened from avatar flows that previously used a
        // plain transparent MaterialPageRoute. Keep an opaque semantic base
        // on every platform while glass chrome remains layered above it.
        backgroundColor: context.colors.background,
        body: SafeArea(
          child: ColoredBox(
            color: context.colors.background,
            child: Column(
              children: [
                _topBar(context),
                Expanded(
                  child: image == null || _editSize == null
                      ? const Center(
                          child: CircularProgressIndicator.adaptive(),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            _imageRect = _fitRect(
                              Size(constraints.maxWidth, constraints.maxHeight),
                            );
                            return GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanStart: _onPanStart,
                              onPanUpdate: _onPanUpdate,
                              onPanEnd: _onPanEnd,
                              child: Stack(
                                children: [
                                  Positioned.fromRect(
                                    rect: _imageRect!,
                                    child: RotatedBox(
                                      quarterTurns: _rotationTurns,
                                      child: RawImage(
                                        image: image,
                                        fit: BoxFit.fill,
                                        filterQuality: FilterQuality.high,
                                      ),
                                    ),
                                  ),
                                  CustomPaint(
                                    size: Size.infinite,
                                    painter: _ImageEditPainter(
                                      crop: _crop == null
                                          ? null
                                          : _toScreenRect(_crop!),
                                      strokes: _strokes,
                                      labels: _labels,
                                      toScreen: _toScreenPoint,
                                      avatar: widget.avatar,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                if (!widget.avatar && widget.includeCaption)
                  _captionField(context),
                _toolBar(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _captionField(BuildContext context) {
    final c = context.colors;
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.zero,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: TextField(
        controller: _captionController,
        minLines: 1,
        maxLines: 3,
        textInputAction: TextInputAction.newline,
        style: AppTextStyle.body(c.textPrimary).copyWith(fontSize: 15),
        decoration: InputDecoration(
          hintText: AppStrings.t(AppStringKeys.imageEditDescriptionPlaceholder),
          hintStyle: AppTextStyle.body(c.textTertiary),
          filled: true,
          fillColor: surfaceFill(context),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none,
          ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 10,
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    final c = context.colors;
    return pageHeaderBar(
      child: SizedBox(
        height: 50,
        child: NavoActionRow(
          children: [
            NavoGlassIconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: AppIcon(HeroAppIcons.xmark, color: c.textPrimary),
            ),
            Text(
              widget.avatar
                  ? AppStrings.t(AppStringKeys.imageEditCropAvatar)
                  : AppStrings.t(AppStringKeys.imageEditTitle),
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ).copyWith(fontSize: 17),
            ),
            const Spacer(),
            NavoGlassIconButton(
              tooltip: AppStrings.t(AppStringKeys.imageEditResetCrop),
              onPressed: _resetCrop,
              icon: AppIcon(HeroAppIcons.rotate, color: c.textPrimary),
            ),
            if (!widget.avatar)
              NavoGlassIconButton(
                tooltip: AppStrings.t(AppStringKeys.imageEditRotate),
                onPressed: _saving ? null : _rotateRight,
                icon: AppIcon(
                  HeroAppIcons.rotateRight,
                  color: _saving ? c.textTertiary : c.textPrimary,
                ),
              ),
            TextButton(
              onPressed: _saving ? null : _done,
              child: Text(
                _saving
                    ? AppStrings.t(AppStringKeys.imageEditProcessing)
                    : AppStrings.t(AppStringKeys.addMembersDone),
                style: TextStyle(
                  color: _saving ? c.textTertiary : AppTheme.brand,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolBar(BuildContext context) {
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.zero,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _toolButton(
                  _EditTool.crop,
                  HeroAppIcons.crop.data,
                  AppStrings.t(AppStringKeys.imageEditCrop),
                ),
                if (!widget.avatar) ...[
                  _toolButton(
                    _EditTool.mask,
                    HeroAppIcons.droplet.data,
                    AppStrings.t(AppStringKeys.imageEditObscure),
                  ),
                  _toolButton(
                    _EditTool.draw,
                    HeroAppIcons.pen.data,
                    AppStrings.t(AppStringKeys.imageEditBrush),
                  ),
                  _toolButton(
                    _EditTool.text,
                    HeroAppIcons.font.data,
                    AppStrings.t(AppStringKeys.imageEditTextTool),
                  ),
                ],
                const Spacer(),
                NavoGlassIconButton(
                  onPressed: _strokes.isEmpty && _labels.isEmpty ? null : _undo,
                  icon: AppIcon(
                    HeroAppIcons.rotateLeft,
                    color: _strokes.isEmpty && _labels.isEmpty
                        ? context.colors.textTertiary
                        : context.colors.textPrimary,
                  ),
                ),
              ],
            ),
            if (_tool == _EditTool.mask || _tool == _EditTool.draw)
              _sizeSlider(),
          ],
        ),
      ),
    );
  }

  Widget _sizeSlider() {
    final isMask = _tool == _EditTool.mask;
    final value = isMask ? _maskSize : _drawSize;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Icon(
            isMask ? HeroAppIcons.droplet.data : HeroAppIcons.pen.data,
            size: 16,
            color: context.colors.textSecondary,
          ),
          Expanded(
            child: NavoGlassSlider(
              value: value,
              min: isMask ? 18 : 3,
              max: isMask ? 72 : 24,
              activeColor: AppTheme.brand,
              onChanged: (next) => setState(() {
                if (isMask) {
                  _maskSize = next;
                } else {
                  _drawSize = next;
                }
              }),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toolButton(_EditTool tool, IconData icon, String label) {
    final active = _tool == tool;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _tool = tool),
      child: SizedBox(
        width: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 24,
              color: active ? AppTheme.brand : context.colors.textPrimary,
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? AppTheme.brand : context.colors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageEditPainter extends CustomPainter {
  _ImageEditPainter({
    required this.crop,
    required this.strokes,
    required this.labels,
    required this.toScreen,
    required this.avatar,
  });

  final Rect? crop;
  final List<_Stroke> strokes;
  final List<_TextLabel> labels;
  final Offset Function(Offset) toScreen;
  final bool avatar;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _drawStroke(canvas, stroke);
    }
    for (final label in labels) {
      _drawTextLabel(canvas, label);
    }
    final cropRect = crop;
    if (cropRect == null) return;
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.45);
    final overlay = Path()..addRect(Offset.zero & size);
    if (avatar) {
      overlay.addOval(cropRect);
    } else {
      overlay.addRect(cropRect);
    }
    canvas.drawPath(overlay..fillType = PathFillType.evenOdd, shade);
    final border = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    if (avatar) {
      canvas.drawOval(cropRect, border);
    } else {
      canvas.drawRect(cropRect, border);
    }
    final handle = Paint()..color = Colors.white;
    for (final p in [
      cropRect.topLeft,
      cropRect.topRight,
      cropRect.bottomLeft,
      cropRect.bottomRight,
    ]) {
      canvas.drawCircle(p, 5, handle);
    }
  }

  void _drawTextLabel(Canvas canvas, _TextLabel label) {
    final p0 = label.position;
    final screenSize = (toScreen(p0 + Offset(label.size, 0)) - toScreen(p0))
        .distance
        .clamp(8.0, 44.0);
    final painter = TextPainter(
      text: TextSpan(
        text: label.text,
        style: TextStyle(
          color: Colors.white,
          fontSize: screenSize,
          fontWeight: FontWeight.w600,
          shadows: const [Shadow(blurRadius: 3, offset: Offset(0, 1))],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 4,
    )..layout(maxWidth: 260);
    final point = toScreen(label.position);
    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        point.dx - 6,
        point.dy - 4,
        painter.width + 12,
        painter.height + 8,
      ),
      const Radius.circular(6),
    );
    canvas.drawRRect(bg, Paint()..color = Colors.black.withValues(alpha: 0.38));
    painter.paint(canvas, point);
  }

  void _drawStroke(Canvas canvas, _Stroke stroke) {
    if (stroke.points.isEmpty) return;
    final p0 = stroke.points.first;
    final screenWidth = (toScreen(p0 + Offset(stroke.width, 0)) - toScreen(p0))
        .distance
        .clamp(1.0, 80.0);
    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = screenWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final first = toScreen(stroke.points.first);
    if (stroke.points.length == 1) {
      canvas.drawCircle(first, paint.strokeWidth / 2, paint);
      return;
    }
    final path = Path()..moveTo(first.dx, first.dy);
    for (final point in stroke.points.skip(1)) {
      final screen = toScreen(point);
      path.lineTo(screen.dx, screen.dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ImageEditPainter oldDelegate) {
    return true;
  }
}

class _Stroke {
  _Stroke({
    required this.tool,
    required this.color,
    required this.width,
    required this.points,
  });

  final _EditTool tool;
  final Color color;
  final double width;
  final List<Offset> points;
}

class _TextLabel {
  _TextLabel({required this.text, required this.position, required this.size});

  final String text;
  final Offset position;
  final double size;
}

@immutable
@visibleForTesting
class ImageEditResolvedCrop {
  const ImageEditResolvedCrop({
    required this.sourceX,
    required this.sourceY,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.rotatedX,
    required this.rotatedY,
    required this.rotatedWidth,
    required this.rotatedHeight,
    required this.rotatedCanvasWidth,
    required this.rotatedCanvasHeight,
  });

  final int sourceX;
  final int sourceY;
  final int sourceWidth;
  final int sourceHeight;
  final int rotatedX;
  final int rotatedY;
  final int rotatedWidth;
  final int rotatedHeight;
  final int rotatedCanvasWidth;
  final int rotatedCanvasHeight;
}

/// Converts a normalized crop in the user-visible, rotated coordinate space
/// back to an axis-aligned crop in the orientation-baked source image.
@visibleForTesting
ImageEditResolvedCrop imageEditResolveSourceCrop({
  required int sourceWidth,
  required int sourceHeight,
  required int rotationTurns,
  required double left,
  required double top,
  required double width,
  required double height,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0) {
    throw const _ImageEditLimitException('invalid source dimensions');
  }
  final turns = rotationTurns % 4;
  final rotatedCanvasWidth = turns.isOdd ? sourceHeight : sourceWidth;
  final rotatedCanvasHeight = turns.isOdd ? sourceWidth : sourceHeight;
  final safeLeft = left.clamp(0.0, 1.0).toDouble();
  final safeTop = top.clamp(0.0, 1.0).toDouble();
  final safeRight = (left + width).clamp(safeLeft, 1.0).toDouble();
  final safeBottom = (top + height).clamp(safeTop, 1.0).toDouble();
  final rotatedX = (safeLeft * rotatedCanvasWidth)
      .round()
      .clamp(0, rotatedCanvasWidth - 1)
      .toInt();
  final rotatedY = (safeTop * rotatedCanvasHeight)
      .round()
      .clamp(0, rotatedCanvasHeight - 1)
      .toInt();
  var rotatedWidth = math.max(
    1,
    ((safeRight - safeLeft) * rotatedCanvasWidth).round(),
  );
  var rotatedHeight = math.max(
    1,
    ((safeBottom - safeTop) * rotatedCanvasHeight).round(),
  );
  rotatedWidth = math.min(rotatedWidth, rotatedCanvasWidth - rotatedX);
  rotatedHeight = math.min(rotatedHeight, rotatedCanvasHeight - rotatedY);

  late final int sourceX;
  late final int sourceY;
  late final int sourceCropWidth;
  late final int sourceCropHeight;
  switch (turns) {
    case 0:
      sourceX = rotatedX;
      sourceY = rotatedY;
      sourceCropWidth = rotatedWidth;
      sourceCropHeight = rotatedHeight;
    case 1:
      sourceX = rotatedY;
      sourceY = sourceHeight - rotatedX - rotatedWidth;
      sourceCropWidth = rotatedHeight;
      sourceCropHeight = rotatedWidth;
    case 2:
      sourceX = sourceWidth - rotatedX - rotatedWidth;
      sourceY = sourceHeight - rotatedY - rotatedHeight;
      sourceCropWidth = rotatedWidth;
      sourceCropHeight = rotatedHeight;
    case 3:
      sourceX = sourceWidth - rotatedY - rotatedHeight;
      sourceY = rotatedX;
      sourceCropWidth = rotatedHeight;
      sourceCropHeight = rotatedWidth;
    default:
      throw StateError('unreachable rotation');
  }
  return ImageEditResolvedCrop(
    sourceX: sourceX.clamp(0, sourceWidth - 1),
    sourceY: sourceY.clamp(0, sourceHeight - 1),
    sourceWidth: sourceCropWidth.clamp(1, sourceWidth - sourceX),
    sourceHeight: sourceCropHeight.clamp(1, sourceHeight - sourceY),
    rotatedX: rotatedX,
    rotatedY: rotatedY,
    rotatedWidth: rotatedWidth,
    rotatedHeight: rotatedHeight,
    rotatedCanvasWidth: rotatedCanvasWidth,
    rotatedCanvasHeight: rotatedCanvasHeight,
  );
}

class _NormalizedRect {
  const _NormalizedRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  factory _NormalizedRect.fromRect(Rect rect, Size size) {
    return _NormalizedRect(
      left: (rect.left / size.width).clamp(0.0, 1.0),
      top: (rect.top / size.height).clamp(0.0, 1.0),
      width: (rect.width / size.width).clamp(0.0, 1.0),
      height: (rect.height / size.height).clamp(0.0, 1.0),
    );
  }

  final double left;
  final double top;
  final double width;
  final double height;
}

class _ExportStroke {
  const _ExportStroke({
    required this.argb,
    required this.width,
    required this.points,
  });

  factory _ExportStroke.fromStroke(_Stroke stroke, Size editSize) {
    return _ExportStroke(
      argb: stroke.color.toARGB32(),
      width: (stroke.width / editSize.width).clamp(0.0, 1.0),
      points: [
        for (final point in stroke.points) ...[
          (point.dx / editSize.width).clamp(0.0, 1.0),
          (point.dy / editSize.height).clamp(0.0, 1.0),
        ],
      ],
    );
  }

  final int argb;
  final double width;
  final List<double> points;
}

class _ExportTextOverlay {
  const _ExportTextOverlay({
    required this.png,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final Uint8List png;
  final double left;
  final double top;
  final double width;
  final double height;
}

class _ImageEditExportRequest {
  const _ImageEditExportRequest({
    required this.sourcePath,
    required this.outputPath,
    required this.rotationTurns,
    required this.crop,
    required this.strokes,
    required this.textOverlays,
    required this.png,
  });

  final String sourcePath;
  final String outputPath;
  final int rotationTurns;
  final _NormalizedRect crop;
  final List<_ExportStroke> strokes;
  final List<_ExportTextOverlay> textOverlays;
  final bool png;
}

class _RgbaJpegEncodeRequest {
  const _RgbaJpegEncodeRequest({
    required this.rgba,
    required this.width,
    required this.height,
    required this.outputPath,
  });

  final TransferableTypedData rgba;
  final int width;
  final int height;
  final String outputPath;
}

/// `package:image` owns large Dart typed-data allocations but has no dispose
/// API.  Exporting a crop/rotation otherwise leaves each intermediate raster
/// reachable until the worker isolate next performs a major collection. Clear
/// the backing storage as soon as a replacement is ready, which keeps the
/// worker's peak bounded to the source plus the one operation currently in
/// progress rather than every intermediate in the edit pipeline.
void _releaseRaster(img.Image? image) {
  if (image == null) return;
  image.data = null;
  image.extraChannels?.clear();
  image.frames.clear();
}

(int, int)? _decodeImageDimensions(String path) {
  final decoded = img.decodeImage(File(path).readAsBytesSync(), frame: 0);
  if (decoded == null) return null;
  try {
    return (decoded.width, decoded.height);
  } finally {
    _releaseRaster(decoded);
  }
}

Future<String> _exportImageInWorker(_ImageEditExportRequest request) async {
  img.Image? decoded = await img.decodeImageFile(request.sourcePath, frame: 0);
  if (decoded == null) throw const _ImageEditUnsupportedFormat();
  img.Image? working;
  try {
    final decodedPixels = decoded.width * decoded.height;
    if (decoded.width <= 0 ||
        decoded.height <= 0 ||
        decoded.width > _maxSourceDimension ||
        decoded.height > _maxSourceDimension ||
        decodedPixels > _maxSourcePixels) {
      throw const _ImageEditLimitException('image dimensions are too large');
    }
    final resolved = imageEditResolveSourceCrop(
      sourceWidth: decoded.width,
      sourceHeight: decoded.height,
      rotationTurns: request.rotationTurns,
      left: request.crop.left,
      top: request.crop.top,
      width: request.crop.width,
      height: request.crop.height,
    );
    final isFullSource =
        resolved.sourceX == 0 &&
        resolved.sourceY == 0 &&
        resolved.sourceWidth == decoded.width &&
        resolved.sourceHeight == decoded.height;
    working = isFullSource
        ? decoded
        : img.copyCrop(
            decoded,
            x: resolved.sourceX,
            y: resolved.sourceY,
            width: resolved.sourceWidth,
            height: resolved.sourceHeight,
          );
    if (!identical(working, decoded)) _releaseRaster(decoded);
    decoded = null;

    final turns = request.rotationTurns % 4;
    if (turns != 0) {
      final rotated = img.copyRotate(working, angle: turns * 90);
      _releaseRaster(working);
      working = rotated;
    }
    if (working.width != resolved.rotatedWidth ||
        working.height != resolved.rotatedHeight) {
      throw StateError(
        'rotated crop mismatch: ${working.width}x${working.height} '
        '!= ${resolved.rotatedWidth}x${resolved.rotatedHeight}',
      );
    }

    if (request.strokes.isNotEmpty || request.textOverlays.isNotEmpty) {
      if (working.hasPalette || working.numChannels != 4) {
        final rgba = working.convert(numChannels: 4, noAnimation: true);
        if (!identical(rgba, working)) _releaseRaster(working);
        working = rgba;
      }
      for (final stroke in request.strokes) {
        _drawExportStroke(working, stroke, resolved);
      }
      for (final text in request.textOverlays) {
        img.Image? overlay;
        try {
          overlay = img.decodePng(text.png);
          if (overlay == null ||
              overlay.width <= 0 ||
              overlay.height <= 0 ||
              overlay.width * overlay.height > _maxTextOverlayPixels) {
            throw const FormatException('invalid text overlay');
          }
          final dstX =
              (text.left * resolved.rotatedCanvasWidth).round() -
              resolved.rotatedX;
          final dstY =
              (text.top * resolved.rotatedCanvasHeight).round() -
              resolved.rotatedY;
          final dstW = math.max(
            1,
            (text.width * resolved.rotatedCanvasWidth).round(),
          );
          final dstH = math.max(
            1,
            (text.height * resolved.rotatedCanvasHeight).round(),
          );
          img.compositeImage(
            working,
            overlay,
            dstX: dstX,
            dstY: dstY,
            dstW: dstW,
            dstH: dstH,
          );
        } finally {
          _releaseRaster(overlay);
        }
      }
    }

    final encoded = request.png
        ? img.encodePng(working)
        : img.encodeJpg(working, quality: 90);
    await File(request.outputPath).writeAsBytes(encoded, flush: true);
    return request.outputPath;
  } finally {
    _releaseRaster(decoded);
    _releaseRaster(working);
  }
}

Future<String> _runImageEditExport(_ImageEditExportRequest request) {
  // A top-level closure cannot retain the editor State or its preview through
  // the isolate message.
  return Isolate.run(
    () => _exportImageInWorker(request),
    debugName: 'NavoImageEditExport',
  );
}

Future<String> _encodeRgbaJpegInWorker(_RgbaJpegEncodeRequest request) async {
  final rgba = request.rgba.materialize();
  final image = img.Image.fromBytes(
    width: request.width,
    height: request.height,
    bytes: rgba,
    order: img.ChannelOrder.rgba,
  );
  try {
    final encoded = img.encodeJpg(image, quality: 90);
    await File(request.outputPath).writeAsBytes(encoded, flush: true);
    return request.outputPath;
  } finally {
    _releaseRaster(image);
  }
}

Future<String> _runRgbaJpegEncode(_RgbaJpegEncodeRequest request) {
  return Isolate.run(
    () => _encodeRgbaJpegInWorker(request),
    debugName: 'NavoImageEditJpegEncode',
  );
}

@visibleForTesting
Future<String> imageEditExportBaseForTesting({
  required String sourcePath,
  required String outputPath,
  required int rotationTurns,
  required double cropLeft,
  required double cropTop,
  required double cropWidth,
  required double cropHeight,
  bool png = true,
}) {
  final request = _ImageEditExportRequest(
    sourcePath: sourcePath,
    outputPath: outputPath,
    rotationTurns: rotationTurns,
    crop: _NormalizedRect(
      left: cropLeft,
      top: cropTop,
      width: cropWidth,
      height: cropHeight,
    ),
    strokes: const [],
    textOverlays: const [],
    png: png,
  );
  return _runImageEditExport(request);
}

void _drawExportStroke(
  img.Image image,
  _ExportStroke stroke,
  ImageEditResolvedCrop crop,
) {
  if (stroke.points.length < 2) return;
  final argb = stroke.argb;
  final color = img.ColorRgba8(
    (argb >> 16) & 0xff,
    (argb >> 8) & 0xff,
    argb & 0xff,
    (argb >> 24) & 0xff,
  );
  final thickness = (stroke.width * crop.rotatedCanvasWidth)
      .round()
      .clamp(1, math.max(crop.rotatedCanvasWidth, crop.rotatedCanvasHeight))
      .toInt();
  final radius = math.max(1, thickness ~/ 2);
  int xAt(int index) =>
      (stroke.points[index] * crop.rotatedCanvasWidth).round() - crop.rotatedX;
  int yAt(int index) =>
      (stroke.points[index] * crop.rotatedCanvasHeight).round() - crop.rotatedY;
  var x = xAt(0);
  var y = yAt(1);
  img.fillCircle(
    image,
    x: x,
    y: y,
    radius: stroke.points.length == 2 ? thickness : radius,
    color: color,
  );
  for (var i = 2; i + 1 < stroke.points.length; i += 2) {
    final nextX = xAt(i);
    final nextY = yAt(i + 1);
    img.drawLine(
      image,
      x1: x,
      y1: y,
      x2: nextX,
      y2: nextY,
      color: color,
      thickness: thickness,
      antialias: true,
    );
    img.fillCircle(image, x: nextX, y: nextY, radius: radius, color: color);
    x = nextX;
    y = nextY;
  }
}

class _ImageEditLimitException implements Exception {
  const _ImageEditLimitException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _ImageEditCancelled implements Exception {
  const _ImageEditCancelled();
}

class _ImageEditUnsupportedFormat implements Exception {
  const _ImageEditUnsupportedFormat();
}
