import '../telegram/settings.dart';
//
//  smart_reply_settings_view.dart
//
//  Smart reply assistant: reply behavior, custom tone, knowledge base.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../components/toast.dart';
import '../../components/confirm_dialog.dart';
import '../../summary/summary_controller.dart';
import '../../summary/summary_settings_view.dart';
import '../../app/navo_router.dart';
import '../../components/ui_components.dart';
import '../../theme/app_theme.dart';
import '../../theme/chat_wallpaper.dart';
import 'knowledge_base_store.dart';
import 'smart_reply_controller.dart';

class SmartReplySettingsView extends StatefulWidget {
  const SmartReplySettingsView({super.key});

  @override
  State<SmartReplySettingsView> createState() => _SmartReplySettingsViewState();
}

class _SmartReplySettingsViewState extends State<SmartReplySettingsView> {
  late final TextEditingController _tone;
  bool _importing = false;
  late final _ownerRevision = context
      .read<SmartReplyController>()
      .accountScope
      .revision;

  @override
  void initState() {
    super.initState();
    _tone = TextEditingController(
      text: context.read<SmartReplyController>().tone,
    );
  }

  @override
  void dispose() {
    _tone.dispose();
    super.dispose();
  }

  Future<void> _pickKnowledge() async {
    if (_importing) return;
    final store = context.read<SmartReplyController>().knowledgeBase;
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt', 'md'],
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.first;
      final path = file.path;
      if (path == null || path.isEmpty) {
        if (mounted) {
          showToast(context, AppStringKeys.smartReplyKbImportFailed);
        }
        return;
      }
      await store.importFile(sourcePath: path, displayName: file.name);
      if (!mounted) return;
      showToast(context, AppStringKeys.smartReplyKbImported);
    } on StateError catch (e) {
      if (!mounted) return;
      final msg = switch (e.message) {
        'too_large' => AppStringKeys.smartReplyKbTooLarge,
        'total_limit' => AppStringKeys.smartReplyKbTotalLimit,
        'unsupported' => AppStringKeys.smartReplyKbUnsupported,
        'empty' => AppStringKeys.smartReplyKbEmpty,
        _ => AppStringKeys.smartReplyKbImportFailed,
      };
      showToast(context, msg);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.smartReplyKbImportFailed);
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _selectBehavior(SmartReplyBehavior? next) async {
    final smart = context.read<SmartReplyController>();
    if (next == null || next == smart.behavior) return;

    if (next != SmartReplyBehavior.off &&
        context.read<SummaryController?>()?.isConfigured != true) {
      await NavoRouter.pushPage<void>(context, const SummarySettingsView());
      return;
    }

    if (next == SmartReplyBehavior.auto) {
      final previous = smart.behavior;
      final confirmed = await confirmDialog(
        context,
        title: 'aiReplyModeAuto',
        message: 'aiReplyModeAutoDetail',
        confirmText: 'aiReplyModeAuto',
      );
      if (!mounted ||
          !confirmed ||
          smart.behavior != previous ||
          context.read<SummaryController?>()?.isConfigured != true) {
        return;
      }
    }
    smart.behavior = next;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final smart = context.watch<SmartReplyController>();
    final aiReady = context.watch<SummaryController?>()?.isConfigured == true;
    if (smart.accountScope.revision != _ownerRevision)
      return const SizedBox.shrink();
    final kb = context.watch<KnowledgeBaseStore>();

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            const NavHeader(title: AppStringKeys.smartReplyTitle),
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
                    if (smart.integrated)
                      ListTile(
                        title: Text(
                          tgText(
                            '在聊天详情中设置智能回复',
                            'Choose a mode in chat details',
                          ),
                        ),
                        subtitle: Text(
                          tgText(
                            '在聊天详情选择自动建议、自动发送或固定回复。固定回复不使用模型。',
                            'Choose suggestions, auto-send or fixed replies in chat details. Fixed replies use no model.',
                          ),
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          AppStrings.t('aiReplyModeTitle'),
                          style: AppTextStyle.footnote(c.textSecondary),
                        ),
                      ),
                      RadioGroup<SmartReplyBehavior>(
                        groupValue: smart.behavior,
                        onChanged: (value) => unawaited(_selectBehavior(value)),
                        child: SettingsCard.rows(
                          children: [
                            for (final (value, title, detail) in const [
                              (
                                SmartReplyBehavior.off,
                                'aiReplyModeOff',
                                'aiReplyModeOffDetail',
                              ),
                              (
                                SmartReplyBehavior.suggest,
                                'aiReplyModeSuggest',
                                'aiReplyModeSuggestDetail',
                              ),
                              (
                                SmartReplyBehavior.auto,
                                'aiReplyModeAuto',
                                'aiReplyModeAutoDetail',
                              ),
                            ])
                              RadioListTile<SmartReplyBehavior>(
                                value: value,
                                selected: value == smart.behavior,
                                title: Text(AppStrings.t(title)),
                                subtitle: Text(AppStrings.t(detail)),
                              ),
                            if (!aiReady &&
                                smart.behavior != SmartReplyBehavior.off) ...[
                              const InsetDivider(leadingInset: 16),
                              SettingsRow(
                                title: AppStringKeys.summaryNeedSetup,
                                onTap: () => NavoRouter.pushPage<void>(
                                  context,
                                  const SummarySettingsView(),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 8, 4, 14),
                        child: Text(
                          AppStrings.t('aiReplyModeScope'),
                          style: AppTextStyle.caption(
                            c.textTertiary,
                          ).copyWith(height: 1.35),
                        ),
                      ),
                    ],
                    SettingsCard(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                          child: Text(
                            AppStrings.t(AppStringKeys.smartReplyTone),
                            style: AppTextStyle.footnote(c.textSecondary),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: TextField(
                            controller: _tone,
                            maxLines: 4,
                            minLines: 2,
                            onChanged: (v) => smart.tone = v,
                            style: AppTextStyle.body(c.textPrimary),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: AppStrings.t(
                                AppStringKeys.smartReplyToneHint,
                              ),
                              hintStyle: TextStyle(color: c.textTertiary),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStringKeys.smartReplyKbUpload,
                          value: _importing
                              ? AppStringKeys.smartReplyKbImporting
                              : '',
                          onTap: _importing
                              ? null
                              : () => unawaited(_pickKnowledge()),
                          height: 52,
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                      child: Text(
                        AppStrings.t(AppStringKeys.smartReplyKbHint),
                        style: AppTextStyle.caption(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    if (kb.hasLegacy)
                      ListTile(
                        title: Text(
                          tgText(
                            '认领旧版知识库与语气',
                            'Import previous documents and tone',
                          ),
                        ),
                        onTap: () async {
                          if (!await confirmDialog(
                                context,
                                title: tgText(
                                  '将旧资料归入当前账号？',
                                  'Assign previous documents to this account?',
                                ),
                                message: tgText(
                                  '仅在本机迁移。每个聊天须单独选择可用资料。',
                                  'Stored locally. Select allowed documents for each chat.',
                                ),
                              ) ||
                              !mounted ||
                              smart.accountScope.revision != _ownerRevision)
                            return;
                          try {
                            final tone = await kb.claimLegacy();
                            if (mounted &&
                                tone != null &&
                                smart.accountScope.revision == _ownerRevision) {
                              smart.tone = tone;
                              _tone.text = tone;
                            }
                          } catch (_) {
                            if (mounted)
                              showToast(
                                context,
                                tgText(
                                  '未完成迁移，请检查原文件。',
                                  'Migration incomplete. Check the original files.',
                                ),
                              );
                          }
                        },
                      ),
                    if (kb.docs.isNotEmpty)
                      SettingsCard(
                        children: [
                          for (var i = 0; i < kb.docs.length; i++) ...[
                            if (i > 0) const InsetDivider(leadingInset: 16),
                            _KbDocRow(
                              name: kb.docs[i].name,
                              sizeLabel: _formatSize(kb.docs[i].size),
                              onDelete: () =>
                                  unawaited(kb.remove(kb.docs[i].id)),
                            ),
                          ],
                        ],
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

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _KbDocRow extends StatelessWidget {
  const _KbDocRow({
    required this.name,
    required this.sizeLabel,
    required this.onDelete,
  });

  final String name;
  final String sizeLabel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: 52,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodyLarge(c.textPrimary),
                  ),
                  Text(sizeLabel, style: AppTextStyle.caption(c.textTertiary)),
                ],
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onDelete,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Text(
                  AppStrings.t(AppStringKeys.smartReplyKbDelete),
                  style: AppTextStyle.callout(context.colors.danger),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
