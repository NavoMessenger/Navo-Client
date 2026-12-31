//
//  desktop.dart
//
//  Shared desktop-platform helpers: platform detection, Esc-to-dismiss,
//  clickable/hover wrappers, adaptive sheets, and shortcut intents.
//

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/app_chrome_layout.dart';
import '../app/independent_window_coordinator.dart';
import '../desktop_aux/desktop_aux_window_protocol.dart';
import '../tdlib/td_client.dart';
import 'adaptive_anchored_surface.dart';
import 'confirm_dialog.dart';
import 'overlay_frame.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';
import '../theme/navo_motion.dart';

/// True on macOS / Windows / Linux (not web, not mobile).
bool get isDesktopPlatform =>
    !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

/// True on macOS desktop (unified transparent titlebar + traffic lights).
bool get isMacDesktop => !kIsWeb && Platform.isMacOS;

/// Navigation chrome follows the current window, including on foldables.
bool isSplitChrome(BuildContext context) {
  final scoped = AppChromeLayoutScope.maybeSplitOf(context);
  if (scoped != null) return scoped;
  return AppChromeLayout.fromMediaQuery(MediaQuery.of(context)).split;
}

EditableText? get focusedEditableText {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  final widget = context.widget;
  if (widget is EditableText) return widget;
  return context.findAncestorWidgetOfExactType<EditableText>();
}

bool get isEditableTextFocused => focusedEditableText != null;

bool get isTextInputComposing {
  final composing = focusedEditableText?.controller.value.composing;
  return composing != null && composing.isValid && !composing.isCollapsed;
}

/// Marks a subtree where taps should not dismiss the soft keyboard.
///
/// Used by the app-wide tap-outside dismiss so composer chrome (send / attach /
/// emoji) can be tapped without briefly unfocusing the [TextField].
class SoftKeyboardKeepAlive extends SingleChildRenderObjectWidget {
  const SoftKeyboardKeepAlive({super.key, required Widget child})
    : super(child: child);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderSoftKeyboardKeepAlive();
}

/// Marker render object for [SoftKeyboardKeepAlive].
class RenderSoftKeyboardKeepAlive extends RenderProxyBox {
  RenderSoftKeyboardKeepAlive({RenderBox? child}) : super(child);
}

/// Walks from [start] up the render tree looking for a keep-alive host.
RenderSoftKeyboardKeepAlive? findSoftKeyboardKeepAlive(RenderObject? start) {
  var node = start;
  while (node != null) {
    if (node is RenderSoftKeyboardKeepAlive) return node;
    node = node.parent;
  }
  return null;
}

/// True when a tap belongs to composer chrome or a text selection overlay.
///
/// Prefer this over ancestor-walk + size rect when [Transform.scale] or chrome
/// rebuilds make focused-field geometry unreliable.
bool isSoftKeyboardKeepAliveHit(Offset globalPosition, {required int viewId}) {
  final result = HitTestResult();
  WidgetsBinding.instance.hitTestInView(result, globalPosition, viewId);
  // Flutter mounts selection menus and drag handles in the root overlay.
  // Dismissing focus on pointer down destroys the menu before its tap fires.
  // Only exempt the text-selection overlay, not every selectable surface.
  var textField = false;
  var selection = false;
  for (final entry in result.path) {
    final target = entry.target;
    if (target is RenderSoftKeyboardKeepAlive) return true;
    if (target is RenderTapRegion && target.enabled) {
      if (target.groupId == EditableText) textField = true;
      if (target.groupId == SelectableRegion) selection = true;
    }
  }
  return textField && selection;
}

/// Disables an unmodified desktop shortcut while a text editor owns focus.
///
/// Returning a no-op from [Action.invoke] still consumes the key. Disabling the
/// action lets EditableText and platform IMEs receive candidate-navigation keys.
class TextInputGuardedAction<T extends Intent> extends Action<T> {
  TextInputGuardedAction({required this.onInvoke});

  final Object? Function(T intent) onInvoke;

  @override
  bool isEnabled(T intent) => !isEditableTextFocused;

  @override
  Object? invoke(T intent) => onInvoke(intent);
}

/// Top inset for content under a macOS unified titlebar. Zero elsewhere.
double get desktopTitleBarPadding =>
    isMacDesktop ? AppMetric.desktopTitleBarHeight : 0;

/// Leading inset so controls clear macOS traffic lights in the top-left.
double get desktopTrafficLightLeading =>
    isMacDesktop ? AppMetric.desktopTitleBarLeading : 0;

