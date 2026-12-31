part of 'community_badge_claim_actions.dart';

/// Captures the account that actually equipped this badge, including when
/// the claim was opened from a deep link outside the badge center.
class BadgeWearShareSession {
  const BadgeWearShareSession({
    required this.claim,
    required this.account,
    required this.slot,
    required this.clientId,
    required this.userId,
  });

  final CommunityBadgeClaim claim;
  final BadgeAccount? account;
  final int slot, clientId, userId;

  bool get current =>
      userId > 0 &&
      (account == null || account!.userId == userId) &&
      badgeAccountCurrent(account, slot, clientId);

  Future<void> show(BuildContext context) async {
    if (!current || ModalRoute.isCurrentOf(context) == false) return;
    await showGlassSheet<void>(
      context: context,
      showDragHandle: true,
      scrollMode: OverlayScrollMode.content,
      builder: (_) => BadgeWearShareSheet(session: this),
    );
  }

  Future<String?> previewBio() async {
    final result = await CommunityBadgeTelegramActions.previewCommunityBadgeBio(
      claim: claim,
      account: account,
      slot: slot,
      clientId: clientId,
      userId: userId,
    );
    return result.existing == result.updated ? null : result.updated;
  }

  Future<void> shareBio(String preview) =>
      CommunityBadgeTelegramActions.appendCommunityBadgeToBio(
        claim: claim,
        account: account,
        slot: slot,
        clientId: clientId,
        userId: userId,
        expectedBio: preview,
      );

  Future<int> captionLimit() => CommunityBadgeTelegramActions.optionLimit(
    'story_caption_length_max',
    200,
    clientId: clientId,
  );

  Future<void> shareStory(
    GlobalKey card,
    String caption,
    CommunityBadgeStoryPrivacy privacy,
  ) async {
    final bytes = await _captureStoryCard(card);
    if (!current || card.currentContext == null) {
      throw const CommunityPassportException('account_changed');
    }
    if (bytes == null) throw const CommunityPassportException('encode_failed');
    await CommunityBadgeTelegramActions.publishCommunityBadgeStory(
      pngBytes: bytes,
      caption: caption,
      privacy: privacy,
      link: claim.proofUrl,
      expectedUserId: userId,
      account: account,
      slot: slot,
      clientId: clientId,
    );
  }
}

class BadgeWearShareSheet extends StatefulWidget {
  const BadgeWearShareSheet({super.key, required this.session});
  final BadgeWearShareSession session;

  @override
  State<BadgeWearShareSheet> createState() => _BadgeWearShareSheetState();
}

class _BadgeWearShareSheetState extends State<BadgeWearShareSheet> {
  final _card = GlobalKey();
  final _caption = TextEditingController();
  StreamSubscription<int>? _changes;
  BadgeWearShareSession get _session => widget.session;
  String get _key => 'navo.badgeWearShare.v1.${_session.userId}';
  SharedPreferences? _prefs;
  bool _stale = false, _ready = false, _sending = false;
  bool _story = false, _bio = false;
  bool _storyDone = false, _bioDone = false, _pending = false;
  bool _readingBio = false;
  String? _preview, _bioError, _storyError;
  int _limit = 200;
  CommunityBadgeStoryPrivacy _privacy = CommunityBadgeStoryPrivacy.contacts;

  bool get _active => mounted && !_stale && _session.current;
  bool get _sendStory => _story && !_storyDone && !_pending;
  bool get _noSpace => _bio && _bioError == 'badgeBioNoSpace';
  bool get _sendBio => _bio && !_bioDone && !_noSpace;
  bool get _canSubmit =>
      _ready &&
      !_sending &&
      (_sendStory || _sendBio) &&
      (!_sendBio || (_preview != null && !_readingBio));

