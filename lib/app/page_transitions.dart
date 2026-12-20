import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import 'route_work_scope.dart';

Widget _routeContent(BuildContext context, Widget child) => switch (Theme.of(
  context,
).platform) {
  TargetPlatform.iOS || TargetPlatform.android => RouteWorkScope(child: child),
  _ => child,
};

// Use the actual tapped thumbnail bounds. Keep the live viewer mounted;
// no second decode, snapshot, or opacity layer over glass.
Widget? _mediaFlight(
  PageRoute<dynamic> route,
  BuildContext context,
  Animation<double> animation,
  Widget content,
) {
  final args = route.settings.arguments;
  if (!route.fullscreenDialog ||
      args is! Map ||
      args['navo.media.source'] is! Rect) {
    return null;
  }
  final level = MotionLevel.of(context);
  final rect = args['navo.media.source'] as Rect;
  final size = MediaQuery.sizeOf(context);
  final hasSource =
      level.spatial && !size.isEmpty && rect.overlaps(Offset.zero & size);
  final delta = hasSource
      ? rect.center - size.center(Offset.zero)
      : Offset.zero;
  final start = hasSource
      ? (rect.shortestSide / size.shortestSide).clamp(.16, .85)
      : .98;
  return AnimatedBuilder(
    animation: animation,
    child: content,
    builder: (context, child) {
      final rest = 1 - Curves.easeOutCubic.transform(animation.value);
      return Transform.translate(
        offset: delta * rest,
        child: Transform.scale(scale: 1 - (1 - start) * rest, child: child),
      );
    },
  );
}

Widget _depth(BuildContext context, Animation<double> animation, Widget child) {
  // Keep the wrapper stable when the underlying route's TickerMode changes.
  final rich = MotionLevel.of(context) == MotionLevel.rich;
  return ScaleTransition(
    scale: rich
        ? Tween(
            begin: .987,
            end: 1.0,
          ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation)
        : kAlwaysCompleteAnimation,
    child: child,
  );
}

Widget? _desktopChat(
  PageRoute<dynamic> route,
  BuildContext context,
  Animation<double> animation,
  Widget content,
) {
  if (!AppMotion.desktop(context) || route.fullscreenDialog) return null;
  final name = route.settings.name;
  if (name != 'chat/:chatId' &&
      !(name != null &&
          RegExp(r'^/app/messages/chat/-?\d+(?:\?.*)?$').hasMatch(name))) {
    return null;
  }
  final level = MotionLevel.of(context);
  final begin = !level.spatial
      ? 0.0
      : level == MotionLevel.rich
      ? .055
      : .028;
  return SlideTransition(
    textDirection: Directionality.of(context),
    position: Tween(
      begin: Offset(begin, 0),
      end: Offset.zero,
    ).chain(CurveTween(curve: Curves.easeOutCubic)).animate(animation),
    child: content,
  );
}

class NavoSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const NavoSlidePageTransitionsBuilder();
  static final _horizontal = Tween<Offset>(
    begin: const Offset(1, 0),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutQuart));
  static final _vertical = Tween<Offset>(
    begin: const Offset(0, 1),
    end: Offset.zero,
  ).chain(CurveTween(curve: Curves.easeOutCubic));

  @override
  Duration get transitionDuration => AppDuration.pageTransition;

  @override
  Duration get reverseTransitionDuration => AppDuration.pageTransitionReverse;

  // 关闭 Cupertino 的 delegated transition。它独立于 buildTransitions，
  // 会在新页面压入时继续驱动老页面（secondaryAnimation），造成背景页
  // 慢慢移动/淡出的观感。
  @override
  DelegatedTransitionBuilder? get delegatedTransition => null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) {
      return RepaintBoundary(child: _routeContent(context, child));
    }
    final flight = _mediaFlight(
      route,
      context,
      animation,
      RepaintBoundary(child: _routeContent(context, child)),
    );
    if (flight != null) return flight;
    final pane = _desktopChat(
      route,
      context,
      animation,
      RepaintBoundary(child: child),
    );
    if (pane != null) return pane;
    // Slide only — FadeTransition over FrostedBar breaks BackdropFilter
    // sampling on Impeller until opacity reaches 1.
    if (route.fullscreenDialog) {
      final offset = _vertical.animate(animation);
      return SlideTransition(
        position: offset,
        // 过渡期间整页作为缓存图层移动，避免壁纸/玻璃逐帧重绘与残影。
        child: RepaintBoundary(child: _routeContent(context, child)),
      );
    }

    // 只让前景页滑动，背景页保持静止：返回时不再出现“背景慢慢往右滑动”
    // 的双层移动感（也是转场卡顿/重绘的主要来源）。
    final primary = MotionLevel.of(context) == MotionLevel.light
        ? Tween(begin: const Offset(1, 0), end: Offset.zero)
              .chain(
                CurveTween(
                  curve: const Interval(0, .55, curve: Curves.easeOutCubic),
                ),
              )
              .animate(animation)
        : _horizontal.animate(animation);
    return SlideTransition(
      position: primary,
      textDirection: Directionality.of(context),
      child: _depth(
        context,
        animation,
        RepaintBoundary(child: _routeContent(context, child)),
      ),
    );
  }
}

class NavoCupertinoPageTransitionsBuilder
    extends CupertinoPageTransitionsBuilder {
  const NavoCupertinoPageTransitionsBuilder();

  // Timed navigation and interactive back share the same mounted route.
  // Repaint boundaries isolate invalidations; they do not freeze live media.
  @override
  Duration get transitionDuration => AppDuration.pageTransition;

  @override
  Duration get reverseTransitionDuration => AppDuration.pageTransitionReverse;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (AppMotion.reduced(context)) {
      return RepaintBoundary(child: _routeContent(context, child));
    }
    final flight = _mediaFlight(
      route,
      context,
      animation,
      RepaintBoundary(child: _routeContent(context, child)),
    );
    if (flight != null) return flight;
    // 与 Android 一致：只让前景页全宽滑入，禁用 Cupertino 的
    // secondaryAnimation，否则压入新页时老页面会向左移动，表现为背景
    // “闪一下”。整页仍作为缓存图层移动，避免玻璃/壁纸逐帧重绘。
    return super.buildTransitions(
      route,
      context,
      animation,
      kAlwaysDismissedAnimation,
      _depth(
        context,
        animation,
        RepaintBoundary(child: _routeContent(context, child)),
      ),
    );
  }
}

/// Cupertino-looking macOS transition without Cupertino's horizontal back
/// gesture detector. A click-drag beginning near the route edge is commonly a
/// text selection on desktop, not navigation intent.
class NavoMacOsPageTransitionsBuilder extends PageTransitionsBuilder {
  const NavoMacOsPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppDuration.pageTransition;

  @override
  Duration get reverseTransitionDuration => AppDuration.pageTransitionReverse;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final content = RepaintBoundary(child: _routeContent(context, child));
    if (AppMotion.reduced(context)) return content;
    final pane = _desktopChat(route, context, animation, content);
    if (pane != null) return pane;
    if (route.fullscreenDialog) {
      return CupertinoFullscreenDialogTransition(
        primaryRouteAnimation: animation,
        secondaryRouteAnimation: kAlwaysDismissedAnimation,
        linearTransition: false,
        child: content,
      );
    }
    return CupertinoPageTransition(
      primaryRouteAnimation: animation,
      secondaryRouteAnimation: kAlwaysDismissedAnimation,
      linearTransition: false,
      child: _depth(context, animation, content),
    );
  }
}
