import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/app_chrome_layout.dart';
import 'app_icons.dart';
import 'navo_control_style.dart';
import 'navo_feedback.dart';
import 'section_label.dart';
import 'search_field.dart';
import '../theme/app_theme.dart';
import '../theme/glass_motion_coordinator.dart';
import '../theme/glass_surface_style.dart';
import '../theme/glass_visual_policy.dart';
import '../theme/navo_motion.dart';
import '../theme/shared_glass_material_scope.dart';

Widget _withImmersiveFlow(
  BuildContext context, {
  required Widget child,
  required BorderRadius borderRadius,
  GlassFlowRole role = GlassFlowRole.control,
  bool enabled = true,
}) {
  return NavoGlassFlowSurface(
    borderRadius: borderRadius,
    flowRole: role,
    enabled: enabled,
    child: child,
  );
}

/// Finite interaction feedback around the library-owned material and edge.
class _GlassControlFrame extends StatefulWidget {
  const _GlassControlFrame({required this.child, this.interactive = false});
  final Widget child;
  final bool interactive;
  @override
  State<_GlassControlFrame> createState() => _GlassControlFrameState();
}

class _GlassControlFrameState extends State<_GlassControlFrame>
    with WidgetsBindingObserver {
  bool _hovered = false, _active = true;
  int? _pointer;
  Offset _origin = Offset.zero;
  Offset _pressPoint = Offset.zero;
  bool get _pressed => _pointer != null;

  @override
  void didUpdateWidget(_GlassControlFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.interactive) {
      _pointer = null;
      _hovered = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_active == active) return;
    _active = active;
    // An idle control has nothing to reset or animate on focus changes.
    if (!_pressed && !_hovered) return;
    _reset();
  }

  void _reset() {
    if (!_pressed && !_hovered) return;
    setState(() {
      _hovered = false;
      _pointer = null;
    });
  }

  void _release(PointerEvent event) {
    if (event.pointer == _pointer) setState(() => _pointer = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.interactive) return widget.child;
    final level = MotionLevel.of(context);
    final allowed = level.spatial && glassMotionAllowed(context);
    final motion = allowed && _active;
    final settings = MediaQuery.gestureSettingsOf(context);
    return MouseRegion(
      onEnter: allowed
          ? (_) {
              if (_active && !_hovered) setState(() => _hovered = true);
            }
          : null,
      onExit: (_) => _reset(),
      // Observe feedback only. The original button still owns the gesture.
      child: Listener(
        onPointerDown: allowed
            ? (event) {
                if (!_active || _pressed || event.buttons != kPrimaryButton) {
                  return;
                }
                setState(() {
                  _pointer = event.pointer;
                  _origin = event.position;
                  _pressPoint = event.localPosition;
                  if (event.kind == PointerDeviceKind.touch) _hovered = false;
                });
              }
            : null,
        onPointerMove: (event) {
          if (event.pointer != _pointer) return;
          final slop = computeHitSlop(event.kind, settings);
          if ((event.position - _origin).distanceSquared > slop * slop) {
            _release(event);
          }
        },
        onPointerUp: _release,
        onPointerCancel: _release,
        child: AnimatedScale(
          scale: !motion
              ? 1
              : (_pressed
                    ? level == MotionLevel.rich
                          ? .953
                          : .98
                    : (_hovered ? 1.01 : 1)),
          duration: motion
              ? AppMotion.pressDuration(context, pressed: _pressed)
              : Duration.zero,
          curve: level == MotionLevel.rich && !_pressed
              ? Curves.easeOutBack
              : AppMotion.enter,
          child: CustomPaint(
            foregroundPainter: motion && _pressed && level == MotionLevel.rich
                ? _TouchLight(_pressPoint)
                : null,
            child: widget.child,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class NavoGlassFlowSurface extends StatelessWidget {
  const NavoGlassFlowSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.flowRole = GlassFlowRole.control,
    this.insets = EdgeInsets.zero,
    this.enabled = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final GlassFlowRole flowRole;
  final EdgeInsets insets;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // Keep the same parent when an automatic quality change disables
    // motion. Reparenting here loses focus and live gesture recognizers.
    return GlassMotionFocus(
      enabled: enabled && glassMotionAllowed(context),
      borderRadius: borderRadius,
      flowRole: flowRole,
      insets: insets,
      child: child,
    );
  }
}

/// Shared page shell for independent routes. Content stays opaque; glass is
/// reserved for the navigation/control chrome above it.
class NavoGlassScaffold extends StatelessWidget {
  const NavoGlassScaffold({
    super.key,
    required this.body,
    this.appBar,
    this.bottomBar,
    this.floatingActionButton,
    this.bottomSheet,
    this.backgroundColor,
    this.resizeToAvoidBottomInset = true,
  });

  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? bottomBar;
  final Widget? floatingActionButton;
  final Widget? bottomSheet;
  final Color? backgroundColor;
  final bool resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    // GlassScaffold hoists eligible bar sampling and excludes overlapping
    // body surfaces and overlays from its chrome group.
    return glass.GlassScaffold(
      body: body,
      appBar: appBar,
      bottomBar: bottomBar,
      bodyOverlays: [
        if (bottomSheet case final sheet?)
          Positioned(left: 0, right: 0, bottom: 0, child: sheet),
        if (floatingActionButton case final action?)
          Positioned(right: 16, bottom: 16, child: action),
      ],
      backgroundColor: backgroundColor ?? opaqueSurfaceColor(context),
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      extendBody: false,
      edgeFade: false,
    );
  }
}

class NavoGlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const NavoGlassAppBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
    this.pinnedLeading,
    this.pinnedActions,
    this.onBack,
    this.bottom,
    this.height = kToolbarHeight,
    this.centerTitle = false,
    this.padding = AppInsets.navHeader,
  });

  final Widget title;
  final Widget? leading;
  final List<Widget> actions;
  final List<glass.GlassBarItem>? pinnedLeading;
  final List<glass.GlassBarItem>? pinnedActions;
  final VoidCallback? onBack;
  final PreferredSizeWidget? bottom;
  final double height;
  final bool centerTitle;
  final EdgeInsetsGeometry padding;

  @override
  Size get preferredSize =>
      Size.fromHeight(height + (bottom?.preferredSize.height ?? 0));

  @override
  Widget build(BuildContext context) {
    final settings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: true,
      semantic: GlassSemantic.navigation,
      showShadow: true,
    );
    if (pinnedLeading != null || pinnedActions != null) {
      return glass.GlassAppBar.pinned(
        title: title,
        leading: pinnedLeading ?? const [],
        actions: pinnedActions ?? const [],
        onBack: onBack,
        bottom: bottom,
        toolbarHeight: height,
        centerTitle: centerTitle,
        padding: padding,
        backgroundColor: Colors.transparent,
        surfaceStyle: glass.GlassAppBarSurfaceStyle.transparent,
        buttonSettings: settings,
      );
    }
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    final effectiveLeading =
        leading ??
        (canPop
            ? NavoGlassIconButton(
                icon: Icon(NavoGlyph.back(context)),
                onPressed: () => Navigator.maybePop(context),
                semanticLabel: MaterialLocalizations.of(
                  context,
                ).backButtonTooltip,
                semantic: GlassSemantic.navigation,
              )
            : null);
    return glass.GlassAppBar(
      title: title,
      leading: effectiveLeading,
      actions:
          actions.isEmpty ||
              actions.any((action) => action is Flexible || action is Spacer)
          ? actions
          : [
              NavoActionRow(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: actions,
              ),
            ],
      bottom: bottom,
      toolbarHeight: height,
      centerTitle: centerTitle,
      padding: padding,
      backgroundColor: Colors.transparent,
      surfaceStyle: glass.GlassAppBarSurfaceStyle.transparent,
      buttonSettings: settings,
    );
  }
}

