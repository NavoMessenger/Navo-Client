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

import '../chat/navo_links.dart';
import '../l10n/app_localizations.dart';
import 'toast.dart';

Future<void> shareTextLink(
  BuildContext context,
  String text, {
  Rect? sharePositionOrigin,
}) async {
  if (text.trim().isEmpty) return;
  try {
    await SharePlus.instance.share(
      ShareParams(text: NavoLinks.share(text), sharePositionOrigin: sharePositionOrigin),
    );
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: NavoLinks.share(text)));
    if (context.mounted) {
      showToast(context, AppStringKeys.topicPostContentCopied);
    }
  }
}
