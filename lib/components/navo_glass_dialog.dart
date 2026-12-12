import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'navo_glass_components.dart';
import 'overlay_frame.dart';
export 'overlay_frame.dart' show OverlayScrollMode;

/// Builder-based compatibility entry for forms and custom dialog content.
/// It retains Navigator results/barrier semantics and owns exactly one shell.
Future<T?> showNavoGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) => showOverlayRoute<T>(
  context: context,
  presentation: OverlayPresentation.confirmation,
  dismissible: barrierDismissible,
  useRootNavigator: useRootNavigator,
  maxWidth: 900,
  builder: (context) {
    final child = builder(context);
    if (child is AlertDialog) {
      return NavoGlassDialog(
        title: child.title,
        content: child.content,
        actions: child.actions ?? const [],
      );
    }
    return child;
  },
);

/// Reading/form content is opaque inside the shared glass overlay shell.
class NavoGlassDialog extends StatelessWidget {
  const NavoGlassDialog({
    super.key,
    this.title,
    this.content,
    this.actions = const [],
    this.scrollMode = OverlayScrollMode.shell,
  });
  final Widget? title;
  final Widget? content;
  final List<Widget> actions;
  final OverlayScrollMode scrollMode;
  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            DefaultTextStyle.merge(
              style: Theme.of(context).textTheme.titleLarge,
              child: title!,
            ),
          if (content != null) ...[
            const SizedBox(height: 16),
            Flexible(
              child: OverlayScrollRegion(mode: scrollMode, child: content!),
            ),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: actions,
            ),
          ],
        ],
      ),
    );
    final constrained = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 520,
        maxHeight: (MediaQuery.sizeOf(context).height - 80).clamp(
          0,
          double.infinity,
        ),
      ),
      child: body,
    );
    if (OpaqueGlassContent.of(context)) return constrained;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: NavoGlassCard(
        semantic: GlassSemantic.overlay,
        elevated: true,
        padding: EdgeInsets.zero,
        child: constrained,
      ),
    );
  }
}
