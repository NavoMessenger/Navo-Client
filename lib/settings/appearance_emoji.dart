part of 'appearance_view.dart';

class EmojiFontPickerView extends StatefulWidget {
  const EmojiFontPickerView({super.key});

  @override
  State<EmojiFontPickerView> createState() => _EmojiFontPickerViewState();
}

class _EmojiFontPickerViewState extends State<EmojiFontPickerView> {
  static const _fallbackPreviewAsset = 'assets/emoji_preview/noto.svg';
  static const _previewAssets = {
    'system': 'assets/emoji_preview/noto.svg',
    'noto': 'assets/emoji_preview/noto.svg',
    'noto-mono': 'assets/emoji_preview/noto-mono.svg',
    'blobmoji': 'assets/emoji_preview/blobmoji.svg',
    'fluent': 'assets/emoji_preview/fluent.png',
    'fluent-flat': 'assets/emoji_preview/fluent-flat.svg',
    'fluent-mono': 'assets/emoji_preview/fluent-mono.svg',
    'twemoji': 'assets/emoji_preview/twemoji.svg',
    'openmoji': 'assets/emoji_preview/openmoji.svg',
    'emojitwo': 'assets/emoji_preview/emojitwo.svg',
    'tossface': 'assets/emoji_preview/tossface.svg',
  };

  late final Future<List<EmojiFontManifestEntry>> _fonts = EmojiFontCatalog
      .shared
      .loadManifest(forceRefresh: true);
  String? _loadingKey;
  String? _failedKey;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.appearanceEmojiFont)),
            Expanded(
              child: NavoPageContent(
                child: FutureBuilder<List<EmojiFontManifestEntry>>(
                  future: _fonts,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snapshot.hasError && !snapshot.hasData) {
                      return Center(
                        child: Text(
                          AppStrings.t(AppStringKeys.appearanceFontLoadFailed),
                          style: AppTextStyle.bodyLarge(c.textSecondary),
                        ),
                      );
                    }
                    final entries =
                        snapshot.data ?? const <EmojiFontManifestEntry>[];
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.xxl,
                        AppSpacing.xl,
                        AppSpacing.xxl,
                        AppSpacing.section,
                      ),
                      children: [
                        SettingsCard(
                          children: [
                            _systemRow(context, theme),
                            if (entries.isNotEmpty)
                              const InsetDivider(leadingInset: AppSpacing.xxl),
                            for (var i = 0; i < entries.length; i++) ...[
                              _entryRow(context, entries[i], theme),
                              if (i < entries.length - 1)
                                const InsetDivider(
                                  leadingInset: AppSpacing.xxl,
                                ),
                            ],
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xxl,
                          ),
                          child: Text(
                            AppStrings.t(
                              AppStringKeys
                                  .appearanceEmojiFontCatalogDescription,
                            ),
                            style: AppTextStyle.footnote(c.textTertiary),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _systemRow(BuildContext context, ThemeController theme) {
    return _row(
      context,
      title: EmojiFontChoice.system.label,
      subtitle: AppStrings.t(AppStringKeys.appearanceSystemEmojiFont),
      previewAsset: _previewAssetForKey(EmojiFontChoice.system.key),
      selected: theme.emojiFontChoice.isSystem,
      loading: false,
      failed: false,
      onTap: () {
        context.read<ThemeController>().useSystemEmojiFont();
        setState(() {
          _loadingKey = null;
          _failedKey = null;
        });
      },
    );
  }

  Widget _entryRow(
    BuildContext context,
    EmojiFontManifestEntry entry,
    ThemeController theme,
  ) {
    return _row(
      context,
      title: entry.label,
      subtitle: [
        entry.license,
        if (entry.emojiVersion.isNotEmpty) 'Emoji ${entry.emojiVersion}',
      ].where((part) => part.isNotEmpty).join(' · '),
      previewAsset: _previewAssetForKey(entry.key),
      selected: theme.emojiFontChoice.key == entry.key,
      loading: _loadingKey == entry.key,
      failed: _failedKey == entry.key,
      onTap: () async {
        if (_loadingKey != null) return;
        setState(() {
          _loadingKey = entry.key;
          _failedKey = null;
        });
        try {
          await context.read<ThemeController>().setEmojiFont(entry);
        } catch (_) {
          if (mounted) setState(() => _failedKey = entry.key);
        } finally {
          if (mounted) setState(() => _loadingKey = null);
        }
      },
    );
  }

  Widget _row(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String previewAsset,
    required bool selected,
    required bool loading,
    required bool failed,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: AppMetric.menuRowHeight + AppSpacing.md,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxl),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Semantics(
                  label: AppStringKeys.emojiPreviewFaceWithTearsOfJoy.l10n(
                    context,
                  ),
                  image: true,
                  child: _EmojiPreviewImage(asset: previewAsset),
                ),
              ),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.l10n(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodyLarge(
                        c.textPrimary,
                        weight: AppTextWeight.medium,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      failed
                          ? AppStrings.t(
                              AppStringKeys.appearanceFontDownloadFailedName,
                              {'value1': subtitle},
                            )
                          : subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                ),
              ),
              if (loading)
                const SizedBox(
                  width: AppIconSize.lg,
                  height: AppIconSize.lg,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (selected)
                AppIcon(
                  HeroAppIcons.check,
                  size: AppIconSize.lg,
                  color: context.colors.action,
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _previewAssetForKey(String key) =>
      _previewAssets[key] ?? _fallbackPreviewAsset;
}

class _EmojiPreviewImage extends StatelessWidget {
  const _EmojiPreviewImage({required this.asset});

  final String asset;

  @override
  Widget build(BuildContext context) {
    if (asset.endsWith('.svg')) {
      return SvgPicture.asset(
        asset,
        width: 26,
        height: 26,
        placeholderBuilder: (_) => const _TearJoyFallbackIcon(),
        errorBuilder: (_, _, _) => const _TearJoyFallbackIcon(),
      );
    }
    return DisplayImage.asset(
      asset,
      width: 26,
      height: 26,
      errorBuilder: (_, _, _) => const _TearJoyFallbackIcon(),
    );
  }
}

class _TearJoyFallbackIcon extends StatelessWidget {
  const _TearJoyFallbackIcon();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 26,
      height: 26,
      child: CustomPaint(painter: _TearJoyFallbackPainter()),
    );
  }
}

class _TearJoyFallbackPainter extends CustomPainter {
  const _TearJoyFallbackPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final face = Paint()..color = const Color(0xFFFFD447);
    final stroke = Paint()
      ..color = const Color(0xFF5A3210)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * 0.08;
    final tear = Paint()..color = const Color(0xFF37A8FF);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.43;
    canvas.drawCircle(center, radius, face);

    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(size.width * 0.34, size.height * 0.39),
        width: size.width * 0.28,
        height: size.height * 0.18,
      ),
      0.15,
      2.6,
      false,
      stroke,
    );
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(size.width * 0.66, size.height * 0.39),
        width: size.width * 0.28,
        height: size.height * 0.18,
      ),
      0.4,
      2.6,
      false,
      stroke,
    );
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(size.width * 0.5, size.height * 0.55),
        width: size.width * 0.48,
        height: size.height * 0.34,
      ),
      0.1,
      2.95,
      false,
      stroke,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.18, size.height * 0.58),
        width: size.width * 0.18,
        height: size.height * 0.28,
      ),
      tear,
    );
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.82, size.height * 0.58),
        width: size.width * 0.18,
        height: size.height * 0.28,
      ),
      tear,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