  @override
  void initState() {
    super.initState();
    _changes = TdClient.shared.onActiveClientChanged.listen((_) {
      if (mounted && !_session.current) setState(() => _stale = true);
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      if (!_active) return;
      final selected = _prefs!.getStringList(_key) ?? const [];
      _story = selected.contains('story');
      _bio = selected.contains('bio');
      _privacy = await CommunityBadgeTelegramActions.loadStoryPrivacy(
        _session.userId,
      );
    } catch (_) {
      // Local preferences are optional. Never infer consent from a missing value.
    }
    if (!_active) return;
    _limit = await _session.captionLimit();
    if (!_active) return;
    _caption.text = buildCommunityBadgeStoryCaption(_session.claim, _limit);
    setState(() => _ready = true);
    if (_bio) unawaited(_loadBio());
  }

  void _select({bool? story, bool? bio}) {
    if (!_active || _sending) return;
    setState(() {
      _story = story ?? _story;
      _bio = bio ?? _bio;
    });
    // Only the selected destinations are stored. Never persist bio text or
    // caption edits, and never change the selection because a delivery failed.
    unawaited(_remember());
    if (bio == true) unawaited(_loadBio());
  }

  Future<void> _remember() async {
    try {
      await _prefs?.setStringList(_key, [if (_story) 'story', if (_bio) 'bio']);
    } catch (_) {
      // Sharing must work even if local storage is unavailable.
    }
  }

  Future<void> _loadBio() async {
    if (_readingBio || !_active) return;
    setState(() {
      _readingBio = true;
      _preview = _bioError = null;
    });
    try {
      final preview = await _session.previewBio();
      if (!_active || !_bio) return;
      _preview = preview;
      _bioDone = preview == null;
    } catch (error) {
      _bioError = _bioMessage(error);
    } finally {
      if (mounted) setState(() => _readingBio = false);
    }
  }

  String _bioMessage(Object error) => switch (error) {
    CommunityPassportException(code: 'bio_no_space') => 'badgeBioNoSpace',
    CommunityPassportException(code: 'bio_changed') => 'badgeWearBioChanged',
    _ => 'badgeBioPublishFailed',
  };

  Future<void> _submit() async {
    if (!_active || !_canSubmit) return;
    FocusScope.of(context).unfocus();
    setState(() => _sending = true);
    // Start both confirmed actions together. A slow story upload must not
    // delay the bio, and retrying a failed action must not repeat the other.
    await Future.wait([
      if (_sendBio) _publishBio(),
      if (_sendStory) _publishStory(),
    ]);
    if (!mounted || !_active) return;
    setState(() => _sending = false);
    if (!_sendStory &&
        !_sendBio &&
        !_pending &&
        ModalRoute.isCurrentOf(context) != false) {
      showToast(context, 'badgeWearShared');
      Navigator.of(context).pop();
    }
  }

  Future<void> _publishBio() async {
    _bioError = null;
    try {
      await _session.shareBio(_preview!);
      _bioDone = true;
    } catch (error) {
      _bioError = _bioMessage(error);
      _preview = null;
    }
    if (_active) setState(() {});
  }

  Future<void> _publishStory() async {
    _storyError = null;
    try {
      await _session.shareStory(_card, _caption.text, _privacy);
      _storyDone = true;
    } catch (error) {
      _pending =
          error is CommunityPassportException && error.code == 'story_pending';
      _storyError = error is CommunityPassportException
          ? _storyErrorKey(error.code)
          : 'badgeStoryPublishFailed';
    }
    if (_active) setState(() {});
  }

  @override
  void dispose() {
    _changes?.cancel();
    _caption.dispose();
    super.dispose();
  }

  Widget _destination({
    required String keyName,
    required String title,
    String? hint,
    required bool selected,
    required bool done,
    required String success,
    required ValueChanged<bool>? onChanged,
    String? error,
    Widget? detail,
    VoidCallback? retry,
  }) {
    final c = context.colors;
    return Material(
      color: c.searchFill,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (done)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: c.success, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      AppStrings.t(success),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            NavoGlassSwitchTile(
              key: ValueKey(keyName),
              title: Text(
                AppStrings.t(title),
                style: AppTextStyle.bodyLarge(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              subtitle: hint == null
                  ? null
                  : Text(hint, style: AppTextStyle.footnote(c.textSecondary)),
              value: selected,
              onChanged: _sending ? null : onChanged,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            if (selected && detail != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: detail,
              ),
            if (selected && error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: Semantics(
                  liveRegion: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(error),
                        style: AppTextStyle.footnote(c.danger),
                      ),
                      if (retry != null)
                        TextButton(
                          onPressed: _sending ? null : retry,
                          child: Text(AppStrings.t('mediaTaskRetry')),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _storyPreview() {
    final c = context.colors;
    return Row(
      children: [
        _storyCardPreview(claim: _session.claim, cardKey: _card, height: 144),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButton<CommunityBadgeStoryPrivacy>(
                value: _privacy,
                isExpanded: true,
                items: [
                  for (final value in CommunityBadgeStoryPrivacy.values)
                    DropdownMenuItem(
                      value: value,
                      child: Text(
                        _privacyLabel(value),
                        style: AppTextStyle.body(c.action),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _sending
                    ? null
                    : (value) => setState(() => _privacy = value ?? _privacy),
                hint: Text(
                  AppStrings.t(AppStringKeys.communityPassportStoryPrivacy),
                ),
              ),
              TextField(
                controller: _caption,
                enabled: !_sending,
                minLines: 2,
                maxLines: 3,
                maxLength: _limit,
                style: AppTextStyle.footnote(c.textPrimary),
                decoration: InputDecoration(
                  labelText: AppStrings.t(
                    AppStringKeys.communityPassportStoryCaption,
                  ),
                  counterText: '',
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .86,
          maxWidth: 500,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_active)
                Text(
                  AppStrings.t(AppStringKeys.communityPassportAccountChanged),
                )
              else ...[
                Text(
                  AppStrings.t(AppStringKeys.communityPassportWearDone),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.title(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  AppStrings.t('badgeWearInvite'),
                  textAlign: TextAlign.center,
                  style: AppTextStyle.footnote(c.textSecondary),
                ),
                const SizedBox(height: 14),
                if (!_ready)
                  const Center(child: NavoBusyIndicator())
                else ...[
                  if (_sendStory)
                    _storyPreview()
                  else
                    CommunityBadgeClaimCompactCard(claim: _session.claim),
                  const SizedBox(height: 14),
                  _destination(
                    keyName: 'wear-share-story',
                    title: AppStringKeys.communityPassportStoryAction,
                    hint: AppStrings.t('badgeWearVisibility', {
                      'value1': _privacyLabel(_privacy),
                    }),
                    selected: _story,
                    done: _storyDone,
                    success: AppStringKeys.communityPassportStoryPublished,
                    onChanged: _pending
                        ? null
                        : (value) => _select(story: value),
                    error: _storyError,
                  ),
                  const SizedBox(height: 8),
                  _destination(
                    keyName: 'wear-share-bio',
                    title: 'badgeBioAction',
                    hint: _bio ? null : AppStrings.t('badgeBioPreserveHint'),
                    selected: _bio,
                    done: _bioDone,
                    success: 'badgeBioPublished',
                    onChanged: (value) => _select(bio: value),
                    error: _bioError,
                    retry: _bioError == 'badgeBioNoSpace' ? null : _loadBio,
                    detail: _readingBio
                        ? const Center(child: NavoBusyIndicator())
                        : _preview == null
                        ? null
                        : Text(
                            _preview!,
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                  ),
                  const SizedBox(height: 16),
                  if (_sendStory || _sendBio || _sending)
                    NavoGlassButton(
                      key: const ValueKey('wear-share-confirm'),
                      height: 50,
                      prominent: true,
                      onPressed: _canSubmit ? _submit : null,
                      label: AppStrings.t(
                        _sending
                            ? AppStringKeys.communityPassportStoryPublishing
                            : _noSpace
                            ? AppStringKeys.communityPassportStoryPublish
                            : 'badgeWearConfirm',
                      ),
                    ),
                ],
                TextButton(
                  key: const ValueKey('wear-share-skip'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    AppStrings.t(
                      _sending || _pending || _bioDone || _storyDone
                          ? 'chatActionBarDismiss'
                          : 'badgeWearSkip',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
