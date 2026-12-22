import 'dart:async';

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'live_location_service.dart';
import 'live_location_strings.dart';

Future<int?> chooseLiveDuration(
  BuildContext context, {
  String? recipient,
  int stars = 0,
}) async {
  final strings = LiveLocationStrings.current;
  final title = recipient == null ? strings.extend : strings.share;
  final duration = await showAdaptiveSheet<int>(
    context: context,
    isScrollControlled: false,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              title,
              style: AppTextStyle.bodyLarge(
                ctx.colors.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
          ),
          for (final seconds in LiveLocationService.periods)
            ListTile(
              title: Text(strings.duration(seconds)),
              onTap: () => Navigator.pop(ctx, seconds),
            ),
        ],
      ),
    ),
  );
  if (!context.mounted || duration == null || recipient == null) {
    return duration;
  }
  final confirmed = await confirmDialog(
    context,
    title: title,
    message: [
      recipient,
      strings.duration(duration),
      strings.disclosure,
      if (stars > 0)
        AppStrings.t(AppStringKeys.composerPaidMessageCost, {'value1': stars}),
    ].join('\n\n'),
    confirmText: AppStringKeys.composerSend,
  );
  return confirmed ? duration : null;
}

/// Above the router, inside the app lock. The same minimal text is used on
/// every account. Keep the router in a stable subtree when the banner changes.
class LiveLocationHost extends StatelessWidget {
  const LiveLocationHost({super.key, required this.child, this.service});
  final Widget child;
  final LiveLocationService? service;

  @override
  Widget build(BuildContext context) {
    final publisher = service ?? LiveLocationService.shared;
    return ListenableBuilder(
      listenable: publisher,
      child: child,
      builder: (context, child) {
        final shares = publisher.shares;
        final strings = LiveLocationStrings.current;
        final colors = context.colors;
        return Column(
          children: [
            if (shares.isNotEmpty || publisher.saveFailed)
              Material(
                color: colors.card,
                child: SafeArea(
                  bottom: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .28,
                    ),
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        children: [
                          if (publisher.saveFailed)
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.navoLocationSaveFailure,
                                ),
                              ),
                            ),
                          for (final s in shares)
                            Padding(
                              key: ObjectKey(s),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              child: Row(
                                children: [
                                  AppIcon(
                                    HeroAppIcons.locationDot,
                                    size: 17,
                                    color: colors.action,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        s.pendingStop
                                            ? strings.pending
                                            : '${publisher.paused(s) ? strings.paused : strings.sharing} · ${strings.remaining(publisher.remaining(s))}',
                                        style: AppTextStyle.callout(
                                          colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (!s.pendingStop)
                                    TextButton(
                                      onPressed: () =>
                                          unawaited(publisher.stop(s)),
                                      child: Text(strings.stop),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: shares.isNotEmpty || publisher.saveFailed,
                child: child!,
              ),
            ),
          ],
        );
      },
    );
  }
}
