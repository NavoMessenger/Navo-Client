import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/app_chrome_layout.dart';
import '../theme/app_theme.dart';
import '../theme/glass_motion_coordinator.dart';
import '../theme/glass_surface_style.dart';
import '../theme/glass_visual_policy.dart';
import '../theme/navo_motion.dart';

enum OverlayPresentation { confirmation, form, selection, media, menu }

enum OverlayScrollMode { shell, content }

/// Declares which layer owns vertical scrolling inside an overlay.
///
/// [OverlayScrollMode.shell] gives the shared overlay one scrollable viewport
/// and expects [child] to be ordinary, non-scrollable content. Use
/// [OverlayScrollMode.content] when [child] already contains a ListView,
/// CustomScrollView, or another vertical Scrollable. Keeping this decision in
/// one shared widget prevents nested gesture arenas where dragging a scrollbar
/// works but mouse-wheel or trackpad scrolling is captured by another layer.
class OverlayScrollRegion extends StatelessWidget {
  const OverlayScrollRegion({
    super.key,
    required this.mode,
    required this.child,
  });

  final OverlayScrollMode mode;
  final Widget child;

  @override
  Widget build(BuildContext context) => switch (mode) {
    OverlayScrollMode.shell => SingleChildScrollView(
      primary: false,
      child: child,
    ),
    OverlayScrollMode.content => child,
  };
}

class _OverlayRoute<T> extends RawDialogRoute<T> {
  _OverlayRoute({
    required super.pageBuilder,
    super.requestFocus,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.barrierColor,
    required super.transitionDuration,
    required super.transitionBuilder,
    required this.exitDuration,
  });

  final Duration exitDuration;
  CurvedAnimation? _motion;

  // Keep the same curve when dismissed halfway through the entrance.
  Animation<double> motion(Animation<double> parent, Curve enter) =>
      _motion ??= CurvedAnimation(
        parent: parent,
        curve: enter,
        reverseCurve: Curves.easeInCubic,
      );

  @override
  void dispose() {
    _motion?.dispose();
    super.dispose();
  }

  @override
  Duration get reverseTransitionDuration => exitDuration;
}

@immutable
class OverlayVisualSpec {
  const OverlayVisualSpec({required this.quality, required this.plain});
  factory OverlayVisualSpec.of(BuildContext context, {bool listen = true}) {
    final style = glassStyleOf(context, listen: listen);
    return OverlayVisualSpec(
      quality: glassQualityFor(context, style, semantic: GlassSemantic.overlay),
      plain: style.isReduced || MediaQuery.highContrastOf(context),
    );
  }
  final glass.GlassQuality quality;
  final bool plain;
  static const radius = AppRadius.sheet;
  static const title = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);
  static const body = TextStyle(fontSize: AppTextSize.bodyLarge, height: 1.4);
  static double availableHeight(BuildContext context) {
    final m = MediaQuery.of(context);
    return math.max(
      0,
      m.size.height -
          m.padding.top -
          math.max(m.padding.bottom, m.viewInsets.bottom) -
          32,
    );
  }
}

bool overlayUsesDesktopLayout(BuildContext context) =>
    AppChromeLayout.fromMediaQuery(MediaQuery.of(context)).split;

/// Exactly one material shell and one light owner per visible overlay.
class OverlayFrame extends StatelessWidget {
  const OverlayFrame({
    super.key,
    required this.child,
    required this.lease,
    this.radius = OverlayVisualSpec.radius,
  });
  final Widget child;
  final Object lease;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final spec = OverlayVisualSpec.of(context);
    final body = Material(
      color: opaqueSurfaceColor(context, elevated: true),
      borderRadius: BorderRadius.circular(radius - 2),
      clipBehavior: Clip.antiAlias,
      child: OpaqueGlassContent(
        child: DefaultTextStyle.merge(
          style: OverlayVisualSpec.body,
          child: child,
        ),
      ),
    );
    final frame = spec.plain
        ? Material(
            color: opaqueSurfaceColor(context, elevated: true),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
              side:
                  MediaQuery.highContrastOf(context) ||
                      Theme.of(context).brightness != Brightness.dark
                  ? BorderSide(color: surfaceBorder(context))
                  : BorderSide.none,
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(padding: const EdgeInsets.all(2), child: body),
          )
        : glass.GlassContainer(
            useOwnLayer: true,
            quality: spec.quality,
            settings: overlayGlassSettings(context),
            shape: glassShapeFor(
              BorderRadius.circular(radius),
              context.colors,
              brightness: Theme.of(context).brightness,
              highContrast: MediaQuery.highContrastOf(context),
            ),
            padding: EdgeInsets.all(
              GlassVisualPolicy.edgeInset(glassStyleOf(context)),
            ),
            child: body,
          );
    return GlassMotionFocus(
      borderRadius: BorderRadius.circular(radius),
      showShadow: true,
      overlayLease: lease,
      enabled:
          !spec.plain &&
          spec.quality != glass.GlassQuality.minimal &&
          glassMotionAllowed(context),
      child: frame,
    );
  }
}

