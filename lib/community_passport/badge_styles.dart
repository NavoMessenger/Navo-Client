part of 'community_passport_views.dart';

/// Order is part of the issue request. A preview never changes that order.
class _StyleDraft {
  String mode = 'one';
  final looks = <List<String>>[];
  List<String> get activeLooks =>
      looks.elementAtOrNull(active) ?? const ['original'];
  Map<String, dynamic>? get motion => looks.isEmpty
      ? null
      : {
          'v': 1,
          'mode': mode,
          'looks': mode == 'choice' && !choice
              ? List.filled(looks.length, looks.first)
              : looks,
        };
  void restoreMotion(Map<String, dynamic> data) {
    final options = badgeOptions(data['motion']);
    if (options.length != looks.length || options.any((v) => v.isEmpty)) return;
    looks
      ..clear()
      ..addAll(options);
    mode = data['motion']?['mode'] ?? 'one';
  }

  final art = <BadgeArtworkSelection>[];
  final quantities = <int>[];
  int active = 0;
  bool choice = false, unique = false, custom = false;
  int get count => quantities.length;
  bool get multiple => count > 1;
  int get total => unique ? count : quantities.fold(0, (a, b) => a + b);
  int amount(int i) => unique ? 1 : quantities[i];
  bool get missing => art.any((item) => item.selected.url.isEmpty);

  void clear() {
    looks.clear();
    mode = 'one';
    art.clear();
    quantities.clear();
    active = 0;
    unique = choice = custom = false;
  }

  void reuse(CommunityBadgeCampaign campaign) {
    clear();
    quantities.addAll(campaign.styles.map((s) => s.quantity));
    mode = campaign.motionMode;
    for (var i = 0; i < max(1, count); i++) {
      looks.add(campaign.looks.elementAtOrNull(i)?.toList() ?? ['original']);
    }
    choice = campaign.chooseStyle;
    custom = true;
    unique = multiple && total == count;
  }

  void add(BadgeArtworkSelection item, int supply) {
    looks.add([item.selected.mediaUrl == null ? 'glow' : 'original']);
    art.add(item);
    quantities.add(custom ? 1 : supply);
    if (!custom) {
      final target = max(supply, count);
      for (int i = 0; i < count; i++) {
        quantities[i] = target ~/ count + (i < target % count ? 1 : 0);
      }
    }
    active = count - 1;
  }

  void remove() {
    looks.removeAt(active);
    art.removeAt(active);
    quantities.removeAt(active);
    active = min(active, count - 1);
    if (!multiple) {
      if (unique) quantities[0] = 1;
      unique = choice = custom = false;
    }
  }

  List<Map<String, dynamic>> get specs => [
    if (multiple)
      for (int i = 0; i < count; i++)
        {if (art.isNotEmpty) 'job': art[i].job.id, 'qty': amount(i)},
  ];

  void restore(Map<String, dynamic> data, CommunityBadgeCampaign? source) {
    clear();
    final specs = data['styles'];
    if (specs is! List || specs.length < 2) {
      if (source != null) reuse(source);
      return;
    }
    final drafts = data['style_drafts'];
    for (int i = 0; i < specs.length; i++) {
      final spec = specs[i];
      looks.add(['original']);
      quantities.add(spec['qty'] as int);
      if (source != null) continue;
      final id = spec['job'] as String;
      final raw = drafts is List && i < drafts.length ? drafts[i] : null;
      // Keep a visible, replaceable slot for an expired private upload.
      final job = CommunityBadgeArtworkJob(
        id: id,
        status: 'completed',
        drafts: [
          raw is Map
              ? CommunityBadgeArtworkDraft.fromJson(
                  Map<String, dynamic>.from(raw),
                )
              : const CommunityBadgeArtworkDraft(id: 'emblem', url: ''),
        ],
      );
      art.add(BadgeArtworkSelection.fromJob(job, id)!);
    }
    choice = data['style_mode'] == 'choice';
    custom = true;
    unique = total == count;
    final expired = art.indexWhere((v) => v.selected.url.isEmpty);
    if (expired >= 0) active = expired;
  }
}

class BadgeStyleStrip extends StatefulWidget {
  const BadgeStyleStrip({
    required this.urls,
    required this.active,
    required this.onTap,
    required this.label,
    this.soldOut,
  });
  final List<String> urls;
  final int? active;
  final ValueChanged<int> onTap;
  final String Function(int) label;
  final bool Function(int)? soldOut;

  @override
  State<BadgeStyleStrip> createState() => _BadgeStyleStripState();
}

