//
//  emoji_status_detail_sheet.dart
//
//  Official-style sheet when tapping a peer's emoji status on their profile:
//  large sticker, "this is X's current status", optional sticker-set source,
//  and a Premium features entry.
//

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/custom_emoji.dart';
import '../chat/sticker_set_detail_view.dart';
import '../components/confirm_dialog.dart';
import '../premium/premium_features_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

Future<void> showEmojiStatusDetailSheet(
  BuildContext context, {
  required String ownerName,
  required int emojiStatusId,
}) {
  if (emojiStatusId == 0) return Future.value();
  return showGlassSheet<void>(
    context: context,
    builder: (_) => _EmojiStatusDetailSheet(
      ownerName: ownerName,
      emojiStatusId: emojiStatusId,
    ),
  );
}

class _EmojiStatusDetailSheet extends StatefulWidget {
  const _EmojiStatusDetailSheet({
    required this.ownerName,
    required this.emojiStatusId,
  });

  final String ownerName;
  final int emojiStatusId;

  @override
  State<_EmojiStatusDetailSheet> createState() =>
      _EmojiStatusDetailSheetState();
}

class _EmojiStatusDetailSheetState extends State<_EmojiStatusDetailSheet> {
  String? _setTitle;
  int _setId = 0;
  bool _loadingSet = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSet());
  }

  Future<void> _loadSet() async {
    try {
      final setId = await CustomEmojiCenter.shared.resolveSetId(
        widget.emojiStatusId,
      );
      if (setId == null || setId == 0) {
        if (mounted) setState(() => _loadingSet = false);
        return;
      }
      final set = await TdClient.shared.query({
        '@type': 'getStickerSet',
        'set_id': setId,
      });
      if (!mounted) return;
      setState(() {
        _setId = setId;
        _setTitle = set.str('title')?.trim();
        _loadingSet = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingSet = false);
    }
  }

  void _openSet() {
    if (_setId == 0) return;
    Navigator.of(context).pop();
    NavoRouter.pushPage<void>(context, StickerSetDetailView(setId: _setId));
  }

  void _openPremium() {
    Navigator.of(context).pop();
    NavoRouter.pushPage<void>(context, const PremiumFeaturesView());
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final name = widget.ownerName.trim().isEmpty
        ? '?'
        : widget.ownerName.trim();
    final setLabel = (_setTitle ?? '').trim();

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: NavoGlassIconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(context).pop(),
                icon: Icon(NavoGlyph.xmark, color: c.textSecondary),
              ),
            ),
            CustomEmojiView(id: widget.emojiStatusId, size: 96),
            const SizedBox(height: 16),
            Text.rich(
              TextSpan(
                style: AppTextStyle.bodyLarge(
                  c.textPrimary,
                ).copyWith(height: 1.35),
                children: [
                  TextSpan(
                    text: AppStrings.t(AppStringKeys.emojiStatusDetailPrefix),
                  ),
                  TextSpan(
                    text: name,
                    style: AppTextStyle.bodyLarge(
                      c.linkBlue,
                      weight: AppTextWeight.bold,
                    ),
                  ),
                  if (!_loadingSet && setLabel.isNotEmpty) ...[
                    TextSpan(
                      text: AppStrings.t(AppStringKeys.emojiStatusDetailMid),
                    ),
                    TextSpan(
                      text: setLabel,
                      style: AppTextStyle.bodyLarge(
                        c.linkBlue,
                        weight: AppTextWeight.bold,
                      ),
                      recognizer: _setId == 0
                          ? null
                          : (TapGestureRecognizer()..onTap = _openSet),
                    ),
                    const TextSpan(text: '。'),
                  ] else if (_loadingSet) ...[
                    TextSpan(
                      text: AppStrings.t(AppStringKeys.emojiStatusDetailMid),
                    ),
                    TextSpan(
                      text: '…',
                      style: AppTextStyle.body(c.textTertiary),
                    ),
                  ] else
                    TextSpan(
                      text: AppStrings.t(
                        AppStringKeys.emojiStatusDetailNoSource,
                      ),
                    ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Text(
              AppStrings.t(AppStringKeys.emojiStatusDetailPremiumHint),
              textAlign: TextAlign.center,
              style: AppTextStyle.callout(c.textSecondary),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  gradient: LinearGradient(colors: AppTheme.actionGradient),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    onTap: _openPremium,
                    child: Center(
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.emojiStatusDetailViewPremium,
                        ),
                        style: AppTextStyle.bodyLarge(
                          readableForegroundForGradient(
                            AppTheme.actionGradient,
                          ),
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_setId != 0) ...[
              const SizedBox(height: 10),
              TextButton(
                onPressed: _openSet,
                child: Text(
                  AppStrings.t(AppStringKeys.emojiStatusDetailOpenPack),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
