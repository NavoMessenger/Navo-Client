//
//  onboarding_view.dart
//
//  Full-bleed atmosphere + hero PageView + bottom glass controls.
//  One composition on phone and desktop (no nested card shells).
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/split_layout.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/navo_glass_components.dart';
import '../theme/app_theme.dart';
import 'onboarding_page.dart';

/// Full-screen first-launch experience.
class OnboardingView extends StatefulWidget {
  const OnboardingView({super.key, required this.onFinished});

  final Future<void> Function() onFinished;

  @override
  State<OnboardingView> createState() => _OnboardingViewState();
}

class _OnboardingViewState extends State<OnboardingView> {
  final _pageController = PageController();
  late final List<OnboardingSlide> _slides = onboardingSlides();
  var _index = 0;
  var _finishing = false;

  bool get _isLast => _index >= _slides.length - 1;

  OnboardingSlide get _current => _slides[_index.clamp(0, _slides.length - 1)];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    await widget.onFinished();
  }

  void _goNext() {
    if (_isLast) {
      unawaited(_finish());
      return;
    }
    _pageController.nextPage(
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  void _goPrev() {
    if (_index <= 0) return;
    _pageController.previousPage(
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      unawaited(_finish());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.space) {
      _goNext();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowUp) {
      _goPrev();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool _useWideColumn(BuildContext context) {
    if (isDesktopPlatform) return true;
    if (usesSplitLayout(context)) return true;
    final size = MediaQuery.sizeOf(context);
    return math.min(size.width, size.height) >=
        AppMetric.desktopSplitMinShortSide;
  }

  @override
  Widget build(BuildContext context) {
    final wide = _useWideColumn(context);
    final desktop = isDesktopPlatform;
    final c = context.colors;
    final contentMax = wide ? 420.0 : double.infinity;

    return Focus(
      autofocus: desktop,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: c.groupedBackground,
        body: Stack(
          fit: StackFit.expand,
          children: [
            _OnboardingBackdrop(accent: _current.accent),
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: contentMax),
                  child: Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(20, wide ? 20 : 8, 12, 0),
                        child: Row(
                          children: [
                            const NavoLogo(size: 28),
                            const SizedBox(width: 8),
                            const NavoWordmark(fontSize: 18),
                            const Spacer(),
                            TextButton(
                              onPressed: () => unawaited(_finish()),
                              style: TextButton.styleFrom(
                                foregroundColor: c.textSecondary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                              ),
                              child: Text(
                                AppStrings.t(AppStringKeys.onboardingSkip),
                                style: AppTextStyle.footnote(
                                  c.textSecondary,
                                  weight: AppTextWeight.medium,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: PageView.builder(
                          controller: _pageController,
                          itemCount: _slides.length,
                          onPageChanged: (i) => setState(() => _index = i),
                          itemBuilder: (context, i) =>
                              OnboardingPage(slide: _slides[i], wide: wide),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        // 保留玻璃浮层（与输入框、顶部导航同一套玻璃）。
                        child: glassFloatingBar(
                          fill: Color.alphaBlend(
                            surfaceFill(context, thick: true),
                            c.card.withValues(alpha: 0.92),
                          ),
                          borderRadius: BorderRadius.circular(AppRadius.sheet),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: _BottomControls(
                            index: _index,
                            pageCount: _slides.length,
                            isLast: _isLast,
                            onNext: _goNext,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

bool reduceMotion(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context);

class _OnboardingBackdrop extends StatelessWidget {
  const _OnboardingBackdrop({required this.accent});

  final Color accent;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);

    return AnimatedContainer(
      duration: reduceMotion(context)
          ? Duration.zero
          : const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      color: c.groupedBackground,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Full-bleed brand wash — opaque enough that macOS never shows wallpaper.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    accent.withValues(alpha: isDark ? 0.22 : 0.14),
                    c.groupedBackground,
                  ),
                  c.groupedBackground,
                  Color.alphaBlend(
                    AppTheme.brandDeep.withValues(alpha: isDark ? 0.18 : 0.10),
                    c.groupedBackground,
                  ),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
          Positioned(
            top: -size.height * 0.12,
            right: -size.width * 0.18,
            child: _GlowOrb(
              size: size.shortestSide * 0.85,
              color: accent.withValues(alpha: isDark ? 0.42 : 0.26),
            ),
          ),
          Positioned(
            bottom: -size.height * 0.18,
            left: -size.width * 0.22,
            child: _GlowOrb(
              size: size.shortestSide * 0.95,
              color: AppTheme.brandDeep.withValues(alpha: isDark ? 0.32 : 0.18),
            ),
          ),
          Positioned(
            top: size.height * 0.42,
            left: size.width * 0.35,
            child: _GlowOrb(
              size: size.shortestSide * 0.4,
              color: accent.withValues(alpha: isDark ? 0.16 : 0.09),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      ),
    );
  }
}

class _BottomControls extends StatelessWidget {
  const _BottomControls({
    required this.index,
    required this.pageCount,
    required this.isLast,
    required this.onNext,
  });

  final int index;
  final int pageCount;
  final bool isLast;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _PageDots(index: index, count: pageCount),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          height: 50,
          child: NavoGlassButton(
            prominent: true,
            onPressed: onNext,
            child: Text(
              AppStrings.t(
                isLast
                    ? AppStringKeys.onboardingStart
                    : AppStringKeys.onboardingNext,
              ),
              style: const TextStyle(
                fontSize: AppTextSize.body,
                fontWeight: AppTextWeight.semibold,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PageDots extends StatelessWidget {
  const _PageDots({required this.index, required this.count});

  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(count, (i) {
        final active = i == index;
        return AnimatedContainer(
          duration: reduceMotion(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: active ? 22 : 8,
          height: 8,
          decoration: BoxDecoration(
            color: active
                ? AppTheme.brand
                : c.textSecondary.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(99),
          ),
        );
      }),
    );
  }
}