class _BadgeStyleStripState extends State<BadgeStyleStrip> {
  final controller = ScrollController(keepScrollOffset: false);
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.hasClients || widget.active == null) return;
      final pos = controller.position;
      final left = widget.active! * 82.0;
      if (left < pos.pixels || left + 74 > pos.pixels + pos.viewportDimension) {
        controller.jumpTo(
          (left - (pos.viewportDimension - 74) / 2).clamp(
            0.0,
            pos.maxScrollExtent,
          ),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(BadgeStyleStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _reveal();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: 70 + MediaQuery.textScalerOf(context).scale(17),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        controller: controller,
        itemCount: widget.urls.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final selected = widget.active == i;
          final empty = widget.soldOut?.call(i) ?? false;
          final url = widget.urls[i];
          return Semantics(
            selected: selected,
            button: true,
            label: tgText('款式 ${i + 1}', 'Style ${i + 1}'),
            child: InkWell(
              key: ValueKey('badge-style-$i'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => widget.onTap(i),
              child: Container(
                width: 74,
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: selected
                      ? c.action.withValues(alpha: .09)
                      : c.searchFill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: selected ? c.action : Colors.transparent,
                    width: 1.6,
                  ),
                ),
                child: Column(
                  children: [
                    Expanded(
                      child: Opacity(
                        opacity: empty ? 0.45 : 1,
                        child: url.isEmpty
                            ? Icon(Icons.broken_image_outlined, color: c.danger)
                            : Image(
                                image:ResizeImage.resizeIfNeeded(140,null,badgePreviewProvider(url)),
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const Icon(Icons.image_outlined),
                              ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        widget.label(i),
                        style: AppTextStyle.footnote(
                          selected ? c.action : c.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

extension _StudioStyles on _CommunityBadgeStudioViewState {
  void _activate(int index) {
    _styles.active = index;
    _videoSource = null;
    _showPoster = false;
  }

  Widget _styleControls() {
    final d = _styles;
    final c = context.colors;
    final i = d.active;
    final locked = _seriesSource != null;
    final urls = locked
        ? _seriesSource!.styles.map((s) => s.url).toList()
        : d.art.map((v) => v.selected.url).toList();
    void edit(VoidCallback change) {
      _editStyles(change);
      _scheduleDraftSave();
    }

    void move(int target) {
      edit(() {
        d.looks.insert(target, d.looks.removeAt(i));
        d.art.insert(target, d.art.removeAt(i));
        d.quantities.insert(target, d.quantities.removeAt(i));
        _activate(target);
      });
    }

    Widget toggle(
      String key,
      bool value,
      String no,
      String yes,
      ValueChanged<bool> set,
    ) => CupertinoSlidingSegmentedControl<bool>(
      key: ValueKey(key),
      groupValue: value,
      backgroundColor: c.searchFill,
      children: {
        for (final v in [false, true])
          v: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 3),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                v ? yes : no,
                style: AppTextStyle.body(
                  v == value ? c.action : c.textSecondary,
                ),
              ),
            ),
          ),
      },
      onValueChanged: (v) {
        if (v != null) edit(() => set(v));
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _label(
                tgText(
                  '${d.count} 款 · 共 ${d.total} 枚',
                  '${d.count} designs · ${d.total} total',
                ),
              ),
            ),
            if (!locked) ...[
              IconButton(
                tooltip: tgText('移到上一位', 'Move earlier'),
                onPressed: i > 0 ? () => move(i - 1) : null,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              IconButton(
                tooltip: tgText('移到下一位', 'Move later'),
                onPressed: i + 1 < d.count ? () => move(i + 1) : null,
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
            ],
            if (!locked)
              IconButton(
                tooltip: tgText('移除当前款式', 'Remove current design'),
                onPressed: () => edit(() {
                  d.remove();
                  _activate(d.active);
                  if (!d.multiple) _supply = d.total;
                }),
                icon: Icon(Icons.remove_circle_outline, color: c.danger),
              ),
          ],
        ),
        BadgeStyleStrip(
          urls: urls,
          active: i,
          onTap: (index) => _editStyles(() => _activate(index)),
          label: (i) =>
              urls[i].isEmpty ? tgText('需补传', 'Missing') : '× ${d.amount(i)}',
        ),
        if (d.missing || d.total > 100000)
          Text(
            d.missing
                ? tgText('请替换或移除已过期的素材。', 'Replace or remove expired uploads.')
                : tgText(
                    '总量最多 100000 枚，请调整数量。',
                    'Reduce the total to 100,000 or fewer.',
                  ),
            style: AppTextStyle.footnote(c.danger),
          ),
        const SizedBox(height: 12),
        toggle(
          'badge-style-unique',
          d.unique,
          tgText('多款发行', 'Multiple copies'),
          tgText('每款唯一 · 1/1', 'One each · 1/1'),
          (v) => d.unique = v,
        ),
        if (!d.unique)
          NavigationRow(
            key: const ValueKey('badge-style-quantity'),
            padding: EdgeInsets.zero,
            title: Text(tgText('第 ${i + 1} 款发行量', 'Copies of design ${i + 1}')),
            trailing: Text(
              '${d.amount(i)}',
              style: AppTextStyle.body(c.action),
            ),
            onTap: () => _number(BadgeStudioField.supply, styleIndex: i),
          )
        else
          const SizedBox(height: 12),
        toggle(
          'badge-style-choice',
          d.choice,
          tgText('随机领取', 'Random'),
          tgText('自由选择', 'Choose a design'),
          (v) => d.choice = v,
        ),
        const SizedBox(height: 6),
        Text(
          d.choice
              ? tgText(
                  '每人可选一款，限领一枚。',
                  'Each person picks one available design.',
                )
              : tgText(
                  '每人限领一枚，按各款剩余数量随机分配。',
                  'One per person, drawn from all remaining copies.',
                ),
          style: AppTextStyle.footnote(c.textSecondary),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}
