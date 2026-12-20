import 'dart:async';
import 'package:flutter/material.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import 'media_send_prepare.dart';
import 'outgoing_media_queue.dart';

/// Only actionable failures are shown; normal preparation stays unobtrusive.
class LocalMediaTasks extends StatelessWidget {
  const LocalMediaTasks({
    super.key,
    required this.clientId,
    required this.chatId,
    required this.threadId,
  });
  final int clientId, chatId;
  final int? threadId;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: OutgoingMediaQueue.shared,
    builder: (context, _) {
      final jobs = OutgoingMediaQueue.shared
          .jobsFor(clientId, chatId, threadId)
          .where((job) => job.state == LocalMediaSendState.failed)
          .toList();
      if (jobs.isEmpty) return const SizedBox.shrink();
      return ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 132),
        child: ListView(
          shrinkWrap: true,
          children: [for (final job in jobs) _row(context, job)],
        ),
      );
    },
  );
  Widget _row(BuildContext context, OutgoingMediaJob job) {
    final key = job.error is MediaCompressionException
        ? 'mediaTaskCompressionFailed'
        : job.error is MediaSendPermissionException
        ? 'mediaPermissionSelection'
        : 'mediaTaskFailed';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${AppStrings.t(key)} ${job.preparedItems}/${job.items.length}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          NavoGlassIconButton.compact(
            tooltip: AppStrings.t('mediaTaskRetry'),
            icon: const Icon(NavoGlyph.arrowsRotate),
            onPressed: () => unawaited(
              OutgoingMediaQueue.shared.retry(job).catchError((Object _) {}),
            ),
          ),
          if (job.error is MediaCompressionException)
            NavoGlassIconButton.compact(
              tooltip: AppStrings.t('mediaTaskUseOriginal'),
              onPressed: () => unawaited(
                OutgoingMediaQueue.shared
                    .retry(job, original: true)
                    .catchError((Object _) {}),
              ),
              icon: const Icon(NavoGlyph.image),
            ),
          NavoGlassIconButton.compact(
            tooltip: AppStrings.t('mediaTaskCancel'),
            icon: const Icon(NavoGlyph.xmark),
            onPressed: job.cancelled
                ? null
                : () => OutgoingMediaQueue.shared.cancel(job),
          ),
        ],
      ),
    );
  }
}
