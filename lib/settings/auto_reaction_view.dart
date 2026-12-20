import 'package:navo/components/app_icons.dart';
import 'package:navo/components/page_layout.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_surface_style.dart';
import 'auto_reaction_controller.dart';
import 'package:navo/components/navo_glass_components.dart';

class AutoReactionView extends StatelessWidget {
  const AutoReactionView({super.key});

  Future<void> _addExclusion(BuildContext context) async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.clientId(slot) ?? 0;
    final chat = await NavoRouter.pushPage<ChatSummary>(
      context,
      const ChatPickerView(title: AppStringKeys.autoReactionChooseChat),
    );
    if (chat == null ||
        !context.mounted ||
        !TdClient.shared.isClientActiveForSlot(slot, clientId)) {
      return;
    }
    final controller = AutoReactionController.shared;
    await controller.setExcludedChatIds({
      ...controller.excludedChatIds,
      chat.id,
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final controller = context.watch<AutoReactionController>();
    final excluded = controller.excludedChatIds.toList()..sort();
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.clientId(slot) ?? 0;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t(AppStringKeys.autoReactionTitle)),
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
                    SettingsCard.rows(
                      children: [
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.autoReactionPrivate,
                          ),
                          value: controller.privateEnabled,
                          onChanged: controller.setPrivateEnabled,
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsSwitchRow(
                          title: AppStrings.t(AppStringKeys.autoReactionGroups),
                          value: controller.groupsEnabled,
                          onChanged: controller.setGroupsEnabled,
                        ),
                        const InsetDivider(leadingInset: 16),
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.autoReactionChannels,
                          ),
                          value: controller.channelsEnabled,
                          onChanged: controller.setChannelsEnabled,
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 22),
                      child: Text(
                        AppStrings.t(AppStringKeys.autoReactionRules),
                        style: AppTextStyle.caption(
                          colors.textTertiary,
                        ).copyWith(height: 1.4),
                      ),
                    ),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStrings.t(
                            AppStringKeys.autoReactionAddExclusion,
                          ),
                          onTap: () => _addExclusion(context),
                        ),
                        for (final id in excluded) ...[
                          const InsetDivider(leadingInset: 16),
                          FutureBuilder<Map<String, dynamic>>(
                            key: ValueKey('$slot:$clientId:$id'),
                            future: TdClient.shared.queryTo({
                              '@type': 'getChat',
                              'chat_id': id,
                            }, clientId),
                            builder: (context, snapshot) => ListTile(
                              title: Text(snapshot.data?.str('title') ?? '$id'),
                              trailing: NavoGlassIconButton(
                                tooltip: AppStrings.t(
                                  AppStringKeys.autoReactionRemoveExclusion,
                                ),
                                icon: const Icon(NavoGlyph.xmark),
                                onPressed: () {
                                  if (!TdClient.shared.isClientActiveForSlot(
                                    slot,
                                    clientId,
                                  )) {
                                    return;
                                  }
                                  controller.setExcludedChatIds(
                                    {...controller.excludedChatIds}..remove(id),
                                  );
                                },
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                      child: Text(
                        AppStrings.t(AppStringKeys.autoReactionIdentityHint),
                        style: AppTextStyle.caption(
                          colors.textTertiary,
                        ).copyWith(height: 1.4),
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
