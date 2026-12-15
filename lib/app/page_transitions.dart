import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'route_work_scope.dart';

Widget _routeContent(BuildContext context, Widget child) => switch (Theme.of(
  context,
).platform) {
  TargetPlatform.iOS || TargetPlatform.android => RouteWorkScope(child: child),
  _ => child,
};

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
    final primary = _horizontal.animate(animation);
    return SlideTransition(
      position: primary,
      textDirection: Directionality.of(context),
      child: RepaintBoundary(child: _routeContent(context, child)),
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
    // 与 Android 一致：只让前景页全宽滑入，禁用 Cupertino 的
    // secondaryAnimation，否则压入新页时老页面会向左移动，表现为背景
    // “闪一下”。整页仍作为缓存图层移动，避免玻璃/壁纸逐帧重绘。
    return super.buildTransitions(
      route,
      context,
      animation,
      kAlwaysDismissedAnimation,
      RepaintBoundary(child: _routeContent(context, child)),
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
      child: content,
    );
  }
}
