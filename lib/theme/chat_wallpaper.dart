//
//  chat_wallpaper.dart
//
//  Chat wallpapers: the official default (gradient + default_pattern) sits
//  first, followed by the original hand-painted built-in gradients; TDLib and
//  local custom wallpapers render through the official compositor (soft-light
//  pattern blend, stack-blur photos, is_moving phase animation + tilt).
//

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../components/navo_feedback.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import 'app_theme.dart';
import 'background_store.dart';
import 'glass_surface_style.dart';
import 'td_background_preview.dart';
import 'theme_controller.dart';
import 'wallpaper_image_codec.dart';
import 'wallpaper_photo.dart';
import 'wallpaper_source.dart';
import 'wallpaper_tilt.dart';

class ChatWallpaper {
  const ChatWallpaper({
    required this.id,
    required this.labelKey,
    this.previewColors,
    this.lightColors,
    this.darkColors,
    this.patternAsset,
    this.paint,
  });

  final String id;
  final String labelKey;
  final List<Color>? previewColors;

  /// Data-driven built-ins (official default): light/dark palettes rendered
  /// through the shared freeform pipeline.
  final List<Color>? lightColors;
  final List<Color>? darkColors;

  /// Bundled TGV/SVG pattern mask rendered over the gradient (official
  /// default wallpaper uses `default_pattern`). Null = plain gradient.
  final String? patternAsset;

  /// Hand-painted built-ins: the original code-drawn gradient painters.
  final void Function(Canvas canvas, Size size, Brightness brightness)? paint;

  String label(BuildContext context) => labelKey.l10n(context);

  bool get isPaintBased => paint != null;

  List<Color> colorsFor(Brightness brightness) =>
      (brightness == Brightness.dark ? darkColors : lightColors) ??
      const <Color>[];
}

abstract final class ChatWallpapers {
  static const officialDefault = 'officialDefault';
  static const fusion = 'navoFusion';
  static const gradient = 'gradient';
  static const aurora = 'aurora';
  static const dusk = 'dusk';
  static const mist = 'mist';

  static const defaultId = officialDefault;

  static List<ChatWallpaper> get all => const [
    _officialDefault,
    _fusion,
    _gradient,
    _aurora,
    _dusk,
    _mist,
  ];

  static ChatWallpaper byId(String id) {
    for (final w in all) {
      if (w.id == id) return w;
    }
    return _officialDefault;
  }

  /// Official default wallpaper ("d" slug): freeform gradient palette #1 +
  /// the bundled `default_pattern` mask — also the first-install default.
  static const _officialDefault = ChatWallpaper(
    id: officialDefault,
    labelKey: AppStringKeys.wallpaperDefault,
    // Official default wallpaper ("d"): gradient palette #1 + default_pattern.
    patternAsset: 'assets/wallpapers/default_pattern.tgv',
    lightColors: [
      Color(0xFFDBDDBB),
      Color(0xFF6BA587),
      Color(0xFFD5D88D),
      Color(0xFF88B884),
    ],
    darkColors: [
      Color(0xFF1E3557),
      Color(0xFF151A36),
      Color(0xFF1C4352),
      Color(0xFF2A4541),
    ],
  );

  // An opt-in palette. Existing wallpaper ids and per-chat overrides remain valid.
  static const _fusion = ChatWallpaper(
    id: fusion,
    labelKey: AppStringKeys.wallpaperFusion,
    lightColors: [
      Color(0xFFB9DDED),
      Color(0xFFDCEBFF),
      Color(0xFFE4DAFF),
      Color(0xFFBBCFF6),
    ],
    darkColors: [
      Color(0xFF123444),
      Color(0xFF10243C),
      Color(0xFF302856),
      Color(0xFF17253E),
    ],
  );

  static const _gradient = ChatWallpaper(
    id: gradient,
    labelKey: AppStringKeys.wallpaperGradient,
    previewColors: [Color(0xFFB8D4FF), Color(0xFFE8D5FF), Color(0xFFFFD6E8)],
    paint: _paintGradient,
  );

  static const _aurora = ChatWallpaper(
    id: aurora,
    labelKey: AppStringKeys.wallpaperAurora,
    previewColors: [Color(0xFF6EE7B7), Color(0xFF3B82F6), Color(0xFFA78BFA)],
    paint: _paintAurora,
  );

