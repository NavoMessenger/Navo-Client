import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/models/media_creation.dart';
import '../../../core/models/provider_oauth.dart';
import '../../../core/providers/settings_provider.dart';
import '../../../core/services/media/media_models.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/widgets/snackbar.dart';
import '../../../utils/platform_utils.dart';
import 'creation_picker.dart';

const chatGptImagesUrl = 'https://chatgpt.com/images';

bool isPlanImageProvider(SettingsProvider settings, String id) =>
    settings.providerConfigs[id]?.oauthProvider == OAuthProvider.chatgpt;

bool offerChatGptImages(SettingsProvider settings) {
  final saved = settings.creationModel(CreationModelSlot.image);
  if (saved != null && isPlanImageProvider(settings, saved.providerKey)) {
    return true;
  }
  if (!settings.providerConfigs.values.any(
    (p) => p.enabled && p.oauthProvider == OAuthProvider.chatgpt,
  )) {
    return false;
  }
  return !settings.providerConfigs.values.any(
    (provider) => provider.enabledModels.any(
      (id) => resolveMediaModel(provider, id, MediaMode.image) != null,
    ),
  );
}

String _text(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

String chatGptImagesLabel(BuildContext context) =>
    _text(context, '在 ChatGPT 中继续', 'Continue in ChatGPT');

String chatGptImagesLimit(BuildContext context) => _text(
  context,
  'ChatGPT 订阅仅支持在官方应用或网页中生图和改图。',
  'Use the ChatGPT app or website to generate or edit images with your plan.',
);

enum _Choice { open, copy, other }

/// Only an explicit copy action places text on the clipboard. The external
/// destination is fixed and never includes session data, text or file paths.
Future<bool> showChatGptImages(
  BuildContext context, {
  String prompt = '',
  bool allowOther = false,
}) async {
  final text = prompt.trim();
  final choice = await showCreationPicker<_Choice>(
    context,
    desktop: PlatformUtils.isDesktopTarget,
    width: 400,
    title: _text(context, 'ChatGPT 图片', 'ChatGPT Images'),
    builder: (sheet) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Text(chatGptImagesLimit(context)),
          if (text.isNotEmpty)
            DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(text),
              ),
            ),
          Text(
            _text(
              context,
              '请在 ChatGPT 使用你的订阅账号。改图时请手动添加原图。Navo 不会自动发送文字或图片。',
              'Sign in with your plan in ChatGPT. For edits, attach the original there. Navo never sends text or images automatically.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (text.isNotEmpty)
            FilledButton(
              onPressed: () => Navigator.of(sheet).pop(_Choice.copy),
              child: Text(
                _text(
                  context,
                  '复制提示词并打开 ChatGPT',
                  'Copy prompt and open ChatGPT',
                ),
              ),
            ),
          if (text.isEmpty)
            FilledButton(
              onPressed: () => Navigator.of(sheet).pop(_Choice.open),
              child: Text(
                _text(context, '打开 ChatGPT 图片', 'Open ChatGPT Images'),
              ),
            )
          else
            TextButton(
              onPressed: () => Navigator.of(sheet).pop(_Choice.open),
              child: Text(
                _text(context, '仅打开 ChatGPT', 'Open without copying'),
              ),
            ),
          if (allowOther)
            TextButton(
              onPressed: () => Navigator.of(sheet).pop(_Choice.other),
              child: Text(
                _text(context, '选择其他生图服务', 'Choose another image provider'),
              ),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return false;
  if (choice == _Choice.other) return true;
  try {
    if (choice == _Choice.copy) {
      await Clipboard.setData(ClipboardData(text: text));
    }
    if (!context.mounted) return false;
    if (await launchUrl(
      Uri.parse(chatGptImagesUrl),
      mode: LaunchMode.externalApplication,
    )) {
      return false;
    }
  } catch (_) {
    // The browser may be disabled by the OS.
  }
  if (context.mounted) {
    showAppSnackBar(
      context,
      message:
          '${AppLocalizations.of(context)!.browserCardOpenFailed} · $chatGptImagesUrl',
      type: NotificationType.info,
    );
  }
  return false;
}
