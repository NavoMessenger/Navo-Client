//
//  confirm_dialog.dart
//
//  Liquid-glass confirm dialog. Returns true when the confirm action is chosen.
//

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../l10n/app_localizations.dart';
import '../theme/glass_motion_coordinator.dart';
import '../theme/glass_surface_style.dart';
import 'overlay_frame.dart';
export 'overlay_frame.dart' show OverlayPresentation, OverlayScrollMode;

/// Shared liquid-glass dialog frame: centered title + optional message +
/// optional custom [content] + optional [actions] row. Returns the dialog
/// result when the caller pops with a value. Simple confirms should prefer
/// [confirmDialog]. The shared shell owns scrolling by default; callers that
/// provide their own vertical Scrollable must pass
/// `scrollMode: OverlayScrollMode.content`.
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required String title,
  String? message,
  Widget? content,
  List<glass.GlassDialogAction> Function(BuildContext dialogContext)? actions,
  OverlayScrollMode scrollMode = OverlayScrollMode.shell,
  bool dismissible = false,
}) {
  return showOverlayRoute<T>(
    context: context,
    presentation: content == null
        ? OverlayPresentation.confirmation
        : OverlayPresentation.form,
    dismissible: dismissible,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title.l10n(ctx),
            style: OverlayVisualSpec.title,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Flexible(
            child: OverlayScrollRegion(
              mode: scrollMode,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (message != null) Text(message.l10n(ctx)),
                  ?content,
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          OverlayActions(actions: actions?.call(ctx) ?? const []),
        ],
      ),
    ),
  );
}

/// Shared official glass sheet entry. App-owned pages route custom sheet
/// content through this helper instead of constructing platform overlays.
/// Use [OverlayScrollMode.shell] for plain columns and
/// [OverlayScrollMode.content] for content that already owns a vertical
/// Scrollable.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool? isScrollControlled,
  bool showDragHandle = false,
  bool enableDrag = true,
  bool isDismissible = true,
  bool useSafeArea = false,
  bool useRootNavigator = false,
  bool? requestFocus,
  bool? isScrollable,
  bool suppressInteractionOnChildren = false,
  glass.GlassMorphAnchor? morphFrom,
  OverlayScrollMode? scrollMode,
}) {
  assert(
    scrollMode == null || isScrollable == null,
    'Use scrollMode or isScrollable, not both.',
  );
  assert(
    scrollMode == null || isScrollControlled == null,
    'Use scrollMode or isScrollControlled, not both.',
  );
  final mode =
      scrollMode ??
      (isScrollable != null
          ? (isScrollable ? OverlayScrollMode.shell : OverlayScrollMode.content)
          : isScrollControlled == true
          ? OverlayScrollMode.content
          : OverlayScrollMode.shell);
  final spec = OverlayVisualSpec.of(context, listen: false);
  if (requestFocus != false &&
      morphFrom != null &&
      !overlayUsesDesktopLayout(context) &&
      !spec.plain &&
      !MediaQuery.disableAnimationsOf(context)) {
    return _showMorphSheet<T>(
      context: context,
      builder: builder,
      anchor: morphFrom,
      spec: spec,
      mode: mode,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useRootNavigator: useRootNavigator,
      showDragHandle: showDragHandle,
      suppressInteractionOnChildren: suppressInteractionOnChildren,
    );
  }
  return showOverlayRoute<T>(
    context: context,
    builder: builder,
    scrollMode: mode,
    dismissible: isDismissible,
    enableDrag: enableDrag,
    useRootNavigator: useRootNavigator,
    showDragHandle: showDragHandle,
    requestFocus: requestFocus,
  );
}

Future<T?> _showMorphSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  required glass.GlassMorphAnchor anchor,
  required OverlayVisualSpec spec,
  required OverlayScrollMode mode,
  required bool isDismissible,
  required bool enableDrag,
  required bool useRootNavigator,
  required bool showDragHandle,
  required bool suppressInteractionOnChildren,
}) async {
  final lease = GlassLightArbiter.shared.acquireOverlay();
  try {
    return await glass.GlassModalSheet.show<T>(
      context: context,
      morphFrom: anchor,
      quality: spec.quality,
      settings: overlayGlassSettings(context, listen: false),
      initialState: glass.GlassSheetState.full,
      detents: const {glass.GlassSheetDetent.large},
      fullSize: .85,
      horizontalMargin: 16,
      topBorderRadius: 28,
      fullTopBorderRadius: 28,
      showDragIndicator: showDragHandle,
      isDismissible: isDismissible,
      dismissible: isDismissible && enableDrag,
      useRootNavigator: useRootNavigator,
      suppressInteractionOnChildren: suppressInteractionOnChildren,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: GlassMotionFocus(
          overlayLease: lease,
          enabled:
              glassMotionAllowed(ctx) &&
              spec.quality != glass.GlassQuality.minimal,
          child: Material(
            color: opaqueSurfaceColor(ctx, elevated: true),
            child: OverlayScrollRegion(mode: mode, child: builder(ctx)),
          ),
        ),
      ),
    );
  } finally {
    GlassLightArbiter.shared.release(lease);
  }
}