  static const _dusk = ChatWallpaper(
    id: dusk,
    labelKey: AppStringKeys.wallpaperDusk,
    previewColors: [Color(0xFFFF8A65), Color(0xFF7E57C2), Color(0xFF1A237E)],
    paint: _paintDusk,
  );

  static const _mist = ChatWallpaper(
    id: mist,
    labelKey: AppStringKeys.wallpaperMist,
    previewColors: [Color(0xFFE8EEF5), Color(0xFFC5D5E8), Color(0xFF9BB0C9)],
    paint: _paintMist,
  );

  static void _paintGradient(Canvas canvas, Size size, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final rect = Offset.zero & size;
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(size.width, size.height),
        dark
            ? const [
                Color(0xFF1A1A2E),
                Color(0xFF16213E),
                Color(0xFF0F3460),
                Color(0xFF1A1A2E),
              ]
            : const [
                Color(0xFFD6E6FF),
                Color(0xFFE8D5FF),
                Color(0xFFFFD6E8),
                Color(0xFFD6F5FF),
              ],
        const [0.0, 0.35, 0.7, 1.0],
      );
    canvas.drawRect(rect, paint);
    _softOrbs(
      canvas,
      size,
      dark
          ? const [Color(0x6640A0FF), Color(0x55A78BFA), Color(0x44FF8FAB)]
          : const [Color(0x6680B8FF), Color(0x55C4A8FF), Color(0x55FFB0D0)],
    );
  }

  static void _paintAurora(Canvas canvas, Size size, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, size.height),
          Offset(size.width, 0),
          dark
              ? const [Color(0xFF0B1F1A), Color(0xFF0D2137), Color(0xFF1A1030)]
              : const [Color(0xFFE8FFF5), Color(0xFFE0F0FF), Color(0xFFF3E8FF)],
          const [0.0, 0.5, 1.0],
        ),
    );
    _softOrbs(
      canvas,
      size,
      dark
          ? const [Color(0x664ADE80), Color(0x553B82F6), Color(0x55A78BFA)]
          : const [Color(0x666EE7B7), Color(0x5560A5FA), Color(0x55C4B5FD)],
    );
  }

  static void _paintDusk(Canvas canvas, Size size, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, size.height),
          dark
              ? const [Color(0xFF2D1B4E), Color(0xFF1A1035), Color(0xFF0D0B1A)]
              : const [Color(0xFFFFE0CC), Color(0xFFE8D0F0), Color(0xFFC5D0F0)],
          const [0.0, 0.5, 1.0],
        ),
    );
    _softOrbs(
      canvas,
      size,
      dark
          ? const [Color(0x66FF8A65), Color(0x557E57C2), Color(0x443F51B5)]
          : const [Color(0x66FFAB91), Color(0x55B39DDB), Color(0x559FA8DA)],
    );
  }

  static void _paintMist(Canvas canvas, Size size, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, size.height),
          dark
              ? const [Color(0xFF14181E), Color(0xFF1C222A), Color(0xFF101418)]
              : const [Color(0xFFF0F4F8), Color(0xFFDCE6F0), Color(0xFFC8D6E4)],
          const [0.0, 0.5, 1.0],
        ),
    );
    _softOrbs(
      canvas,
      size,
      dark
          ? const [Color(0x4490A4AE), Color(0x33445566), Color(0x337890A0)]
          : const [Color(0x55FFFFFF), Color(0x449BB0C9), Color(0x33A8BDD0)],
    );
  }

  static void _softOrbs(Canvas canvas, Size size, List<Color> colors) {
    final rnd = math.Random(42);
    for (var i = 0; i < colors.length; i++) {
      final cx = size.width * (0.15 + rnd.nextDouble() * 0.7);
      final cy = size.height * (0.1 + rnd.nextDouble() * 0.8);
      final r = size.shortestSide * (0.28 + rnd.nextDouble() * 0.22);
      final paint = Paint()
        ..shader = ui.Gradient.radial(Offset(cx, cy), r, [
          colors[i],
          colors[i].withValues(alpha: 0),
        ]);
      canvas.drawCircle(Offset(cx, cy), r, paint);
    }
  }
}

/// Renders a built-in wallpaper: plain freeform gradient, or (for the official
/// default) the gradient with the bundled `default_pattern` mask composited
/// through the same pipeline as TDLib pattern wallpapers.
class BuiltinWallpaperFill extends StatefulWidget {
  const BuiltinWallpaperFill({
    super.key,
    required this.wallpaper,
    required this.brightness,
    this.isMoving = false,
    this.compact = false,
    this.targetSize,
    this.onReady,
  });

