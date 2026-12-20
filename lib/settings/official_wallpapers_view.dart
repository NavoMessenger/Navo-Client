//
//  official_wallpapers_view.dart
//
//  Chat wallpaper picker: album, paste t.me/bg/ link, and installed TDLib
//  backgrounds. Selection always shows a preview before applying.
//

import 'dart:async';
import 'package:navo/theme/glass_surface_style.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../chat/link_handler.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../platform/navo_clipboard.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_apply_previews.dart';
import '../theme/background_store.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/td_background_preview.dart';
import '../theme/theme_controller.dart';
import '../theme/wallpaper_source.dart';

class OfficialWallpapersView extends StatefulWidget {
  const OfficialWallpapersView({super.key});

  @override
  State<OfficialWallpapersView> createState() => _OfficialWallpapersViewState();
}

class _OfficialWallpapersViewState extends State<OfficialWallpapersView> {
  List<TdBackground> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final forDark = Theme.of(context).brightness == Brightness.dark;
      final cached = BackgroundStore.peekInstalled(forDarkTheme: forDark);
      if (cached != null) {
        setState(() {
          _items = BackgroundStore.visibleForTheme(
            cached,
            forDarkTheme: forDark,
          );
          _loading = false;
        });
      }
      unawaited(_reload(forceRefresh: cached != null));
    });
  }

  Future<void> _reload({bool forceRefresh = true}) async {
    if (!forceRefresh && _items.isNotEmpty) {
      // Still refresh in background after showing cache.
    } else if (_items.isEmpty) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _error = null);
    }
    try {
      final forDark = Theme.of(context).brightness == Brightness.dark;
      final raw = await BackgroundStore.getInstalled(
        forDarkTheme: forDark,
        forceRefresh: forceRefresh,
      );
      final items = BackgroundStore.visibleForTheme(raw, forDarkTheme: forDark);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_items.isEmpty) {
          _error = AppStringKeys.wallpaperImportFailed;
        }
      });
    }
  }

  Future<void> _confirmAndApply(TdBackground bg) async {
    final thumb = await BackgroundStore.resolveThumbnailPath(bg);
    if (!mounted) return;
    final decision = await showWallpaperApplyPreview(
      context,
      background: bg,
      imagePath: thumb,
    );
    if (decision == null || !mounted) return;
    final theme = context.read<ThemeController>();
    final forDark = Theme.of(context).brightness == Brightness.dark;
    try {
      TdBackground applied = bg;
      try {
        applied = await BackgroundStore.setDefault(
          bg,
          forDarkTheme: forDark,
          blur: decision.blur,
          intensity: decision.intensity?.abs(),
          isInverted: decision.isInverted,
          isMoving: decision.isMoving,
        );
      } catch (_) {
        // Still apply locally so the UI updates even if the account default
        // call fails (e.g. transient TDLib error).
      }
      await theme.useTdBackground(
        applied,
        blur: decision.blur,
        intensity: decision.intensity?.abs(),
        isInverted: decision.isInverted,
        isMoving: decision.isMoving,
      );
      if (mounted) showToast(context, AppStringKeys.wallpaperApplied);
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.wallpaperImportFailed);
    }
  }

  Future<void> _pickFromPhotos() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;
      final persisted = await BackgroundStore.persistLocalCopy(picked.path);
      if (!mounted) return;
      final decision = await showWallpaperApplyPreview(
        context,
        imagePath: persisted,
      );
      if (decision == null || !mounted) return;
      final theme = context.read<ThemeController>();
      final forDark = Theme.of(context).brightness == Brightness.dark;
      try {
        final applied = await BackgroundStore.setFromLocalFile(
          persisted,
          forDarkTheme: forDark,
          blur: decision.blur,
          isMoving: decision.isMoving ?? false,
        );
        await theme.useTdBackground(
          applied,
          localPath: persisted,
          blur: decision.blur,
          isMoving: decision.isMoving ?? false,
        );
      } catch (_) {
        theme.useCustomWallpaper(
          persisted,
          blur: decision.blur,
          isMoving: decision.isMoving ?? false,
        );
      }
      if (mounted) showToast(context, AppStringKeys.wallpaperApplied);
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.wallpaperImportFailed);
    }
  }

  Future<void> _pasteBgLink() async {
    final data = await NavoClipboard.readText();
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) showToast(context, AppStringKeys.wallpaperImportFailed);
      return;
    }
    if (!mounted) return;
    await openLink(context, text);
  }

  Future<void> _deleteTdWallpaper(TdBackground bg) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.wallpaperDelete,
      message: AppStringKeys.wallpaperDeleteConfirm,
      confirmText: AppStringKeys.wallpaperDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final theme = context.read<ThemeController>();
    final localPath = theme.tdBackgroundId == bg.id
        ? theme.customWallpaperPath
        : '';
    try {
      await BackgroundStore.remove(bg);
      if (!mounted) return;
      theme.clearWallpaperIfMatching(tdId: bg.id, localPath: localPath);
      if (localPath.isNotEmpty) {
        await BackgroundStore.deleteLocalCopyIfCustom(localPath);
      }
      if (mounted) {
        showToast(context, AppStringKeys.wallpaperDeleted);
        await _reload(forceRefresh: true);
      }
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.wallpaperImportFailed);
    }
  }

  Future<void> _deleteCustomLocal() async {
    final theme = context.read<ThemeController>();
    if (theme.wallpaperSource != WallpaperSource.customLocal) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.wallpaperDelete,
      message: AppStringKeys.wallpaperDeleteConfirm,
      confirmText: AppStringKeys.wallpaperDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final path = theme.customWallpaperPath;
    theme.clearWallpaperIfMatching();
    await BackgroundStore.deleteLocalCopyIfCustom(path);
    if (mounted) showToast(context, AppStringKeys.wallpaperDeleted);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.wallpaperOfficialTitle),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: NavoBusyIndicator())
                  : CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.lg,
                            AppSpacing.xl,
                            AppSpacing.lg,
                            AppSpacing.md,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: SettingsCard.rows(
                              children: [
                                SettingsRow(
                                  title: AppStringKeys.wallpaperPickFromPhotos,
                                  value:
                                      theme.wallpaperSource ==
                                          WallpaperSource.customLocal
                                      ? AppStringKeys.wallpaperCustom
                                      : '',
                                  leading: AppIcon(
                                    HeroAppIcons.solidImage,
                                    size: 20,
                                    color: context.colors.action,
                                  ),
                                  onTap: _pickFromPhotos,
                                ),
                                SettingsRow(
                                  title: AppStringKeys.wallpaperPasteBgLink,
                                  leading: AppIcon(
                                    HeroAppIcons.link,
                                    size: 20,
                                    color: context.colors.action,
                                  ),
                                  onTap: _pasteBgLink,
                                ),
                                if (theme.wallpaperSource ==
                                    WallpaperSource.customLocal)
                                  SettingsRow(
                                    title: AppStringKeys.wallpaperDelete,
                                    leading: AppIcon(
                                      HeroAppIcons.trash,
                                      size: 20,
                                      color: context.colors.danger,
                                    ),
                                    onTap: _deleteCustomLocal,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (_error != null)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              child: Text(
                                AppStrings.t(_error!),
                                style: AppTextStyle.callout(
                                  context.colors.textSecondary,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        else if (_items.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.lg),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.wallpaperOfficialEmpty,
                                ),
                                style: AppTextStyle.callout(
                                  context.colors.textSecondary,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.md,
                              AppSpacing.lg,
                              AppSpacing.section,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  const SliverGridDelegateWithMaxCrossAxisExtent(
                                    maxCrossAxisExtent: 108,
                                    mainAxisSpacing: 12,
                                    crossAxisSpacing: 12,
                                    childAspectRatio: 96 / 128,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  final bg = _items[index];
                                  return _BackgroundTile(
                                    background: bg,
                                    selected:
                                        theme.wallpaperSource ==
                                            WallpaperSource.tdBackground &&
                                        theme.tdBackgroundId == bg.id,
                                    onTap: () => _confirmAndApply(bg),
                                    onDelete: () => _deleteTdWallpaper(bg),
                                  );
                                },
                                childCount: _items.length,
                                addAutomaticKeepAlives: false,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BackgroundTile extends StatelessWidget {
  const _BackgroundTile({
    required this.background,
    required this.selected,
    required this.onTap,
    this.onDelete,
  });

  final TdBackground background;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onDelete,
      onSecondaryTap: isDesktopPlatform ? onDelete : null,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: selected ? context.colors.action : surfaceBorder(context),
            width: selected ? 2.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            TdBackgroundPreview(
              background: background,
              compact: true,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            if (selected)
              Positioned(
                top: 4,
                right: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: context.colors.action,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        NavoGlyph.check,
                        size: 11,
                        color: context.colors.onAction,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        AppStringKeys.wallpaperInUse.l10n(context),
                        style: TextStyle(
                          color: context.colors.onAction,
                          fontSize: 9,
                          fontWeight: FontWeight.w600,
                          height: 1,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
