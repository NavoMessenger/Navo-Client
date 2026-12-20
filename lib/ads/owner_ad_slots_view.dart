//
//  owner_ad_slots_view.dart
//
//  Owner Ads 编辑器（按位点分组）：置顶横幅 / 最新消息下信息流 / 进入插屏 /
//  底部按钮，组内拖拽排序、开关/编辑/删除；保存即发即审后自动进入
//  「整聊天空景预览」，可返回继续编辑。底部按钮支持发送文字动作。
//

import '../components/display_image.dart';
import '../components/navo_drag_feedback.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'owner_ad_api.dart';
import 'owner_ad_controller.dart';
import 'owner_ad_creative.dart';

/// 设置页入口参数：自定义广告位的目标聊天与所有者。
class OwnerAdEntry {
  const OwnerAdEntry({required this.chatId, required this.ownerTg});

  final int chatId;
  final int ownerTg;
}

class OwnerAdSlotsView extends StatefulWidget {
  const OwnerAdSlotsView({
    super.key,
    required this.chatId,
    required this.title,
    required this.ownerTg,
    this.isChannel = false,
  });

  final int chatId;
  final String title;
  final int ownerTg;

  /// 频道聊天：信息流广告仅频道支持。
  final bool isChannel;

  @override
  State<OwnerAdSlotsView> createState() => _OwnerAdSlotsViewState();
}

class _OwnerAdSlotsViewState extends State<OwnerAdSlotsView> {
  List<OwnerAdCreative> _creatives = const [];
  bool _loading = true;
  final Map<String, Timer> _reorderDebounce = {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final timer in _reorderDebounce.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final list = await OwnerAdApi.listMine(widget.chatId, widget.ownerTg);
    if (!mounted) return;
    setState(() {
      _creatives = list;
      _loading = false;
    });
  }

  List<OwnerAdCreative> _forSlot(String slotType) => [
    for (final c in _creatives)
      if (c.slotType == slotType) c,
  ];

  Future<void> _openEditor([OwnerAdCreative? existing, String? newSlot]) async {
    // 底部按钮走批量表格（一次管理全部 bottom 创意）。
    if (newSlot == OwnerAdSlot.bottom ||
        existing?.slotType == OwnerAdSlot.bottom) {
      await _openBottomBatch();
      return;
    }
    final saved = await showFixedGlassSheet<OwnerAdCreative>(
      context: context,
      heightFraction: 0.85,
      builder: (_) => _CreativeEditorSheet(
        chatId: widget.chatId,
        ownerTg: widget.ownerTg,
        isChannel: widget.isChannel,
        existing: existing,
        newSlot: newSlot,
      ),
    );
    if (saved == null || !mounted) return;
    await _load();
  }

  Future<void> _openBottomBatch() async {
    final changed = await showFixedGlassSheet<bool>(
      context: context,
      heightFraction: 0.9,
      builder: (_) => _BottomBatchSheet(
        chatId: widget.chatId,
        ownerTg: widget.ownerTg,
        existing: _forSlot(OwnerAdSlot.bottom),
      ),
    );
    if (changed == true && mounted) unawaited(_load());
  }

