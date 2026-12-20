//
//  keyword_blocker_view.dart
//
//  反垃圾过滤 settings: keyword/regex rules, content-type rules, behavior
//  rules (repeat / flood / all-caps / emoji / suspicious domains) and
//  allowlists. All local-only; nothing is deleted or banned server-side.
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'keyword_blocker.dart';

class KeywordBlockerView extends StatefulWidget {
  const KeywordBlockerView({super.key});

  @override
  State<KeywordBlockerView> createState() => _KeywordBlockerViewState();
}

class _KeywordBlockerViewState extends State<KeywordBlockerView> {
  final _controller = TextEditingController();
  final _urlController = TextEditingController();
  final _trustedController = TextEditingController();
  final _whitelistWordController = TextEditingController();
  final _whitelistDomainController = TextEditingController();
  final _customDomainController = TextEditingController();
  final _blocker = KeywordBlocker.shared;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _blocker.addListener(_onChanged);
    _urlController.text = _blocker.listUrl;
  }

  @override
  void dispose() {
    _blocker.removeListener(_onChanged);
    _controller.dispose();
    _urlController.dispose();
    _trustedController.dispose();
    _whitelistWordController.dispose();
    _whitelistDomainController.dispose();
    _customDomainController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _add() {
    final text = _controller.text;
    _blocker.add(text);
    _controller.clear();
  }

  Future<void> _refreshUrl() async {
    _blocker.setListUrl(_urlController.text);
    setState(() => _refreshing = true);
    try {
      final added = await _blocker.refreshFromUrl();
      if (mounted) {
        showToast(
          context,
          added > 0
              ? AppStrings.t(AppStringKeys.keywordBlockerRulesAdded, {
                  'value1': added,
                })
              : AppStrings.t(AppStringKeys.keywordBlockerRulesUpToDate),
        );
      }
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.keywordBlockerDownloadFailed),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final keywords = _blocker.keywords;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.spamFilterTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    14,
                    AppSpacing.xxl,
                    24,
                  ),
                  children: [
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.keywordBlockerFilteringEnabled,
                          ),
                          value: _blocker.filteringEnabled,
                          onChanged: _blocker.setFilteringEnabled,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _SectionHeader(
                      AppStrings.t(AppStringKeys.keywordBlockerTitle),
                    ),
                    const SizedBox(height: 8),
                    _inputCard(),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        AppStrings.t(AppStringKeys.keywordBlockerRegexHint),
                        style: AppTextStyle.caption(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.spamFilterWordBoundary,
                          ),
                          value: _blocker.wordBoundary,
                          onChanged: _blocker.setWordBoundary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (keywords.isNotEmpty) _keywordCard(keywords),
                    const SizedBox(height: 18),
                    _SectionHeader(
                      AppStrings.t(AppStringKeys.spamFilterSectionContentTypes),
                    ),
                    const SizedBox(height: 8),
                    _contentTypeCard(),
                    const SizedBox(height: 18),
                    _SectionHeader(
                      AppStrings.t(AppStringKeys.spamFilterSectionBehavior),
                    ),
                    const SizedBox(height: 8),
                    _behaviorCard(),
                    const SizedBox(height: 18),
                    _SectionHeader(
                      AppStrings.t(AppStringKeys.spamFilterSectionWhitelist),
                    ),
                    const SizedBox(height: 8),
                    _whitelistCard(),
                    const SizedBox(height: 18),
                    _urlCard(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // MARK: - Sections

  Widget _contentTypeCard() {
    return SettingsCard(
      children: [
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeLink,
          'link',
          HeroAppIcons.link,
        ),
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeForward,
          'forward',
          HeroAppIcons.share,
        ),
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeMedia,
          'media',
          HeroAppIcons.image,
        ),
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeSticker,
          'sticker',
          HeroAppIcons.solidFaceSmile,
        ),
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeVoice,
          'voice',
          HeroAppIcons.microphone,
        ),
        _contentTypeRow(
          AppStringKeys.spamFilterContentTypeOther,
          'other',
          HeroAppIcons.ellipsis,
        ),
      ],
    );
  }

  Widget _contentTypeRow(String key, String type, AppIconData icon) {
    return SettingsSwitchRow(
      title: AppStrings.t(key),
      value: _blocker.isContentTypeEnabled(type),
      onChanged: (v) => _blocker.setContentTypeEnabled(type, v),
      leading: AppIcon(icon, size: 20, color: context.colors.action),
    );
  }

  Widget _behaviorCard() {
    final c = context.colors;
    return SettingsCard.rows(
      children: [
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterRepeat),
          value: _blocker.isBehaviorEnabled('repeat'),
          onChanged: (v) => _blocker.setRuleEnabled('bh.repeat', v),
          leading: AppIcon(
            HeroAppIcons.arrowsRotate,
            size: 20,
            color: context.colors.action,
          ),
        ),
        _stepperRow(
          AppStrings.t(AppStringKeys.spamFilterRepeatCount),
          (_blocker.behaviorConfig('repeat')['count'] as num?)?.toInt() ?? 3,
          min: 2,
          max: 20,
          onChanged: (v) => _blocker.updateBehaviorConfig('repeat', {
            ..._blocker.behaviorConfig('repeat'),
            'count': v,
          }),
        ),
        const InsetDivider(leadingInset: 47),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterFlood),
          value: _blocker.isBehaviorEnabled('flood'),
          onChanged: (v) => _blocker.setRuleEnabled('bh.flood', v),
          leading: AppIcon(
            HeroAppIcons.flash,
            size: 20,
            color: context.colors.action,
          ),
        ),
        _stepperRow(
          AppStrings.t(AppStringKeys.spamFilterFloodCount),
          (_blocker.behaviorConfig('flood')['count'] as num?)?.toInt() ?? 5,
          min: 3,
          max: 50,
          onChanged: (v) => _blocker.updateBehaviorConfig('flood', {
            ..._blocker.behaviorConfig('flood'),
            'count': v,
          }),
        ),
        _stepperRow(
          AppStrings.t(AppStringKeys.spamFilterFloodWindow),
          (_blocker.behaviorConfig('flood')['windowSeconds'] as num?)
                  ?.toInt() ??
              10,
          min: 5,
          max: 300,
          step: 5,
          onChanged: (v) => _blocker.updateBehaviorConfig('flood', {
            ..._blocker.behaviorConfig('flood'),
            'windowSeconds': v,
          }),
        ),
        const InsetDivider(leadingInset: 47),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterAllCaps),
          value: _blocker.isBehaviorEnabled('allCaps'),
          onChanged: (v) => _blocker.setRuleEnabled('bh.allCaps', v),
          leading: AppIcon(
            HeroAppIcons.font,
            size: 20,
            color: context.colors.action,
          ),
        ),
        _stepperRow(
          AppStrings.t(AppStringKeys.spamFilterAllCapsRatio),
          ((_blocker.behaviorConfig('allCaps')['ratio'] as num?)?.toDouble() ??
                  0.7 * 100)
              .round(),
          min: 50,
          max: 100,
          step: 5,
          suffix: '%',
          onChanged: (v) => _blocker.updateBehaviorConfig('allCaps', {
            ..._blocker.behaviorConfig('allCaps'),
            'ratio': v / 100,
          }),
        ),
        const InsetDivider(leadingInset: 47),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterEmoji),
          value: _blocker.isBehaviorEnabled('emoji'),
          onChanged: (v) => _blocker.setRuleEnabled('bh.emoji', v),
          leading: AppIcon(
            HeroAppIcons.solidFaceSmile,
            size: 20,
            color: context.colors.action,
          ),
        ),
        _stepperRow(
          AppStrings.t(AppStringKeys.spamFilterEmojiCount),
          (_blocker.behaviorConfig('emoji')['count'] as num?)?.toInt() ?? 5,
          min: 3,
          max: 30,
          onChanged: (v) => _blocker.updateBehaviorConfig('emoji', {
            ..._blocker.behaviorConfig('emoji'),
            'count': v,
          }),
        ),
        const InsetDivider(leadingInset: 47),
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterSuspiciousDomain),
          value: _blocker.isBehaviorEnabled('suspiciousDomain'),
          onChanged: (v) => _blocker.setRuleEnabled('bh.suspiciousDomain', v),
          leading: AppIcon(
            HeroAppIcons.globe,
            size: 20,
            color: context.colors.action,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Text(
            AppStrings.t(AppStringKeys.spamFilterCustomDomains),
            style: AppTextStyle.footnote(c.textTertiary),
          ),
        ),
        _stringListEditor(
          values: _blocker.customDomains,
          hint: 'example.com',
          controller: _customDomainController,
          onAdd: _blocker.addCustomDomain,
          onRemove: _blocker.removeCustomDomain,
        ),
      ],
    );
  }

  Widget _whitelistCard() {
    return SettingsCard.rows(
      children: [
        SettingsSwitchRow(
          title: AppStrings.t(AppStringKeys.spamFilterAdminBypass),
          value: _blocker.adminBypass,
          onChanged: _blocker.setAdminBypass,
          leading: AppIcon(
            HeroAppIcons.shieldHalved,
            size: 20,
            color: context.colors.action,
          ),
        ),
        const InsetDivider(leadingInset: 47),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Text(
            AppStrings.t(AppStringKeys.spamFilterTrustedSenders),
            style: AppTextStyle.footnote(context.colors.textTertiary),
          ),
        ),
        _stringListEditor(
          values: _blocker.trustedSenders,
          hint: Localizations.localeOf(context).languageCode == 'zh'
              ? '@name 或数字 ID'
              : '@name or numeric ID',
          controller: _trustedController,
          onAdd: _blocker.addTrustedSender,
          onRemove: _blocker.removeTrustedSender,
        ),
        const InsetDivider(leadingInset: 47),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Text(
            AppStrings.t(AppStringKeys.spamFilterWhitelistWords),
            style: AppTextStyle.footnote(context.colors.textTertiary),
          ),
        ),
        _stringListEditor(
          values: _blocker.whitelistWords,
          hint: Localizations.localeOf(context).languageCode == 'zh'
              ? '白名单词'
              : 'Allowed word',
          controller: _whitelistWordController,
          onAdd: _blocker.addWhitelistWord,
          onRemove: _blocker.removeWhitelistWord,
        ),
        const InsetDivider(leadingInset: 47),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: Text(
            AppStrings.t(AppStringKeys.spamFilterWhitelistDomains),
            style: AppTextStyle.footnote(context.colors.textTertiary),
          ),
        ),
        _stringListEditor(
          values: _blocker.whitelistDomains,
          hint: 'example.com',
          controller: _whitelistDomainController,
          onAdd: _blocker.addWhitelistDomain,
          onRemove: _blocker.removeWhitelistDomain,
        ),
      ],
    );
  }

  // MARK: - Widgets

  Widget _stringListEditor({
    required List<String> values,
    required String hint,
    required TextEditingController controller,
    required ValueChanged<String> onAdd,
    required ValueChanged<String> onRemove,
  }) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    onAdd(controller.text);
                    controller.clear();
                  },
                  style: AppTextStyle.body(c.textPrimary),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: hint,
                    hintStyle: TextStyle(color: c.textTertiary),
                    enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: c.divider),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  onAdd(controller.text);
                  controller.clear();
                },
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: context.colors.action,
                    borderRadius: BorderRadius.circular(AppRadius.card),
                  ),
                  child: Text(
                    AppStrings.t(AppStringKeys.imageEditAdd),
                    style: AppTextStyle.footnote(
                      context.colors.onAction,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (values.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in values)
                  _valueChip(value, onRemove: () => onRemove(value)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _valueChip(String value, {required VoidCallback onRemove}) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.only(left: 12, right: 4, top: 4, bottom: 4),
      decoration: BoxDecoration(
        color: c.searchFill,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: AppTextStyle.footnote(c.textPrimary)),
          const SizedBox(width: 2),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onRemove,
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: AppIcon(
                HeroAppIcons.xmark,
                size: 13,
                color: c.textTertiary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepperRow(
    String label,
    int value, {
    required int min,
    required int max,
    int step = 1,
    String suffix = '',
    required ValueChanged<int> onChanged,
  }) {
    final c = context.colors;
    return SizedBox(
      height: 42,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.callout(c.textSecondary),
              ),
            ),
            _stepButton(
              '-',
              enabled: value > min,
              onTap: () {
                onChanged((value - step).clamp(min, max));
              },
            ),
            SizedBox(
              width: 52,
              child: Text(
                '$value$suffix',
                textAlign: TextAlign.center,
                style: AppTextStyle.callout(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
            _stepButton(
              '+',
              enabled: value < max,
              onTap: () {
                onChanged((value + step).clamp(min, max));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepButton(
    String sign, {
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        width: 30,
        height: 30,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: enabled ? c.searchFill : c.groupedBackground,
          shape: BoxShape.circle,
          border: Border.all(color: c.divider, width: 0.5),
        ),
        child: Text(
          sign,
          style: AppTextStyle.bodyLarge(
            enabled ? c.textPrimary : c.textTertiary,
          ).copyWith(fontSize: 18, height: 1),
        ),
      ),
    );
  }

  Widget _inputCard() {
    final c = context.colors;
    return glassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _controller,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _add(),
                style: AppTextStyle.bodyLarge(c.textPrimary),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: AppStrings.t(
                    AppStringKeys.keywordBlockerInputPlaceholder,
                  ),
                  hintStyle: TextStyle(color: c.textTertiary),
                ),
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _add,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.action,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: Text(
                  AppStrings.t(AppStringKeys.imageEditAdd),
                  style: AppTextStyle.callout(
                    context.colors.onAction,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _urlCard() {
    final c = context.colors;
    return glassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(
          children: [
            AppIcon(HeroAppIcons.link, size: 19, color: context.colors.action),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _urlController,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _refreshing ? null : _refreshUrl(),
                style: AppTextStyle.body(c.textPrimary),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isCollapsed: true,
                  hintText: AppStrings.t(AppStringKeys.keywordBlockerListUrl),
                  hintStyle: TextStyle(color: c.textTertiary),
                ),
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _refreshing ? null : _refreshUrl,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _refreshing ? c.searchFill : context.colors.action,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                child: _refreshing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        AppStrings.t(AppStringKeys.keywordBlockerDownload),
                        style: AppTextStyle.callout(
                          context.colors.onAction,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _keywordCard(List<String> keywords) {
    final c = context.colors;
    return SettingsCard(
      children: [
        for (final keyword in keywords) ...[
          SizedBox(
            height: 52,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  AppIcon(
                    HeroAppIcons.ban,
                    size: 19,
                    color: context.colors.danger,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      keyword,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodyLarge(c.textPrimary),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _blocker.remove(keyword),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: AppIcon(
                        HeroAppIcons.xmark,
                        size: 16,
                        color: c.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (keyword != keywords.last) const InsetDivider(leadingInset: 47),
        ],
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        title,
        style: AppTextStyle.callout(
          context.colors.textTertiary,
          weight: AppTextWeight.semibold,
        ),
      ),
    );
  }
}