Future<T?> showOverlayRoute<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  OverlayPresentation presentation = OverlayPresentation.selection,
  OverlayScrollMode scrollMode = OverlayScrollMode.content,
  bool dismissible = true,
  bool enableDrag = true,
  bool useRootNavigator = true,
  bool showDragHandle = false,
  bool? requestFocus,
  double? maxWidth,
  double heightFraction = .85,
  ValueChanged<Route<T>>? onRouteCreated,
}) async {
  final lease = GlassLightArbiter.shared.acquireOverlay();
  final reduced =
      AppMotion.reduced(context) ||
      OverlayVisualSpec.of(context, listen: false).plain;
  final bottom =
      !overlayUsesDesktopLayout(context) &&
      presentation != OverlayPresentation.confirmation;
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final level = MotionLevel.of(context);
  final preset = glassStyleOf(context, listen: false);
  late final _OverlayRoute<T> route;
  route = _OverlayRoute<T>(
    requestFocus: requestFocus,
    exitDuration: reduced ? Duration.zero : level.time(110, 190, 240),
    barrierDismissible: dismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .32),
    transitionDuration: reduced ? Duration.zero : level.time(140, 235, 300),
    transitionBuilder: (c, a, secondary, child) {
      if (AppMotion.reduced(c) || reduced) return child;
      final curved = route.motion(a, GlassVisualPolicy.enterCurve(preset));
      return bottom
          ? SlideTransition(
              position: Tween(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            )
          : FadeTransition(
              opacity: a,
              child: ScaleTransition(
                scale: Tween(
                  begin: level == MotionLevel.rich ? .93 : .98,
                  end: 1.0,
                ).animate(curved),
                child: child,
              ),
            );
    },
    pageBuilder: (ctx, a, secondary) {
      final media = MediaQuery.of(ctx);
      final width =
          maxWidth ??
          (presentation == OverlayPresentation.confirmation ? 360 : 480);
      return Padding(
        padding: EdgeInsets.fromLTRB(
          16 + media.padding.left,
          16 + media.padding.top,
          16 + media.padding.right,
          16 + math.max(media.padding.bottom, media.viewInsets.bottom),
        ),
        child: Align(
          alignment: bottom ? Alignment.bottomCenter : Alignment.center,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: width,
              maxHeight:
                  OverlayVisualSpec.availableHeight(ctx) * heightFraction,
            ),
            child: PopScope<T>(
              canPop: dismissible,
              child: Focus(
                autofocus: requestFocus != false,
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.escape) {
                    if (dismissible) Navigator.of(ctx).pop();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: OverlayFrame(
                  lease: lease,
                  child: Builder(
                    builder: (c) {
                      Widget body = Builder(builder: builder);
                      body = OverlayScrollRegion(mode: scrollMode, child: body);
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (bottom && (showDragHandle || enableDrag))
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onVerticalDragEnd: dismissible && enableDrag
                                  ? (d) {
                                      if ((d.primaryVelocity ?? 0) > 300) {
                                        Navigator.of(c).pop();
                                      }
                                    }
                                  : null,
                              child: SizedBox(
                                height: 28,
                                width: double.infinity,
                                child: showDragHandle
                                    ? Center(
                                        child: Container(
                                          width: 32,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color: Theme.of(c).dividerColor,
                                            borderRadius: BorderRadius.circular(
                                              2,
                                            ),
                                          ),
                                        ),
                                      )
                                    : null,
                              ),
                            ),
                          Flexible(
                            child: MediaQuery.removePadding(
                              context: c,
                              removeTop: true,
                              removeBottom: true,
                              child: MediaQuery.removeViewInsets(
                                context: c,
                                removeBottom: true,
                                child: body,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  try {
    final pending = navigator.push<T>(route);
    onRouteCreated?.call(route);
    final result = await pending;
    await route.completed;
    return result;
  } finally {
    GlassLightArbiter.shared.release(lease);
  }
}

class OverlayActions extends StatelessWidget {
  const OverlayActions({super.key, required this.actions});
  final List<glass.GlassDialogAction> actions;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final textStyle = Theme.of(
        context,
      ).textTheme.labelLarge!.copyWith(fontSize: AppTextSize.bodyLarge);
      final fits =
          actions.length <= 2 &&
          actions.every((a) {
            final painter = TextPainter(
              text: TextSpan(text: a.label, style: textStyle),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();
            final fits =
                painter.width + 32 <= (box.maxWidth - 8) / actions.length;
            painter.dispose();
            return fits;
          });
      Widget button(glass.GlassDialogAction a) => TextButton(
        onPressed: a.onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          textStyle: textStyle,
          foregroundColor: a.isDestructive
              ? Theme.of(context).colorScheme.error
              : null,
          backgroundColor: a.isPrimary && !a.isDestructive
              ? Theme.of(context).colorScheme.primary.withValues(alpha: .12)
              : null,
        ),
        child: Text(a.label, textAlign: TextAlign.center),
      );
      return fits
          ? Row(
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: button(actions[i])),
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final a in actions) button(a)],
            );
    },
  );
}

/// A full-screen modal operation owned by a transient host (including child
/// engines without a GoRouter). The host may dismiss its own route on teardown.
Future<T?> showOwnedFullscreenDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  required ValueChanged<ModalRoute<T>> onRoute,
}) {
  final route = MaterialPageRoute<T>(fullscreenDialog: true, builder: builder);
  onRoute(route);
  return Navigator.of(context, rootNavigator: true).push<T>(route);
}