class NavoGlassCard extends StatelessWidget {
  const NavoGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.elevated = false,
    this.semantic = GlassSemantic.card,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final bool elevated;
  final GlassSemantic semantic;

  @override
  Widget build(BuildContext context) {
    final card = glassCard(
      semantic: semantic,
      blur: elevated ? GlassBlur.regular : GlassBlur.thin,
      borderRadius: BorderRadius.circular(AppRadius.card),
      padding: padding,
      showShadow: elevated,
      child: child,
    );
    if (margin == null) return card;
    return Padding(padding: margin!, child: card);
  }
}

class NavoGlassSection extends StatelessWidget {
  const NavoGlassSection({
    super.key,
    required this.children,
    this.title,
    this.padding = const EdgeInsets.fromLTRB(16, 10, 16, 10),
  });

  final String? title;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null) ...[
            NavoSectionLabel(
              title: Text(title!),
              padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
            ),
          ],
          glass.GlassGroupedSection(
            margin: EdgeInsets.zero,
            useOwnLayer: true,
            quality: glass.GlassQuality.minimal,
            shape: glassShapeFor(
              BorderRadius.circular(AppRadius.card),
              context.colors,
              brightness: Theme.of(context).brightness,
              highContrast: MediaQuery.highContrastOf(context),
            ),
            settings: glassSettingsFor(
              context,
              blur: GlassBlur.thin,
              factor: 1,
              enableBlur: true,
              material: GlassMaterial.regular,
              semantic: GlassSemantic.list,
              showShadow: false,
            ),
            children: children,
          ),
        ],
      ),
    );
  }
}

/// A consistent glass control surface for custom toolbars and bottom bars.
class NavoGlassToolbar extends StatelessWidget {
  const NavoGlassToolbar({
    super.key,
    required this.child,
    this.padding,
    this.enableBlur = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    return glassControlGroup(
      semantic: GlassSemantic.control,
      blur: GlassBlur.thick,
      enableBlur: enableBlur,
      material: GlassMaterial.elevated,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      showShadow: true,
      child: _GlassActionGroup(child: child),
    );
  }
}

/// One material shell for related actions, without concentric button shells.
class NavoGlassControlGroup extends StatelessWidget {
  const NavoGlassControlGroup({
    super.key,
    required this.children,
    this.height,
    this.surfaceHeight,
    this.padding = const EdgeInsets.symmetric(horizontal: 4),
  });

  final List<Widget> children;
  final double? height;

  /// Lets a compact toolbar retain full-size hit targets above its glass.
  final double? surfaceHeight;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final actions = _GlassActionGroup(
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
    final visualHeight = surfaceHeight;
    if (visualHeight != null) {
      return SizedBox(
        height: height,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 0,
              right: 0,
              height: visualHeight,
              child: IgnorePointer(
                child: glassSurface(
                  semantic: GlassSemantic.control,
                  borderRadius: BorderRadius.circular(visualHeight / 2),
                  child: const SizedBox.shrink(),
                ),
              ),
            ),
            Padding(padding: padding, child: actions),
          ],
        ),
      );
    }
    return glassControlGroup(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.circular(999),
      height: height,
      padding: padding,
      child: actions,
    );
  }
}

class _GlassActionGroup extends InheritedWidget {
  const _GlassActionGroup({required super.child});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassActionGroup>() != null;
  @override
  bool updateShouldNotify(_GlassActionGroup oldWidget) => false;
}

/// Shared sheet content shell. It keeps long sheets scrollable and prevents
/// ordinary actions from taking over the entire viewport.
class NavoGlassSheet extends StatelessWidget {
  const NavoGlassSheet({
    super.key,
    required this.child,
    this.scrollable = true,
    this.showHandle = true,
  });

  final Widget child;
  final bool scrollable;
  final bool showHandle;

