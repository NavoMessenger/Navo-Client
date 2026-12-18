//
//  appearance_apply_previews.dart
//
//  Preview-and-confirm sheets for wallpaper and ThemePack application.
//

import 'dart:convert';
import 'package:navo/theme/glass_surface_style.dart';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import 'app_theme.dart';
import 'background_store.dart';
import 'chat_wallpaper.dart';
import 'td_background_preview.dart';
import 'theme_controller.dart';
import 'theme_pack.dart';
import 'wallpaper_image_codec.dart';
import 'wallpaper_photo.dart';
import 'wallpaper_source.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

/// Result of the official-style wallpaper preview sheet.
class WallpaperApplyDecision {
  const WallpaperApplyDecision({
    this.blur = false,
    this.intensity,
    this.isInverted,
    this.isMoving,
  });

  final bool blur;

  /// Signed pattern intensity (-100..100; negative = inverted). Null keeps
  /// the background's own value.
  final int? intensity;
  final bool? isInverted;
  final bool? isMoving;
}

Future<WallpaperApplyDecision?> showWallpaperApplyPreview(
  BuildContext context, {
  String? builtinId,
  String? imagePath,
  TdBackground? background,
  List<int>? fillColors,
  bool isPattern = false,
  bool isInverted = false,
  bool initialBlur = false,
  bool initialIsMoving = false,
  String? shareName,
}) {
  final pattern = isPattern || (background?.isPattern ?? false);
  final inverted = isInverted || (background?.isInverted ?? false);
  final fills = fillColors ?? background?.fills;
  final blurSeed = initialBlur || (background?.isBlurred ?? false);
  final share =
      shareName ??
      ((background?.name.isNotEmpty ?? false) ? background!.name : null);

  return NavoRouter.pushPage<WallpaperApplyDecision>(
    context,
    glass.GlassPage(
      enableBackgroundSampling: false,
      child: _FullscreenWallpaperPreview(
        builtinId: builtinId,
        imagePath: imagePath,
        background: background,
        fillColors: fills,
        isPattern: pattern,
        isInverted: inverted,
        initialBlur: blurSeed,
        initialIsMoving: initialIsMoving,
        shareName: share,
        canBlur:
            !pattern &&
            builtinId == null &&
            (imagePath != null || (background?.hasImage ?? false)),
      ),
    ),
  );
}

Future<bool> showThemePackApplyPreview(
  BuildContext context,
  ThemePack pack,
) async {
  final ok = await showGlassDialog<bool>(
    context: context,
    title: AppStringKeys.themePackApplyTitle,
    message: AppStringKeys.themePackApplyMessage,
    content: _ThemePackPreviewPane(pack: pack),
    actions: (ctx) => [
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.countryPickerCancel),
        onTap: () => Navigator.of(ctx).pop(false),
      ),
      glassDialogAction(
        label: AppStrings.t(AppStringKeys.themePackApplyConfirm),
        emphasized: true,
        onTap: () => Navigator.of(ctx).pop(true),
      ),
    ],
  );
  return ok ?? false;
}

class _FullscreenWallpaperPreview extends StatefulWidget {
  const _FullscreenWallpaperPreview({
    this.builtinId,
    this.imagePath,
    this.background,
    this.fillColors,
    required this.isPattern,
    required this.isInverted,
    required this.initialBlur,
    required this.initialIsMoving,
    required this.canBlur,
    this.shareName,
  });

  final String? builtinId;
  final String? imagePath;
  final TdBackground? background;
  final List<int>? fillColors;
  final bool isPattern;
  final bool isInverted;
  final bool initialBlur;
  final bool initialIsMoving;
  final bool canBlur;
  final String? shareName;

  @override
  State<_FullscreenWallpaperPreview> createState() =>
      _FullscreenWallpaperPreviewState();
}

