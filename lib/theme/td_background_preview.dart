//
//  td_background_preview.dart
//
//  Renders a TDLib background (fill / wallpaper / pattern) for picker tiles
//  and apply-preview dialogs. Pattern + is_inverted needs fill tinted into the
//  pattern on a black base — a plain black PNG overlay reads as solid black.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import 'background_store.dart';
import 'pattern_tile_repository.dart';
import 'wallpaper_compositor.dart';
import 'wallpaper_gradient_codec.dart';
import 'wallpaper_image_codec.dart';
import 'wallpaper_motion_clock.dart';
import 'wallpaper_photo.dart';
import 'wallpaper_render_math.dart';
import 'wallpaper_render_policy.dart';

export 'wallpaper_compositor.dart' show WallpaperCompositorPainter;
export 'wallpaper_gradient_codec.dart' show FreeformGradientCodec;

class TdBackgroundPreview extends StatefulWidget {
  const TdBackgroundPreview({
    super.key,
    required this.background,
    this.borderRadius,
    this.fit = BoxFit.cover,

    /// Grid tiles: thumbnails / fills only — skip full pattern document + SVG.
    this.compact = false,
    this.intensity,
    this.isInverted,
    this.isMoving,
  });

  final TdBackground background;
  final BorderRadius? borderRadius;
  final BoxFit fit;
  final bool compact;

  /// Editor overrides; null keeps the background's own values.
  final int? intensity;
  final bool? isInverted;
  final bool? isMoving;

  @override
  State<TdBackgroundPreview> createState() => _TdBackgroundPreviewState();
}

class _TdBackgroundPreviewState extends State<TdBackgroundPreview> {
  late final int _accountSlot = TdClient.shared.activeSlot;

  /// Pattern mask (PNG / decoded from document). Prefer document over thumb.
  String? _patternRasterPath;

  /// Wallpaper photo path (thumbnail preferred).
  String? _photoPath;