  final ChatWallpaper wallpaper;
  final Brightness brightness;
  final bool isMoving;
  final bool compact;
  final Size? targetSize;
  final ValueChanged<bool>? onReady;

  @override
  State<BuiltinWallpaperFill> createState() => _BuiltinWallpaperFillState();
}

class _BuiltinWallpaperFillState extends State<BuiltinWallpaperFill> {
  static final Map<String, String> _patternCache = {};
  static final Map<String, Future<String?>> _patternLoads = {};

  String? _patternSvg;

  @override
  void initState() {
    super.initState();
    if (widget.wallpaper.patternAsset == null) {
      widget.onReady?.call(true);
    } else {
      _loadPattern();
    }
  }

  @override
  void didUpdateWidget(covariant BuiltinWallpaperFill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaper.patternAsset != widget.wallpaper.patternAsset) {
      _patternSvg = null;
      _loadPattern();
    } else if (widget.wallpaper.patternAsset == null) {
      // Paint-based candidates can reuse this State during rapid wallpaper
      // switches. Emit readiness again so the stable host can promote the
      // concrete replacement instead of leaving it pending forever.
      widget.onReady?.call(true);
    } else if (_patternSvg != null) {
      // The decoded mask is reusable when only brightness/motion changed.
      widget.onReady?.call(true);
    }
  }

  Future<void> _loadPattern() async {
    final asset = widget.wallpaper.patternAsset;
    if (asset == null) {
      widget.onReady?.call(true);
      return;
    }
    final svg =
        _patternCache[asset] ??
        await _patternLoads.putIfAbsent(asset, () => _readPattern(asset));
    if (!mounted || widget.wallpaper.patternAsset != asset) return;
    setState(() => _patternSvg = svg);
    widget.onReady?.call(svg != null);
  }

  static Future<String?> _readPattern(String asset) async {
    try {
      final data = await rootBundle.load(asset);
      final svg = await compute(
        BackgroundPatternCodec.decodeSvgText,
        data.buffer.asUint8List(),
      );
      if (svg != null) _patternCache[asset] = svg;
      return svg;
    } catch (_) {
      return null;
    } finally {
      // Cache successful data, not a failed/completed owner's Future.
      final _ = _patternLoads.remove(asset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.wallpaper;
    if (w.isPaintBased) {
      return CustomPaint(
        painter: _BuiltinPaintPainter(w, widget.brightness),
        child: const SizedBox.expand(),
      );
    }
    final colors = w.colorsFor(widget.brightness);
    final svg = _patternSvg;
    if (w.patternAsset != null && svg != null) {
      return TelegramPatternWallpaper(
        fills: colors,
        inverted: false,
        intensity: 100,
        brightness: widget.brightness,
        svg: svg,
        isMoving: widget.isMoving,
        compact: widget.compact,
        targetSize: widget.targetSize,
      );
    }
    return FreeformGradientFill(colors: colors, isMoving: widget.isMoving);
  }
}

class _BuiltinPaintPainter extends CustomPainter {
  _BuiltinPaintPainter(this.wallpaper, this.brightness);

  final ChatWallpaper wallpaper;
  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    wallpaper.paint?.call(canvas, size, brightness);
  }

  @override
  bool shouldRepaint(covariant _BuiltinPaintPainter oldDelegate) {
    return oldDelegate.wallpaper.id != wallpaper.id ||
        oldDelegate.brightness != brightness;
  }
}

/// 嵌入在已铺满壁纸的容器（全局 Navigator 之下）时，子树内的
/// [ChatWallpaperLayer] 会跳过自己的 backdrop，避免重复绘制壁纸。
class EmbeddedWallpaperScope extends InheritedWidget {
  const EmbeddedWallpaperScope({
    super.key,
    required this.showWallpaper,
    this.managesConversationWallpaper = false,
    required super.child,
  });

  final bool showWallpaper;
  final bool managesConversationWallpaper;

  static EmbeddedWallpaperScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EmbeddedWallpaperScope>();

  @override
  bool updateShouldNotify(EmbeddedWallpaperScope oldWidget) =>
      showWallpaper != oldWidget.showWallpaper ||
      managesConversationWallpaper != oldWidget.managesConversationWallpaper;
}