  @override
  Widget build(BuildContext context) {
    final content = scrollable
        ? SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: child,
          )
        : child;
    return Material(
      color: opaqueSurfaceColor(context, elevated: true),
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight:
                MediaQuery.sizeOf(context).height *
                AppMetric.sheetMaxHeightFraction,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showHandle)
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.textSecondary.withValues(alpha: .4),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                ),
              Flexible(
                child: glass.AdaptiveLiquidGlassLayer(
                  quality: glassQualityFor(
                    context,
                    glassStyleOf(context),
                    semantic: GlassSemantic.overlay,
                  ),
                  child: content,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compatibility controls used by app-owned pages.  Keeping these adapters
/// in one place lets us migrate ordinary Material controls without changing
/// callbacks, focus behaviour, or business logic at every call site.
class NavoGlassButton extends StatelessWidget {
  const NavoGlassButton({
    super.key,
    required this.onPressed,
    this.child,
    this.icon,
    this.label,
    this.width,
    this.height = 44,
    this.enabled,
    this.prominent = false,
    this.tint,
    this.foregroundColor,
    this.borderRadius,
    this.semantic = GlassSemantic.control,
    this.focusNode,
  }) : assert(child != null || label != null || icon != null);

  final VoidCallback? onPressed;
  final Widget? child;
  final Widget? icon;
  final String? label;
  final double? width;
  final double height;
  final bool? enabled;
  final bool prominent;
  final Color? tint;
  final Color? foregroundColor;
  final double? borderRadius;
  final GlassSemantic semantic;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final effectiveEnabled = (enabled ?? true) && onPressed != null;
    final content =
        child ??
        (label != null && icon != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  icon!,
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(label!, overflow: TextOverflow.ellipsis),
                  ),
                ],
              )
            : label != null
            ? Text(label!, overflow: TextOverflow.ellipsis)
            : icon!);
    final primaryColor = (tint ?? context.colors.action).withValues(alpha: 1);
    final style = glassStyleOf(context);
    final neutralFill = opaqueSurfaceColor(
      context,
      elevated: true,
      style: style,
    );
    final enabledFill = prominent ? primaryColor : neutralFill;
    final stableFill = effectiveEnabled
        ? enabledFill
        : Color.lerp(
            enabledFill,
            neutralFill,
            prominent ? 0.48 : 0.18,
          )!.withValues(alpha: 1);
    final baseSettings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: true,
      material: prominent ? GlassMaterial.elevated : GlassMaterial.regular,
      style: style,
      semantic: semantic,
      // Prominent actions need a stable high-contrast base. Merely tinting the
      // neutral glass produces an almost invisible strip on top of a glass
      // card, especially when the button spans the full available width.
      // Keep the glass RGB and its external backer identical. The shader can
      // still refract/highlight the surface, while wallpaper and photography
      // can no longer change the button's contrast underneath its content.
      fill: prominent || !effectiveEnabled ? stableFill : null,
      backerColor: prominent ? stableFill : null,
      platformViewFallbackColor: stableFill,
      showShadow: prominent,
    );
    final settings = prominent
        ? baseSettings.copyWith(
            glassColor: stableFill,
            bodyMode: glass.GlassBodyMode.clear,
            saturation: 1,
            frostOpacity: 0,
          )
        : baseSettings;
    final preferredForeground =
        foregroundColor ??
        (prominent && tint == null
            ? context.colors.onAction
            : prominent
            ? null
            : context.colors.textPrimary);
    final effectiveForeground = prominent || !effectiveEnabled
        ? readableForeground(stableFill, preferred: preferredForeground)
        : glassForegroundColor(
            context,
            preferredForeground ?? context.colors.textPrimary,
            fill: settings.glassColor,
          );
    final styledContent = IconTheme.merge(
      data: IconThemeData(color: effectiveForeground),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: effectiveForeground,
          fontWeight: AppTextWeight.semibold,
        ),
        child: content,
      ),
    );
    final effectiveRadius = borderRadius ?? AppRadius.button;
    if (style.isReduced || MediaQuery.highContrastOf(context)) {
      return SizedBox(
        width: width,
        height: height < 44 ? 44 : height,
        child: Material(
          color: stableFill,
          borderRadius: BorderRadius.circular(effectiveRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            focusNode: focusNode,
            canRequestFocus: effectiveEnabled,
            onTap: effectiveEnabled ? onPressed : null,
            child: Semantics(
              button: true,
              enabled: effectiveEnabled,
              label: label,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(child: styledContent),
              ),
            ),
          ),
        ),
      );
    }
    final button = glass.GlassButton.custom(
      useOwnLayer: true,
      onTap: onPressed ?? () {},
      interactionScale: 1,
      stretch: !glassMotionAllowed(context, style: style)
          ? 0
          : AppMotion.desktop(context)
          ? .08
          : .22,
      anchorStretch: false,
      persistPressOnDrag: false,
      // liquid_glass_widgets fades disabled buttons as one composited layer.
      // That destroys the contrast we just guaranteed, so every variant keeps
      // its explicit disabled palette and is made inert by the wrapper below.
      enabled: true,
      canRequestFocus: effectiveEnabled,
      excludeFromSemantics: true,
      focusNode: focusNode,
      width: width,
      height: height < 44 ? 44 : height,
      label: label ?? '',
      shape: glassShapeFor(
        BorderRadius.circular(effectiveRadius),
        context.colors,
        // The button already has renderer edge lighting. A white side that
        // stretches with the control is the visible dark-mode border flash.
        showBorder: true,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
      ),
      settings: settings,
      quality: glassQualityFor(context, style, semantic: semantic),
      // We already provide the elevated material, stable fill and shadow. The
      // package's prominent preset independently brightens the shader and can
      // wash out custom foregrounds, so use the deterministic filled renderer
      // for both visual variants.
      style: glass.GlassButtonStyle.filled,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          child: ProgressIndicatorTheme(
            data: Theme.of(
              context,
            ).progressIndicatorTheme.copyWith(color: effectiveForeground),
            child: styledContent,
          ),
        ),
      ),
    );
    // liquid_glass_widgets intentionally omits LiquidGlassSettings.backerColor
    // when a control joins a shared/grouped glass layer. Most Navo buttons are
    // rendered inside exactly such a layer, so relying on that setting made
    // tests pass while real buttons over wallpaper stayed translucent. Paint
    // the contrast base at the adapter boundary so both grouped and standalone
    // renderer paths receive the same deterministic background.
    final paintedButton = prominent
        ? Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(effectiveRadius),
                    child: ColoredBox(
                      key: const ValueKey('navo-glass-button-backplate'),
                      color: stableFill,
                    ),
                  ),
                ),
              ),
              button,
            ],
          )
        : button;
    final result = Semantics(
      button: true,
      enabled: effectiveEnabled,
      child: IgnorePointer(ignoring: !effectiveEnabled, child: paintedButton),
    );
    return _withImmersiveFlow(
      context,
      borderRadius: BorderRadius.circular(effectiveRadius),
      enabled: effectiveEnabled,
      child: _GlassControlFrame(interactive: effectiveEnabled, child: result),
    );
  }
}

/// A local row of disjoint actions. Rendering ownership belongs here, so
/// callers only specify layout and whether the controls sit over media.
/// Do not use this as a whole-page or Navigator wrapper.
class NavoActionRow extends StatelessWidget {
  const NavoActionRow({
    super.key,
    this.onMedia = false,
    this.mainAxisAlignment = MainAxisAlignment.start,
    this.mainAxisSize = MainAxisSize.max,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.textDirection,
    this.verticalDirection = VerticalDirection.down,
    this.textBaseline,
    this.spacing = 0,
    this.children = const [],
  });
  final bool onMedia;
  final MainAxisAlignment mainAxisAlignment;
  final MainAxisSize mainAxisSize;
  final CrossAxisAlignment crossAxisAlignment;
  final TextDirection? textDirection;
  final VerticalDirection verticalDirection;
  final TextBaseline? textBaseline;
  final double spacing;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => NavoSharedIconGlass(
    semantic: onMedia ? GlassSemantic.mediaControl : GlassSemantic.control,
    child: Row(
      mainAxisAlignment: mainAxisAlignment,
      mainAxisSize: mainAxisSize,
      crossAxisAlignment: crossAxisAlignment,
      textDirection: textDirection,
      verticalDirection: verticalDirection,
      textBaseline: textBaseline,
      spacing: spacing,
      children: children,
    ),
  );
}

