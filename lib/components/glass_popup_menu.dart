import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../theme/glass_motion_coordinator.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/navo_motion.dart';
import 'overlay_frame.dart';

/// Typed result; business logic runs after the menu route has exited.
class NavoMenuItem<T> extends StatelessWidget {
  const NavoMenuItem({
    super.key,
    required this.title,
    required this.value,
    this.subtitle,
    this.icon,
    this.trailing,
    this.enabled = true,
    this.destructive = false,
  });
  final String title;
  final String? subtitle;
  final T value;
  final Widget? icon;
  final Widget? trailing;
  final bool enabled;
  final bool destructive;
  @override
  Widget build(BuildContext context) => Text(title);
}

class GlassPopupMenu<T> extends StatefulWidget {
  const GlassPopupMenu({
    super.key,
    required this.trigger,
    required this.items,
    this.onSelected,
    this.tooltip,
    this.menuWidth = 220,
    this.menuBorderRadius = 18,
    this.itemBorderRadius = 12,
    this.menuHeight,
  });
  final Widget trigger;
  final List<Widget> items;
  final ValueChanged<T>? onSelected;
  final String? tooltip;
  final double menuWidth, menuBorderRadius, itemBorderRadius;
  final double? menuHeight;
  @override
  State<GlassPopupMenu<T>> createState() => _GlassPopupMenuState<T>();
}

class _GlassPopupMenuState<T> extends State<GlassPopupMenu<T>> {
  bool _open = false;
  Future<void> _show() async {
    if (_open) return;
    final box = context.findRenderObject();
    final overlay = Overlay.of(
      context,
      rootOverlay: true,
    ).context.findRenderObject();
    if (box is! RenderBox || overlay is! RenderBox) return;
    _open = true;
    try {
      final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
      final result = await showGlassPopupMenu<T>(
        context: context,
        position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
        items: widget.items,
        menuWidth: widget.menuWidth,
        menuBorderRadius: widget.menuBorderRadius,
        itemBorderRadius: widget.itemBorderRadius,
        menuHeight: widget.menuHeight,
      );
      if (mounted && result != null) widget.onSelected?.call(result);
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!OverlayVisualSpec.of(context).plain &&
        !MediaQuery.disableAnimationsOf(context)) {
      return _NativeMenu<T>(config: widget);
    }
    final child = Semantics(
      button: true,
      label: widget.tooltip,
      child: InkWell(
        onTap: _show,
        borderRadius: BorderRadius.circular(AppRadius.control),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          child: Center(widthFactor: 1, heightFactor: 1, child: widget.trigger),
        ),
      ),
    );
    return widget.tooltip == null
        ? child
        : Tooltip(message: widget.tooltip!, child: child);
  }
}

/// Retains the package's trigger-to-menu morph in standard/immersive mode.
/// The controller reports visibility through the entire closing spring.
class _NativeMenu<T> extends StatefulWidget {
  const _NativeMenu({required this.config});
  final GlassPopupMenu<T> config;
  @override
  State<_NativeMenu<T>> createState() => _NativeMenuState<T>();
}

class _NativeMenuState<T> extends State<_NativeMenu<T>> {
  final _controller = glass.GlassMenuController();
  Object? _lease;
  bool _observingClose = false;
  VoidCallback? _afterClose;
  bool _disposed = false;

  void _trackOpen() {
    scheduleMicrotask(() {
      if (!mounted || !_controller.isOpen || _lease != null) return;
      _lease = GlassLightArbiter.shared.acquireOverlay();
    });
  }

  void _closed() {
    if (_disposed || _observingClose) return;
    _observingClose = true;
    _observeClose();
  }

