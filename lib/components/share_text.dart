//
//  share_text.dart
//
//  Native system share sheet for plain-text links (macOS share menu,
//  AirDrop, Mail, Messages, …). Falls back to clipboard copy when the
//  platform share sheet is unavailable or fails.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/app_localizations.dart';
import 'toast.dart';

Future<void> shareTextLink(
  BuildContext context,
  String text, {
  Rect? sharePositionOrigin,
  String? clipboardFallback,
}) async {
  if (text.trim().isEmpty) return;
  try {
    await SharePlus.instance.share(
      ShareParams(text: text, sharePositionOrigin: sharePositionOrigin),
    );
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: clipboardFallback ?? text));
    if (context.mounted) {
      showToast(context, AppStringKeys.topicPostContentCopied);
    }
  }
}