/// A responsive local action area with the same sharing policy as [NavoActionRow].
class NavoActionWrap extends StatelessWidget {
  const NavoActionWrap({
    super.key,
    this.onMedia = false,
    this.direction = Axis.horizontal,
    this.alignment = WrapAlignment.start,
    this.spacing = 0,
    this.runAlignment = WrapAlignment.start,
    this.runSpacing = 0,
    this.crossAxisAlignment = WrapCrossAlignment.start,
    this.textDirection,
    this.verticalDirection = VerticalDirection.down,
    this.clipBehavior = Clip.none,
    this.children = const [],
  });
  final bool onMedia;
  final Axis direction;
  final WrapAlignment alignment;
  final double spacing;
  final WrapAlignment runAlignment;
  final double runSpacing;
  final WrapCrossAlignment crossAxisAlignment;
  final TextDirection? textDirection;
  final VerticalDirection verticalDirection;
  final Clip clipBehavior;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => NavoSharedIconGlass(
    semantic: onMedia ? GlassSemantic.mediaControl : GlassSemantic.control,
    child: Wrap(
      direction: direction,
      alignment: alignment,
      spacing: spacing,
      runAlignment: runAlignment,
      runSpacing: runSpacing,
      crossAxisAlignment: crossAxisAlignment,
      textDirection: textDirection,
      verticalDirection: verticalDirection,
      clipBehavior: clipBehavior,
      children: children,
    ),
  );
}

/// Disjoint icons with the same semantic can render their optics in one shader
/// layer. A backdrop group alone still runs one refraction pass per icon.
/// Keep tinted icons, other semantics and nested materials independent.
/// Prefer NavoActionRow/Wrap or an existing toolbar adapter in page code;
/// this lower-level scope is reserved for custom multi-row action layouts.
class NavoSharedIconGlass extends StatefulWidget {
  const NavoSharedIconGlass({
    super.key,
    required this.child,
    this.semantic = GlassSemantic.control,
  }) : assert(
         semantic == GlassSemantic.control ||
             semantic == GlassSemantic.mediaControl,
       );
  final Widget child;
  final GlassSemantic semantic;
  @override
  State<NavoSharedIconGlass> createState() => _NavoSharedIconGlassState();
}

class _NavoSharedIconGlassState extends State<NavoSharedIconGlass> {
  final _layerKey = UniqueKey();
  final _contentKey = GlobalKey();
  @override
  Widget build(BuildContext context) {
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    final style = glassStyleOf(context);
    if (style.isReduced || MediaQuery.highContrastOf(context)) {
      return content;
    }
    final quality = glassQualityFor(context, style, semantic: widget.semantic);
    final settings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: true,
      semantic: widget.semantic,
      style: style,
      showShadow: false,
    );
    // A control bar may already own this exact material. Do not stack another
    // identical layer when its action layout delegates to this adapter.
    if (_GlassActionGroup.of(context) ||
        SharedGlassMaterialScope.canShare(
          context,
          widget.semantic,
          settings,
          quality,
        ))
      return content;
    return glass.AdaptiveLiquidGlassLayer(
      key: _layerKey,
      // Share material settings while keeping each button shape independent.
      blendAmount: 0,
      quality: quality,
      settings: settings,
      child: SharedGlassMaterialScope(
        layerKey: _layerKey,
        semantic: widget.semantic,
        settings: settings,
        quality: quality,
        route: ModalRoute.of(context),
        appBar: context.findAncestorWidgetOfExactType<glass.GlassAppBar>(),
        child: content,
      ),
    );
  }
}