  String? _patternSvg;
  bool _loading = true;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TdBackgroundPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.background.id != widget.background.id ||
        oldWidget.background.thumbnailFileId !=
            widget.background.thumbnailFileId ||
        oldWidget.background.documentFileId !=
            widget.background.documentFileId ||
        oldWidget.background.isPattern != widget.background.isPattern ||
        oldWidget.background.type != widget.background.type ||
        oldWidget.background.isBlurred != widget.background.isBlurred ||
        oldWidget.compact != widget.compact) {
      _load();
    }
  }

  Future<String?> _download(int? fileId) async {
    if (fileId == null || fileId <= 0) return null;
    // The preview has an explicit decode/error fallback. Avoid repeating a
    // synchronous filesystem check whenever its parent rebuilds.
    final cached = TdFileCenter.shared.peekCompletedPath(
      fileId,
      accountSlot: _accountSlot,
    );
    if (cached != null && cached.isNotEmpty) return cached;
    final existing = await TdFileCenter.shared.existingLocalPath(
      fileId,
      accountSlot: _accountSlot,
    );
    if (existing != null && existing.isNotEmpty) return existing;
    final path = await TdFileCenter.shared.path(
      fileId,
      accountSlot: _accountSlot,
    );
    return path == null || path.isEmpty ? null : path;
  }

  Future<void> _load() async {
    final token = ++_token;
    final bg = widget.background;

    String? patternRaster;
    String? patternSvg;
    String? photo;

    if (bg.isPattern || bg.type == 'backgroundTypePattern') {
      // Document is the pattern mask (PNG or TGV). Thumbnail is often a
      // pre-composited dark preview that reads as a solid black mask in
      // light mode — never use it as the mask; show the fill + loading state
      // until the document is available instead (matches official Android,
      // which only ever renders the pattern document).
      final docPath = await _download(bg.documentFileId);
      if (token != _token) return;
      if (docPath != null) {
        patternSvg = await BackgroundPatternCodec.tryDecodeSvg(docPath);
        if (token != _token) return;
        if (patternSvg == null && await _looksLikeRaster(docPath)) {
          patternRaster = docPath;
        }
      }
    } else {
      // Prefer the full document for previews so photos are not upscaled
      // thumbnails; grid tiles stay on the cheap thumbnail.
      String? photoSource;
      if (!widget.compact) {
        photoSource = await _download(bg.documentFileId);
        if (token != _token) return;
      }
      photoSource ??= await _download(bg.thumbnailFileId);
      if (token != _token) return;
      if (photoSource != null && await _looksLikeRaster(photoSource)) {
        if (bg.isBlurred) {
          final prepared = await WallpaperImageCodec.preparePhoto(
            sourcePath: photoSource,
            blur: true,
          );
          if (token != _token) return;
          if (prepared.isNotEmpty && await File(prepared).exists()) {
            photo = prepared;
          } else {
            photo = photoSource;
          }
        } else {
          photo = photoSource;
        }
      }
    }

    if (!mounted || token != _token) return;
    setState(() {
      _patternRasterPath = patternRaster;
      _patternSvg = patternSvg;
      _photoPath = photo;
      _loading = false;
    });
  }

  static Future<bool> _looksLikeRaster(String path) async {
    RandomAccessFile? raf;
    try {
      raf = await File(path).open();
      final header = await raf.read(16);
      if (header.length < 4) return false;
      if (header[0] == 0x89 &&
          header[1] == 0x50 &&
          header[2] == 0x4E &&
          header[3] == 0x47) {
        return true;
      }
      if (header[0] == 0xFF && header[1] == 0xD8) return true;
      if (header[0] == 0x47 && header[1] == 0x49 && header[2] == 0x46) {
        return true;
      }
      if (header.length >= 12 &&
          header[0] == 0x52 &&
          header[1] == 0x49 &&
          header[2] == 0x46 &&
          header[3] == 0x46 &&
          header[8] == 0x57 &&
          header[9] == 0x45 &&
          header[10] == 0x42 &&
          header[11] == 0x50) {
        return true;
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      await raf?.close();
    }
  }

  bool get _hasPatternAsset =>
      (_patternSvg != null && _patternSvg!.isNotEmpty) ||
      _patternRasterPath != null;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bg = widget.background;
        final brightness = Theme.of(context).brightness;
        final fills = BackgroundPatternCodec.toColors(bg.fills);
        final inverted = widget.isInverted ?? bg.isInverted;
        final intensity = widget.intensity ?? bg.intensity;
        final isMoving = widget.isMoving ?? bg.isMoving;
        final Widget child;
        if (bg.type == 'backgroundTypeFill') {
          child = BackgroundPatternCodec.fillBox(
            fills: fills,
            inverted: false,
            brightness: brightness,
            compact: widget.compact,
            rotationAngle: bg.rotationAngle,
          );
        } else if (bg.isPattern || bg.type == 'backgroundTypePattern') {
          child = _patternStack(
            fills: fills,
            // Only use inverted (black base) when the pattern mask is
            // available; otherwise the tile would be a solid black void.
            inverted: inverted && _hasPatternAsset,
            intensity: intensity,
            brightness: brightness,
            rotationAngle: bg.rotationAngle,
            isMoving: isMoving,
            compact: widget.compact,
            targetSize: constraints.biggest,
          );
        } else {
          child = _wallpaperOrFallback(fills: fills, brightness: brightness);
        }

        final radius = widget.borderRadius;
        return RepaintBoundary(
          child: radius == null
              ? child
              : ClipRRect(borderRadius: radius, child: child),
        );
      },
    );
  }

  Widget _wallpaperOrFallback({
    required List<Color> fills,
    required Brightness brightness,
  }) {
    final path = _photoPath;
    // _load only publishes a validated path. Let Image.file's errorBuilder
    // handle exceptional external deletion without statting on every rebuild.
    if (path != null) {
      return WallpaperPhoto(
        path: path,
        fit: widget.fit,
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null
            ? child
            : BackgroundPatternCodec.fillBox(
                fills: fills,
                inverted: false,
                brightness: brightness,
                compact: widget.compact,
                rotationAngle: widget.background.rotationAngle,
              ),
        errorBuilder: (_, _, _) => BackgroundPatternCodec.fillBox(
          fills: fills,
          inverted: false,
          brightness: brightness,
          compact: widget.compact,
          rotationAngle: widget.background.rotationAngle,
        ),
      );
    }
    if (_loading) {
      return ColoredBox(
        color: brightness == Brightness.dark
            ? const Color(0xFF2C2C2E)
            : const Color(0xFFE8EEF5),
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          ),
        ),
      );
    }
    return BackgroundPatternCodec.fillBox(
      fills: fills,
      inverted: false,
      brightness: brightness,
      compact: widget.compact,
      rotationAngle: widget.background.rotationAngle,
    );
  }

  Widget _patternStack({
    required List<Color> fills,
    required bool inverted,
    required int intensity,
    required Brightness brightness,
    int rotationAngle = 0,
    bool isMoving = false,
    bool compact = false,
    Size? targetSize,
  }) {
    // No mask yet: show fills (never a black void while loading / on failure).
    if (!_hasPatternAsset) {
      if (_loading) {
        return Stack(
          fit: StackFit.expand,
          children: [
            BackgroundPatternCodec.fillBox(
              fills: fills,
              inverted: false,
              brightness: brightness,
              rotationAngle: rotationAngle,
            ),
            const Center(
              child: RepaintBoundary(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
              ),
            ),
          ],
        );
      }
      return BackgroundPatternCodec.fillBox(
        fills: fills,
        inverted: false,
        brightness: brightness,
        rotationAngle: rotationAngle,
      );
    }

    return TelegramPatternWallpaper(
      fills: fills,
      inverted: inverted,
      intensity: intensity,
      brightness: brightness,
      svg: _patternSvg,
      rasterPath: _patternRasterPath,
      rotationAngle: rotationAngle,
      isMoving: isMoving,
      compact: compact,
      targetSize: targetSize,
    );
  }
}

