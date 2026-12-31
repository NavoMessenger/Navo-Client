part of 'community_passport_views.dart';

/// An illustration, independent of real badges, accounts, media and analytics.
class _BadgeGuide extends StatefulWidget {
  const _BadgeGuide({super.key, required this.onSeen, required this.onClose});
  final VoidCallback onSeen, onClose;

  @override
  State<_BadgeGuide> createState() => _BadgeGuideState();
}

class _BadgeGuideState extends State<_BadgeGuide>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..addListener(_tick);
  final _serial = TextPainter(textDirection: TextDirection.ltr);
  int _chapter = 0;
  bool _visible = false;
  bool _queued = false;
  bool _finished = false;
  MotionLevel _motion = MotionLevel.normal;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A hidden tab also reports MotionLevel.off. Do not finish an unseen story.
    if (TickerMode.valuesOf(context).enabled) {
      _motion = MediaQuery.accessibleNavigationOf(context)
          ? MotionLevel.off
          : MotionLevel.of(context);
    }
    final theme = Theme.of(context);
    _serial.text = TextSpan(
      text: '#0128',
      style: theme.textTheme.labelLarge?.copyWith(
        color: theme.brightness == Brightness.dark
            ? const Color(0xffdae7ff)
            : const Color(0xff2456a2),
        fontWeight: FontWeight.w700,
        fontSize: 14,
        letterSpacing: .35,
      ),
    );
    _serial.layout();
    ModalRoute.isCurrentOf(context);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _clock.stop();
    } else {
      _schedule();
    }
  }

  void _schedule() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (mounted) _sync();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _sync() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        _visible &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!active) {
      _clock.stop();
      return;
    }
    if (_finished) return;
    if (!_motion.spatial) {
      _clock.value = 1;
    } else if (!_clock.isAnimating) {
      _clock.forward();
    }
  }

  void _tick() {
    final current = (_clock.value * 3).floor();
    if (current != _chapter) setState(() => _chapter = current);
    if (current == 3 && !_finished) {
      _finished = true;
      widget.onSeen();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serial.dispose();
    _clock.dispose();
    super.dispose();
  }

  Widget _benefit(int n, IconData icon, String text) {
    final c = context.colors;
    final highlighted = _chapter == n;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.action.withValues(alpha: highlighted ? .16 : .08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.all(7),
              child: Icon(icon, size: 18, color: c.action),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              text,
              style: AppTextStyle.body(
                highlighted || _chapter == 3 ? c.textPrimary : c.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final compact = _compactCenter(context);
    final art = ViewportVisibility(
      onVisibilityChanged: (value) {
        _visible = value;
        _sync();
      },
      builder: (_, visible) => RepaintBoundary(
        key: const ValueKey('badge-guide-art'),
        child: CustomPaint(
          painter: BadgeJourneyPainter(
            progress: _clock,
            serial: _serial,
            dark: Theme.of(context).brightness == Brightness.dark,
          ),
          size: Size(double.infinity, compact ? 132 : 174),
        ),
      ),
    );
    return SettingsCard(
      padding: EdgeInsets.zero,
      children: [
        ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
          child: ExcludeSemantics(
            child: _motion == MotionLevel.light ? NavoReveal(child: art) : art,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(17, 12, 17, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${AppStrings.t('badgeGuideExample')} · ${AppStrings.t('badgeGuideActivity')}',
                style: AppTextStyle.footnote(c.action, weight: FontWeight.w600),
              ),
              const SizedBox(height: 5),
              Text(
                AppStrings.t('badgeGuideTitle'),
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              _benefit(
                0,
                Icons.workspace_premium_outlined,
                AppStrings.t('badgeGuideWear'),
              ),
              _benefit(
                1,
                Icons.ios_share_rounded,
                AppStrings.t('badgeGuideShare'),
              ),
              _benefit(
                2,
                Icons.collections_bookmark_outlined,
                [
                  AppStrings.t('badgeGuideCollect'),
                  if (badgeTestnetOrigin != null) AppStrings.t('badgeGuideNft'),
                ].join(' '),
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (_motion.spatial)
                    TextButton.icon(
                      key: const ValueKey('badge-guide-replay'),
                      icon: const Icon(Icons.replay_rounded, size: 19),
                      onPressed: () {
                        _finished = false;
                        _clock.reset();
                        _sync();
                      },
                      label: Text(AppStrings.t('badgeGuideReplay')),
                    ),
                  TextButton(
                    key: const ValueKey('badge-guide-fold'),
                    onPressed: widget.onClose,
                    child: Text(AppStrings.t('badgeGuideFold')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