class NavoGlassIconButton extends StatelessWidget {
  const NavoGlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.size = NavoControlMetrics.target,
    this.visualSize,
    this.tint,
    this.semanticLabel,
    this.semantic = GlassSemantic.control,
    this.focusNode,
    this.tooltip,
    this.color,
    this.iconSize,
    this.padding,
    this.constraints,
    this.visualDensity,
    this.style,
  });

  const NavoGlassIconButton.compact({
    Key? key,
    required Widget icon,
    required VoidCallback? onPressed,
    String? tooltip,
    String? semanticLabel,
    Color? color,
    FocusNode? focusNode,
  }) : this(
         key: key,
         icon: icon,
         onPressed: onPressed,
         tooltip: tooltip,
         semanticLabel: semanticLabel,
         color: color,
         focusNode: focusNode,
         iconSize: NavoControlMetrics.icon,
         visualSize: NavoControlMetrics.visual,
       );

  const NavoGlassIconButton.media({
    Key? key,
    required Widget icon,
    required VoidCallback? onPressed,
    String? tooltip,
    String? semanticLabel,
    FocusNode? focusNode,
    double size = NavoControlMetrics.target,
    double? iconSize,
    Color? tint,
  }) : this(
         key: key,
         icon: icon,
         onPressed: onPressed,
         tooltip: tooltip,
         semanticLabel: semanticLabel,
         focusNode: focusNode,
         semantic: GlassSemantic.mediaControl,
         size: size,
         tint: tint,
         iconSize: iconSize ?? (size > 48 ? null : NavoControlMetrics.icon),
         visualSize: size > 48 ? size : NavoControlMetrics.visual,
       );

  final String? tooltip;
  final Color? color;
  final Color? tint;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final VisualDensity? visualDensity;
  final ButtonStyle? style;
  final Widget icon;
  final VoidCallback? onPressed;
  final double size;
  final double? visualSize;
  final String? semanticLabel;
  final GlassSemantic semantic;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final box = (visualDensity ?? Theme.of(context).visualDensity)
        .effectiveConstraints(
          constraints ?? BoxConstraints(minWidth: size, minHeight: size),
        );
    final explicitLayout = constraints != null || visualDensity != null;
    final legacyContent =
        (iconSize ?? _iconSize(icon) ?? 24) +
        (padding ?? const EdgeInsets.all(8)).horizontal;
    final target = box
        .constrain(
          Size.square(
            (explicitLayout ? legacyContent : size)
                .clamp(NavoControlMetrics.target, double.infinity)
                .toDouble(),
          ),
        )
        .shortestSide;
    // Density may reduce minimum constraints, but must not remove the gutter
    // around independent button surfaces. Honor genuinely bounded slots by
    // reducing the surface instead of letting adjacent circles touch.
    final visualLimit = target < NavoControlMetrics.target
        ? (target - NavoControlMetrics.iconButtonGap).clamp(0.0, target)
        : target;
    final visual =
        (visualSize ??
                (size > 48
                    ? size
                    : size < 36
                    ? size
                    : NavoControlMetrics.visual))
            .clamp(0.0, visualLimit)
            .toDouble();
    final requested =
        color ??
        style?.foregroundColor?.resolve({
          if (onPressed == null) WidgetState.disabled,
        }) ??
        _iconColor(icon);
    final role = semantic == GlassSemantic.control && requested == Colors.white
        ? GlassSemantic.mediaControl
        : semantic;
    final media = role == GlassSemantic.mediaControl;
    final surfaceTint =
        tint ??
        style?.backgroundColor?.resolve({
          if (onPressed == null) WidgetState.disabled,
        });
    final snapshot = glassStyleOf(context);
    // Resolve a translucent media tint against the same stable dark backing
    // used for untinted controls. The video underneath can change every frame.
    final solidMediaTint = media && surfaceTint != null
        ? Color.alphaBlend(surfaceTint, NavoControlPalette.mediaWorstCase)
        : null;
    final contrastBase =
        solidMediaTint ??
        surfaceTint ??
        (media
            ? NavoControlPalette.mediaWorstCase
            : opaqueSurfaceColor(context, elevated: true, style: snapshot));
    final foreground = readableForeground(
      contrastBase,
      preferred:
          requested ?? (media ? Colors.white : context.colors.textPrimary),
    );
    final glyph = (iconSize ?? _iconSize(icon) ?? NavoControlMetrics.icon)
        .clamp(
          0.0,
          visual >= 36 ? (visual > 48 ? visual / 2 : 20) : visual * .55,
        )
        .toDouble();
    final renderedIcon = ProgressIndicatorTheme(
      data: Theme.of(
        context,
      ).progressIndicatorTheme.copyWith(color: foreground),
      child: IconTheme(
        data: IconThemeData(color: foreground, size: glyph),
        child: _resolvedIcon(icon, foreground, glyph),
      ),
    );
    final label = semanticLabel ?? tooltip;
    Widget fitted(Widget control) {
      Widget result = Align(
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox.square(
          dimension: target,
          child: MergeSemantics(
            child: Semantics(
              button: true,
              enabled: onPressed != null,
              label: label,
              onTap: onPressed,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onPressed,
                child: Center(
                  child: SizedBox.square(dimension: visual, child: control),
                ),
              ),
            ),
          ),
        ),
      );
      final tooltipText = tooltip ?? semanticLabel;
      if (tooltipText != null && tooltipText.isNotEmpty) {
        result = Tooltip(
          message: tooltipText,
          excludeFromSemantics: true,
          child: result,
        );
      }
      return result;
    }

    final grouped = _GlassActionGroup.of(context);
    if (grouped || snapshot.isReduced || MediaQuery.highContrastOf(context)) {
      return fitted(
        IconButton(
          onPressed: onPressed,
          focusNode: focusNode,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tight(Size.square(visual)),
          iconSize: glyph,
          style: IconButton.styleFrom(
            foregroundColor: foreground,
            // Busy controls reject taps, but their indicator still needs the
            // same backplate as the enabled action in reduced/high contrast.
            disabledBackgroundColor:
                media && !grouped && icon is NavoBusyIndicator
                ? solidMediaTint ?? Colors.black
                : null,
            backgroundColor: grouped
                ? Colors.transparent
                : solidMediaTint ??
                      surfaceTint ??
                      (media
                          ? Colors.black
                          : opaqueSurfaceColor(
                              context,
                              elevated: true,
                              style: snapshot,
                            )),
          ),
          icon: renderedIcon,
        ),
      );
    }
    final optics = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: false,
      semantic: role,
      style: snapshot,
      fill: solidMediaTint ?? surfaceTint,
      backerColor: solidMediaTint,
      platformViewFallbackColor: solidMediaTint,
      showShadow: role == GlassSemantic.navigation,
    );
    final quality = glassQualityFor(context, snapshot, semantic: role);
    final shared =
        surfaceTint == null &&
        SharedGlassMaterialScope.canShare(context, role, optics, quality);
    return fitted(
      _withImmersiveFlow(
        context,
        borderRadius: BorderRadius.circular(visual / 2),
        enabled: onPressed != null,
        child: _GlassControlFrame(
          interactive: onPressed != null,
          child: glass.GlassIconButton(
            useOwnLayer: !shared,
            anchorStretch: false,
            persistPressOnDrag: false,
            interactionScale: 1,
            icon: renderedIcon,
            onPressed: onPressed,
            size: visual,
            iconSize: glyph,
            focusNode: focusNode,
            // A shared media layer already supplies its own dark reading base.
            settings: solidMediaTint != null
                ? optics.copyWith(
                    glassColor: solidMediaTint,
                    bodyMode: glass.GlassBodyMode.clear,
                    saturation: 1,
                    frostOpacity: 0,
                  )
                : media && !shared
                ? optics.copyWith(backerColor: NavoControlPalette.mediaBacker)
                : optics,
            quality: quality,
          ),
        ),
      ),
    );
  }
}

Color? _iconColor(Widget icon) => switch (icon) {
  Icon w => w.color,
  AppIcon w => w.color,
  IconTheme w => w.data.color ?? _iconColor(w.child),
  Padding w => w.child == null ? null : _iconColor(w.child!),
  Center w => w.child == null ? null : _iconColor(w.child!),
  _ => null,
};
double? _iconSize(Widget icon) => switch (icon) {
  Icon w => w.size,
  AppIcon w => w.size,
  IconTheme w => w.data.size ?? _iconSize(w.child),
  Padding w => w.child == null ? null : _iconSize(w.child!),
  Center w => w.child == null ? null : _iconSize(w.child!),
  _ => null,
};
Widget _resolvedIcon(Widget icon, Color color, double size) => switch (icon) {
  Icon w => Icon(
    w.icon,
    size: size,
    color: color,
    fill: w.fill,
    weight: w.weight,
    grade: w.grade,
    opticalSize: w.opticalSize,
    semanticLabel: w.semanticLabel,
    textDirection: w.textDirection,
    shadows: w.shadows,
  ),
  AppIcon w => AppIcon(w.icon, size: size, color: color),
  IconTheme w => IconTheme(
    data: w.data.copyWith(color: color, size: size),
    child: _resolvedIcon(w.child, color, size),
  ),
  Padding w => Padding(
    padding: w.padding,
    child: w.child == null ? null : _resolvedIcon(w.child!, color, size),
  ),
  Center w => Center(
    widthFactor: w.widthFactor,
    heightFactor: w.heightFactor,
    child: w.child == null ? null : _resolvedIcon(w.child!, color, size),
  ),
  _ => icon,
};