/// Composites fill + SoftLight pattern on one canvas (Stack SoftLight siblings
/// do not blend with the gradient underneath).
class TelegramPatternWallpaper extends StatefulWidget {
  const TelegramPatternWallpaper({
    super.key,
    required this.fills,
    required this.inverted,
    required this.intensity,
    required this.brightness,
    this.svg,
    this.rasterPath,
    this.rotationAngle = 0,
    this.compact = false,
    this.isMoving = false,
    this.targetSize,
  });

  final List<Color> fills;
  final bool inverted;
  final int intensity;
  final Brightness brightness;
  final String? svg;
  final String? rasterPath;
  final int rotationAngle;
  final bool compact;

  /// Official `is_moving`: animate the freeform gradient phase continuously.
  final bool isMoving;

  /// Render area size in logical px; drives the desktop-tiled pattern decode
  /// size (null falls back to the legacy 512 cap).
  final Size? targetSize;

  @override
  State<TelegramPatternWallpaper> createState() =>
      _TelegramPatternWallpaperState();
}

class _TelegramPatternWallpaperState extends State<TelegramPatternWallpaper>
    with WidgetsBindingObserver {
  ui.Image? _fillImage;
  PatternTileLease? _tileLease;
  ui.Image? get _tileImage => _tileLease?.image;
  int _token = 0;
  late final WallpaperMotionLease _motionLease;
  bool _generating = false;
  bool _pendingFillRegen = false;
  String? _lastFillFrame;
  bool _reduceMotion = false;
  bool _routeActive = true;
  double _dpr = 1.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Keep one ticker for the entire State lifetime. `isMoving` and reduced
    // motion can toggle repeatedly while the appearance preview remains
    // mounted; SingleTickerProviderStateMixin permits one ticker in total,
    // not one ticker at a time.
    _motionLease = WallpaperMotionClock.shared.acquire(
      () => unawaited(_generateFill()),
    );
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final wasActive = _routeActive;
    _routeActive = TickerMode.valuesOf(context).enabled;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final dprChanged = _dpr != dpr;
    _dpr = dpr;
    if (!_routeActive) {
      // A retained navigation branch is not a visible owner of this texture.
      // Invalidate pending decodes and release after the old painter's frame.
      _token++;
      final previous = _tileLease;
      _tileLease = null;
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.release());
      }
    } else if (!wasActive || dprChanged) {
      unawaited(_load());
    }
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant TelegramPatternWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    final assetsChanged =
        oldWidget.svg != widget.svg ||
        oldWidget.rasterPath != widget.rasterPath ||
        oldWidget.compact != widget.compact ||
        WallpaperRenderPolicy.decodeEdge(
              oldWidget.targetSize?.width ?? 512,
              oldWidget.targetSize?.height ?? 512,
              _dpr,
              preview: oldWidget.compact,
            ) !=
            WallpaperRenderPolicy.decodeEdge(
              widget.targetSize?.width ?? 512,
              widget.targetSize?.height ?? 512,
              _dpr,
              preview: widget.compact,
            );
    final fillChanged =
        !listEquals(oldWidget.fills, widget.fills) ||
        oldWidget.isMoving != widget.isMoving;
    if (assetsChanged) {
      _load();
    }
    if (fillChanged && !assetsChanged) {
      _generateFill();
    }
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncMotion();

  void _syncMotion() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        _routeActive &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    _motionLease.setActive(
      active && widget.isMoving && !widget.compact && !_reduceMotion,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motionLease.dispose();
    _fillImage?.dispose();
    _tileLease?.release();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_routeActive) return;
    final token = ++_token;
    final target = widget.targetSize;
    final tileEdge = WallpaperRenderPolicy.decodeEdge(
      target?.width ?? 512,
      target?.height ?? 512,
      _dpr,
      preview: widget.compact,
    );
    final svg = widget.svg;
    final rasterPath = widget.rasterPath;
    final source = svg != null && svg.isNotEmpty
        ? 'svg:$svg'
        : rasterPath != null && rasterPath.isNotEmpty
        ? 'file:$rasterPath'
        : null;
    final lease = source == null
        ? null
        : await PatternTileRepository.shared.acquire(
            source: source,
            edge: tileEdge,
            decode: () async {
              if (svg != null && svg.isNotEmpty) {
                return BackgroundPatternCodec.rasterizeSvg(
                  svg,
                  maxEdge: tileEdge.toDouble(),
                );
              }
              final path = rasterPath;
              if (path == null || path.isEmpty || !await File(path).exists()) {
                return null;
              }
              return decodePatternRaster(path, tileEdge);
            },
          );
    if (!mounted || token != _token) {
      lease?.release();
      return;
    }
    final previous = _tileLease;
    setState(() => _tileLease = lease);
    // A previous painter can still be referenced during this frame.
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.release());
    }
    await _generateFill();
  }

  Future<void> _generateFill() async {
    if (!mounted || !_routeActive) return;
    if (_generating) {
      _pendingFillRegen = true;
      return;
    }
    if (widget.fills.length < 3) {
      final previous = _fillImage;
      if (mounted && previous != null) {
        setState(() => _fillImage = null);
        _disposeAfterFrame(previous);
      }
      return;
    }
    _generating = true;
    final token = _token;
    final motion = widget.isMoving && !widget.compact && !_reduceMotion;
    final frame = motion
        ? WallpaperMotionClock.shared.frame
        : (phase: 0, progress: 1.0);
    final frameKey = FreeformGradientCodec.frameIdentity(
      colors: widget.fills,
      width: FreeformGradientCodec.freeformWidth,
      height: FreeformGradientCodec.freeformHeight,
      phase: frame.phase,
      progress: frame.progress,
    );
    if (_fillImage != null && frameKey == _lastFillFrame) {
      _generating = false;
      return;
    }
    final image = await FreeformGradientCodec.render(
      colors: widget.fills,
      phase: frame.phase,
      progress: frame.progress,
      width: FreeformGradientCodec.freeformWidth,
      height: FreeformGradientCodec.freeformHeight,
    );
    _generating = false;
    if (_pendingFillRegen) {
      _pendingFillRegen = false;
      image?.dispose();
      if (mounted && _routeActive) unawaited(_generateFill());
      return;
    }
    if (!mounted || token != _token) {
      image?.dispose();
      return;
    }
    // Keep painting the previous frame if generation was cancelled by memory
    // pressure or decoding failed. Replacing it with null causes the brief
    // blurred/flat flash users saw while switching dynamic wallpapers.
    if (image == null) return;
    _lastFillFrame = frameKey;
    final previous = _fillImage;
    setState(() => _fillImage = image);
    if (previous != null) _disposeAfterFrame(previous);
  }

  void _disposeAfterFrame(ui.Image image) {
    WidgetsBinding.instance.addPostFrameCallback((_) => image.dispose());
  }

  @override
  Widget build(BuildContext context) {
    // Fallback while assets load: fills only (never black void without mask).
    if (_tileImage == null &&
        (widget.svg != null || widget.rasterPath != null)) {
      return BackgroundPatternCodec.fillBox(
        fills: widget.fills,
        inverted: false,
        brightness: widget.brightness,
        compact: widget.compact,
        rotationAngle: widget.rotationAngle,
      );
    }
    return CustomPaint(
      painter: WallpaperCompositorPainter(
        fills: widget.fills,
        inverted: widget.inverted,
        intensity: widget.intensity,
        brightness: widget.brightness,
        fillImage: _fillImage,
        tileImage: _tileImage,
        rotationAngle: widget.rotationAngle,
        tiledPattern: !widget.compact,
      ),
      child: const SizedBox.expand(),
    );
  }
}

