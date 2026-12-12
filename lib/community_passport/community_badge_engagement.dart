import 'dart:async';

import 'package:flutter/widgets.dart';

import '../components/share_text.dart';

import '../l10n/app_localizations.dart';
import 'community_badge_models.dart';
import 'community_passport_api.dart';

String badgePurposeLabel(CommunityBadgePurpose purpose) =>
    AppStrings.t('badgePurpose_${purpose.name}');

({String title, String tagline, String brief}) badgePurposeTemplate(
  CommunityBadgePurpose purpose,
  String community,
) => (
  title: badgePurposeLabel(purpose),
  tagline: AppStrings.t('badgePurposeTagline_${purpose.name}'),
  brief: AppStrings.t('badgePurposeBrief_${purpose.name}', {
    'value1': community,
  }),
);

/// Keep the share URL intact; Telegram captions have a bounded UTF-16 length.
String badgeDistributionCaption(
  CommunityBadgeCampaign campaign, {
  String? personalUrl,
  int? serial,
  bool fromCollector = false,
  int maxLength = 1024,
}) {
  final link = personalUrl ?? campaign.claimUrl;
  final title = campaign.badgeTitle.replaceAll(RegExp(r'[\r\n]'), ' ');
  final community = campaign.chatTitle.replaceAll(RegExp(r'[\r\n]'), ' ');
  final body = serial != null
      ? AppStrings.t('badgePersonalCaption', {
          'value1': community,
          'value2': title,
          'value3': serial.toString().padLeft(4, '0'),
        })
      : AppStrings.t(
          campaign.isTargeted
              ? 'badgeTargetedCaption'
              : fromCollector
              ? 'badgeCollectorInviteCaption'
              : 'badgePublicCaption',
          {'value1': community, 'value2': title},
        );
  final introduction = campaign.tagline.trim();
  final text = [
    body,
    if (introduction.isNotEmpty) introduction,
    link,
  ].join('\n');
  if (text.length <= maxLength) return text;
  final serialPrefix = serial == null
      ? ''
      : '#${serial.toString().padLeft(4, '0')} · ';
  final limit = maxLength - link.length - serialPrefix.length - 2;
  if (limit < 1) return link;
  var prefix = '';
  for (final char in body.characters) {
    if (prefix.length + char.length > limit) break;
    prefix += char;
  }
  return '$serialPrefix$prefix…\n$link';
}

String badgeCaptionWithClaimLink(String caption, String link) {
  final text = caption.trim();
  if (text.isEmpty) return link;
  return text.split(RegExp(r'\s+')).contains(link) ? text : '$text\n$link';
}

Future<void> shareCommunityBadgeClaimLink(
  BuildContext context,
  CommunityBadgeCampaign campaign, {
  String? caption,
  bool fromCollector = false,
}) {
  unawaited(CommunityPassportApi.recordEvent(campaign.publicToken, 'share'));
  final renderObject = context.findRenderObject();
  return shareTextLink(
    context,
    caption ?? badgeDistributionCaption(campaign, fromCollector: fromCollector),
    sharePositionOrigin: renderObject is RenderBox && renderObject.hasSize
        ? renderObject.localToGlobal(Offset.zero) & renderObject.size
        : null,
  );
}
