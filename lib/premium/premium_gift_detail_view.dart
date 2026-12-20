import 'dart:async';

import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../gift/gift_models.dart';
import '../gift/gift_sticker_view.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'premium_status.dart';

Future<void> openPremiumGiftDetail(
  BuildContext context, {
  required MessageGiftInfo gift,
}) {
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => PremiumGiftDetailSheet(gift: gift),
  );
}

class PremiumGiftDetailSheet extends StatefulWidget {
  const PremiumGiftDetailSheet({super.key, required this.gift});

  final MessageGiftInfo gift;

  @override
  State<PremiumGiftDetailSheet> createState() => _PremiumGiftDetailSheetState();
}

class _PremiumGiftDetailSheetState extends State<PremiumGiftDetailSheet> {
  Map<String, dynamic>? _info;
  bool _loading = false;
  bool _claimed = false;
  bool _notForMe = false;

  bool get _isCode => widget.gift.isPremiumGiftCode;
  bool get _canClaim =>
      _isCode &&
      widget.gift.premiumGiftCode.isNotEmpty &&
      widget.gift.isUnclaimed &&
      !_claimed &&
      !_notForMe;

  @override
  void initState() {
    super.initState();
    if (_isCode) unawaited(_checkCode());
    unawaited(PremiumStatus.shared.ensureStarted());
  }

  Future<void> _checkCode() async {
    final code = widget.gift.premiumGiftCode;
    if (code.isEmpty) return;
    setState(() => _loading = true);
    try {
      final info = await TdClient.shared.query({
        '@type': 'checkPremiumGiftCode',
        'code': code,
      });
      final useDate = info.integer('use_date') ?? 0;
      final target = info.int64('user_id') ?? 0;
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final meId = me.int64('id') ?? 0;
      if (!mounted) return;
      setState(() {
        _info = info;
        _claimed = useDate > 0;
        _notForMe = target != 0 && meId != 0 && target != meId;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _claim() async {
    if (!_canClaim) return;
    final months = _info?.integer('month_count') ?? widget.gift.monthCount;
    final days = _info?.integer('day_count') ?? widget.gift.dayCount;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.premiumGiftClaim,
      message: _duration(months, days),
      confirmText: AppStringKeys.premiumGiftClaim,
    );
    if (ok != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await TdClient.shared.query({
        '@type': 'applyPremiumGiftCode',
        'code': widget.gift.premiumGiftCode,
      });
      await PremiumStatus.shared.refresh(userInitiated: true);
      if (!mounted) return;
      setState(() {
        _claimed = true;
        _loading = false;
      });
      showToast(context, AppStrings.t(AppStringKeys.premiumGiftClaimed));
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showToast(context, e.toString());
    }
  }

  String _duration(int months, int days) {
    if (months > 0) {
      return AppStrings.t(AppStringKeys.premiumGiftMonths, {'count': months});
    }
    if (days > 0) {
      return AppStrings.t(AppStringKeys.premiumGiftDays, {'count': days});
    }
    return AppStrings.t(AppStringKeys.giftBubblePremium);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final sticker = widget.gift.sticker;
    final status = _isCode
        ? (_claimed
              ? AppStrings.t(AppStringKeys.premiumGiftClaimed)
              : (_notForMe
                    ? AppStrings.t(AppStringKeys.premiumGiftNotForYou)
                    : _duration(
                        _info?.integer('month_count') ?? widget.gift.monthCount,
                        _info?.integer('day_count') ?? widget.gift.dayCount,
                      )))
        : AppStrings.t(AppStringKeys.premiumGiftActive);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sticker != null && sticker.hasVisual)
                GiftStickerView(media: sticker, size: 132)
              else
                Icon(
                  Icons.card_giftcard_rounded,
                  size: 74,
                  color: context.colors.action,
                ),
              const SizedBox(height: 10),
              Text(
                AppStrings.t(AppStringKeys.giftBubblePremium),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                status,
                style: AppTextStyle.body(c.textSecondary),
                textAlign: TextAlign.center,
              ),
              if (widget.gift.text.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  widget.gift.text,
                  textAlign: TextAlign.center,
                  style: AppTextStyle.callout(c.textSecondary),
                ),
              ],
              const SizedBox(height: 18),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: CircularProgressIndicator(),
                )
              else if (_canClaim)
                SizedBox(
                  width: double.infinity,
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: _claim,
                    child: Text(AppStrings.t(AppStringKeys.premiumGiftClaim)),
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: NavoGlassButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(AppStrings.t(AppStringKeys.giftDone)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
