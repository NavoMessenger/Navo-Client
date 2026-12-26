import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/glass_surface_style.dart';

/// Change the flex axis in place so the composer and transcript keep their State.
class TopicRailLayout extends StatelessWidget {
  const TopicRailLayout({
    super.key,
    required this.vertical,
    required this.rail,
    required this.conversation,
  });

  final bool vertical;
  final Widget rail;
  final Widget conversation;

  @override
  Widget build(BuildContext context) => Flex(
    direction: vertical ? Axis.horizontal : Axis.vertical,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        width: vertical ? 78 : null,
        height: vertical ? null : 58,
        child: rail,
      ),
      SizedBox(width: vertical ? 4 : 0, height: 0),
      Expanded(child: conversation),
    ],
  );
}

class TopicRail extends StatelessWidget {
  const TopicRail({
    super.key,
    required this.vertical,
    required this.onToggle,
    required this.itemCount,
    required this.itemBuilder,
  });

  final bool vertical;
  final VoidCallback onToggle;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context);
    final axis = vertical ? Axis.vertical : Axis.horizontal;
    final label = AppStrings.t(
      vertical ? AppStringKeys.topicRailTop : AppStringKeys.topicRailSide,
    );
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: BorderRadius.circular(AppRadius.card),
      padding: const EdgeInsets.all(4),
      child: Flex(
        direction: axis,
        children: [
          Tooltip(
            message: label,
            child: NavoGlassIconButton(
              semanticLabel: label,
              icon: AppIcon(
                vertical ? HeroAppIcons.bars : HeroAppIcons.tableColumns,
                size: 20,
                color: context.colors.textPrimary,
              ),
              onPressed: onToggle,
            ),
          ),
          Expanded(
            child: ScrollConfiguration(
              behavior: behavior.copyWith(
                scrollbars: false,
                dragDevices: {...behavior.dragDevices, PointerDeviceKind.mouse},
              ),
              child: ListView.builder(
                key: ValueKey(axis),
                primary: false,
                scrollDirection: axis,
                padding: EdgeInsets.zero,
                itemCount: itemCount,
                itemBuilder: itemBuilder,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