  void _observeClose() {
    // Upstream onClose reports the start of the spring, not overlay removal.
    // Observe only frames the spring/application already produces. Unlike a
    // periodic timer this never wakes an idle or suspended app to poll.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      if (_controller.isOpen) {
        _observeClose();
        return;
      }
      _observingClose = false;
      final lease = _lease;
      _lease = null;
      if (lease != null) GlassLightArbiter.shared.release(lease);
      final action = _afterClose;
      _afterClose = null;
      if (mounted) action?.call();
    });
  }

  void _choose(VoidCallback action) {
    if (_afterClose != null) return;
    _afterClose = action;
    _controller.close();
    _closed();
  }

  @override
  void dispose() {
    _disposed = true;
    _observingClose = false;
    _afterClose = null;
    _controller.close();
    if (_lease != null) GlassLightArbiter.shared.release(_lease!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final padding = MediaQuery.paddingOf(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final availableWidth = math.max(
      0.0,
      MediaQuery.sizeOf(context).width - padding.horizontal - 16,
    );
    Widget trigger = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      child: Center(widthFactor: 1, heightFactor: 1, child: config.trigger),
    );
    if (config.tooltip != null)
      trigger = Tooltip(message: config.tooltip!, child: trigger);
    return Listener(
      onPointerUp: (_) => _trackOpen(),
      child: Focus(
        onKeyEvent: (_, event) {
          _trackOpen();
          return KeyEventResult.ignored;
        },
        child: glass.GlassMenu(
          controller: _controller,
          trigger: trigger,
          onClose: _closed,
          settings: overlayGlassSettings(context),
          quality: OverlayVisualSpec.of(context).quality,
          menuWidth: math.min(config.menuWidth, availableWidth),
          menuBorderRadius: config.menuBorderRadius,
          itemBorderRadius: config.itemBorderRadius,
          menuPadding: EdgeInsets.fromLTRB(
            8 + padding.left,
            8 + padding.top,
            8 + padding.right,
            8 + math.max(padding.bottom, keyboardInset),
          ),
          menuHeight: config.menuHeight,
          items: [
            for (final item in config.items)
              if (item is NavoMenuItem<T>)
                glass.GlassMenuItem(
                  title: item.title,
                  subtitle: item.subtitle,
                  icon: item.icon,
                  trailing: item.trailing,
                  enabled: item.enabled,
                  isDestructive: item.destructive,
                  onTap: () =>
                      _choose(() => config.onSelected?.call(item.value)),
                )
              else if (item is glass.GlassMenuItem)
                glass.GlassMenuItem(
                  title: item.title,
                  icon: item.icon,
                  subtitle: item.subtitle,
                  trailing: item.trailing,
                  enabled: item.enabled,
                  isDestructive: item.isDestructive,
                  isSelected: item.isSelected,
                  maxLines: item.maxLines,
                  titleStyle: item.titleStyle,
                  subtitleStyle: item.subtitleStyle,
                  onTap: () => _choose(item.onTap),
                )
              else
                item,
          ],
        ),
      ),
    );
  }
}

class _MenuSelection {
  const _MenuSelection({this.value, this.callback});
  final Object? value;
  final VoidCallback? callback;
}