Future<T?> showGlassModalPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool useRootNavigator = true,
  double maxWidth = 960,
  double heightFraction = .85,
}) => showOverlayRoute<T>(
  context: context,
  builder: builder,
  dismissible: isDismissible,
  useRootNavigator: useRootNavigator,
  maxWidth: maxWidth,
  heightFraction: heightFraction,
  presentation: OverlayPresentation.media,
);

Future<T?> showFixedGlassSheet<T>({
  required BuildContext context,
  required double heightFraction,
  required WidgetBuilder builder,
  bool showDragHandle = false,
  bool enableDrag = true,
  bool isDismissible = true,
  bool useSafeArea = false,
  bool useRootNavigator = false,
  glass.GlassMorphAnchor? morphFrom,
}) {
  return showGlassSheet<T>(
    context: context,
    showDragHandle: showDragHandle,
    enableDrag: enableDrag,
    isDismissible: isDismissible,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    morphFrom: morphFrom,
    isScrollable: false,
    builder: (ctx) => SizedBox(
      height: MediaQuery.sizeOf(ctx).height * heightFraction,
      child: builder(ctx),
    ),
  );
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  String confirmText = AppStringKeys.confirmOk,
  String cancelText = AppStringKeys.countryPickerCancel,
  bool destructive = false,
  bool showCancel = true,
}) async {
  final ok = await showGlassDialog<bool>(
    context: context,
    title: title,
    message: message,
    actions: (ctx) => [
      if (showCancel)
        glassDialogAction(
          label: cancelText.l10n(ctx),
          onTap: () => Navigator.of(ctx).pop(false),
        ),
      glassDialogAction(
        label: confirmText.l10n(ctx),
        destructive: destructive,
        emphasized: !destructive,
        onTap: () => Navigator.of(ctx).pop(true),
      ),
    ],
  );
  return ok ?? false;
}

glass.GlassDialogAction glassDialogAction({
  required String label,
  required VoidCallback onTap,
  bool destructive = false,
  bool emphasized = false,
}) {
  return glass.GlassDialogAction(
    label: label,
    onPressed: onTap,
    isDestructive: destructive,
    isPrimary: emphasized,
  );
}

/// A typed action for [showNavoGlassActionSheet]. Keeping the selected value
/// separate from the callback lets callers perform business logic only after
/// the overlay route has been dismissed.
class NavoGlassAction<T> {
  const NavoGlassAction({
    required this.label,
    required this.value,
    this.icon,
    this.destructive = false,
  });

  final String label;
  final T value;
  final Widget? icon;
  final bool destructive;
}

/// Shared typed action picker backed by the package's official
/// [glass.showGlassActionSheet].
Future<T?> showNavoGlassActionSheet<T>({
  required BuildContext context,
  required List<NavoGlassAction<T>> actions,
  String? title,
  String? message,
  String cancelText = AppStringKeys.countryPickerCancel,
  bool showCancel = true,
  bool barrierDismissible = true,
}) => showOverlayRoute<T>(
  context: context,
  dismissible: barrierDismissible,
  scrollMode: OverlayScrollMode.shell,
  builder: (ctx) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null)
          Text(title.l10n(ctx), style: OverlayVisualSpec.title),
        if (message != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(message.l10n(ctx)),
          ),
        for (final action in actions)
          ListTile(
            minVerticalPadding: 12,
            leading: action.icon,
            title: Text(
              action.label.l10n(ctx),
              style: TextStyle(
                color: action.destructive
                    ? Theme.of(ctx).colorScheme.error
                    : null,
              ),
            ),
            onTap: () => Navigator.of(ctx).pop(action.value),
          ),
        if (showCancel)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(cancelText.l10n(ctx)),
          ),
      ],
    ),
  ),
);