/// Fills the available space with the selected wallpaper.
///
/// Reads [ThemeController] when available so custom / TDLib backgrounds
/// render; falls back to the built-in id when the controller is builtin.
class ChatWallpaperLayer extends StatelessWidget {
  const ChatWallpaperLayer({
    super.key,
    this.wallpaperId,
    this.conversationWallpaper,
    this.serverWallpaper,
    this.darkThemeDimming = 0,
    this.child,
    this.forceBackdrop = false,
  });

  /// Built-in wallpaper id override. Ignored when the active source is not
  /// [WallpaperSource.builtin].
  final String? wallpaperId;
  final ({String path, bool blur, bool isMoving})? conversationWallpaper;
  final TdBackground? serverWallpaper;
  final int darkThemeDimming;
  final Widget? child;

  /// 全局唯一壁纸层显式强制绘制（即使位于 EmbeddedWallpaperScope(false) 内）。
  final bool forceBackdrop;

  Widget _buildBackdrop({
    required ThemeController theme,
    required Brightness brightness,
    required WallpaperSource source,
    required String builtinId,
    required bool isMoving,
    required Size size,
    required ValueChanged<bool> onReady,
  }) {
    final server = serverWallpaper;
    if (server != null && (server.hasFill || server.hasImage)) {
      return _ImageOrFillWallpaper(
        path: '',
        fileId: server.documentFileId ?? 0,
        fillColors: server.fills,
        isPattern: server.isPattern,
        blur: server.isBlurred,
        intensity: server.intensity,
        isInverted: server.isInverted,
        brightness: brightness,
        rotationAngle: server.rotationAngle,
        isMoving: isMoving,
        size: size,
        onReady: onReady,
      );
    }
    final local = conversationWallpaper;
    if (local != null) {
      return _ImageOrFillWallpaper(
        path: local.path,
        fileId: 0,
        fillColors: const [],
        isPattern: false,
        blur: local.blur,
        intensity: 100,
        isInverted: false,
        brightness: brightness,
        isMoving: isMoving,
        size: size,
        onReady: onReady,
      );
    }
    switch (source) {
      case WallpaperSource.builtin:
        return BuiltinWallpaperFill(
          wallpaper: ChatWallpapers.byId(builtinId),
          brightness: brightness,
          isMoving: isMoving,
          targetSize: size,
          onReady: onReady,
        );
      case WallpaperSource.customLocal:
      case WallpaperSource.tdBackground:
        return _ImageOrFillWallpaper(
          path: theme.customWallpaperPath,
          fileId: theme.tdDocumentFileId,
          fillColors: theme.wallpaperFillColors,
          isPattern: theme.wallpaperIsPattern,
          blur: theme.wallpaperBlur,
          intensity: theme.wallpaperIntensity,
          isInverted: theme.wallpaperIsInverted,
          brightness: brightness,
          rotationAngle: theme.wallpaperRotationAngle,
          isMoving: isMoving,
          size: size,
          onReady: onReady,
        );
    }
  }

  Object _globalIdentity(ThemeController theme) =>
      switch (theme.wallpaperSource) {
        WallpaperSource.builtin => wallpaperId ?? theme.chatWallpaperId,
        WallpaperSource.customLocal || WallpaperSource.tdBackground => (
          theme.wallpaperSource,
          theme.customWallpaperPath,
          theme.tdDocumentFileId,
          theme.wallpaperFillColors.join(','),
          theme.wallpaperIsPattern,
          theme.wallpaperBlur,
          theme.wallpaperIntensity,
          theme.wallpaperIsInverted,
          theme.wallpaperRotationAngle,
        ),
      };