Future<T?> showGlassPopupMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<Widget> items,
  double menuWidth = 240,
  double menuBorderRadius = 18,
  double itemBorderRadius = 12,
  double? menuHeight,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final lease = GlassLightArbiter.shared.acquireOverlay();
  final reduced =
      AppMotion.reduced(context) ||
      OverlayVisualSpec.of(context, listen: false).plain;
  final level = MotionLevel.of(context);
  final viewport = MediaQuery.sizeOf(context);
  final anchor = Alignment(
    ((position.left - position.right) / math.max(1, viewport.width)).clamp(
      -1.0,
      1.0,
    ),
    ((position.top - position.bottom) / math.max(1, viewport.height)).clamp(
      -1.0,
      1.0,
    ),
  );
  final route = RawDialogRoute<_MenuSelection>(
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: reduced ? Duration.zero : level.time(90, 155, 205),
    transitionBuilder: (ctx, animation, secondary, child) =>
        reduced || !level.spatial
        ? child
        : ScaleTransition(
            alignment: anchor,
            scale: Tween(
              begin: level == MotionLevel.rich ? .94 : .975,
              end: 1.0,
            ).chain(CurveTween(curve: AppMotion.enter)).animate(animation),
            child: child,
          ),
    pageBuilder: (ctx, animation, secondary) => LayoutBuilder(
      builder: (ctx, box) {
        final padding = MediaQuery.paddingOf(ctx);
        final keyboardInset = MediaQuery.viewInsetsOf(ctx).bottom;
        final safeLeft = padding.left + 8;
        final safeRight = box.maxWidth - padding.right - 8;
        final safeTop = padding.top + 8;
        final safeBottom = math.max(
          safeTop,
          box.maxHeight - math.max(padding.bottom, keyboardInset) - 8,
        );
        final width = math.min(menuWidth, math.max(0.0, safeRight - safeLeft));
        // The keyboard or a resized window can move the anchor off screen.
        // Measure the space from the same clamped edges used for placement.
        final anchorBottom = (box.maxHeight - position.bottom).clamp(
          safeTop,
          safeBottom,
        );
        final anchorTop = position.top.clamp(safeTop, safeBottom);
        final below = math.max(0.0, safeBottom - anchorBottom);
        final above = math.max(0.0, anchorTop - safeTop);
        final down =
            below >= math.min(menuHeight ?? 300, 300) || below >= above;
        final height = math.min(
          menuHeight ?? double.infinity,
          down ? below : above,
        );
        return Stack(
          children: [
            Positioned(
              left: position.left.clamp(
                safeLeft,
                math.max(safeLeft, safeRight - width),
              ),
              top: down ? anchorBottom : null,
              bottom: down ? null : box.maxHeight - anchorTop,
              width: width,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: height),
                child: Focus(
                  autofocus: true,
                  skipTraversal: true,
                  onKeyEvent: (node, event) {
                    // Let focused items and embedded editors keep their own shortcuts.
                    if (node.hasPrimaryFocus && event is KeyDownEvent) {
                      final key = event.logicalKey;
                      if (key == LogicalKeyboardKey.arrowDown ||
                          key == LogicalKeyboardKey.arrowUp) {
                        final targets = node.traversalDescendants;
                        if (targets.isNotEmpty) {
                          final target = key == LogicalKeyboardKey.arrowDown
                              ? targets.first
                              : targets.last;
                          FocusTraversalPolicy.defaultTraversalRequestFocusCallback(
                            target,
                            duration: AppMotion.duration(
                              ctx,
                              AppDuration.instant,
                            ),
                            curve: AppMotion.enter,
                            alignmentPolicy: key == LogicalKeyboardKey.arrowDown
                                ? ScrollPositionAlignmentPolicy
                                      .keepVisibleAtStart
                                : ScrollPositionAlignmentPolicy
                                      .keepVisibleAtEnd,
                          );
                          return KeyEventResult.handled;
                        }
                      }
                    }
                    if (event is KeyDownEvent &&
                        event.logicalKey == LogicalKeyboardKey.escape) {
                      Navigator.of(ctx).pop();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: OverlayFrame(
                    lease: lease,
                    radius: menuBorderRadius,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final item in items)
                            if (item is NavoMenuItem<T>)
                              ListTile(
                                enabled: item.enabled,
                                leading: item.icon,
                                trailing: item.trailing,
                                subtitle: item.subtitle == null
                                    ? null
                                    : Text(item.subtitle!),
                                title: Text(
                                  item.title,
                                  style: TextStyle(
                                    color: item.destructive
                                        ? Theme.of(ctx).colorScheme.error
                                        : null,
                                  ),
                                ),
                                onTap: () => Navigator.of(
                                  ctx,
                                ).pop(_MenuSelection(value: item.value)),
                              )
                            else if (item is glass.GlassMenuItem)
                              ListTile(
                                enabled: item.enabled,
                                leading: item.icon,
                                selected: item.isSelected,
                                trailing: item.trailing,
                                title: Text(
                                  item.title,
                                  style:
                                      item.titleStyle?.copyWith(
                                        color: item.isDestructive
                                            ? Theme.of(ctx).colorScheme.error
                                            : item.titleStyle?.color,
                                      ) ??
                                      TextStyle(
                                        color: item.isDestructive
                                            ? Theme.of(ctx).colorScheme.error
                                            : null,
                                      ),
                                ),
                                subtitle: item.subtitle == null
                                    ? null
                                    : Text(
                                        item.subtitle!,
                                        style: item.subtitleStyle,
                                      ),
                                onTap: () => Navigator.of(
                                  ctx,
                                ).pop(_MenuSelection(callback: item.onTap)),
                              )
                            else
                              item,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  _MenuSelection? selected;
  try {
    selected = await navigator.push(route);
    await route.completed;
  } finally {
    GlassLightArbiter.shared.release(lease);
  }
  if (context.mounted) selected?.callback?.call();
  final value = selected?.value;
  return value is T ? value : null;
}
