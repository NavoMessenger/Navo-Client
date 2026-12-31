part of 'community_passport_views.dart';

String _effectName(String? key) {
  final names = badgeEffects[key] ?? badgeEffects['original']!;
  return badgeTonText(names.first, names.last);
}

typedef _MotionResult = ({
  String mode,
  List<String> keys,
  bool all,
  bool split,
  bool restore,
});
Future<_MotionResult?> _editEffects(
  BuildContext context,
  String art, {
  String? media,
  String mode = 'one',
  List<String> initial = const ['original'],
  bool multi = false,
  bool random = false,
  bool split = false,
  bool historical = false,
  VoidCallback? adjustPhoto,
}) async {
  var keys = initial.isEmpty ? ['original'] : initial.toList();
  var active = keys.first;
  var all = false, compare = false;
  var run = 0;
  Widget panel(BuildContext context) => StatefulBuilder(
    builder: (context, update) {
      final c = context.colors;
      final force = random && mode == 'choice';
      final h = MediaQuery.sizeOf(context).height;
      void finish({bool separate = false, bool restore = false}) =>
          Navigator.pop<_MotionResult>(context, (
            mode: mode,
            keys: separate || mode == 'one' ? [active] : keys,
            all: all || force,
            split: separate,
            restore: restore,
          ));
      Widget artView(String key, {bool play = false}) => BadgeMediaView(
        badgeLook(art, key),
        enabled: play,
        loop: play,
        compact: !play,
        draft: media,
        fallback: Image.network(
          badgeCover(art),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(Icons.image_outlined),
        ),
      );
      final heading = badgeTonText('动画效果', 'Animation');
      return SafeArea(
        child: SizedBox(
          height: h * .86,
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(badgeTonText('取消', 'Cancel')),
                  ),
                  Flexible(
                    child: Text(
                      heading,
                      style: AppTextStyle.body(
                        c.textPrimary,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: finish,
                    child: Text(badgeTonText('完成', 'Done')),
                  ),
                ],
              ),
              Container(
                key: ValueKey(run),
                width: min(h * .22, 200),
                height: min(h * .22, 200),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  gradient: const RadialGradient(
                    colors: [Color(0xff355b9f), Color(0xff14294b)],
                  ),
                ),
                child: artView(compare ? 'original' : active, play: true),
              ),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => update(() => compare = !compare),
                    child: Text(
                      compare
                          ? badgeTonText('查看效果', 'Effect')
                          : badgeTonText('对比原图', 'Original'),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => update(() {
                      compare = false;
                      run++;
                    }),
                    icon: const Icon(Icons.replay_rounded, size: 18),
                    label: Text(badgeTonText('重播', 'Replay')),
                  ),
                ],
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
                  children: [
                    if (historical) ...[
                      if (adjustPhoto != null)
                        TextButton.icon(
                          icon: const Icon(Icons.tune_rounded),
                          label: Text(badgeTonText('调整照片', 'Adjust photo')),
                          onPressed: () {
                            adjustPhoto();
                            Navigator.pop(context);
                          },
                        ),

                      Text(
                        badgeTonText(
                          '仅更新 Navo 展示。原图、编号和链上内容保持不变。',
                          'Changes display only. Original art, serial and on-chain data stay intact.',
                        ),
                      ),
                      TextButton(
                        onPressed: () => finish(restore: true),
                        child: Text(
                          badgeTonText('恢复发行时外观', 'Restore issued design'),
                        ),
                      ),
                    ] else ...[
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final v in ['one', 'random', 'choice'])
                            ChoiceChip(
                              label: Text(
                                v == 'one'
                                    ? badgeTonText('统一', 'One')
                                    : v == 'random'
                                    ? badgeTonText('随机', 'Random')
                                    : badgeTonText('自由选择', 'Choice'),
                              ),
                              selected: v == mode,
                              onSelected: (_) => update(() {
                                mode = v;
                                if (v == 'one') keys = [active];
                              }),
                            ),
                        ],
                      ),
                      if (mode != 'one')
                        Text(
                          badgeTonText(
                            '可选 1 至 8 种外观，共享本款数量和价格。',
                            'Pick 1–8 looks with shared inventory and price.',
                          ),
                          style: AppTextStyle.footnote(c.textSecondary),
                        ),
                      if (multi)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            badgeTonText('应用到全部款式', 'Apply to all designs'),
                          ),
                          value: force || all,
                          onChanged: force
                              ? null
                              : (v) => update(() => all = v == true),
                        ),
                    ],
                    for (final group in [
                      badgeEffects.keys.take(11),
                      badgeEffects.keys.skip(11),
                    ]) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          group.first == 'original'
                              ? badgeTonText('整图动效', 'Effects')
                              : badgeTonText('分层模板', 'Templates'),
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      LayoutBuilder(
                        builder: (context, box) => Wrap(
                          spacing: 8,
                          runSpacing: 10,
                          children: [
                            for (final k in group)
                              Semantics(
                                selected: keys.contains(k),
                                button: true,
                                label: _effectName(k),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(15),
                                  onTap: () => update(() {
                                    compare = false;
                                    if (mode == 'one') {
                                      active = k;
                                      keys = [k];
                                    } else if (keys.contains(k)) {
                                      if (keys.length > 1) {
                                        keys.remove(k);
                                        active = keys.first;
                                      }
                                    } else if (keys.length < 8) {
                                      keys.add(k);
                                      active = k;
                                    }
                                  }),
                                  child: Container(
                                    width: (box.maxWidth - 24) / 4,
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                      color: c.action.withValues(
                                        alpha: keys.contains(k) ? .14 : .045,
                                      ),
                                      borderRadius: BorderRadius.circular(15),
                                      border: Border.all(
                                        color: keys.contains(k)
                                            ? c.action
                                            : Colors.transparent,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Column(
                                      children: [
                                        AspectRatio(
                                          aspectRatio: 1,
                                          child: artView(k),
                                        ),
                                        Text(
                                          _effectName(k),
                                          textAlign: TextAlign.center,
                                          style: AppTextStyle.caption(
                                            c.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    if (split)
                      TextButton.icon(
                        onPressed: () => finish(separate: true),
                        icon: const Icon(Icons.call_split_rounded),
                        label: Text(
                          badgeTonText(
                            '将预览外观独立成款 · 划出 1 枚',
                            'Split preview into a design · 1 copy',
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
    },
  );
  if (MediaQuery.sizeOf(context).width >= 740) {
    return showDialog<_MotionResult>(
      context: context,
      builder: (ctx) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(width: 440, child: panel(ctx)),
        ),
      ),
    );
  }
  return showGlassSheet<_MotionResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: panel,
  );
}

extension _MotionStudio on _CommunityBadgeStudioViewState {
  Widget _motionControl() {
    final d = _styles;
    final current = _previewCampaign.artworkUrl;
    final label = d.mode == 'one'
        ? _effectName(d.activeLooks.first)
        : d.mode == 'choice'
        ? badgeTonText('自由选择', 'Choice')
        : badgeTonText('随机', 'Random');
    return ListTile(
      key: const ValueKey('badge-motion'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(Icons.auto_awesome_outlined, color: context.colors.action),
      title: Text(badgeTonText('动画效果', 'Animation')),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: AppTextStyle.footnote(context.colors.action)),
          const Icon(Icons.chevron_right_rounded),
        ],
      ),
      onTap: _busy || current.isEmpty
          ? null
          : () async {
              final op = _operation;
              final result = await _editEffects(
                context,
                current,
                mode: d.mode,
                media: _selectedArtwork?.mediaUrl,
                initial: d.activeLooks,
                multi: d.multiple,
                random: d.multiple && !d.choice,
                split:
                    d.art.isNotEmpty &&
                    d.count < 100 &&
                    !d.unique &&
                    (d.multiple ? d.amount(d.active) : _supply) > 1,
              );
              if (result == null || !mounted || !_current(op) || _busy) return;
              _editStyles(() {
                if (result.split) {
                  if (!d.multiple) d.quantities[0] = _supply;
                  d.quantities[d.active]--;
                  d.custom = true;
                  d.choice = true;
                  d.add(d.art[d.active], _supply);
                  d.looks[d.active] = result.keys;
                } else {
                  d.mode = result.mode;
                  for (var i = 0; i < d.looks.length; i++) {
                    if (result.all || i == d.active) {
                      d.looks[i] = result.keys.toList();
                    } else if (d.mode == 'one') {
                      d.looks[i] = [d.looks[i].first];
                    }
                  }
                }
              });
              _scheduleDraftSave();
            },
    );
  }
}
