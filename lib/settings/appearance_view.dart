//
//  appearance_view.dart
//

import '../components/display_image.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/l10n/preview_texts.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/app_icons.dart';
import '../components/modern_ui.dart';
import '../components/navo_drag_feedback.dart';
import '../components/navo_feedback.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/search_field.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../platform/navo_clipboard.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_apply_previews.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/emoji_font_catalog.dart';
import '../theme/system_font_catalog.dart';
import '../theme/theme_controller.dart';
import '../theme/theme_pack.dart';
import '../theme/wallpaper_source.dart';
import 'app_icon_controller.dart';
import 'glass_appearance_control.dart';
import 'official_wallpapers_view.dart';
import 'package:navo/components/navo_glass_components.dart';

part 'appearance_app_icon.dart';
part 'appearance_display.dart';
part 'appearance_font.dart';
part 'appearance_emoji.dart';

class AppearanceView extends StatelessWidget {
  const AppearanceView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final appIcons = context.watch<AppIconController>();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.appearanceTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.xxl,
                    AppSpacing.xl,
                    AppSpacing.xxl,
                    AppSpacing.section,
                  ),
                  children: [
                    _label(context, AppStrings.t(AppStringKeys.appearanceMode)),
                    _card(context, [
                      for (final m in AppearanceMode.values)
                        _choiceRow(
                          context,
                          m.icon,
                          m.label,
                          theme.mode == m,
                          () => theme.mode = m,
                        ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t(AppStringKeys.appearanceChatView),
                    ),
                    _card(context, [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: Text(
                          AppStrings.t(AppStringKeys.appearanceChatWallpaper),
                          style: AppTextStyle.callout(
                            context.colors.textPrimary,
                            weight: AppTextWeight.medium,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (
                                var i = 0;
                                i < ChatWallpapers.all.length;
                                i++
                              ) ...[
                                if (i > 0) const SizedBox(width: 14),
                                WallpaperPreviewTile(
                                  wallpaper: ChatWallpapers.all[i],
                                  selected:
                                      theme.wallpaperSource ==
                                          WallpaperSource.builtin &&
                                      theme.chatWallpaperId ==
                                          ChatWallpapers.all[i].id,
                                  onTap: () => _confirmBuiltinWallpaper(
                                    context,
                                    theme,
                                    ChatWallpapers.all[i].id,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      _navigationRow(
                        context,
                        AppStrings.t(AppStringKeys.wallpaperOfficial),
                        theme.wallpaperSource == WallpaperSource.tdBackground ||
                                theme.wallpaperSource ==
                                    WallpaperSource.customLocal
                            ? AppStrings.t(AppStringKeys.wallpaperCustom)
                            : '',
                        () => NavoRouter.pushPage<void>(
                          context,
                          const OfficialWallpapersView(),
                        ),
                        icon: HeroAppIcons.images.data,
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t(AppStringKeys.appearanceGlassEffect),
                    ),
                    _card(context, [
                      GlassAppearanceControl(theme: theme),
                    ], padding: EdgeInsets.zero),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t('appearancePerformanceSection'),
                    ),
                    _card(context, [
                      GlassPerformanceControl(theme: theme),
                    ], padding: EdgeInsets.zero),
                    const SizedBox(height: AppSpacing.xl),
                    _label(context, AppStrings.t(AppStringKeys.appIconTitle)),
                    _card(context, [
                      _navigationRow(
                        context,
                        AppStrings.t(AppStringKeys.appIconTitle),
                        AppStrings.t(appIcons.variant.labelKey),
                        () => NavoRouter.pushPage<void>(
                          context,
                          const AppIconSettingsView(),
                        ),
                        preview: DisplayImage.asset(
                          appIcons.variant.asset,
                          width: AppIconSize.nav,
                          height: AppIconSize.nav,
                        ),
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(context, AppStrings.t(AppStringKeys.appearanceFont)),
                    _card(context, [
                      _navigationRow(
                        context,
                        AppStrings.t(AppStringKeys.appearanceFont),
                        theme.effectiveFontChainLabel,
                        () => NavoRouter.pushPage<void>(
                          context,
                          const FontSettingsView(),
                        ),
                        icon: HeroAppIcons.font.data,
                      ),
                    ]),
                    const SizedBox(height: AppSpacing.xl),
                    _label(
                      context,
                      AppStrings.t(AppStringKeys.appearanceColor),
                    ),
                    _colorCard(context, theme),
                    const SizedBox(height: AppSpacing.xl),
                    _label(context, AppStrings.t(AppStringKeys.appearanceSize)),
                    _fontSizeCard(context, theme),
                    const SizedBox(height: AppSpacing.xl),
                    _label(context, AppStrings.t(AppStringKeys.themePackTitle)),
                    _card(context, [
                      _navigationRow(
                        context,
                        AppStrings.t(AppStringKeys.themePackExport),
                        AppStrings.t(AppStringKeys.themePackExportHint),
                        () => _exportThemePack(context, theme, appIcons),
                        icon: HeroAppIcons.share.data,
                      ),
                      _navigationRow(
                        context,
                        AppStrings.t(AppStringKeys.themePackImport),
                        AppStrings.t(AppStringKeys.themePackImportHint),
                        () => _importThemePack(context, theme, appIcons),
                        icon: HeroAppIcons.download.data,
                      ),
                    ]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmBuiltinWallpaper(
    BuildContext context,
    ThemeController theme,
    String wallpaperId,
  ) async {
    final decision = await showWallpaperApplyPreview(
      context,
      builtinId: wallpaperId,
      initialIsMoving:
          theme.wallpaperSource == WallpaperSource.builtin &&
          theme.chatWallpaperId == wallpaperId &&
          theme.wallpaperIsMoving,
    );
    if (decision == null || !context.mounted) return;
    theme.useBuiltinWallpaper(
      wallpaperId,
      isMoving: decision.isMoving ?? false,
    );
    showToast(context, AppStringKeys.wallpaperApplied);
  }

  Future<void> _exportThemePack(
    BuildContext context,
    ThemeController theme,
    AppIconController appIcons,
  ) async {
    final pack = await ThemePack.capture(theme, appIcons: appIcons);
    final link = pack.toShareLink();
    if (!context.mounted) return;

    final target = await NavoRouter.pushPage<ChatSummary>(
      context,
      const ChatPickerView(title: AppStringKeys.themePackExport),
    );
    if (target == null || !context.mounted) return;

    try {
      await TdClient.shared.query({
        '@type': 'sendMessage',
        'chat_id': target.id,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': link},
        },
      });
      if (!context.mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.themePackShared, {'value1': target.title}),
      );
    } catch (e) {
      if (!context.mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.themePackShareFailed, {'value1': e}),
      );
    }
  }

  Future<void> _importThemePack(
    BuildContext context,
    ThemeController theme,
    AppIconController appIcons,
  ) async {
    final data = await NavoClipboard.readText();
    final text = data?.text?.trim() ?? '';
    final pack =
        ThemePack.tryParseLink(text) ?? ThemePack.tryParsePayload(text);
    if (pack == null) {
      if (context.mounted) {
        showToast(context, AppStringKeys.themePackInvalid);
      }
      return;
    }
    if (!context.mounted) return;
    final ok = await showThemePackApplyPreview(context, pack);
    if (!ok || !context.mounted) return;
    await pack.apply(theme, appIcons: appIcons);
    if (context.mounted) {
      showToast(context, AppStringKeys.themePackApplied);
    }
  }
}