/// Reading chrome inside an existing overlay: the controls own the glass,
/// while the bar avoids another full-width refractive border/layer.
class NavoControlBar extends StatelessWidget {
  const NavoControlBar({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: opaqueSurfaceColor(context, elevated: true),
    child: NavoSharedIconGlass(
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Responsive controls over arbitrary media, using the same button contract.
class NavoMediaToolbar extends StatelessWidget {
  const NavoMediaToolbar({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => NavoActionWrap(
    onMedia: true,
    alignment: WrapAlignment.end,
    spacing: 4,
    runSpacing: 4,
    children: children,
  );
}

/// Shared compact selector with readable selection and native keyboard semantics.
class NavoChoiceChip extends StatelessWidget {
  const NavoChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  @override
  Widget build(BuildContext context) {
    final standard = AppTheme.brand == AppTheme.defaultAccent;
    final fill = standard
        ? context.colors.action
        : NavoControlPalette.brandActionFill(AppTheme.brand);
    final foreground = standard ? context.colors.onAction : Colors.white;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppRadius.control)),
      ),
      side: BorderSide.none,
      selectedColor: fill,
      backgroundColor: opaqueSurfaceColor(context, elevated: true),
      labelStyle: TextStyle(
        color: selected ? foreground : context.colors.textPrimary,
        fontSize: AppTextSize.footnote,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
    );
  }
}

// Tracks preserve explicit accent swatches, including custom pastels.
Color _controlAccent(BuildContext context) =>
    AppTheme.brand == AppTheme.defaultAccent
    ? context.colors.action
    : AppTheme.brand;

class NavoGlassSwitch extends StatelessWidget {
  const NavoGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.focusNode,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor = Colors.white,
  });

  final Color? activeColor, inactiveColor;
  final Color thumbColor;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final control = glass.GlassSwitch(
      value: value,
      activeColor: activeColor ?? _controlAccent(context),
      inactiveColor:
          inactiveColor ?? context.colors.textTertiary.withValues(alpha: .28),
      thumbColor: thumbColor,
      onChanged: onChanged ?? (_) {},
      semanticLabel: semanticLabel,
      focusNode: focusNode,
      settings: glassSettingsFor(
        context,
        blur: GlassBlur.regular,
        factor: 1,
        enableBlur: true,
        semantic: GlassSemantic.control,
        showShadow: true,
      ),
      quality: glassQualityFor(
        context,
        glassStyleOf(context),
        semantic: GlassSemantic.control,
      ),
    );
    final flow = _withImmersiveFlow(
      context,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      role: GlassFlowRole.indicator,
      enabled: onChanged != null,
      child: control,
    );
    if (onChanged != null) return flow;
    return Semantics(
      container: true,
      toggled: value,
      enabled: false,
      label: semanticLabel,
      excludeSemantics: true,
      child: ExcludeFocus(
        child: IgnorePointer(child: Opacity(opacity: .5, child: flow)),
      ),
    );
  }
}

/// Shared list-row switch; one semantic toggle and one business callback.
class NavoGlassSwitchTile extends StatelessWidget {
  const NavoGlassSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.title,
    this.subtitle,
    this.contentPadding,
    this.dense,
    this.shape,
    this.activeColor,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? title, subtitle;
  final EdgeInsetsGeometry? contentPadding;
  final bool? dense;
  final ShapeBorder? shape;
  final Color? activeColor;
  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Semantics(
      toggled: value,
      enabled: onChanged != null,
      child: ListTile(
        title: title,
        subtitle: subtitle,
        contentPadding: contentPadding,
        dense: dense,
        shape: shape,
        enabled: onChanged != null,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: ExcludeFocus(
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: NavoGlassSwitch(
                value: value,
                onChanged: onChanged,
                activeColor: activeColor,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class NavoGlassSlider extends StatefulWidget {
  const NavoGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.label,
    this.onChangeStart,
    this.onChangeEnd,
    this.onChangeCancel,
    this.focusNode,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor = Colors.white,
  });

  final Color? activeColor, inactiveColor;
  final Color thumbColor;
  final double value;
  final ValueChanged<double>? onChanged;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onChangeCancel;
  final FocusNode? focusNode;

  @override
  State<NavoGlassSlider> createState() => _NavoGlassSliderState();
}

class _NavoGlassSliderState extends State<NavoGlassSlider> {
  bool _pointerCancelled = false;
  bool _dragActive = false;
  double? _lastDragValue;

  @override
  Widget build(BuildContext context) {
    final NavoGlassSlider(
      :value,
      :onChanged,
      :min,
      :max,
      :divisions,
      :label,
      :onChangeStart,
      :onChangeEnd,
      :onChangeCancel,
      :focusNode,
      :activeColor,
      :inactiveColor,
      :thumbColor,
    ) = widget;
    final control = glass.GlassSlider(
      value: value,
      activeColor:
          activeColor ??
          SliderTheme.of(context).activeTrackColor ??
          _controlAccent(context),
      inactiveColor:
          inactiveColor ??
          SliderTheme.of(context).inactiveTrackColor ??
          context.colors.textTertiary.withValues(alpha: .22),
      thumbColor: thumbColor,
      onChanged: onChanged == null
          ? null
          : (next) {
              if (!_dragActive) onChangeStart?.call(value);
              _lastDragValue = next;
              onChanged(next);
              // Upstream semantics adjustments only invoke onChanged.
              if (!_dragActive) onChangeEnd?.call(next);
            },
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      onChangeStart: (initial) {
        _dragActive = true;
        _lastDragValue = initial;
        onChangeStart?.call(initial);
      },
      // Upstream can finish a drag on pointer cancellation. Cancelled previews
      // must not be persisted by the appearance control.
      onChangeEnd: (next) {
        if (!_pointerCancelled) onChangeEnd?.call(_lastDragValue ?? next);
        _dragActive = false;
        _lastDragValue = null;
      },
      focusNode: focusNode,
      settings: glassSettingsFor(
        context,
        blur: GlassBlur.regular,
        factor: 1,
        enableBlur: true,
        semantic: GlassSemantic.control,
        showShadow: true,
      ),
      quality: glassQualityFor(
        context,
        glassStyleOf(context),
        semantic: GlassSemantic.control,
      ),
    );
    return _withImmersiveFlow(
      context,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      role: GlassFlowRole.indicator,
      enabled: onChanged != null,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          if (onChanged == null ||
              (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          final rtl = Directionality.of(context) == TextDirection.rtl;
          final step = (max - min) / (divisions ?? 100);
          final double next;
          if (key == LogicalKeyboardKey.home) {
            next = min;
          } else if (key == LogicalKeyboardKey.end) {
            next = max;
          } else if (key == LogicalKeyboardKey.arrowUp ||
              key ==
                  (rtl
                      ? LogicalKeyboardKey.arrowLeft
                      : LogicalKeyboardKey.arrowRight)) {
            next = (value + step).clamp(min, max);
          } else if (key == LogicalKeyboardKey.arrowDown ||
              key ==
                  (rtl
                      ? LogicalKeyboardKey.arrowRight
                      : LogicalKeyboardKey.arrowLeft)) {
            next = (value - step).clamp(min, max);
          } else {
            return KeyEventResult.ignored;
          }
          onChangeStart?.call(value);
          onChanged(next);
          onChangeEnd?.call(next);
          return KeyEventResult.handled;
        },
        child: Listener(
          onPointerDown: (_) {
            _pointerCancelled = false;
            _dragActive = false;
            _lastDragValue = null;
          },
          onPointerCancel: onChanged == null
              ? null
              : (_) {
                  _pointerCancelled = true;
                  _dragActive = false;
                  _lastDragValue = null;
                  onChangeCancel?.call();
                },
          child: control,
        ),
      ),
    );
  }
}

@immutable
/// Shared bottom navigation rendering; callers retain tab and routing semantics.
class NavoGlassBottomBar extends StatelessWidget {
  const NavoGlassBottomBar({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
    this.embedded = false,
    this.enableBlur = true,
    this.minimizeController,
  });
  final List<glass.GlassTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool embedded, enableBlur;
  final glass.GlassTabBarMinimizeController? minimizeController;
  @override
  Widget build(BuildContext context) {
    final style = glassStyleOf(context);
    final settings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: enableBlur,
      semantic: GlassSemantic.navigation,
      showShadow: !embedded,
      style: style,
    );
    final motion = glassMotionAllowed(context, style: style);
    final track = glassQualityForSurface(
      style,
      semantic: GlassSemantic.navigation,
      enableBlur: enableBlur,
    );
    final indicator = motion && enableBlur
        ? glassQualityFor(
            context,
            style,
            semantic: GlassSemantic.navigation,
            isolatedNavigation: true,
          )
        : track;
    final lens =
        GlassVisualPolicy.usesRefraction(indicator) && style.frostEnabled
        ? const glass.IndicatorLensOptics(aberration: 0)
        : glass.IndicatorLensOptics.disabled;
    final magnification = !motion
        ? 1.0
        : lens.enabled
        ? 1.16
        : 1.22;
    final indicatorSettings = GlassVisualPolicy.indicator(style, settings);
    final selection = GlassVisualPolicy.selection(style, context.colors.action);
    final background = compositeSurfaceColor(
      settings.glassColor,
      context.colors.background,
    );
    final active = readableAccent(
      context.colors.action,
      compositeSurfaceColor(selection, background),
    );
    final glow = motion && GlassVisualPolicy.vivid(style)
        ? context.colors.action.withValues(alpha: .18)
        : Colors.transparent;
    if (embedded) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppChromeLayout.dockInset,
          vertical: AppChromeLayout.dockVerticalInset,
        ),
        child: NavoGlassFlowSurface(
          borderRadius: const BorderRadius.all(Radius.circular(32)),
          child: glass.GlassTabBar.bottom(
            tabs: tabs,
            selectedIndex: selectedIndex,
            onTabSelected: onSelected,
            horizontalPadding: 0,
            verticalPadding: 0,
            barHeight: AppChromeLayout.dockHeight,
            settings: settings,
            indicatorSettings: indicatorSettings,
            backgroundQuality: track,
            pressScale: motion ? 1.04 : 1,
            indicatorExpansion: GlassVisualPolicy.indicatorExpansion(motion),
            indicatorLens: lens,
            indicatorPinchStrength: motion ? .4 : 0,
            indicatorJelly: motion
                ? null
                : glass.IndicatorJellyPhysics.disabled,
            indicatorColor: selection,
            indicatorBorderRadius: 9999,
            interactionGlowColor: glow,
            selectedIconColor: active,
            unselectedIconColor: context.colors.textSecondary,
            selectedLabelColor: active,
            unselectedLabelColor: context.colors.textSecondary,
            iconSize: 28,
            labelFontSize: 11,
            iconLabelSpacing: 1,
            magnification: magnification,
            quality: indicator,
            adaptiveBrightness: false,
          ),
        ),
      );
    }
    return glass.GlassTabBar.minimizable(
      tabs: tabs,
      selectedIndex: selectedIndex,
      onTabSelected: onSelected,
      minimizeController: minimizeController!,
      onMinimizedTabTap: () => onSelected(selectedIndex),
      horizontalPadding: AppMetric.floatingChromeInset,
      verticalPadding: AppMetric.floatingChromeBottomGap,
      barHeight: AppMetric.tabBarHeight,
      minimizedBarHeight: 50,
      settings: settings,
      indicatorSettings: indicatorSettings,
      backgroundQuality: track,
      indicatorExpansion: GlassVisualPolicy.indicatorExpansion(motion),
      indicatorLens: lens,
      indicatorPinchStrength: motion ? .4 : 0,
      indicatorJelly: motion ? null : glass.IndicatorJellyPhysics.disabled,
      indicatorColor: selection,
      indicatorBorderRadius: 9999,
      interactionGlowColor: glow,
      selectedIconColor: active,
      unselectedIconColor: context.colors.textSecondary,
      selectedLabelColor: active,
      unselectedLabelColor: context.colors.textSecondary,
      iconSize: 28,
      labelFontSize: 11,
      iconLabelSpacing: 1,
      magnification: magnification,
      quality: indicator,
      whitenAtBottom: false,
      pressScale: motion ? null : 1,
      adaptiveBrightness: false,
    );
  }
}

