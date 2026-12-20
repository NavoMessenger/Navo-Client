//
//  stars_reaction_sheet.dart
//
//  Channel paid (Stars) reaction sheet: amount presets + custom input,
//  balance display, reaction identity (you / anonymous / on behalf of chat)
//  and send / remove actions. Mirrors the official Stars reaction flow.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../gift/stars_balance.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import 'chat_view_model.dart';

/// Opens the Stars reaction sheet for a channel message.
Future<void> showStarsReactionSheet(
  BuildContext context, {
  required ChatViewModel vm,
  required int messageId,
  required bool alreadyChosen,
  required int totalStars,
  String? subtitle,
}) {
  return showFixedGlassSheet<void>(
    context: context,
    heightFraction: 0.68,
    builder: (_) => _StarsReactionSheet(
      vm: vm,
      messageId: messageId,
      alreadyChosen: alreadyChosen,
      totalStars: totalStars,
      subtitle: subtitle,
    ),
  );
}

class _StarsReactionSheet extends StatefulWidget {
  const _StarsReactionSheet({
    required this.vm,
    required this.messageId,
    required this.alreadyChosen,
    required this.totalStars,
    this.subtitle,
  });

  final ChatViewModel vm;
  final int messageId;
  final bool alreadyChosen;
  final int totalStars;
  final String? subtitle;

  @override
  State<_StarsReactionSheet> createState() => _StarsReactionSheetState();
}

class _StarsReactionSheetState extends State<_StarsReactionSheet> {
  static const _presets = [1, 5, 25, 50, 100];

  final _customController = TextEditingController();
  int _amount = 1;
  bool _custom = false;
  String _identity = 'regular';
  bool _sending = false;
  bool _removing = false;

  List<int> _chatSenders = const [];
  int? _selectedChatId;
  final Map<int, String> _chatTitles = {};

  int get _balance => StarsBalance.shared.starCount;
  bool get _balanceKnown => StarsBalance.shared.isKnown;
  bool get _insufficient => _balanceKnown && _amount > _balance;

  @override
  void initState() {
    super.initState();
    unawaited(StarsBalance.shared.ensureStarted());
    unawaited(_loadChatSenders());
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  Future<void> _loadChatSenders() async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getChatAvailablePaidMessageReactionSenders',
        'chat_id': widget.vm.chatId.toString(),
      });
      final ids = <int>[];
      for (final sender
          in res.objects('senders') ?? const <Map<String, dynamic>>[]) {
        if (sender.type == 'messageSenderChat') {
          final id = sender.int64('chat_id');
          if (id != null && id != 0) ids.add(id);
        }
      }
      if (!mounted) return;
      setState(() {
        _chatSenders = ids;
        _selectedChatId = ids.isNotEmpty ? ids.first : null;
      });
      for (final id in ids) {
        unawaited(_resolveChatTitle(id));
      }
    } catch (_) {}
  }

  Future<void> _resolveChatTitle(int chatId) async {
    try {
      final chat = await TelegramEntityStore.shared.getChat(chatId);
      final title = chat.str('title') ?? '';
      if (!mounted || title.isEmpty) return;
      setState(() => _chatTitles[chatId] = title);
    } catch (_) {}
  }

  void _choosePreset(int value) {
    setState(() {
      _amount = value;
      _custom = false;
      _customController.clear();
    });
  }

  void _onCustomChanged(String text) {
    final parsed = int.tryParse(text.trim());
    setState(() {
      _custom = text.trim().isNotEmpty;
      _amount = ((parsed ?? 0).clamp(1, 1 << 31)).toInt();
    });
  }

  Future<void> _send() async {
    if (_sending || _insufficient || _amount <= 0) return;
    setState(() => _sending = true);
    final error = await widget.vm.addPaidReaction(
      widget.messageId,
      _amount,
      paidType: _identity,
      chatSenderId: _identity == 'chat' ? _selectedChatId : null,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (error != null) {
      showToast(context, error);
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _remove() async {
    if (_removing) return;
    setState(() => _removing = true);
    final error = await widget.vm.removePaidReaction(widget.messageId);
    if (!mounted) return;
    setState(() => _removing = false);
    if (error != null) {
      showToast(context, error);
      return;
    }
    Navigator.of(context).pop();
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
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.t(AppStringKeys.starsReactionTitle),
                        style: AppTextStyle.title(
                          c.textPrimary,
                          weight: AppTextWeight.bold,
                        ),
                      ),
                      if ((widget.subtitle ?? '').isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          widget.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedBuilder(
                  animation: StarsBalance.shared,
                  builder: (context, _) {
                    final balance = _balance;
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: context.colors.action.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text(
                            '⭐',
                            style: TextStyle(fontSize: AppTextSize.footnote),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            StarsBalance.shared.isKnown ? '$balance' : '…',
                            style: AppTextStyle.footnote(
                              c.textPrimary,
                              weight: AppTextWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.totalStars > 0) ...[
                    Text(
                      '⭐ ${widget.totalStars}',
                      style: AppTextStyle.caption(
                        c.textTertiary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in _presets)
                        _amountChip(
                          label: '$preset',
                          selected: !_custom && _amount == preset,
                          onTap: () => _choosePreset(preset),
                        ),
                      _amountChip(
                        label: '✏️',
                        selected: _custom,
                        onTap: () => setState(() => _custom = true),
                      ),
                    ],
                  ),
                  if (_custom) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _customController,
                      keyboardType: TextInputType.number,
                      onChanged: _onCustomChanged,
                      style: AppTextStyle.body(c.textPrimary),
                      decoration: InputDecoration(
                        hintText: '1',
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
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _identityChip(
                        label: AppStrings.t(AppStringKeys.starsReactionRegular),
                        selected: _identity == 'regular',
                        onTap: () => setState(() => _identity = 'regular'),
                      ),
                      _identityChip(
                        label: AppStrings.t(
                          AppStringKeys.starsReactionAnonymous,
                        ),
                        selected: _identity == 'anonymous',
                        onTap: () => setState(() => _identity = 'anonymous'),
                      ),
                      if (_chatSenders.isNotEmpty)
                        _identityChip(
                          label: AppStrings.t(
                            AppStringKeys.starsReactionOnBehalfOf,
                          ),
                          selected: _identity == 'chat',
                          onTap: () => setState(() => _identity = 'chat'),
                        ),
                    ],
                  ),
                  if (_identity == 'chat' && _chatSenders.length > 1) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final id in _chatSenders)
                          _identityChip(
                            label: _chatTitles[id] ?? '#$id',
                            selected: _selectedChatId == id,
                            onTap: () => setState(() => _selectedChatId = id),
                          ),
                      ],
                    ),
                  ],
                  if (_insufficient) ...[
                    const SizedBox(height: 10),
                    Text(
                      AppStrings.t(AppStringKeys.starsReactionInsufficient),
                      style: AppTextStyle.caption(
                        Theme.of(context).colorScheme.error,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
            child: Row(
              children: [
                if (widget.alreadyChosen) ...[
                  Expanded(
                    child: NavoGlassButton(
                      onPressed: _removing ? null : () => unawaited(_remove()),
                      child: Text(
                        AppStrings.t(AppStringKeys.starsReactionRemove),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  flex: 2,
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: _sending || _insufficient
                        ? null
                        : () => unawaited(_send()),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Text('⭐'),
                        const SizedBox(width: 8),
                        Text(AppStrings.t(AppStringKeys.starsReactionSend)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _amountChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return _chip(label: label, selected: selected, onTap: onTap);
  }

  Widget _identityChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return _chip(label: label, selected: selected, onTap: onTap);
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
}