abstract final class BackgroundPatternCodec {
  static List<Color> toColors(List<int> fills) => [
    for (final f in fills) Color(0xFF000000 | (f & 0xFFFFFF)),
  ];

  static Widget fillBox({
    required List<Color> fills,
    required bool inverted,
    required Brightness brightness,
    bool compact = false,
    int rotationAngle = 0,
  }) {
    // Official: inverted (negative intensity) only renders as a black base in
    // dark mode; light themes flip it to the positive rendering.
    if (inverted && brightness == Brightness.dark) {
      return const ColoredBox(color: Colors.black);
    }
    if (fills.isEmpty) {
      return ColoredBox(
        color: brightness == Brightness.dark
            ? const Color(0xFF1C1C1E)
            : const Color(0xFFE8EEF5),
      );
    }
    if (fills.length == 1) {
      return ColoredBox(color: fills.first);
    }
    if (fills.length >= 3) {
      // Official freeform gradient (soft multi-point blobs), not linear.
      return FreeformGradientFill(colors: fills);
    }
    final ends = _gradientEndsForRotation(rotationAngle);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: ends.$1, end: ends.$2, colors: fills),
      ),
      child: const SizedBox.expand(),
    );
  }

  /// Official two-color gradient: 0° is top→bottom, clockwise in degrees.
  static (Alignment, Alignment) _gradientEndsForRotation(int degrees) =>
      wallpaperGradientEnds(degrees);

  /// Rasterizes the pattern directly into the image owned by the tile lease.
  static Future<ui.Image?> rasterizeSvg(
    String svg, {
    double maxEdge = 512,
  }) async {
    ui.Picture? svgPicture;
    ui.Picture? tilePicture;
    try {
      final pictureInfo = await vg.loadPicture(SvgStringLoader(svg), null);
      svgPicture = pictureInfo.picture;
      final size = pictureInfo.size;
      if (size.width <= 0 || size.height <= 0) return null;

      final scale = math.min(1.0, maxEdge / size.longestSide);
      final width = math.max(1, (size.width * scale).round());
      final height = math.max(1, (size.height * scale).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(width / size.width, height / size.height);
      canvas.drawPicture(svgPicture);
      tilePicture = recorder.endRecording();
      return await tilePicture.toImage(width, height);
    } catch (_) {
      return null;
    } finally {
      tilePicture?.dispose();
      svgPicture?.dispose();
    }
  }

  /// TGV = gzip-compressed SVG subset used by Telegram pattern wallpapers.
  static Future<String?> tryDecodeSvg(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      if (bytes.isEmpty) return null;
      return await compute(decodeSvgText, bytes);
    } catch (_) {
      return null;
    }
  }

  /// Decodes raw TGV/SVG bytes (gzip-compressed or plain) into inlined SVG
  /// text, applying [inlineSvgStyleClasses] so stroke-based designs render.
  static String? decodeSvgText(Uint8List bytes) {
    try {
      if (bytes.isEmpty) return null;
      String text;
      if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
        text = String.fromCharCodes(GZipDecoder().decodeBytes(bytes));
      } else {
        text = String.fromCharCodes(bytes);
      }
      if (text.contains('<svg') || text.contains('<SVG')) {
        return inlineSvgStyleClasses(text);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// vector_graphics / flutter_svg ignores `<style>` CSS class rules, so
  /// stroke-based pattern SVGs (Illustrator `.stN` line art, e.g. the animal
  /// wallpapers) render as solid black fills. Inline each class's declarations
  /// as a `style` attribute on the elements that reference it; original inline
  /// `style` attributes keep precedence (later declarations win in CSS).
  @visibleForTesting
  static String inlineSvgStyleClasses(String svg) {
    final styleRe = RegExp(r'<style[^>]*>(.*?)</style>', dotAll: true);
    final classRe = RegExp(r'\.([A-Za-z_][A-Za-z0-9_-]*)\s*\{([^}]*)\}');
    final classStyles = <String, String>{};
    for (final m in styleRe.allMatches(svg)) {
      for (final cm in classRe.allMatches(m.group(1)!)) {
        final decl = cm.group(2)!.trim();
        if (decl.isNotEmpty) classStyles[cm.group(1)!] = decl;
      }
    }
    if (classStyles.isEmpty) return svg;

    final classAttrRe = RegExp(r'\bclass="([^"]*)"');
    final tagRe = RegExp(r'<([a-zA-Z][a-zA-Z0-9]*)\b([^>]*)>');
    return svg.replaceAllMapped(tagRe, (m) {
      var attrs = m.group(2)!;
      final cm = classAttrRe.firstMatch(attrs);
      if (cm == null) return m.group(0)!;
      final decls = <String>[
        for (final c
            in cm.group(1)!.split(RegExp(r'\s+')).where((c) => c.isNotEmpty))
          if (classStyles[c] != null) classStyles[c]!,
      ];
      if (decls.isEmpty) return m.group(0)!;
      attrs = attrs.replaceAll(classAttrRe, '');
      var trailingSlash = '';
      if (attrs.endsWith('/')) {
        trailingSlash = '/';
        attrs = attrs.substring(0, attrs.length - 1);
      }
      final existing = RegExp(r'\s*style="([^"]*)"').firstMatch(attrs);
      var merged = decls.join(';');
      if (existing != null) {
        merged = '$merged;${existing.group(1)}';
        attrs = attrs.replaceAll(existing.group(0)!, '');
      }
      attrs = attrs.trimLeft();
      final newAttrs = attrs.isEmpty
          ? ' style="$merged"'
          : ' $attrs style="$merged"';
      return '<${m.group(1)}$newAttrs$trailingSlash>';
    });
  }
}

/// Soft multi-point freeform gradient matching Telegram's `Utilities.generateGradient`.
class FreeformGradientFill extends StatefulWidget {
  const FreeformGradientFill({
    super.key,
    required this.colors,
    this.phase = 0,
    this.progress = 1,
    this.width = WallpaperRenderPolicy.gradientWidth,
    this.height = WallpaperRenderPolicy.gradientHeight,
    this.isMoving = false,
  });

  final List<Color> colors;
  final int phase;

  /// Interpolation from the next phase's positions to [phase]'s positions
  /// (official `generateGradient(bitmap, phase, progress, colors)`).
  final double progress;
  final int width;
  final int height;

  /// Official `is_moving`: animate the freeform gradient phase continuously
  /// (same 8s cycle as pattern wallpapers).
  final bool isMoving;

  @override
  State<FreeformGradientFill> createState() => _FreeformGradientFillState();
}

class _FreeformGradientFillState extends State<FreeformGradientFill>
    with WidgetsBindingObserver {
  ui.Image? _image;
  int _token = 0;
  late final WallpaperMotionLease _motionLease;
  bool _generating = false;
  bool _pendingRegen = false;
  String? _lastFillFrame;
  bool _reduceMotion = false;
  bool _routeActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _motionLease = WallpaperMotionClock.shared.acquire(
      () => unawaited(_generate()),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final motionChanged = _reduceMotion != reduceMotion;
    final wasActive = _routeActive;
    _reduceMotion = reduceMotion;
    _routeActive = TickerMode.valuesOf(context).enabled;
    if (!_routeActive) {
      _token++;
      _pendingRegen = false;
      final previous = _image;
      _image = null;
      _lastFillFrame = null;
      if (previous != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    } else if (!wasActive || _image == null || motionChanged) {
      unawaited(_generate());
    }
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant FreeformGradientFill oldWidget) {
    super.didUpdateWidget(oldWidget);
    final visualChanged =
        !listEquals(oldWidget.colors, widget.colors) ||
        oldWidget.phase != widget.phase ||
        oldWidget.progress != widget.progress ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height;
    if (visualChanged || oldWidget.isMoving != widget.isMoving) {
      _generate();
    }
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncMotion();

  void _syncMotion() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        _routeActive &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    _motionLease.setActive(active && widget.isMoving && !_reduceMotion);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motionLease.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    if (!mounted || !_routeActive) return;
    if (_generating) {
      // Visual change arrived while a frame is generating: re-run afterwards
      // (motion ticks are already skipped by `_onTick`).
      _pendingRegen = true;
      return;
    }
    _generating = true;
    final token = ++_token;
    final motion = widget.isMoving && !_reduceMotion;
    final frame = motion
        ? WallpaperMotionClock.shared.frame
        : (phase: widget.phase, progress: widget.progress);
    final frameKey = FreeformGradientCodec.frameIdentity(
      colors: widget.colors,
      width: widget.width,
      height: widget.height,
      phase: frame.phase,
      progress: frame.progress,
    );
    if (_image != null && frameKey == _lastFillFrame) {
      _generating = false;
      return;
    }
    final image = await FreeformGradientCodec.render(
      colors: widget.colors,
      phase: frame.phase,
      progress: frame.progress,
      width: widget.width,
      height: widget.height,
    );
    _generating = false;
    if (_pendingRegen) {
      _pendingRegen = false;
      image?.dispose();
      await _generate();
      return;
    }
    if (!mounted || token != _token) {
      image?.dispose();
      return;
    }
    // A failed/stale render must not clear a still-valid frame. Keeping the
    // previous clone until the replacement is ready also avoids transition
    // blur when the wallpaper or animation phase changes.
    if (image == null) return;
    _lastFillFrame = frameKey;
    final previous = _image;
    setState(() => _image = image);
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_routeActive) return const SizedBox.expand();
    final image = _image;
    if (image == null) {
      // Fast fallback while generating.
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: widget.colors,
            stops: [
              for (var i = 0; i < widget.colors.length; i++)
                i / (widget.colors.length - 1),
            ],
          ),
        ),
        child: const SizedBox.expand(),
      );
    }
    return RawImage(
      image: image,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      filterQuality: FilterQuality.low,
    );
  }
}
