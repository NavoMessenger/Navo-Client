//
//  ai_assistant_view.dart
//
//  Unified entry for every Navo AI capability: free-form query (routes to
//  work-memory semantic search) plus quick actions into smart reply settings
//  and AI endpoint settings.
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/ui_components.dart';
import '../summary/summary_settings_view.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'semantic/semantic_search_view.dart';
import 'smart_reply/smart_reply_settings_view.dart';
import 'package:navo/app/navo_router.dart';

class AiAssistantView extends StatefulWidget {
  const AiAssistantView({super.key});

  @override
  State<AiAssistantView> createState() => _AiAssistantViewState();
}

class _AiAssistantViewState extends State<AiAssistantView> {
  final _queryController = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _queryController.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final query = _queryController.text.trim();
    if (query.isEmpty) return;
    NavoRouter.pushPage<void>(context, SemanticSearchView(initialQuery: query));
  }

  void _open(Widget page) {
    NavoRouter.pushPage<void>(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.aiAssistantTitle)),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                  children: [
                    glassCard(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _queryController,
                                focusNode: _focus,
                                onSubmitted: (_) => _submit(),
                                textInputAction: TextInputAction.search,
                                style: AppTextStyle.body(c.textPrimary),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText: AppStrings.t(
                                    AppStringKeys.aiAssistantQueryHint,
                                  ),
                                  hintStyle: AppTextStyle.callout(
                                    c.textTertiary,
                                  ),
                                ),
                              ),
                            ),
                            DesktopClickable(
                              onTap: _submit,
                              borderRadius: BorderRadius.circular(
                                AppRadius.control,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: AppIcon(
                                  HeroAppIcons.paperPlane,
                                  size: 20,
                                  color: context.colors.action,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      AppStrings.t(AppStringKeys.aiAssistantQuickTitle),
                      style: AppTextStyle.caption(
                        c.textSecondary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _QuickAction(
                      icon: HeroAppIcons.wandMagicSparkles,
                      title: AppStringKeys.semanticSearchTitle,
                      subtitle: AppStringKeys.aiAssistantQuickSearch,
                      color: context.colors.action,
                      onTap: () => _open(const SemanticSearchView()),
                    ),
                    const SizedBox(height: 10),
                    _QuickAction(
                      icon: HeroAppIcons.reply,
                      title: AppStringKeys.smartReplyTitle,
                      subtitle: AppStringKeys.aiAssistantQuickSmartReply,
                      color: context.colors.action,
                      onTap: () => _open(const SmartReplySettingsView()),
                    ),
                    const SizedBox(height: 10),
                    _QuickAction(
                      icon: HeroAppIcons.gear,
                      title: AppStringKeys.aiAssistantTitle,
                      subtitle: AppStringKeys.aiAssistantQuickSettings,
                      color: context.colors.textSecondary,
                      onTap: () => _open(const SummarySettingsView()),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      AppStrings.t(AppStringKeys.aiAssistantPrivacy),
                      style: AppTextStyle.caption(
                        c.textTertiary,
                      ).copyWith(height: 1.35),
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

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final AppIconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final radius = BorderRadius.circular(AppRadius.card);
    return glassSurface(
      semantic: GlassSemantic.control,
      borderRadius: radius,
      child: NavigationRow(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadius.control),
          ),
          child: Center(child: AppIcon(icon, size: 20, color: color)),
        ),
        title: Text(
          AppStrings.t(title),
          style: AppTextStyle.body(
            c.textPrimary,
            weight: AppTextWeight.semibold,
          ),
        ),
        subtitle: Text(
          AppStrings.t(subtitle),
          style: AppTextStyle.caption(c.textSecondary),
        ),
      ),
    );
  }
}
