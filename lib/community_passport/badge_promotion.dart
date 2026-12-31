part of 'community_passport_views.dart';

class _PromotionFields extends StatelessWidget {
  const _PromotionFields({required this.tagline, required this.link});
  final TextEditingController tagline;
  final TextEditingController link;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('badge-tagline'),
        controller: tagline,
        minLines: 1,
        maxLines: 3,
        maxLength: 80,
        decoration: InputDecoration(labelText: AppStrings.t('badgePromoText')),
      ),
      ValueListenableBuilder(
        valueListenable: link,
        builder: (context, value, _) {
          final url = normalizeBadgePromotion(value.text);
          return TextField(
            key: const ValueKey('badge-promo-url'),
            controller: link,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: AppStrings.t('badgePromoLink'),
              hintText: '@username · https://…',
              errorText: url == null ? AppStrings.t('badgeBadLink') : null,
              errorMaxLines: 3,
              helperText: url != null && url.isNotEmpty ? url : null,
              helperMaxLines: 3,
              suffixIcon: value.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).deleteButtonTooltip,
                      onPressed: link.clear,
                      icon: const Icon(Icons.cancel_outlined),
                    ),
            ),
          );
        },
      ),
      const SizedBox(height: 12),
    ],
  );
}

class _PromotionLink extends StatelessWidget {
  const _PromotionLink(this.campaign);
  final CommunityBadgeCampaign campaign;

  @override
  Widget build(BuildContext context) {
    final url = normalizeBadgePromotion(campaign.promotionUrl);
    if (url == null || url.isEmpty) return const SizedBox.shrink();
    final uri = Uri.parse(url);
    final label = uri.host == 't.me' || uri.host == 'telegram.me'
        ? url.substring(8)
        : uri.authority;
    return Center(
      child: TextButton.icon(
        key: const ValueKey('badge-open-promotion'),
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        onPressed: () => openLink(context, url),
        label: Text(
          label,
          textDirection: TextDirection.ltr,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _PromotionEditor extends StatefulWidget {
  const _PromotionEditor({required this.account, required this.campaign});
  final BadgeAccount account;
  final CommunityBadgeCampaign campaign;
  @override
  State<_PromotionEditor> createState() => _PromotionEditorState();
}

class _PromotionEditorState extends State<_PromotionEditor> {
  late final _text = TextEditingController(text: widget.campaign.tagline);
  late final _link = TextEditingController(text: widget.campaign.promotionUrl);
  late CommunityBadgeCampaign _current = widget.campaign;
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _text.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = normalizeBadgePromotion(_link.text);
    if (_saving || url == null) return;
    final account = widget.account;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await account.verify();
      if (!mounted || !account.valid) return;
      if (!await account.authorize() || !account.valid)
        throw const CommunityPassportException('identity_required');
      if (!mounted) return;
      await CommunityPassportApi.editPromotion(
        account.userId,
        _current,
        _text.text.trim(),
        url,
      );
      if (!mounted || !account.valid) return;
      CommunityBadgeWearResolver.shared.invalidateCurrentAccount(account.slot);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      if (e is CommunityPassportException &&
          e.code == 'promotion_conflict' &&
          account.valid) {
        try {
          final fresh = await CommunityPassportApi.preview(
            _current.publicToken,
          );
          if (!mounted || !account.valid) return;
          _current = fresh;
          _error = [
            AppStrings.t('badgePromoConflict'),
            fresh.tagline,
            fresh.promotionUrl,
          ].where((s) => s.isNotEmpty).join('\n');
        } catch (error) {
          _error = _friendlyError(error);
        }
      } else {
        _error = _friendlyError(e);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _passportScaffold(
    context,
    title: AppStrings.t('badgePromoEdit'),
    child: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.campaign.badgeTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  AppStrings.t('badgePromoHint'),
                  style: AppTextStyle.footnote(context.colors.textSecondary),
                ),
                AbsorbPointer(
                  absorbing: _saving,
                  child: _PromotionFields(tagline: _text, link: _link),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      _error!,
                      style: AppTextStyle.callout(context.colors.danger),
                    ),
                  ),
                ValueListenableBuilder(
                  valueListenable: _link,
                  builder: (context, value, _) => NavoGlassButton(
                    prominent: true,
                    height: 50,
                    onPressed:
                        _saving || normalizeBadgePromotion(value.text) == null
                        ? null
                        : _save,
                    label: _saving
                        ? '…'
                        : MaterialLocalizations.of(context).saveButtonLabel,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