/// Merges desktop titlebar clearance into [MediaQuery] padding/viewPadding.
MediaQueryData withDesktopTitleBarPadding(MediaQueryData media) {
  if (!isMacDesktop) return media;
  final top = media.padding.top < AppMetric.desktopTitleBarHeight
      ? AppMetric.desktopTitleBarHeight
      : media.padding.top;
  return media.copyWith(
    padding: media.padding.copyWith(top: top),
    viewPadding: media.viewPadding.copyWith(
      top: media.viewPadding.top < AppMetric.desktopTitleBarHeight
          ? AppMetric.desktopTitleBarHeight
          : media.viewPadding.top,
    ),
  );
}

/// Wraps [child] so Escape invokes [onEscape] (typically dismiss / pop).
///
/// Autofocuses an internal [FocusNode] so key events reach it even when no
/// text field is focused. Safe to use on mobile — Escape simply never arrives.
class EscDismissible extends StatefulWidget {
  const EscDismissible({
    super.key,
    required this.onEscape,
    required this.child,
    this.enabled = true,
    this.autofocus = true,
  });

  final VoidCallback onEscape;
  final Widget child;
  final bool enabled;
  final bool autofocus;

  @override
  State<EscDismissible> createState() => _EscDismissibleState();
}

class _EscDismissibleState extends State<EscDismissible> {
  late final FocusNode _focus = FocusNode(debugLabel: 'EscDismissible');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (isEditableTextFocused) return KeyEventResult.ignored;
    widget.onEscape();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      child: widget.child,
    );
  }
}

/// Shared geometry for full-width interactive rows on desktop.
abstract final class DesktopRowStyle {
  static const BorderRadius borderRadius = BorderRadius.all(
    Radius.circular(AppRadius.control),
  );
  static const RoundedRectangleBorder shape = RoundedRectangleBorder(
    borderRadius: borderRadius,
  );
}

/// Desktop click cursor + optional hover wash around any tappable child.
class DesktopClickable extends StatefulWidget {
  const DesktopClickable({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.onLongPressStart,
    this.onSecondaryTapDown,
    this.borderRadius,
    this.hoverColor,
    this.enabled = true,
    this.tooltip,
    this.behavior = HitTestBehavior.opaque,
  });

  /// A full-width list row whose hover, pressed and focus states share the
  /// standard desktop row boundary.
  const DesktopClickable.row({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.onLongPressStart,
    this.onSecondaryTapDown,
    this.hoverColor,
    this.enabled = true,
    this.tooltip,
    this.behavior = HitTestBehavior.opaque,
  }) : borderRadius = DesktopRowStyle.borderRadius;

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureTapDownCallback? onSecondaryTapDown;
  final BorderRadius? borderRadius;
  final Color? hoverColor;
  final bool enabled;
  final String? tooltip;
  final HitTestBehavior behavior;

  @override
  State<DesktopClickable> createState() => _DesktopClickableState();
}

class _DesktopClickableState extends State<DesktopClickable> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focusVisible = false;
  final _focus = FocusNode(debugLabel: 'DesktopClickable');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool get _interactive =>
      widget.enabled &&
      (widget.onTap != null ||
          widget.onSecondaryTap != null ||
          widget.onLongPress != null ||
          widget.onLongPressStart != null ||
          widget.onSecondaryTapDown != null);

  @override
  void didUpdateWidget(DesktopClickable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_interactive) _hovered = false;
    if (!widget.enabled || widget.onTap == null) {
      _pressed = false;
      _focusVisible = false;
    }
  }

  void _feedback({bool? hover, bool? press}) {
    if (!mounted) return;
    final h = hover ?? _hovered;
    final p = press ?? _pressed;
    if (h == _hovered && p == _pressed) return;
    setState(() {
      _hovered = h;
      _pressed = p;
    });
  }

  @override
  Widget build(BuildContext context) {
    final interactive = _interactive;
    final row = widget.borderRadius == DesktopRowStyle.borderRadius;
    final duration = AppMotion.pressDuration(context, pressed: _pressed);
    Widget child = MouseRegion(
      cursor: interactive ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: interactive ? (_) => _feedback(hover: true) : null,
      onExit: (_) => _feedback(hover: false, press: false),
      child: GestureDetector(
        behavior: widget.behavior,
        onTap: widget.enabled ? widget.onTap : null,
        onTapDown: interactive && widget.onTap != null
            ? (event) => _feedback(
                press: true,
                hover: event.kind == PointerDeviceKind.touch ? false : null,
              )
            : null,
        onTapUp: interactive && widget.onTap != null
            ? (_) => _feedback(press: false)
            : null,
        onTapCancel: interactive && widget.onTap != null
            ? () => _feedback(press: false)
            : null,
        onSecondaryTap: widget.enabled ? widget.onSecondaryTap : null,
        onSecondaryTapDown: widget.enabled ? widget.onSecondaryTapDown : null,
        onLongPress: widget.enabled ? widget.onLongPress : null,
        onLongPressStart: widget.enabled ? widget.onLongPressStart : null,
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.enter,
          decoration: BoxDecoration(
            color: !interactive
                ? null
                : _pressed
                ? context.colors.pressed
                : _hovered
                ? (widget.hoverColor ?? context.colors.hover)
                : null,
            borderRadius: widget.borderRadius,
          ),
          foregroundDecoration: _focusVisible && interactive
              ? BoxDecoration(
                  borderRadius: widget.borderRadius,
                  border: Border.all(
                    color: context.colors.linkBlue,
                    width: AppMetric.focusRingWidth,
                  ),
                )
              : null,
          // Wide rows use a wash only. Scaling them shifts text and dividers.
          child: row
              ? widget.child
              : AnimatedScale(
                  duration: duration,
                  curve: AppMotion.enter,
                  scale:
                      interactive && _pressed && MotionLevel.of(context).spatial
                      ? MotionLevel.of(context) == MotionLevel.rich
                            ? .964
                            : .985
                      : 1,
                  child: widget.child,
                ),
        ),
      ),
    );
    child = FocusableActionDetector(
      focusNode: _focus,
      enabled: widget.enabled && widget.onTap != null,
      onShowFocusHighlight: (value) => setState(() => _focusVisible = value),
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: {
        ActivateIntent: _DesktopActivateAction(
          _focus,
          widget.enabled ? widget.onTap : null,
        ),
      },
      child: Semantics(
        button: widget.onTap != null ? true : null,
        enabled: widget.onTap != null ? widget.enabled : null,
        label: !isDesktopPlatform && widget.tooltip?.isNotEmpty == true
            ? widget.tooltip
            : null,
        child: child,
      ),
    );

    final tip = widget.tooltip;
    if (tip != null && tip.isNotEmpty && isDesktopPlatform) {
      child = Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 400),
        child: child,
      );
    }
    return child;
  }
}

