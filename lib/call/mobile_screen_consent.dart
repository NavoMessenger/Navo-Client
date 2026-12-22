import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import 'call_device_policy.dart';

/// Android opens the system's screen/app picker each time. ReplayKit may
/// reuse a recent grant, so always ask before sharing this app on iOS.
Future<bool> confirmMobileScreenShare(BuildContext context) async {
  if (CallDevicePolicy.current.platform != TargetPlatform.iOS) return true;
  final locale = Localizations.localeOf(context);
  final message = switch (locale.languageCode) {
    'zh' when locale.scriptCode == 'Hant' =>
      '通話中的其他人將看到你在 Navo 中的所有操作，包括訊息。切換到其他 App 時將停止分享。通話音訊維持不變。',
    'zh' => '通话中的其他人将看到你在 Navo 中的所有操作，包括消息。切换到其他应用时将停止共享。通话音频保持不变。',
    'de' =>
      'Alle im Anruf sehen alles in Navo, auch Nachrichten. Wenn du die App wechselst, endet die Freigabe. Der Ton des Gesprächs bleibt unverändert.',
    'es' =>
      'Los participantes verán todo lo que hagas en Navo, incluidos los mensajes. Al cambiar de app, dejarás de compartir. El audio de la llamada no cambiará.',
    'fr' =>
      'Les participants verront tout dans Navo, y compris les messages. Le partage prendra fin si vous changez d’application. Le son de l’appel ne changera pas.',
    'ja' =>
      '通話の参加者に、メッセージを含む Navo の画面が共有されます。他のアプリに切り替えると共有は終了します。通話音声は変わりません。',
    'ko' =>
      '통화 참여자에게 메시지를 포함한 Navo 화면이 보입니다. 다른 앱으로 전환하면 공유가 종료됩니다. 통화 오디오는 변경되지 않습니다.',
    _ =>
      'Everyone on the call will see what you do in Navo, including messages. Sharing stops when you switch apps. Call audio stays the same.',
  };
  return confirmDialog(
    context,
    title: AppStringKeys.callScreenShare,
    message: message,
    confirmText: AppStringKeys.callScreenShare,
  );
}
