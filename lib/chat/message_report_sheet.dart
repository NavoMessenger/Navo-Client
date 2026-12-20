//
//  message_report_sheet.dart
//
//  Adaptive glass UI for the server-driven reportChat option/text steps.
//

import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'message_report.dart';

/// Continue the current schema's interactive report flow. Only an explicit
/// reportChatResultOk counts as submission; options/text are intermediate.
Future<bool> showChatReportFlow(
  BuildContext context, {
  required int chatId,
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
}) async {
  var draft = const MessageReportDraft(messageIds: []);
  while (context.mounted) {
    final result = await query(draft.toRequest(chatId));
    if (!context.mounted) return false;
    switch (parseMessageReportStep(result)) {
      case MessageReportComplete():
        return true;
      case MessageReportOptionsRequired(:final title, :final options):
        if (options.isEmpty)
          throw StateError('Telegram returned no report options');
        final optionId = await showMessageReportOptionSheet(
          context,
          title: title,
          options: options,
        );
        if (!context.mounted || optionId == null) return false;
        draft = draft.copyWith(optionId: optionId, text: '');
      case MessageReportTextRequired(:final optionId, :final isOptional):
        final text = await showMessageReportTextSheet(
          context,
          isOptional: isOptional,
        );
        if (!context.mounted || text == null) return false;
        draft = draft.copyWith(optionId: optionId, text: text);
      case MessageReportMessagesRequired():
        showToast(context, AppStringKeys.chatReportSelectMessages);
        return false;
    }
  }
  return false;
}

Future<String?> showMessageReportOptionSheet(
  BuildContext context, {
  required String title,
  required List<MessageReportOption> options,
}) => showGlassSheet<String>(
  context: context,
  isScrollControlled: true,
  builder: (ctx) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ReportSheetHeader(
            title: title.isEmpty
                ? AppStringKeys.chatReportTitle.l10n(ctx)
                : title,
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
            ),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: options.length,
              separatorBuilder: (_, _) =>
                  Divider(height: 1, color: ctx.colors.divider),
              itemBuilder: (_, index) {
                final option = options[index];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  title: Text(option.text),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: ctx.colors.textTertiary,
                  ),
                  onTap: () => Navigator.of(ctx).pop(option.id),
                );
              },
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<String?> showMessageReportTextSheet(
  BuildContext context, {
  required bool isOptional,
}) => showGlassSheet<String>(
  context: context,
  isScrollControlled: true,
  builder: (_) => _MessageReportTextSheet(isOptional: isOptional),
);

class _ReportSheetHeader extends StatelessWidget {
  const _ReportSheetHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 52,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 48),
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppTextStyle.title(
              context.colors.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: NavoGlassIconButton(
            tooltip: AppStringKeys.countryPickerCancel.l10n(context),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(NavoGlyph.xmark),
          ),
        ),
      ],
    ),
  );
}

class _MessageReportTextSheet extends StatefulWidget {
  const _MessageReportTextSheet({required this.isOptional});

  final bool isOptional;

  @override
  State<_MessageReportTextSheet> createState() =>
      _MessageReportTextSheetState();
}

class _MessageReportTextSheetState extends State<_MessageReportTextSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _controller.text.trim();
    final canSubmit = text.isNotEmpty;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          8,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ReportSheetHeader(
              title: AppStringKeys.chatReportDetailsTitle.l10n(context),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _controller,
              autofocus: true,
              minLines: 4,
              maxLines: 7,
              maxLength: 1024,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: AppStringKeys.chatReportDetailsHint.l10n(context),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (widget.isOptional && text.isEmpty)
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(''),
                    child: Text(AppStringKeys.chatReportSkip.l10n(context)),
                  ),
                const SizedBox(width: 8),
                NavoGlassButton(
                  prominent: true,
                  onPressed: canSubmit
                      ? () => Navigator.of(context).pop(text)
                      : null,
                  child: Text(AppStringKeys.chatReportConfirm.l10n(context)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