@immutable
class NavoGlassTab {
  const NavoGlassTab({required this.label, this.semanticLabel});

  final String label;
  final String? semanticLabel;
}

/// Shared adapter for page-level tabs. The [TabController] remains the single
/// source of truth, so taps here and swipes in an adjacent TabBarView retain
/// Flutter's normal synchronization and accessibility semantics.
class NavoGlassTabBar extends StatefulWidget {
  const NavoGlassTabBar({
    super.key,
    required this.controller,
    required this.tabs,
    this.isScrollable = false,
    this.height = 44,
    this.onTap,
  });

  final TabController controller;
  final List<NavoGlassTab> tabs;
  final bool isScrollable;
  final double height;
  final ValueChanged<int>? onTap;

  @override
  State<NavoGlassTabBar> createState() => _NavoGlassTabBarState();
}

class _NavoGlassTabBarState extends State<NavoGlassTabBar> {
  late int _selectedIndex;

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.controller.index;
    widget.controller.addListener(_syncController);
  }

  @override
  void didUpdateWidget(NavoGlassTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncController);
      _selectedIndex = widget.controller.index;
      widget.controller.addListener(_syncController);
    }
  }

  void _syncController() {
    final next = widget.controller.index.clamp(0, widget.tabs.length - 1);
    if (next != _selectedIndex && mounted) {
      setState(() => _selectedIndex = next);
    }
  }

  void _select(int index) {
    if (index == widget.controller.index) {
      widget.onTap?.call(index);
      return;
    }
    widget.controller.animateTo(
      index,
      duration: AppMotion.duration(
        context,
        GlassVisualPolicy.selectionDuration(
          glassStyleOf(context, listen: false),
        ),
      ),
      curve: AppMotion.enter,
    );
    widget.onTap?.call(index);
  }

  @override
  Widget build(BuildContext context) {
    assert(widget.tabs.isNotEmpty);
    final style = glassStyleOf(context);
    final segments = [
      for (final tab in widget.tabs)
        glass.GlassSegment(
          id: tab.label,
          label: tab.label,
          semanticLabel: tab.semanticLabel ?? tab.label,
        ),
    ];
    final settings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: true,
      material: GlassMaterial.regular,
      semantic: GlassSemantic.navigation,
      style: style,
    );
    final motion = glassMotionAllowed(context, style: style);
    final quality = glassQualityFor(
      context,
      style,
      semantic: GlassSemantic.navigation,
    );
    final tinted = glassSettingsFor(
      context,
      blur: GlassBlur.thin,
      factor: 1,
      enableBlur: true,
      material: GlassMaterial.elevated,
      semantic: GlassSemantic.control,
      tint: context.colors.action,
      style: style,
    );
    final indicatorSettings = GlassVisualPolicy.indicator(style, tinted);
    final selectedStyle = TextStyle(
      color: context.colors.textPrimary,
      fontSize: AppTextSize.callout,
      fontWeight: AppTextWeight.semibold,
    );
    final unselectedStyle = TextStyle(
      color: context.colors.textSecondary,
      fontSize: AppTextSize.callout,
      fontWeight: AppTextWeight.regular,
    );
    final control = widget.isScrollable
        ? glass.GlassSegmentedControl.scrollable(
            segments: segments,
            selectedIndex: _selectedIndex,
            onSegmentSelected: _select,
            height: widget.height,
            settings: settings,
            indicatorSettings: indicatorSettings,
            useOwnLayer: false,
            backgroundColor: Colors.transparent,
            quality: quality,
            indicatorPinchStrength: motion ? .4 : 0,
            indicatorExpansion: GlassVisualPolicy.indicatorExpansion(motion),
            selectedTextStyle: selectedStyle,
            unselectedTextStyle: unselectedStyle,
          )
        : glass.GlassSegmentedControl(
            indicatorJelly: motion
                ? null
                : glass.IndicatorJellyPhysics.disabled,
            segments: segments,
            selectedIndex: _selectedIndex,
            onSegmentSelected: _select,
            height: widget.height,
            settings: settings,
            indicatorSettings: indicatorSettings,
            useOwnLayer: false,
            backgroundColor: Colors.transparent,
            quality: quality,
            indicatorPinchStrength: motion ? .4 : 0,
            indicatorExpansion: GlassVisualPolicy.indicatorExpansion(motion),
            selectedTextStyle: selectedStyle,
            unselectedTextStyle: unselectedStyle,
          );
    return _withImmersiveFlow(
      context,
      borderRadius: const BorderRadius.all(Radius.circular(999)),
      role: GlassFlowRole.indicator,
      child: glassControlGroup(
        semantic: GlassSemantic.navigation,
        borderRadius: BorderRadius.circular(999),
        child: control,
      ),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncController);
    super.dispose();
  }
}

