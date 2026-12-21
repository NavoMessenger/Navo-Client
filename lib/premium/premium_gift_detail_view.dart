import 'dart:async';

import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../gift/gift_models.dart';
import '../gift/gift_sticker_view.dart';
import '../giveaway/giveaway_service.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../theme/app_theme.dart';
import 'premium_status.dart';

Future<void> openNavoGiftCode(BuildContext context, String code) =>
    openPremiumGiftDetail(
      context,
      gift: MessageGiftInfo(
        kind: 'messagePremiumGiftCode',
        premiumGiftCode: code.trim(),
      ),
    );

enum GiftCodeStatus { available, used, otherAccount, unavailable }

GiftCodeStatus giftCodeStatus(TdObject info, int me) {
  if (info.type != 'premiumGiftCodeInfo' ||
      me <= 0 ||
      info.integer('use_date') == null ||
      info.int64('user_id') == null) {
    return GiftCodeStatus.unavailable;
  }
  if (info.integer('use_date') != 0) return GiftCodeStatus.used;
  final target = info.int64('user_id');
  return target == 0 || target == me
      ? GiftCodeStatus.available
      : GiftCodeStatus.otherAccount;
}

Future<void> openPremiumGiftDetail(
  BuildContext context, {
  required MessageGiftInfo gift,
}) {
  final session = GiveawaySession.capture();
  return showGlassSheet<void>(
    context: context,
    scrollMode: OverlayScrollMode.content,
    builder: (_) => PremiumGiftDetailSheet(gift: gift, session: session),
  );
}

class PremiumGiftDetailSheet extends StatefulWidget {
  const PremiumGiftDetailSheet({super.key, required this.gift, this.session});
  final GiveawaySession? session;

  final MessageGiftInfo gift;

  @override
  State<PremiumGiftDetailSheet> createState() => _PremiumGiftDetailSheetState();
}

class _PremiumGiftDetailSheetState extends State<PremiumGiftDetailSheet> {
  Map<String, dynamic>? _info;
  bool _loading = false;
  late final _session = widget.session ?? GiveawaySession.capture();
  GiftCodeStatus _status = GiftCodeStatus.unavailable;
  bool get _isCode => widget.gift.isPremiumGiftCode;
  bool get _canClaim =>
      _isCode &&
      _session.current() &&
      _status == GiftCodeStatus.available &&
      !_loading;

  @override
  void initState() {
    super.initState();
    if (_isCode) unawaited(_checkCode());
    unawaited(PremiumStatus.shared.ensureStarted());
  }

  Future<void> _checkCode() async {
    if (_loading || widget.gift.premiumGiftCode.isEmpty) return;
    setState(() => _loading = true);
    try {
      final info = await _session.ask({
        '@type': 'checkPremiumGiftCode',
        'code': widget.gift.premiumGiftCode,
      });
      final status = giftCodeStatus(info, await _session.me());
      if (!mounted) return;
      _info = info;
      _status = status;
    } catch (_) {
      _status = GiftCodeStatus.unavailable;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _claim() async {
    if (!_canClaim) return;
    setState(() => _loading = true);
    final months = _info?.integer('month_count') ?? widget.gift.monthCount;
    final days = _info?.integer('day_count') ?? widget.gift.dayCount;
    try {
      final ok = await confirmDialog(
        context,
        title: AppStringKeys.premiumGiftClaim,
        message: _duration(months, days),
        confirmText: AppStringKeys.premiumGiftClaim,
      );
      if (!ok || !mounted || !_session.current()) return;
      final result = await _session.ask({
        '@type': 'applyPremiumGiftCode',
        'code': widget.gift.premiumGiftCode,
      });
      if (result.type != 'ok') throw StateError('Code unavailable');
      _status = GiftCodeStatus.used;
      if (mounted) {
        showToast(context, AppStrings.t(AppStringKeys.premiumGiftClaimed));
      }
      try {
        await PremiumStatus.shared.refresh(userInitiated: true);
      } catch (_) {
        // A refresh failure never makes an applied code redeemable again.
      }
    } catch (_) {
      _status = GiftCodeStatus.unavailable;
    } finally {
      if (mounted) setState(() => _loading = false);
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
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final unavailable =
        !_session.current() || _status == GiftCodeStatus.unavailable;
    final status = _isCode && unavailable
        ? (_loading
              ? (zh ? '正在查验礼品码' : 'Checking gift code')
              : (zh
                    ? '无法确认礼品码状态，请重新查验'
                    : 'Unable to verify code. Check again.'))
        : _isCode
        ? (_status == GiftCodeStatus.used
              ? AppStrings.t(AppStringKeys.premiumGiftClaimed)
              : (_status == GiftCodeStatus.otherAccount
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
              if (widget.gift.isFromGiveaway ||
                  _info?.boolean('is_from_giveaway') == true)
                Text(
                  widget.gift.isUnclaimed
                      ? (zh ? '未分配的抽奖名额' : 'Undistributed giveaway prize')
                      : (zh ? '抽奖礼品码' : 'Giveaway gift code'),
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
              else if (_isCode &&
                  unavailable &&
                  _session.current() &&
                  widget.gift.premiumGiftCode.isNotEmpty)
                NavoGlassButton(
                  onPressed: _checkCode,
                  label: zh ? '重新查验' : 'Check again',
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
