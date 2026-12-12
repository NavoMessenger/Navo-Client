import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';

/// Mentions groups also contain pin alerts. Only genuine mentions/replies may
/// use the notifying sender's settings to bypass a muted destination chat.
bool notificationIsPinnedAlert(Map<String, dynamic> notification) {
  final type = notification.obj('type');
  final content = type?.type == 'notificationTypeNewMessage'
      ? type?.obj('message')?.obj('content')
      : type?.obj('content');
  return type?.boolean('is_pinned') == true ||
      content?.boolean('is_pinned') == true ||
      content?.type == 'messagePinMessage';
}

bool notificationChatIsMuted(
  Map<String, dynamic>? settings,
  Map<String, dynamic>? defaults,
) =>
    ((settings?.boolean('use_default_mute_for') == false
            ? settings?.integer('mute_for')
            : defaults?.integer('mute_for')) ??
        0) >
    0;

bool notificationAlertSuppressed({
  required Map<String, dynamic> notification,
  required Map<String, dynamic>? chatSettings,
  required Map<String, dynamic>? scopeSettings,
  required bool isMentionGroup,
}) {
  final type = notification.obj('type');
  if (type?.type != 'notificationTypeNewMessage' &&
      type?.type != 'notificationTypeNewPushMessage')
    return false;
  final muted = notificationChatIsMuted(chatSettings, scopeSettings);
  // TDLib's disable_pinned flag demotes pins to ordinary unread messages;
  // it does not disable ordinary notifications in an unmuted conversation.
  if (notificationIsPinnedAlert(notification)) return muted;
  final content = type?.type == 'notificationTypeNewMessage'
      ? type?.obj('message')?.obj('content')
      : type?.obj('content');
  final contentType = content?.type?.replaceFirst(
    'pushMessageContent',
    'message',
  );
  final service =
      ServiceMessageEvent.supports(contentType) &&
      !ServiceMessageEvent.normalCardTypes.contains(contentType);
  if (!isMentionGroup || service) return muted;
  final disableMentions =
      chatSettings?.boolean('use_default_disable_mention_notifications') ==
          false
      ? chatSettings?.boolean('disable_mention_notifications')
      : scopeSettings?.boolean('disable_mention_notifications');
  return muted && disableMentions == true;
}

/// Forum topics inherit resolved chat values before falling back to scope.
Map<String, dynamic> notificationInheritedDefaults(
  Map<String, dynamic>? chat,
  Map<String, dynamic>? scope,
) => {
  ...?scope,
  for (final field in [
    'mute_for',
    'disable_mention_notifications',
    'disable_pinned_message_notifications',
  ])
    if (chat?.boolean('use_default_$field') == false) field: chat?[field],
};