class NavoGlassTextField extends StatelessWidget {
  const NavoGlassTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.placeholder,
    this.prefixIcon,
    this.suffixIcon,
    this.onSuffixTap,
    this.onChanged,
    this.onSubmitted,
    this.keyboardType,
    this.textInputAction,
    this.inputFormatters,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.obscureText = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.textStyle,
    this.placeholderStyle,
    this.semantic = GlassSemantic.control,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? placeholder;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final VoidCallback? onSuffixTap;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final List<TextInputFormatter>? inputFormatters;
  final int maxLines;
  final int? minLines;
  final int? maxLength;
  final bool obscureText;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final TextStyle? textStyle;
  final TextStyle? placeholderStyle;
  final GlassSemantic semantic;

  @override
  Widget build(BuildContext context) {
    return _GlassControlFrame(
      child: NavoFieldOutline(
        child: glass.GlassTextField(
          useOwnLayer: true,
          shape: const glass.LiquidRoundedRectangle(
            borderRadius: AppRadius.control,
          ),
          controller: controller,
          focusNode: focusNode,
          placeholder: placeholder,
          prefixIcon: prefixIcon,
          suffixIcon: suffixIcon,
          onSuffixTap: onSuffixTap,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          keyboardType: keyboardType,
          textInputAction: textInputAction,
          inputFormatters: inputFormatters,
          maxLines: maxLines,
          minLines: minLines,
          maxLength: maxLength,
          obscureText: obscureText,
          enabled: enabled,
          readOnly: readOnly,
          autofocus: autofocus,
          textStyle:
              textStyle ??
              Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: context.colors.textPrimary,
              ),
          placeholderStyle:
              placeholderStyle ??
              Theme.of(context).textTheme.bodyLarge?.copyWith(
                color: glassFieldHintColor(context),
              ),
          settings: glassSettingsFor(
            context,
            blur: GlassBlur.regular,
            factor: 1,
            enableBlur: true,
            semantic: semantic,
          ),
          quality: glassQualityFor(
            context,
            glassStyleOf(context),
            semantic: semantic,
          ),
        ),
      ),
    );
  }
}

/// Multi-line alias kept explicit for call sites that distinguish form fields
/// from message-style text areas.
typedef NavoGlassTextArea = NavoGlassTextField;

class NavoGlassSearchBar extends StatefulWidget {
  const NavoGlassSearchBar({
    super.key,
    this.controller,
    this.focusNode,
    this.placeholder = 'Search',
    this.onChanged,
    this.onSubmitted,
    this.onCancel,
    this.showsCancelButton = false,
    this.autofocus = false,
    this.enabled = true,
    this.textStyle,
    this.placeholderStyle,
    this.height = 44,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String placeholder;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onCancel;
  final bool showsCancelButton;
  final bool autofocus;
  final bool enabled;
  final TextStyle? textStyle;
  final TextStyle? placeholderStyle;
  final double height;

  @override
  State<NavoGlassSearchBar> createState() => _NavoGlassSearchBarState();
}

class _NavoGlassSearchBarState extends State<NavoGlassSearchBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  TextEditingController get controller => widget.controller ?? _controller;
  FocusNode get focusNode => widget.focusNode ?? _focusNode;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: NavoSearchField(
            controller: controller,
            focusNode: focusNode,
            placeholder: widget.placeholder,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            autofocus: widget.autofocus,
            enabled: widget.enabled,
            textStyle: widget.textStyle,
            placeholderStyle: widget.placeholderStyle,
            height: widget.height,
          ),
        ),
        if (widget.showsCancelButton) ...[
          const SizedBox(width: AppSpacing.md),
          TextButton(
            onPressed: () {
              controller.clear();
              focusNode.unfocus();
              widget.onCancel?.call();
              widget.onChanged?.call('');
            },
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
        ],
      ],
    );
  }
}

class NavoGlassListTile extends StatelessWidget {
  const NavoGlassListTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.contentPadding = const EdgeInsets.symmetric(
      horizontal: 16,
      vertical: 12,
    ),
  });

  final Widget title;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    return glass.GlassListTile(
      title: title,
      subtitle: subtitle,
      leading: leading,
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
      contentPadding: contentPadding,
    );
  }
}

class _TouchLight extends CustomPainter {
  const _TouchLight(this.at);
  final Offset at;
  @override
  void paint(Canvas canvas, Size size) {
    final radius = (size.shortestSide * .48).clamp(0.0, 52.0);
    if (radius <= 0) return;
    final center = Offset(
      at.dx.clamp(radius, size.width - radius),
      at.dy.clamp(radius, size.height - radius),
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawOval(
      rect,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x32ffffff), Color(0x00ffffff)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_TouchLight old) => old.at != at;
}
