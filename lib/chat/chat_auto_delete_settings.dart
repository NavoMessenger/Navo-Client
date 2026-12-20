import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/overlay_frame.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

const _day = Duration.secondsPerDay;

String _durationLabel(int seconds) {
  if (seconds == 30 * _day) {
    return AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneMonth);
  }
  if (seconds > 0 && seconds % (30 * _day) == 0) {
    return AppStrings.t(AppStringKeys.privacyAwayMonths, {
      'value1': seconds ~/ (30 * _day),
    });
  }
  if (seconds > 0 && seconds <= 28 * _day && seconds % (7 * _day) == 0) {
    final weeks = seconds ~/ (7 * _day);
    return AppStrings.t(
      weeks == 1
          ? AppStringKeys.chatAutoDeleteOneWeek
          : AppStringKeys.chatAutoDeleteWeeks,
      {'value1': weeks},
    );
  }
  return TDParse.formatDuration(seconds);
}

class ChatAutoDeleteIndicator extends StatelessWidget {
  const ChatAutoDeleteIndicator({
    super.key,
    required this.seconds,
    this.showDuration = true,
    this.onTap,
  });

  final int seconds;
  final bool showDuration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final duration = _durationLabel(seconds);
    final tooltip = AppStrings.t(AppStringKeys.chatAutoDeleteCountdown, {
      'value1': duration,
    });
    final color = context.colors.textSecondary;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: 40,
        minHeight: 40,
        maxWidth: 92,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showDuration) ...[
              Flexible(
                child: Text(
                  duration,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.footnote(color),
                ),
              ),
              const SizedBox(width: 4),
            ],
            AppIcon(HeroAppIcons.clock, color: color, size: 17),
          ],
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      onTap: onTap,
      label: tooltip,
      excludeSemantics: true,
      child: onTap == null
          ? Tooltip(message: tooltip, child: content)
          : DesktopClickable(
              onTap: onTap,
              tooltip: tooltip,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: content,
            ),
    );
  }
}

Future<int?> showChatAutoDeleteSettings(BuildContext context, int seconds) =>
    showOverlayRoute<int>(
      context: context,
      maxWidth: 390,
      enableDrag: false,
      scrollMode: OverlayScrollMode.shell,
      builder: (_) => _ChatAutoDeleteSettings(current: seconds),
    );

class _ChatAutoDeleteSettings extends StatefulWidget {
  const _ChatAutoDeleteSettings({required this.current});

  final int current;

  @override
  State<_ChatAutoDeleteSettings> createState() =>
      _ChatAutoDeleteSettingsState();
}

class _ChatAutoDeleteSettingsState extends State<_ChatAutoDeleteSettings> {
  late final List<int> _options = ({
    for (var day = 1; day <= 6; day++) day * _day,
    for (var week = 1; week <= 4; week++) week * 7 * _day,
    for (var month = 1; month <= 12; month++) month * 30 * _day,
    365 * _day,
    if (widget.current > 0) widget.current,
  }.toList()..sort());
  late int _selected = widget.current > 0 ? widget.current : 7 * _day;
  late final _wheel = FixedExtentScrollController(
    initialItem: _options.indexOf(_selected),
  );

  @override
  void dispose() {
    _wheel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              NavoGlassIconButton.compact(
                icon: const Icon(NavoGlyph.xmark),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: () => Navigator.of(context).pop(),
              ),
              Expanded(
                child: Text(
                  AppStrings.t(AppStringKeys.chatInfoAutoDeleteMessages),
                  style: AppTextStyle.title(colors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 168,
            child: CupertinoPicker(
              itemExtent: 40,
              scrollController: _wheel,
              onSelectedItemChanged: (index) => _selected = _options[index],
              children: [
                for (final value in _options)
                  Center(
                    child: Text(
                      _durationLabel(value),
                      style: AppTextStyle.bodyLarge(colors.textPrimary),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          NavoGlassButton(
            prominent: true,
            label: AppStrings.t(AppStringKeys.chatAutoDeleteSave),
            onPressed: () => Navigator.of(context).pop(_selected),
          ),
          if (widget.current > 0) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(0),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error,
              ),
              child: Text(AppStrings.t(AppStringKeys.chatAutoDeleteDisable)),
            ),
          ],
        ],
      ),
    );
  }
}