// Let editable descendants and their own shortcuts handle activation keys.
class _DesktopActivateAction extends Action<ActivateIntent> {
  _DesktopActivateAction(this.focus, this.callback);
  final FocusNode focus;
  final VoidCallback? callback;

  @override
  bool isEnabled(ActivateIntent intent) =>
      focus.hasPrimaryFocus && callback != null;

  @override
  Object? invoke(ActivateIntent intent) {
    callback?.call();
    return null;
  }
}

/// Desktop scrollbar-friendly scroll behavior (mouse drag + visible thumbs).
class DesktopScrollBehavior extends MaterialScrollBehavior {
  const DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (!isDesktopPlatform) {
      return super.buildScrollbar(context, child, details);
    }
    // A list with its own scrollbar must not get a second interactive thumb.
    // Nested scrollers with independent controllers still get their own.
    if (details.controller != null &&
        context.findAncestorWidgetOfExactType<Scrollbar>()?.controller ==
            details.controller) {
      return child;
    }
    switch (axisDirectionToAxis(details.direction)) {
      case Axis.horizontal:
        return child;
      case Axis.vertical:
        return Scrollbar(
          controller: details.controller,
          thumbVisibility: true,
          trackVisibility: false,
          interactive: true,
          child: child,
        );
    }
  }
}

/// Chat transcript scroll: scrollbar styling from [DesktopScrollBehavior],
/// but mouse is excluded from [dragDevices] so bubble text selection can claim
/// mouse drags. Touch / trackpad / stylus still drag-scroll to find messages.
class ChatTranscriptScrollBehavior extends DesktopScrollBehavior {
  const ChatTranscriptScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

/// Show a modal bottom sheet on mobile, or a constrained centered dialog on
/// desktop (Telegram Desktop style pickers).
Future<T?> showAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool? isScrollControlled,
  OverlayScrollMode? scrollMode,
  Color? backgroundColor,
  double desktopMaxWidth = 420,
  double desktopMaxHeightFraction = 0.78,
}) {
  assert(
    scrollMode == null || isScrollControlled == null,
    'Use scrollMode or isScrollControlled, not both.',
  );
  return showOverlayRoute<T>(
    context: context,
    maxWidth: desktopMaxWidth,
    heightFraction: desktopMaxHeightFraction,
    scrollMode:
        scrollMode ??
        (isScrollControlled == false
            ? OverlayScrollMode.shell
            : OverlayScrollMode.content),
    builder: (ctx) => Material(
      color: backgroundColor == null || backgroundColor.a < 1
          ? opaqueSurfaceColor(ctx, elevated: true)
          : backgroundColor,
      child: builder(ctx),
    ),
  );
}

