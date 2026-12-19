import 'dart:async';

import 'package:flutter/material.dart';

import 'notification_open_coordinator.dart';
import 'notification_open_intent.dart';

class NotificationAccountBanner extends StatefulWidget {
  const NotificationAccountBanner({super.key, this.coordinator});

  final NotificationOpenCoordinator? coordinator;

  @override
  State<NotificationAccountBanner> createState() =>
      _NotificationAccountBannerState();
}

class _NotificationAccountBannerState extends State<NotificationAccountBanner> {
  NotificationOpenCoordinator get _coordinator =>
      widget.coordinator ?? NotificationOpenCoordinator.shared;
  int _shownFeedbackRevision = 0;
  Timer? _feedbackRetry;

  @override
  void initState() {
    super.initState();
    _coordinator.transientFeedback.addListener(_showTransientFeedback);
    _showTransientFeedback();
  }

  @override
  void didUpdateWidget(covariant NotificationAccountBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldCoordinator =
        oldWidget.coordinator ?? NotificationOpenCoordinator.shared;
    if (oldCoordinator == _coordinator) return;
    oldCoordinator.transientFeedback.removeListener(_showTransientFeedback);
    _coordinator.transientFeedback.addListener(_showTransientFeedback);
  }

  void _showTransientFeedback() {
    final feedback = _coordinator.transientFeedback.value;
    if (feedback == null || feedback.revision == _shownFeedbackRevision) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || feedback.revision == _shownFeedbackRevision) return;
      // During a notification cold start the coordinator can report before
      // MaterialApp has attached its first Scaffold to ScaffoldMessenger.
      // Wait for the next mounted banner instead of asserting in showSnackBar.
      if (Scaffold.maybeOf(context) == null) {
        _retryFeedbackAfterScaffoldMounts();
        return;
      }
      final chinese = Localizations.localeOf(context).languageCode == 'zh';
      final terminal = feedback.result.isTerminal;
      final action = feedback.stage == 'action_unconfirmed';
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) {
        _retryFeedbackAfterScaffoldMounts();
        return;
      }
      messenger.hideCurrentSnackBar();
      try {
        messenger.showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Icon(
                  terminal ? Icons.link_off_rounded : Icons.sync_rounded,
                  size: 20,
                  color: Theme.of(context).colorScheme.onInverseSurface,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    action
                        ? (chinese
                              ? '无法确认通知操作结果，请在聊天中核对。'
                              : 'Could not confirm the notification action. Check the chat before trying again.')
                        : switch (feedback.result) {
                            NotificationOpenResult.permanentlyUnavailable =>
                              chinese
                                  ? '目标消息已删除或无法访问。'
                                  : 'The target message was deleted or is unavailable.',
                            NotificationOpenResult.invalidTarget =>
                              chinese
                                  ? '通知目标无效，未执行跳转。'
                                  : 'The notification target is invalid. Nothing was opened.',
                            _ =>
                              chinese
                                  ? '通知暂时无法打开，将在后台继续恢复。'
                                  : 'The notification could not be opened yet. Recovery will continue in the background.',
                          },
                  ),
                ),
              ],
            ),
            persist: false,
            action: terminal || action
                ? null
                : SnackBarAction(
                    label: chinese ? '重试' : 'Retry',
                    onPressed: () => _coordinator.retry(userInitiated: true),
                  ),
          ),
        );
      } on AssertionError {
        // ScaffoldMessenger registers descendant Scaffolds asynchronously.
        // A cold-start open can reach this narrow window after the first
        // frame, so retry rather than surfacing a framework assertion.
        _retryFeedbackAfterScaffoldMounts();
        return;
      }
      _shownFeedbackRevision = feedback.revision;
      _coordinator.consumeTransientFeedback(feedback.revision);
    });
  }

  void _retryFeedbackAfterScaffoldMounts() {
    if (_feedbackRetry?.isActive == true) return;
    _feedbackRetry = Timer(const Duration(milliseconds: 100), () {
      if (mounted) _showTransientFeedback();
    });
  }

  @override
  void dispose() {
    _feedbackRetry?.cancel();
    _coordinator.transientFeedback.removeListener(_showTransientFeedback);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
