//
//  message_report.dart
//
//  Typed request/response state for TDLib's interactive reportChat flow.
//

import '../tdlib/json_helpers.dart';

class MessageReportOption {
  const MessageReportOption({required this.id, required this.text});

  final String id;
  final String text;
}

sealed class MessageReportStep {
  const MessageReportStep();
}

class MessageReportComplete extends MessageReportStep {
  const MessageReportComplete();
}

class MessageReportOptionsRequired extends MessageReportStep {
  const MessageReportOptionsRequired({
    required this.title,
    required this.options,
  });

  final String title;
  final List<MessageReportOption> options;
}

class MessageReportTextRequired extends MessageReportStep {
  const MessageReportTextRequired({
    required this.optionId,
    required this.isOptional,
  });

  final String optionId;
  final bool isOptional;
}

class MessageReportMessagesRequired extends MessageReportStep {
  const MessageReportMessagesRequired();
}

class MessageReportDraft {
  const MessageReportDraft({
    required this.messageIds,
    this.optionId = '',
    this.text = '',
  });

  final List<int> messageIds;
  final String optionId;
  final String text;

  MessageReportDraft copyWith({
    List<int>? messageIds,
    String? optionId,
    String? text,
  }) => MessageReportDraft(
    messageIds: messageIds ?? this.messageIds,
    optionId: optionId ?? this.optionId,
    text: text ?? this.text,
  );

  Map<String, dynamic> toRequest(int chatId) => {
    '@type': 'reportChat',
    'chat_id': chatId,
    'option_id': optionId,
    'message_ids': messageIds,
    'text': text,
  };
}

MessageReportStep parseMessageReportStep(Map<String, dynamic> result) {
  switch (result.type) {
    case 'reportChatResultOk':
      return const MessageReportComplete();
    case 'reportChatResultOptionRequired':
      final rawOptions =
          result.objects('options') ?? const <Map<String, dynamic>>[];
      return MessageReportOptionsRequired(
        title: result.str('title') ?? '',
        options: [
          for (final option in rawOptions)
            if ((option.str('id') ?? '').isNotEmpty)
              MessageReportOption(
                id: option.str('id')!,
                text: option.str('text') ?? '',
              ),
        ],
      );
    case 'reportChatResultTextRequired':
      return MessageReportTextRequired(
        optionId: result.str('option_id') ?? '',
        isOptional: result.boolean('is_optional') ?? false,
      );
    case 'reportChatResultMessagesRequired':
      return const MessageReportMessagesRequired();
    default:
      throw StateError('Unsupported reportChat result: ${result.type}');
  }
}