  @override
  Widget build(BuildContext context) {
    final embedded = EmbeddedWallpaperScope.maybeOf(context);
    final suppressBackdrop =
        !forceBackdrop &&
        !(embedded?.showWallpaper ?? true) &&
        ((embedded?.managesConversationWallpaper ?? false) ||
            (serverWallpaper == null && conversationWallpaper == null));
    if (suppressBackdrop) {
      // Keep the local backdrop key for descendants that request one. The
      // group itself does not capture the wallpaper or the transcript.
      return BackdropGroup(
        child: SizedBox.expand(child: child ?? const SizedBox.shrink()),
      );
    }
    final server = serverWallpaper;
    final local = conversationWallpaper;
    final usesServer = server != null && (server.hasFill || server.hasImage);
    final usesGlobal = !usesServer && local == null;
    final preferredMotion = server?.isMoving ?? local?.isMoving;
    // Observe only the active wallpaper. Global wallpaper changes must not
    // replace an already resolved conversation-specific backdrop.
    final selection = context.select<ThemeController, (Object?, bool)>(
      (theme) => (
        usesGlobal ? _globalIdentity(theme) : null,
        preferredMotion ?? theme.wallpaperIsMoving,
      ),
    );
    final theme = context.read<ThemeController>();
    final brightness = Theme.of(context).brightness;
    final isMoving = selection.$2;
    final Object? wallpaperIdentity = usesServer
        ? (
            server.id,
            server.documentFileId,
            server.fills.join(','),
            server.intensity,
            server.rotationAngle,
            server.isPattern,
            server.isBlurred,
            server.isInverted,
          )
        : local ?? selection.$1;
    final viewport = MediaQuery.sizeOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // 铺满窗口宽度即按全屏绘制并关闭裁剪：键盘弹出使 body 缩小时壁纸
        // 不被挤上去，键盘周围不再透出黑色背景。高度随键盘/底部栏变化，
        // 不参与判定；桌面分栏等层宽不足的布局自动保持默认行为。
        final fullBleed = constraints.biggest.width >= viewport.width - 0.5;
        final size = fullBleed ? viewport : constraints.biggest;
        final configKey = (
          wallpaperIdentity,
          isMoving,
          server != null && brightness == Brightness.dark
              ? darkThemeDimming
              : 0,
          brightness,
          size.width.round(),
          size.height.round(),
        );
        return _StableWallpaperHost(
          configKey: configKey,
          clipBehavior: fullBleed ? Clip.none : Clip.hardEdge,
          fallbackColor: brightness == Brightness.dark
              ? AppColors.dark.background
              : AppColors.light.background,
          child: child,
          backdropBuilder: (onReady) {
            Widget backdrop = _buildBackdrop(
              theme: theme,
              brightness: brightness,
              source: theme.wallpaperSource,
              builtinId: wallpaperId ?? theme.chatWallpaperId,
              isMoving: isMoving,
              size: size,
              onReady: onReady,
            );
            if (isMoving) {
              backdrop = _TiltParallax(
                active: true,
                updateMotion: true,
                child: backdrop,
              );
            }
            if (server != null &&
                brightness == Brightness.dark &&
                darkThemeDimming > 0) {
              backdrop = Stack(
                fit: StackFit.expand,
                children: [
                  backdrop,
                  IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(
                        alpha: darkThemeDimming.clamp(0, 100) / 100,
                      ),
                    ),
                  ),
                ],
              );
            }
            return backdrop;
          },
        );
      },
    );
  }
}

/// Keeps the last completed backdrop visible while a replacement wallpaper is
/// resolving. The pending tree is mounted offstage so file/SVG preparation can
/// continue without exposing its loading colour to the user.
class _StableWallpaperHost extends StatefulWidget {
  const _StableWallpaperHost({
    required this.configKey,
    required this.backdropBuilder,
    required this.child,
    required this.clipBehavior,
    required this.fallbackColor,
  });

  final Object configKey;
  final Widget Function(ValueChanged<bool> onReady) backdropBuilder;
  final Widget? child;
  final Clip clipBehavior;
  final Color fallbackColor;

  @override
  State<_StableWallpaperHost> createState() => _StableWallpaperHostState();
}

class _StableWallpaperHostState extends State<_StableWallpaperHost> {
  Widget? _active;
  Widget? _pending;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _active = widget.backdropBuilder(_onReadyInitial);
  }

  @override
  void didUpdateWidget(covariant _StableWallpaperHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.configKey == widget.configKey) return;
    final generation = ++_generation;
    late Widget candidate;
    candidate = widget.backdropBuilder((ready) {
      if (!mounted || generation != _generation) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || generation != _generation) return;
        // The callback belongs to one concrete candidate. A later config
        // update may have replaced _pending, so never promote/clear another
        // candidate (and never assign null to _active).
        if (!identical(_pending, candidate)) return;
        if (!ready) {
          setState(() => _pending = null);
          return;
        }
        setState(() {
          _active = candidate;
          _pending = null;
        });
      });
    });
    _pending = candidate;
    // Paint-based and otherwise synchronous candidates may not emit a
    // readiness callback until after mounting; keep the old backdrop until
    // then. If there is no old frame (first build), show the candidate.
    if (_active == null) {
      _active = _pending;
      _pending = null;
    }
  }

  void _onReadyInitial(bool ready) {
    if (!ready || !mounted) return;
    // The initial candidate is already visible; no state swap is necessary.
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
    final pending = _pending;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: widget.clipBehavior,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            // Record wallpaper pixels independently of the foreground. Media
            // frames and scroll offsets must not invalidate this layer.
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: widget.fallbackColor),
                ?active,
              ],
            ),
          ),
        ),
        if (pending != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                // Keep the candidate mounted and painted so ImageProvider
                // decoding can complete, without exposing it before ready.
                opacity: 0,
                alwaysIncludeSemantics: false,
                child: pending,
              ),
            ),
          ),
        if (widget.child case final foreground?)
          BackdropGroup(
            child: RepaintBoundary(child: SizedBox.expand(child: foreground)),
          ),
      ],
    );
  }
}