  /// 新建统一入口：先选位点，再进对应编辑器。
  Future<void> _showSlotPicker() async {
    final slot = await showGlassSheet<String>(
      context: context,
      builder: (ctx) {
        final c = ctx.colors;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t(AppStringKeys.ownerAdsNew),
                  style: AppTextStyle.title(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final slotType in ownerAdCreatableSlots(
                      isChannel: widget.isChannel,
                    ))
                      DesktopClickable(
                        onTap: () => Navigator.of(ctx).pop(slotType),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: context.colors.action.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                            border: Border.all(
                              color: context.colors.action.withValues(
                                alpha: 0.35,
                              ),
                            ),
                          ),
                          child: Text(
                            AppStrings.t(_slotLabelKey(slotType)),
                            style: AppTextStyle.footnote(
                              context.colors.action,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (slot != null && mounted) unawaited(_openEditor(null, slot));
  }

  Future<void> _toggle(OwnerAdCreative creative, bool enabled) async {
    final ok = await OwnerAdApi.toggle(creative.id, widget.ownerTg, enabled);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _creatives = [
          for (final c in _creatives)
            if (c.id == creative.id) c.copyWith(enabled: enabled) else c,
        ];
      });
    }
  }

  Future<void> _delete(OwnerAdCreative creative) async {
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.ownerAdsDelete,
      message: creative.title,
      confirmText: AppStringKeys.ownerAdsDelete,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final done = await OwnerAdApi.deleteCreative(creative.id, widget.ownerTg);
    if (!mounted) return;
    if (done) {
      setState(() {
        _creatives = [
          for (final c in _creatives)
            if (c.id != creative.id) c,
        ];
      });
    } else {
      showToast(context, AppStringKeys.groupManagementSetFailed);
    }
  }

  void _onReorder(String slotType, int oldIndex, int newIndex) {
    setState(() {
      final group = _forSlot(slotType);
      final moved = group.removeAt(oldIndex);
      group.insert(newIndex, moved);
      _creatives = [
        for (final c in _creatives)
          if (c.slotType != slotType) c,
        ...group,
      ];
    });
    _reorderDebounce[slotType]?.cancel();
    _reorderDebounce[slotType] = Timer(
      const Duration(milliseconds: 600),
      () => unawaited(
        OwnerAdApi.reorder(widget.chatId, widget.ownerTg, slotType, [
          for (final c in _forSlot(slotType)) c.id,
        ]),
      ),
    );
  }

  Widget _slotSection(
    String slotType,
    String titleKey, {
    String? createLabelKey,
  }) {
    final group = _forSlot(slotType);
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  AppStrings.t(titleKey),
                  style: AppTextStyle.callout(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
              ),
              if (createLabelKey != null)
                DesktopClickable(
                  onTap: () => unawaited(_openEditor(null, slotType)),
                  borderRadius: BorderRadius.circular(AppRadius.small),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      AppStrings.t(createLabelKey),
                      style: AppTextStyle.caption(
                        context.colors.action,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (group.isEmpty)
          _emptySlotPlaceholder(
            slotType,
            createLabelKey ?? AppStringKeys.ownerAdsNew,
          )
        else
          ReorderableListView.builder(
            proxyDecorator: navoReorderProxy,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (a, b) => _onReorder(slotType, a, b),
            itemCount: group.length,
            itemBuilder: (context, index) {
              final creative = group[index];
              return _CreativeTile(
                key: ValueKey(creative.id),
                index: index,
                creative: creative,
                onToggle: (v) => unawaited(_toggle(creative, v)),
                onEdit: () => unawaited(_openEditor(creative)),
                onDelete: () => unawaited(_delete(creative)),
              );
            },
          ),
      ],
    );
  }

  /// 未建位点占位卡：提示该位点尚无创意，点击进入对应新建流程
  /// （bottom 位经 [_openEditor] 走批量编辑）。
  Widget _emptySlotPlaceholder(String slotType, String actionLabelKey) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      child: DesktopClickable(
        onTap: () => unawaited(_openEditor(null, slotType)),
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: glassCard(
          semantic: GlassSemantic.list,
          margin: EdgeInsets.zero,
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                AppIcon(HeroAppIcons.plus, size: 15, color: c.textTertiary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.ownerAdsEmpty),
                    style: AppTextStyle.caption(c.textSecondary),
                  ),
                ),
                Text(
                  AppStrings.t(actionLabelKey),
                  style: AppTextStyle.caption(
                    context.colors.action,
                    weight: AppTextWeight.semibold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.ownerAdsTitle),
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _loading ? null : _showSlotPicker,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppIcon(
                        HeroAppIcons.plus,
                        size: 15,
                        color: context.colors.linkBlue,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        AppStrings.t(AppStringKeys.ownerAdsNew),
                        style: AppTextStyle.body(
                          context.colors.linkBlue,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                          child: Text(
                            AppStrings.t(AppStringKeys.ownerAdsDragHint),
                            style: AppTextStyle.caption(
                              context.colors.textTertiary,
                            ),
                          ),
                        ),
                        _slotSection(
                          OwnerAdSlot.banner,
                          AppStringKeys.ownerAdsSlotBanner,
                        ),
                        // 信息流仅频道支持；群/Bot 不展示该位点。
                        if (widget.isChannel)
                          _slotSection(
                            OwnerAdSlot.feed,
                            AppStringKeys.ownerAdsSlotFeed,
                          ),
                        _slotSection(
                          OwnerAdSlot.interstitial,
                          AppStringKeys.ownerAdsSlotInterstitial,
                        ),
                        _slotSection(
                          OwnerAdSlot.bottom,
                          AppStringKeys.ownerAdsSlotBottom,
                          createLabelKey: AppStringKeys.ownerAdsEditBottom,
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

class _CreativeTile extends StatelessWidget {
  const _CreativeTile({
    super.key,
    required this.index,
    required this.creative,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final OwnerAdCreative creative;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: glassCard(
        semantic: GlassSemantic.list,
        margin: EdgeInsets.zero,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(Icons.drag_indicator, size: 18),
                ),
              ),
              if (creative.hasMedia)
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.small),
                  child: DisplayImage.network(
                    creative.mediaUrl,
                    width: 44,
                    height: 44,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              if (creative.hasMedia) const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      creative.title.isNotEmpty
                          ? creative.title
                          : creative.ctaLabel.isNotEmpty
                          ? creative.ctaLabel
                          : AppStrings.t(AppStringKeys.ownerAdsNew),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    if (creative.text.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        creative.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(c.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onEdit,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.edit_outlined, size: 18),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDelete,
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.delete_outline, size: 18),
                ),
              ),
              NavoGlassSwitch(value: creative.enabled, onChanged: onToggle),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomRow {
  _BottomRow(String label, String link)
    : label = TextEditingController(text: label),
      link = TextEditingController(text: link);

  final TextEditingController label;
  final TextEditingController link;
}

/// 底部按钮批量表格：每行「标签 + 链接」，最多 [ownerAdMaxBottomButtons] 个。
class _BottomBatchSheet extends StatefulWidget {
  const _BottomBatchSheet({
    required this.chatId,
    required this.ownerTg,
    required this.existing,
  });

  final int chatId;
  final int ownerTg;
  final List<OwnerAdCreative> existing;

  @override
  State<_BottomBatchSheet> createState() => _BottomBatchSheetState();
}

class _BottomBatchSheetState extends State<_BottomBatchSheet> {
  late final List<_BottomRow> _rows;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _rows = widget.existing.isEmpty
        ? [_BottomRow('', '')]
        : [for (final c in widget.existing) _BottomRow(c.ctaLabel, c.ctaUrl)];
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.label.dispose();
      r.link.dispose();
    }
    super.dispose();
  }

  void _addRow() {
    if (_rows.length >= ownerAdMaxBottomButtons) return;
    setState(() => _rows.add(_BottomRow('', '')));
  }

  void _removeRow(int index) {
    if (_rows.length <= 1) return;
    final row = _rows.removeAt(index);
    row.label.dispose();
    row.link.dispose();
    setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    final pairs = <(String, String)>[];
    for (final r in _rows) {
      final label = r.label.text.trim();
      final link = normalizeOwnerAdLink(r.link.text);
      if (link.isEmpty && r.link.text.trim().isNotEmpty) {
        showToast(context, AppStringKeys.ownerAdsLinkInvalid);
        return;
      }
      if (label.isEmpty && link.isEmpty) continue;
      pairs.add((label, link));
    }
    if (pairs.isEmpty) {
      showToast(context, AppStringKeys.groupManagementSetFailed);
      return;
    }
    if (pairs.length > ownerAdMaxBottomButtons) {
      showToast(context, AppStringKeys.ownerAdsLinkInvalid);
      return;
    }
    setState(() => _saving = true);
    var ok = true;
    for (var i = 0; i < pairs.length; i++) {
      final (label, link) = pairs[i];
      final existing = i < widget.existing.length ? widget.existing[i] : null;
      final creative = OwnerAdCreative(
        id: existing?.id ?? 0,
        chatId: widget.chatId,
        ownerTg: widget.ownerTg,
        // 底部按钮以 ctaLabel 为唯一文案；同时写入 title，
        // 兼容公开列表 `title <> ''` 过滤（0056 已放行 bottom 位，双保险）。
        title: label,
        ctaLabel: label,
        ctaUrl: link,
        enabled: existing?.enabled ?? true,
        slotType: OwnerAdSlot.bottom,
      );
      final id = await OwnerAdApi.saveCreative(creative);
      if (id == null) {
        ok = false;
        break;
      }
    }
    if (ok) {
      for (var i = pairs.length; i < widget.existing.length; i++) {
        await OwnerAdApi.deleteCreative(widget.existing[i].id, widget.ownerTg);
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      showToast(context, AppStringKeys.groupManagementSetFailed);
      return;
    }
    showToast(context, AppStringKeys.ownerAdsSaved);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: c.textTertiary.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.ownerAdsSlotBottom),
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.bold,
                    ),
                  ),
                ),
                Text(
                  '${_rows.length}/$ownerAdMaxBottomButtons',
                  style: AppTextStyle.footnote(c.textTertiary),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              itemCount: _rows.length,
              itemBuilder: (context, index) {
                final row = _rows[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: row.label,
                          maxLength: ownerAdMaxBottomLabelLength,
                          style: AppTextStyle.body(c.textPrimary),
                          decoration: InputDecoration(
                            hintText: AppStrings.t(AppStringKeys.ownerAdsCta),
                            filled: true,
                            fillColor: c.divider.withValues(alpha: 0.35),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              borderSide: BorderSide.none,
                            ),
                            counterText: '',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: row.link,
                          keyboardType: TextInputType.url,
                          style: AppTextStyle.body(c.textPrimary),
                          decoration: InputDecoration(
                            hintText: AppStrings.t(
                              AppStringKeys.ownerAdsLinkPlaceholder,
                            ),
                            filled: true,
                            fillColor: c.divider.withValues(alpha: 0.35),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                      ),
                      NavoGlassIconButton(
                        onPressed: () => _removeRow(index),
                        icon: const Icon(Icons.remove_circle_outline, size: 18),
                        color: c.textTertiary,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (_rows.length < ownerAdMaxBottomButtons)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: TextButton.icon(
                  onPressed: _addRow,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(AppStrings.t(AppStringKeys.ownerAdsNew)),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            child: SizedBox(
              width: double.infinity,
              child: NavoGlassButton(
                prominent: true,
                onPressed: _saving ? null : () => unawaited(_save()),
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(AppStrings.t(AppStringKeys.chatAdminsSave)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreativeEditorSheet extends StatefulWidget {
  const _CreativeEditorSheet({
    required this.chatId,
    required this.ownerTg,
    this.isChannel = false,
    this.existing,
    this.newSlot,
  });

  final int chatId;
  final int ownerTg;
  final bool isChannel;
  final OwnerAdCreative? existing;
  final String? newSlot;

  @override
  State<_CreativeEditorSheet> createState() => _CreativeEditorSheetState();
}

class _CreativeEditorSheetState extends State<_CreativeEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _text;
  late final TextEditingController _cta;
  late final TextEditingController _link;
  String _mediaUrl = '';
  bool _uploading = false;
  bool _saving = false;
  late String _slotType;

  OwnerAdCreative? get existing => widget.existing;

  @override
  void initState() {
    super.initState();
    _slotType = existing?.slotType ?? widget.newSlot ?? OwnerAdSlot.feed;
    _title = TextEditingController(text: existing?.title ?? '');
    _text = TextEditingController(text: existing?.text ?? '');
    _cta = TextEditingController(text: existing?.ctaLabel ?? '');
    _link = TextEditingController(text: existing?.ctaUrl ?? '');
    _mediaUrl = existing?.mediaUrl ?? '';
  }

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    _cta.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
      );
      if (picked == null || !mounted) return;
      setState(() => _uploading = true);
      final bytes = await picked.readAsBytes();
      final mime = picked.mimeType ?? 'image/jpeg';
      final url = await OwnerAdApi.uploadImage(bytes, mime);
      if (!mounted) return;
      setState(() {
        _uploading = false;
        if (url != null) _mediaUrl = url;
      });
      if (url == null) {
        showToast(context, AppStringKeys.groupManagementSetFailed);
      }
    } catch (_) {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_slotType != OwnerAdSlot.bottom && _title.text.trim().isEmpty) {
      showToast(context, AppStringKeys.ownerAdsTitleRequired);
      return;
    }
    final link = normalizeOwnerAdLink(_link.text);
    if (link.isEmpty && _link.text.trim().isNotEmpty) {
      showToast(context, AppStringKeys.ownerAdsLinkInvalid);
      return;
    }
    setState(() => _saving = true);
    final creative = OwnerAdCreative(
      id: existing?.id ?? 0,
      chatId: widget.chatId,
      ownerTg: widget.ownerTg,
      title: _title.text.trim(),
      text: _text.text.trim(),
      mediaUrl: _mediaUrl,
      ctaLabel: _cta.text.trim(),
      ctaUrl: link,
      enabled: existing?.enabled ?? true,
      slotType: _slotType,
    );
    final id = await OwnerAdApi.saveCreative(creative);
    if (!mounted) return;
    setState(() => _saving = false);
    if (id == null) {
      showToast(context, AppStringKeys.groupManagementSetFailed);
      return;
    }
    showToast(context, AppStringKeys.ownerAdsSaved);
    Navigator.of(context).pop(creative.copyWith(id: id));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: c.textTertiary.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Text(
              AppStrings.t(
                existing == null
                    ? AppStringKeys.ownerAdsNew
                    : AppStringKeys.ownerAdsTitle,
              ),
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.bold,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label(c, _slotLabelKey(_slotType)),
                  const SizedBox(height: 6),
                  _slotChips(c),
                  const SizedBox(height: 14),
                  _field(c, AppStringKeys.ownerAdsTitleField, _title),
                  const SizedBox(height: 12),
                  _field(c, AppStringKeys.ownerAdsText, _text, maxLines: 3),
                  const SizedBox(height: 12),
                  Text(
                    AppStrings.t(AppStringKeys.ownerAdsImage),
                    style: AppTextStyle.footnote(
                      c.textSecondary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (_mediaUrl.isNotEmpty) ...[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.small),
                          child: DisplayImage.network(
                            _mediaUrl,
                            width: 72,
                            height: 72,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      NavoGlassButton(
                        onPressed: _uploading
                            ? null
                            : () => unawaited(_pickImage()),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_uploading)
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            else
                              const Icon(
                                Icons.add_photo_alternate_outlined,
                                size: 18,
                              ),
                            const SizedBox(width: 8),
                            Text(AppStrings.t(AppStringKeys.ownerAdsImage)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // banner 简化：仅标题/文案/链接/图片，不提供按钮文字。
                  if (_slotType != OwnerAdSlot.banner) ...[
                    const SizedBox(height: 12),
                    _field(
                      c,
                      AppStringKeys.ownerAdsCta,
                      _cta,
                      maxLength: ownerAdMaxBottomLabelLength,
                    ),
                  ],
                  const SizedBox(height: 12),
                  _field(c, AppStringKeys.ownerAdsLink, _link),
                  const SizedBox(height: 16),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            child: SizedBox(
              width: double.infinity,
              child: NavoGlassButton(
                prominent: true,
                onPressed: _saving ? null : () => unawaited(_save()),
                child: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(AppStrings.t(AppStringKeys.chatAdminsSave)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _slotChips(AppColors c) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        // 底部按钮走批量编辑，单卡编辑器不提供该位点；信息流仅频道支持。
        for (final slot in ownerAdCreatableSlots(isChannel: widget.isChannel))
          _actionChip(
            c,
            label: AppStrings.t(_slotLabelKey(slot)),
            selected: _slotType == slot,
            onTap: () => setState(() => _slotType = slot),
          ),
      ],
    );
  }

  Widget _actionChip(
    AppColors c, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? context.colors.action.withValues(alpha: 0.16)
              : c.divider.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: selected
                ? context.colors.action.withValues(alpha: 0.5)
                : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: AppTextStyle.footnote(
            selected ? context.colors.action : c.textSecondary,
            weight: AppTextWeight.semibold,
          ),
        ),
      ),
    );
  }

  Widget _label(AppColors c, String key) {
    return Text(
      AppStrings.t(key),
      style: AppTextStyle.footnote(
        c.textSecondary,
        weight: AppTextWeight.semibold,
      ),
    );
  }

  Widget _field(
    AppColors c,
    String labelKey,
    TextEditingController controller, {
    int maxLines = 1,
    int? maxLength,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppStrings.t(labelKey),
          style: AppTextStyle.footnote(
            c.textSecondary,
            weight: AppTextWeight.semibold,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          maxLength: maxLength,
          style: AppTextStyle.body(c.textPrimary),
          decoration: InputDecoration(
            filled: true,
            fillColor: c.divider.withValues(alpha: 0.35),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 10,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              borderSide: BorderSide.none,
            ),
            counterText: maxLength == null ? null : '',
          ),
        ),
      ],
    );
  }
}

String _slotLabelKey(String slotType) => switch (slotType) {
  OwnerAdSlot.banner => AppStringKeys.ownerAdsSlotBanner,
  OwnerAdSlot.interstitial => AppStringKeys.ownerAdsSlotInterstitial,
  OwnerAdSlot.bottom => AppStringKeys.ownerAdsSlotBottom,
  _ => AppStringKeys.ownerAdsSlotFeed,
};