class _FullscreenWallpaperPreviewState
    extends State<_FullscreenWallpaperPreview> {
  late bool _blur;
  late double _intensity;
  late bool _isMoving;

  @override
  void initState() {
    super.initState();
    _blur = widget.canBlur && widget.initialBlur;
    final bg = widget.background;
    final intensity = bg?.intensity ?? 50;
    final inverted = widget.isInverted || (bg?.isInverted ?? false);
    _intensity = (inverted ? -intensity : intensity).toDouble();
    _isMoving = widget.initialIsMoving || (bg?.isMoving ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    // Official: the intensity slider is two-sided (-100..100, negative =
    // inverted) only in dark themes; light themes flip negative to positive
    // (Theme.getThemeIntensity) and expose a single-sided 0..100 slider.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final displayIntensity = dark ? _intensity : _intensity.abs();
    // Phone-sized portrait card — not edge-to-edge (especially on desktop).
    final maxW = math.min(340.0, media.size.width - 48);
    final maxH = math.min(maxW * 1.72, media.size.height * 0.78);

    return Center(
      child: SizedBox(
        width: maxW,
        height: maxH,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Material(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: _WallpaperPreviewBackdrop(
                    builtinId: widget.builtinId,
                    imagePath: widget.imagePath,
                    background: widget.background,
                    fillColors: widget.fillColors,
                    isPattern: widget.isPattern,
                    isInverted: dark && _intensity < 0,
                    blur: _blur,
                    intensity: displayIntensity.round(),
                    isMoving: _isMoving,
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: _RoundChromeButton(
                    icon: Icons.close_rounded,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
                if (widget.shareName != null && widget.shareName!.isNotEmpty)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: _RoundChromeButton(
                      icon: Icons.ios_share_rounded,
                      onTap: () => _share(context),
                    ),
                  ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _PreviewChatBubbles(),
                      const SizedBox(height: 20),
                      if (widget.isPattern) ...[
                        _IntensitySlider(
                          value: displayIntensity,
                          twoSided: dark,
                          onChanged: (v) => setState(() => _intensity = v),
                        ),
                        const SizedBox(height: 12),
                        _EditorToggle(
                          label: AppStringKeys.wallpaperMotion.l10n(context),
                          enabled: _isMoving,
                          onTap: () => setState(() => _isMoving = !_isMoving),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.builtinId != null &&
                          ChatWallpapers.byId(widget.builtinId!).paint ==
                              null) ...[
                        _EditorToggle(
                          label: AppStringKeys.wallpaperMotion.l10n(context),
                          enabled: _isMoving,
                          onTap: () => setState(() => _isMoving = !_isMoving),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.canBlur) ...[
                        _BlurToggle(
                          enabled: _blur,
                          onTap: () => setState(() => _blur = !_blur),
                        ),
                        const SizedBox(height: 12),
                        _EditorToggle(
                          label: AppStringKeys.wallpaperMotion.l10n(context),
                          enabled: _isMoving,
                          onTap: () => setState(() => _isMoving = !_isMoving),
                        ),
                        const SizedBox(height: 12),
                      ],
                      _ApplyPillButton(
                        label: AppStringKeys.wallpaperApplyConfirm.l10n(
                          context,
                        ),
                        onTap: () => Navigator.of(context).pop(
                          WallpaperApplyDecision(
                            blur: _blur,
                            intensity: displayIntensity.round(),
                            isInverted: dark && _intensity < 0,
                            isMoving: _isMoving,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _share(BuildContext context) async {
    final name = widget.shareName?.trim() ?? '';
    if (name.isEmpty) return;
    final link = 'https://navo.social/bg/$name';
    await Clipboard.setData(ClipboardData(text: link));
    if (context.mounted) {
      showToast(context, AppStringKeys.createChannelCopied);
    }
  }
}

class _RoundChromeButton extends StatelessWidget {
  const _RoundChromeButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return NavoGlassIconButton(
      size: 40,
      semantic: GlassSemantic.mediaControl,
      icon: Icon(icon, color: Colors.white, size: 22),
      onPressed: onTap,
    );
  }
}

class _BlurToggle extends StatelessWidget {
  const _BlurToggle({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: enabled ? 0.55 : 0.35),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: enabled ? 0.55 : 0.25),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              enabled ? Icons.blur_on_rounded : Icons.blur_off_rounded,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 6),
            Text(
              AppStringKeys.wallpaperPreviewBlur.l10n(context),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Official two-sided pattern intensity slider (-100..100; negative =
/// inverted), mirroring ThemePreviewActivity's SeekBarView.
class _IntensitySlider extends StatelessWidget {
  const _IntensitySlider({
    required this.value,
    required this.onChanged,
    this.twoSided = false,
  });

  final double value;
  final ValueChanged<double> onChanged;

  /// Dark theme: -100..100 (negative = inverted). Light theme: 0..100 only.
  final bool twoSided;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                AppStringKeys.wallpaperIntensity.l10n(context),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                '${twoSided && value < 0 ? '-' : ''}${value.abs().round()}%',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: Colors.white.withValues(alpha: 0.8),
              inactiveTrackColor: Colors.white.withValues(alpha: 0.25),
              thumbColor: Colors.white,
              overlayColor: Colors.white.withValues(alpha: 0.15),
            ),
            child: NavoGlassSlider(
              min: twoSided ? -100 : 0,
              max: 100,
              value: value.clamp(twoSided ? -100 : 0, 100),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _EditorToggle extends StatelessWidget {
  const _EditorToggle({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: enabled ? 0.55 : 0.35),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Colors.white.withValues(alpha: enabled ? 0.55 : 0.25),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.animation_rounded, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              enabled ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: enabled ? const Color(0xFF7CF2A0) : Colors.white54,
              size: 18,
            ),
          ],
        ),
      ),
    );
  }
}

class _ApplyPillButton extends StatelessWidget {
  const _ApplyPillButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppTheme.brand,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: AppTheme.brandForeground,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _PreviewChatBubbles extends StatelessWidget {
  const _PreviewChatBubbles();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _FakeBubble(
            text: AppStringKeys.wallpaperPreviewIncoming.l10n(context),
            outgoing: false,
            time: '02:20',
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: _FakeBubble(
            text: AppStringKeys.wallpaperPreviewOutgoing.l10n(context),
            outgoing: true,
            time: '02:22',
            showChecks: true,
          ),
        ),
      ],
    );
  }
}

class _FakeBubble extends StatelessWidget {
  const _FakeBubble({
    required this.text,
    required this.outgoing,
    required this.time,
    this.showChecks = false,
  });

  final String text;
  final bool outgoing;
  final String time;
  final bool showChecks;

  @override
  Widget build(BuildContext context) {
    final bg = outgoing ? const Color(0xFFEEFFDE) : Colors.white;
    const fg = Color(0xFF111111);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 240),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(outgoing ? 16 : 4),
            bottomRight: Radius.circular(outgoing ? 4 : 16),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(right: showChecks ? 52 : 36, bottom: 2),
              child: Text(
                text,
                style: TextStyle(color: fg, fontSize: 15.5, height: 1.25),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    time,
                    style: TextStyle(
                      color: Colors.black.withValues(alpha: 0.35),
                      fontSize: 11,
                    ),
                  ),
                  if (showChecks) ...[
                    const SizedBox(width: 3),
                    Icon(
                      Icons.done_all_rounded,
                      size: 14,
                      color: AppTheme.brand.withValues(alpha: 0.85),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WallpaperPreviewBackdrop extends StatefulWidget {
  const _WallpaperPreviewBackdrop({
    this.builtinId,
    this.imagePath,
    this.background,
    this.fillColors,
    required this.isPattern,
    required this.isInverted,
    required this.blur,
    this.intensity,
    this.isMoving,
  });

  final String? builtinId;
  final String? imagePath;
  final TdBackground? background;
  final List<int>? fillColors;
  final bool isPattern;
  final bool isInverted;
  final bool blur;
  final int? intensity;
  final bool? isMoving;

  @override
  State<_WallpaperPreviewBackdrop> createState() =>
      _WallpaperPreviewBackdropState();
}

class _WallpaperPreviewBackdropState extends State<_WallpaperPreviewBackdrop> {
  String? _preparedPath;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant _WallpaperPreviewBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imagePath != widget.imagePath ||
        oldWidget.blur != widget.blur ||
        oldWidget.isPattern != widget.isPattern) {
      _prepare();
    }
  }

  Future<void> _prepare() async {
    final token = ++_token;
    final path = widget.imagePath;
    if (widget.isPattern ||
        !widget.blur ||
        path == null ||
        path.isEmpty ||
        !await File(path).exists()) {
      if (!mounted || token != _token) return;
      setState(() => _preparedPath = path);
      return;
    }
    final prepared = await WallpaperImageCodec.preparePhoto(
      sourcePath: path,
      blur: true,
    );
    if (!mounted || token != _token) return;
    setState(() => _preparedPath = prepared);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final builtinId = widget.builtinId;
    final bg = widget.background;
    final imagePath = _preparedPath ?? widget.imagePath;

    Widget child;
    if (builtinId != null) {
      child = BuiltinWallpaperFill(
        wallpaper: ChatWallpapers.byId(builtinId),
        brightness: brightness,
        isMoving: widget.isMoving ?? false,
      );
    } else if (bg != null &&
        (bg.isPattern || bg.type == 'backgroundTypePattern')) {
      child = TdBackgroundPreview(
        background: bg,
        fit: BoxFit.cover,
        intensity: widget.intensity,
        isInverted: widget.isInverted,
        isMoving: widget.isMoving,
      );
    } else if (imagePath != null && imagePath.isNotEmpty) {
      child = WallpaperPhoto(
        path: imagePath,
        frameBuilder: (_, child, frame, synchronous) =>
            synchronous || frame != null
            ? child
            : BackgroundPatternCodec.fillBox(
                fills: BackgroundPatternCodec.toColors(
                  widget.fillColors ?? const [],
                ),
                inverted: false,
                brightness: brightness,
                rotationAngle: bg?.rotationAngle ?? 0,
              ),
        errorBuilder: (_, _, _) => BackgroundPatternCodec.fillBox(
          fills: BackgroundPatternCodec.toColors(widget.fillColors ?? const []),
          inverted: false,
          brightness: brightness,
          rotationAngle: bg?.rotationAngle ?? 0,
        ),
      );
    } else if (bg != null) {
      child = TdBackgroundPreview(
        background: bg,
        fit: BoxFit.cover,
        isMoving: widget.isMoving,
      );
    } else {
      child = BackgroundPatternCodec.fillBox(
        fills: BackgroundPatternCodec.toColors(widget.fillColors ?? const []),
        inverted: widget.isInverted,
        brightness: brightness,
        rotationAngle: bg?.rotationAngle ?? 0,
      );
    }

    return child is TdBackgroundPreview ? child : RepaintBoundary(child: child);
  }
}

class _ThemePackPreviewPane extends StatelessWidget {
  const _ThemePackPreviewPane({required this.pack});

  final ThemePack pack;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brand = pack.brandColor != null ? Color(pack.brandColor!) : null;
    final fontLines = <String>[];
    if (pack.fontChoice != null) {
      fontLines.add(
        '${AppStrings.t(AppStringKeys.appearanceFont)}: ${_fontLabel(pack.fontChoice!, pack.customPrimaryFontFamily)}',
      );
    }
    if (pack.cjkFontChoice != null) {
      fontLines.add(
        'CJK: ${_fontLabel(pack.cjkFontChoice!, pack.customCjkFontFamily)}',
      );
    }
    if (pack.monospaceFontChoice != null) {
      fontLines.add(
        'Mono: ${_fontLabel(pack.monospaceFontChoice!, pack.customMonospaceFontFamily)}',
      );
    }
    if (pack.emojiFontKey != null && pack.emojiFontKey != 'system') {
      fontLines.add(
        '${AppStrings.t(AppStringKeys.appearanceEmojiFont)}: ${pack.emojiFontLabel ?? pack.emojiFontKey}',
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (brand != null) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  color: brand,
                  shape: BoxShape.circle,
                  border: Border.all(color: surfaceBorder(context)),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                AppStrings.t(AppStringKeys.appearanceColor),
                style: AppTextStyle.footnote(c.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        _ThemePackWallpaperPreview(pack: pack),
        if (fontLines.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          for (final line in fontLines.take(3))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                line,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption(c.textSecondary),
              ),
            ),
        ],
      ],
    );
  }

  String _fontLabel(String choiceName, String? customFamily) {
    if (customFamily != null && customFamily.trim().isNotEmpty) {
      return customFamily.trim();
    }
    final match = AppFontChoice.values.where((f) => f.name == choiceName);
    if (match.isNotEmpty) {
      return AppStrings.t(match.first.label);
    }
    final mono = AppMonospaceFontChoice.values.where(
      (f) => f.name == choiceName,
    );
    if (mono.isNotEmpty) {
      return AppStrings.t(mono.first.label);
    }
    return choiceName;
  }
}

class _ThemePackWallpaperPreview extends StatefulWidget {
  const _ThemePackWallpaperPreview({required this.pack, this.height = 140});

  final ThemePack pack;
  final double height;

  @override
  State<_ThemePackWallpaperPreview> createState() =>
      _ThemePackWallpaperPreviewState();
}

class _ThemePackWallpaperPreviewState
    extends State<_ThemePackWallpaperPreview> {
  TdBackground? _tdBackground;
  int _backgroundGeneration = 0;
  String? _decodedJpeg;
  MemoryImage? _jpegProvider;

  @override
  void initState() {
    super.initState();
    _resolveTd();
  }

  @override
  void didUpdateWidget(covariant _ThemePackWallpaperPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pack.tdBackgroundName != widget.pack.tdBackgroundName ||
        oldWidget.pack.wallpaperSource != widget.pack.wallpaperSource) {
      _resolveTd();
    }
  }

  Future<void> _resolveTd() async {
    final generation = ++_backgroundGeneration;
    final name = widget.pack.tdBackgroundName?.trim() ?? '';
    final source = WallpaperSource.fromName(widget.pack.wallpaperSource);
    if (source != WallpaperSource.tdBackground || name.isEmpty) {
      if (mounted && generation == _backgroundGeneration) {
        setState(() => _tdBackground = null);
      }
      return;
    }
    try {
      final bg = await BackgroundStore.search(name);
      if (!mounted || generation != _backgroundGeneration) return;
      setState(() => _tdBackground = bg);
    } catch (_) {
      if (mounted && generation == _backgroundGeneration) {
        setState(() => _tdBackground = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final source = WallpaperSource.fromName(
      pack.wallpaperSource ??
          (pack.chatWallpaperId != null ? WallpaperSource.builtin.name : null),
    );
    final jpeg = pack.customWallpaperJpeg?.trim();
    Widget child;
    if (jpeg != null && jpeg.isNotEmpty) {
      try {
        if (_decodedJpeg != jpeg || _jpegProvider == null) {
          _jpegProvider = MemoryImage(base64Decode(jpeg));
          _decodedJpeg = jpeg;
        }
        child = Image(
          image: _jpegProvider!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
          frameBuilder: (_, child, frame, synchronous) =>
              synchronous || frame != null ? child : _fillsOnly(context),
          errorBuilder: (_, _, _) => _fillsOnly(context),
        );
      } catch (_) {
        child = _fillsOnly(context);
      }
    } else if (source == WallpaperSource.builtin &&
        pack.chatWallpaperId != null) {
      child = BuiltinWallpaperFill(
        wallpaper: ChatWallpapers.byId(pack.chatWallpaperId!),
        brightness: Theme.of(context).brightness,
      );
    } else if (_tdBackground != null) {
      child = TdBackgroundPreview(
        background: pack.styledBackground(_tdBackground),
      );
    } else {
      // Never preview inverted-without-mask as a black void.
      child = _fillsOnly(context);
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox(
        width: double.infinity,
        height: widget.height,
        child: child is TdBackgroundPreview
            ? child
            : RepaintBoundary(child: child),
      ),
    );
  }

  Widget _fillsOnly(BuildContext context) {
    return BackgroundPatternCodec.fillBox(
      fills: BackgroundPatternCodec.toColors(
        widget.pack.wallpaperFillColors ?? const [],
      ),
      inverted: false,
      rotationAngle: widget.pack.wallpaperRotationAngle ?? 0,
      brightness: Theme.of(context).brightness,
    );
  }
}

/// Compact ThemePack card for chat link previews.
class ThemePackLinkCard extends StatelessWidget {
  const ThemePackLinkCard({
    super.key,
    required this.pack,
    required this.url,
    required this.outgoing,
    this.maxWidth,
    this.onTap,
  });

  final ThemePack pack;
  final String url;
  final bool outgoing;
  final double? maxWidth;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final base = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final secondary = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final link = outgoing ? context.colors.outgoingBubble.link : c.linkBlue;
    final brand = pack.brandColor != null ? Color(pack.brandColor!) : null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: maxWidth,
        decoration: BoxDecoration(
          color: outgoing
              ? context.colors.outgoingBubble.primary.withValues(alpha: 0.10)
              : c.searchFill.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(7),
          border: Border(
            left: BorderSide(
              color: outgoing ? context.colors.outgoingBubble.link : link,
              width: 3,
            ),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _ThemePackWallpaperPreview(pack: pack, height: 120),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Navo',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: link,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (brand != null) ...[
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: brand,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          AppStrings.t(AppStringKeys.themePackTitle),
                          style: TextStyle(
                            fontSize: 15,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: base,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.t(AppStringKeys.themePackImportHint),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: secondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