class _ImageOrFillWallpaper extends StatefulWidget {
  const _ImageOrFillWallpaper({
    required this.path,
    required this.fileId,
    required this.fillColors,
    required this.isPattern,
    required this.blur,
    required this.intensity,
    required this.isInverted,
    required this.brightness,
    this.rotationAngle = 0,
    this.isMoving = false,
    this.size,
    this.onReady,
  });

  final String path;
  final int fileId;
  final List<int> fillColors;
  final bool isPattern;
  final bool blur;
  final int intensity;
  final bool isInverted;
  final Brightness brightness;
  final int rotationAngle;
  final bool isMoving;
  final Size? size;
  final ValueChanged<bool>? onReady;

  @override
  State<_ImageOrFillWallpaper> createState() => _ImageOrFillWallpaperState();
}

class _ImageOrFillWallpaperState extends State<_ImageOrFillWallpaper> {
  late final int _accountSlot = TdClient.shared.activeSlot;
  late final int? _accountClientId = TdClient.shared.clientId(_accountSlot);
  String? _resolvedPath;
  String? _patternSvg;
  int _resolveToken = 0;
  bool _reportedReady = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _ImageOrFillWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    final resourceChanged =
        oldWidget.path != widget.path ||
        oldWidget.fileId != widget.fileId ||
        !listEquals(oldWidget.fillColors, widget.fillColors) ||
        oldWidget.isPattern != widget.isPattern ||
        oldWidget.isInverted != widget.isInverted ||
        oldWidget.intensity != widget.intensity ||
        oldWidget.blur != widget.blur ||
        oldWidget.rotationAngle != widget.rotationAngle;
    if (resourceChanged) {
      _resolve();
    } else if (_resolvedPath != null && !widget.isPattern) {
      // The host may reuse this State when only brightness/size/motion
      // changed. The existing decoded raster is already a valid candidate.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportReady(true, _resolveToken);
      });
    } else if (_patternSvg != null || widget.fillColors.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reportReady(true, _resolveToken);
      });
    }
  }

  Future<void> _resolve() async {
    final token = ++_resolveToken;
    _reportedReady = false;
    // 同一壁纸跨聊天复用解析结果：避免每次进入聊天都重复
    // TdFileCenter.path 查询 / SVG 解码 / 模糊预处理。
    final cacheKey =
        '$_accountSlot|$_accountClientId|${widget.fileId}|${widget.path}|${widget.isPattern}|${widget.blur}';
    final cached = _WallpaperResolveCache.get(cacheKey);
    if (cached != null) {
      if (!mounted) return;
      setState(() {
        _resolvedPath = cached.path;
        _patternSvg = cached.svg;
      });
      _reportResolvedNonRasterReady(
        path: cached.path,
        svg: cached.svg,
        token: token,
      );
      return;
    }
    var path = widget.path;
    String? svg;

    if (widget.isPattern) {
      // Always prefer the document file (PNG/TGV mask), not a composited thumb.
      if (widget.fileId > 0) {
        final downloaded = await TdFileCenter.shared.path(
          widget.fileId,
          accountSlot: _accountSlot,
        );
        if (!mounted || token != _resolveToken) return;
        if (downloaded != null &&
            downloaded.isNotEmpty &&
            await File(downloaded).exists()) {
          path = downloaded;
          svg = await BackgroundPatternCodec.tryDecodeSvg(downloaded);
          if (!mounted || token != _resolveToken) return;
        }
      }
      if (svg == null && path.isNotEmpty && await File(path).exists()) {
        svg = await BackgroundPatternCodec.tryDecodeSvg(path);
        if (!mounted || token != _resolveToken) return;
      }
    } else if (path.isEmpty || !await File(path).exists()) {
      if (widget.fileId <= 0) {
        if (!mounted || token != _resolveToken) return;
        setState(() {
          _resolvedPath = null;
          _patternSvg = null;
        });
        // A solid or gradient fill already has visible pixels without a file.
        _reportReady(widget.fillColors.isNotEmpty, token);
        return;
      }
      final downloaded = await TdFileCenter.shared.path(
        widget.fileId,
        accountSlot: _accountSlot,
      );
      if (!mounted || token != _resolveToken) return;
      if (downloaded != null &&
          downloaded.isNotEmpty &&
          await File(downloaded).exists()) {
        try {
          path = await BackgroundStore.persistLocalCopy(downloaded);
        } catch (_) {
          path = downloaded;
        }
      } else {
        path = '';
      }
    }

    // Official photo blur: fit in 450×450 then stack-blur radius 12.
    if (!widget.isPattern &&
        widget.blur &&
        path.isNotEmpty &&
        await File(path).exists()) {
      path = await WallpaperImageCodec.preparePhoto(
        sourcePath: path,
        blur: true,
      );
      if (!mounted || token != _resolveToken) return;
    }

    if (!mounted || token != _resolveToken) return;
    _WallpaperResolveCache.put(cacheKey, (
      path: path.isEmpty ? null : path,
      svg: svg,
    ));
    setState(() {
      _resolvedPath = path.isEmpty ? null : path;
      _patternSvg = svg;
    });
    _reportResolvedNonRasterReady(
      path: path.isEmpty ? null : path,
      svg: svg,
      token: token,
    );
  }

  /// A resolved file path is not a ready wallpaper: [Image.file] has no
  /// pixels until its first frame is decoded, during which it paints
  /// transparently.  The stable host must therefore wait for [_rasterImage]
  /// to report a real frame before swapping away from the previous backdrop.
  void _reportResolvedNonRasterReady({
    required String? path,
    required String? svg,
    required int token,
  }) {
    if (token != _resolveToken) return;
    // _resolve validates the path before publishing it. Image.file owns the
    // exceptional stale/deleted-file fallback, so message-driven parent
    // rebuilds do not synchronously stat the wallpaper on every frame.
    final hasRaster = path != null && path.isNotEmpty && !widget.isPattern;
    if (hasRaster) return;
    _reportReady(
      svg != null || widget.fillColors.isNotEmpty || widget.isPattern,
      token,
    );
  }

  void _reportReady(bool ready, int token) {
    if (token != _resolveToken) return;
    if (!ready) {
      widget.onReady?.call(false);
      return;
    }
    if (_reportedReady) return;
    _reportedReady = true;
    widget.onReady?.call(true);
  }

  @override
  Widget build(BuildContext context) {
    final fills = List<int>.from(widget.fillColors);
    final path = _resolvedPath;
    final hasFile = path != null && path.isNotEmpty;

    if (hasFile && !widget.isPattern) {
      return _rasterImage(path, repeat: false, readyToken: _resolveToken);
    }

    // Pattern: same-canvas SoftLight compositor (matches official Telegram).
    if (widget.isPattern || fills.isNotEmpty) {
      final fillColors = BackgroundPatternCodec.toColors(fills);
      final hasPattern =
          (_patternSvg != null && _patternSvg!.isNotEmpty) ||
          (hasFile && widget.isPattern);
      final inverted = widget.isInverted && hasPattern;
      if (widget.isPattern && hasPattern) {
        return TelegramPatternWallpaper(
          fills: fillColors,
          inverted: inverted,
          intensity: widget.intensity,
          brightness: widget.brightness,
          svg: _patternSvg,
          rasterPath: _patternSvg == null ? path : null,
          rotationAngle: widget.rotationAngle,
          isMoving: widget.isMoving,
          targetSize: widget.size,
        );
      }
      return BackgroundPatternCodec.fillBox(
        fills: fillColors,
        inverted: false,
        brightness: widget.brightness,
        rotationAngle: widget.rotationAngle,
      );
    }

    if (hasFile) {
      return _rasterImage(path, repeat: false, readyToken: _resolveToken);
    }

    return ColoredBox(
      color: widget.brightness == Brightness.dark
          ? AppColors.dark.background
          : AppColors.light.background,
      child: widget.fileId > 0
          ? const Center(child: NavoBusyIndicator())
          : null,
    );
  }

  Widget _rasterImage(
    String path, {
    required bool repeat,
    required int readyToken,
    bool softFail = false,
  }) {
    final fallback = widget.brightness == Brightness.dark
        ? AppColors.dark.background
        : AppColors.light.background;
    return ColoredBox(
      // Keep the pending tree opaque even before ImageStream delivers its
      // first frame. This also protects the initial application frame.
      color: fallback,
      child: WallpaperPhoto(
        path: path,
        fit: repeat ? BoxFit.none : BoxFit.cover,
        repeat: repeat ? ImageRepeat.repeat : ImageRepeat.noRepeat,
        alignment: Alignment.topLeft,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (frame != null || wasSynchronouslyLoaded) {
            _reportReady(true, readyToken);
          }
          return child;
        },
        errorBuilder: (_, _, _) {
          _reportReady(false, readyToken);
          return softFail
              ? const SizedBox.expand()
              : ColoredBox(color: fallback);
        },
      ),
    );
  }
}

