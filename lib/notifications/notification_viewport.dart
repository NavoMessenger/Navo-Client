import 'notification_open_intent.dart';

/// The view owns visibility and landing confirmation, not the router or app
/// lifecycle alone. Callbacks read live state so covered/offstage views cannot
/// suppress notifications or acknowledge an open.
class NotificationViewport {
  NotificationViewport({
    required this.slot,
    required this.chatId,
    required this.threadId,
    required this.visible,
    required this.ready,
    this.seesMessage,
    required this.locate,
    required this.cancel,
  });
  final int slot;
  final int chatId;
  final int? Function() threadId;
  final bool Function() visible;
  final bool Function() ready;
  final bool Function(int messageId)? seesMessage;
  final Future<NotificationOpenResult> Function(int messageId) locate;
  final void Function() cancel;
}

enum NotificationViewportMatchState { absent, waiting, ready }

class NotificationViewportMatch {
  const NotificationViewportMatch._(this.state, this.viewport);

  const NotificationViewportMatch.absent()
    : this._(NotificationViewportMatchState.absent, null);

  final NotificationViewportMatchState state;
  final NotificationViewport? viewport;
}

class NotificationViewports {
  static final Set<NotificationViewport> _views = {};
  static void cancelNavigation() {
    for (final view in _views.toList()) {
      view.cancel();
    }
  }

  static void register(NotificationViewport view) => _views.add(view);
  static void unregister(NotificationViewport view) => _views.remove(view);

  /// Distinguishes a conversation that is not mounted from one that is mounted
  /// but temporarily cannot own an exact-message jump (for example while the
  /// application is resuming or the first transcript window is positioning).
  static NotificationViewportMatch match(int slot, int chat, int? thread) {
    for (final view in _views.toList().reversed) {
      if (view.slot != slot ||
          view.chatId != chat ||
          (view.threadId() ?? 0) != (thread ?? 0)) {
        continue;
      }
      final ready = view.visible() && view.ready();
      return NotificationViewportMatch._(
        ready
            ? NotificationViewportMatchState.ready
            : NotificationViewportMatchState.waiting,
        view,
      );
    }
    return const NotificationViewportMatch.absent();
  }

  static bool seesIncoming(int slot, int chat, int? thread, int? messageId) {
    final view = visible(slot, chat, thread);
    return view != null &&
        messageId != null &&
        messageId > 0 &&
        (view.seesMessage?.call(messageId) ?? false);
  }

  static NotificationViewport? visible(int slot, int chat, int? thread) {
    final result = match(slot, chat, thread);
    return result.state == NotificationViewportMatchState.ready
        ? result.viewport
        : null;
  }

  /// Foreground notification taps for the conversation already on screen use
  /// its live viewport, exactly like search/reply jumps. Null means there is no
  /// ready matching viewport; callers that navigate must consult [match] to
  /// distinguish a temporarily waiting viewport from an absent conversation.
  static Future<NotificationOpenResult?> locateVisible(
    int slot,
    int chat,
    int? thread,
    int messageId,
  ) async {
    final result = match(slot, chat, thread);
    final view = result.viewport;
    if (result.state != NotificationViewportMatchState.ready || view == null) {
      return null;
    }
    return view.locate(messageId);
  }
}