/// Opens media (send preview / image / video / file) as a fullscreen page on
/// mobile, or a centered floating panel on desktop so the chat window stays
/// visible around the edges.
Future<T?> showAdaptiveMediaRoute<T>({
  Rect? source,
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  double maxWidthFraction = 0.82,
  double maxHeightFraction = 0.88,
  double? maxWidth,
  double? minWidth,
  double? minHeight,
  double? maxHeight,
  bool compactDialog = false,
  Color barrierColor = const Color(0x8C000000),
  Color panelColor = const Color(0xC7000000),
  bool? rootNavigator,
}) {
  final windows = IndependentWindowCoordinator.instance;
  if (isDesktopPlatform && !compactDialog && windows.isDesktopBackend) {
    final candidate = builder(context);
    if (candidate is DesktopAuxMediaLaunchable) {
      final launchable = candidate as DesktopAuxMediaLaunchable;
      return windows
          .openMedia(
            context,
            MediaSurfaceRequest(
              accountSlot: TdClient.shared.activeSlot,
              payload: launchable.desktopMediaRequest(),
            ),
          )
          .then<T?>((opened) {
            if (opened || !context.mounted) return null;
            // The coordinator owns the retry prompt. A desktop request must
            // not silently create a second, mobile-style viewer in the root.
            return null;
          });
    }
  }
  if (!isDesktopPlatform && !compactDialog) {
    return showFullscreenMediaPage<T>(
      source: source,
      context: context,
      builder: (routeContext) => glass.GlassPage(
        enableBackgroundSampling: false,
        child: builder(routeContext),
      ),
      rootNavigator: rootNavigator ?? true,
    );
  }

  return showGlassModalPanel<T>(
    context: context,
    // Constrain the glass frame itself. Constraining only its inner Material
    // leaves a nearly fullscreen, empty glass panel around compact pickers.
    maxWidth: maxWidth ?? MediaQuery.sizeOf(context).width * maxWidthFraction,
    heightFraction: maxHeightFraction,
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      final widthCap = maxWidth ?? size.width * maxWidthFraction;
      final heightCap = maxHeight ?? size.height * maxHeightFraction;
      final resolvedMinWidth = minWidth ?? (compactDialog ? 280.0 : 420.0);
      final resolvedMinHeight = minHeight ?? (compactDialog ? 0.0 : 320.0);
      final horizontalMargin = compactDialog ? 20.0 : 24.0;
      final constraints = normalizeViewportConstraints(
        viewport: size,
        maxWidth: math.max(widthCap, compactDialog ? 280.0 : 480.0),
        maxHeight: heightCap,
        minWidth: resolvedMinWidth,
        minHeight: resolvedMinHeight,
        padding: EdgeInsets.symmetric(
          horizontal: horizontalMargin,
          vertical: 12,
        ),
      );
      return Center(
        widthFactor: 1,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: constraints,
          child: Material(
            color: opaqueSurfaceColor(ctx, elevated: true),
            child: builder(ctx),
          ),
        ),
      );
    },
    isDismissible: barrierDismissible,
    useRootNavigator: true,
  );
}

/// Media covers the shell's safe-area margins; controls own their safe insets.
/// Capturing the originating theme retains page-specific appearance overrides.
Future<T?> showFullscreenMediaPage<T>({
  Rect? source,
  required BuildContext context,
  required WidgetBuilder builder,
  bool rootNavigator = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: rootNavigator);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<T>(
    MaterialPageRoute<T>(
      fullscreenDialog: true,
      settings: RouteSettings(
        arguments: {
          'navo.navigation.category': 'media',
          if (source != null && source.isFinite && !source.isEmpty)
            'navo.media.source': source,
        },
      ),
      builder: (routeContext) => themes.wrap(builder(routeContext)),
    ),
  );
}

/// Intent used by desktop [Shortcuts] for Escape.
class EscapeIntent extends Intent {
  const EscapeIntent();
}

/// Intent: open chat-list search (Cmd/Ctrl+F).
class OpenSearchIntent extends Intent {
  const OpenSearchIntent();
}

/// Intent: switch main tab by visible index (0-based among visible tabs).
class SwitchTabIntent extends Intent {
  const SwitchTabIntent(this.visibleIndex);
  final int visibleIndex;
}

/// Intent: move chat-list selection up/down.
class NavigateChatListIntent extends Intent {
  const NavigateChatListIntent(this.delta);
  final int delta;
}

/// Intent: activate / open the current chat-list selection.
class ActivateChatListIntent extends Intent {
  const ActivateChatListIntent();
}

/// Intent: clear reply draft / composer reply chip.
class ClearReplyIntent extends Intent {
  const ClearReplyIntent();
}

/// Intent: scroll the message list (PageUp/PageDown/Home/End).
class ScrollTranscriptIntent extends Intent {
  const ScrollTranscriptIntent(this.kind);
  final ScrollTranscriptKind kind;
}

enum ScrollTranscriptKind { pageUp, pageDown, home, end }

/// Intent: adjust interface scale (Cmd+= / Cmd+- / Cmd+0).
class ZoomInterfaceIntent extends Intent {
  const ZoomInterfaceIntent(this.delta, {this.reset = false});
  final double delta;
  final bool reset;
}