/// 壁纸解析结果缓存（进程内 LRU）：按 (fileId/path + 参数) 复用最终
/// 文件路径与 pattern SVG，跨聊天打开时不重复走文件定位/解码/模糊预处理。
class _WallpaperResolveCache {
  static const int _maxEntries = 4;
  static final Map<String, ({String? path, String? svg})> _entries = {};

  static ({String? path, String? svg})? get(String key) => _entries[key];

  static void put(String key, ({String? path, String? svg}) value) {
    if (_entries.length >= _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = value;
  }
}

/// Small rounded preview swatch for the wallpaper picker.
class WallpaperPreviewTile extends StatelessWidget {
  const WallpaperPreviewTile({
    super.key,
    required this.wallpaper,
    required this.selected,
    required this.onTap,
  });

  final ChatWallpaper wallpaper;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 96,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.control),
              border: Border.all(
                color: selected ? AppTheme.brand : surfaceBorder(context),
                width: selected ? 2.5 : 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: c.elevationShadow,
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: RepaintBoundary(
              child: BuiltinWallpaperFill(
                wallpaper: wallpaper,
                brightness: Theme.of(context).brightness,
                compact: true,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            wallpaper.label(context),
            style: AppTextStyle.caption(
              selected ? AppTheme.brand : c.textSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Official parallax: backdrop scaled by (w+32)/w margin and translated by
/// ±16dp from the accelerometer (mobile only; desktop keeps the phase
/// animation but no tilt).
class _TiltParallax extends StatefulWidget {
  const _TiltParallax({
    required this.active,
    required this.updateMotion,
    required this.child,
  });

  /// Whether parallax is visually enabled. Accessibility reduce-motion turns
  /// this off, while transient route quality changes leave it on.
  final bool active;

  /// Whether accelerometer samples should currently update the transform.
  /// Pausing this must not reset the current scale/offset.
  final bool updateMotion;
  final Widget child;

  @override
  State<_TiltParallax> createState() => _TiltParallaxState();
}

class _TiltParallaxState extends State<_TiltParallax>
    with WidgetsBindingObserver {
  bool _routeActive = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant _TiltParallax oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.updateMotion != widget.updateMotion) {
      _syncMotion();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeActive = TickerMode.valuesOf(context).enabled;
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncMotion();

  void _syncMotion() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    WallpaperTilt.shared.setOwnerActive(
      this,
      widget.active &&
          widget.updateMotion &&
          _routeActive &&
          (lifecycle == null || lifecycle == AppLifecycleState.resumed),
      // A transition freezes the current transform. Only an actual
      // reduce-motion change should return the wallpaper to its neutral pose.
      resetOffset: !widget.active,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WallpaperTilt.shared.setOwnerActive(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (size.isEmpty) return widget.child;
        final s = widget.active
            ? math.max(
                (size.width + 32) / size.width,
                (size.height + 32) / size.height,
              )
            : 1.0;
        return ClipRect(
          child: ListenableBuilder(
            listenable: WallpaperTilt.shared,
            builder: (context, _) {
              final offset = widget.active
                  ? WallpaperTilt.shared.offset
                  : Offset.zero;
              return Transform.translate(
                offset: offset,
                child: Transform(
                  transform: Matrix4.diagonal3Values(s, s, 1),
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: size.width,
                    height: size.height,
                    child: widget.child,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
