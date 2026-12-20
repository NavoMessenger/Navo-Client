//
//  channel_reactions_view.dart
//
//  Official-style channel reaction settings: All / Selected / Off, with a
//  selectable emoji grid for Selected (setChatAvailableReactions).
//
//  Only TDLib "active" emoji reactions may be set — inactive ones return
//  "Invalid reactions specified".
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../components/navo_feedback.dart';
import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'available_reactions.dart';
import 'package:navo/components/navo_glass_components.dart';

enum _ReactionsMode { all, some, none }

class ChannelReactionsView extends StatefulWidget {
  const ChannelReactionsView({super.key, required this.chatId});

  final int chatId;

  @override
  State<ChannelReactionsView> createState() => _ChannelReactionsViewState();
}

class _ChannelReactionsViewState extends State<ChannelReactionsView> {
  final _client = TdClient.shared;

  bool _loading = true;
  bool _saving = false;
  _ReactionsMode _mode = _ReactionsMode.all;
  int _maxReactionCount = 11;
  List<String> _catalog = const [];
  final Set<String> _selected = {};
  StreamSubscription<Map<String, dynamic>>? _updatesSub;

  @override
  void initState() {
    super.initState();
    _updatesSub = _client.subscribe().listen(_onUpdate);
    _load();
  }

  @override
  void dispose() {
    _updatesSub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateActiveEmojiReactions') return;
    final emojis = _client.activeEmojiReactions;
    if (emojis.isEmpty || !mounted) return;
    setState(() {
      _applyCatalog(emojis);
      if (_mode == _ReactionsMode.all) {
        _selected
          ..clear()
          ..addAll(_catalog);
      } else {
        _reselectCanonical();
      }
    });
  }

  void _applyCatalog(List<String> emojis) {
    _catalog = List.of(emojis);
  }

  void _reselectCanonical() {
    if (_catalog.isEmpty) return;
    final next = <String>{};
    for (final emoji in _selected) {
      final canonical = canonicalActiveEmoji(emoji, _catalog);
      if (canonical != null) next.add(canonical);
    }
    _selected
      ..clear()
      ..addAll(next);
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final active = await loadActiveEmojiReactions();
      debugPrint(
        '[ChannelReactions] active emojis=${active.length} '
        'cached=${_client.activeEmojiReactions.length}',
      );
      if (active.isNotEmpty) {
        _applyCatalog(active);
      }
      await _loadCurrent();
      _reselectCanonical();
    } catch (error) {
      debugPrint('[ChannelReactions] load failed: $error');
      _mode = _ReactionsMode.all;
      if (_catalog.isNotEmpty) {
        _selected
          ..clear()
          ..addAll(_catalog);
      }
      if (mounted) {
        showToast(context, AppStringKeys.channelManagementReactionsLoadFailed);
      }
    }
    if (_mode == _ReactionsMode.all && _catalog.isNotEmpty) {
      _selected
        ..clear()
        ..addAll(_catalog);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadCurrent() async {
    // There is no getChatAvailableReactions in TDLib — read from getChat.
    final chat = await _client.query({
      '@type': 'getChat',
      'chat_id': widget.chatId,
    });
    final available = chat.obj('available_reactions');
    if (available == null) return;
    _applyAvailable(available);
  }

  void _applyAvailable(Map<String, dynamic> res) {
    _maxReactionCount = (res.integer('max_reaction_count') ?? 11).clamp(1, 11);
    // Use str('@type') — a local named `type` shadows the TdJson `.type` getter
    // and throws NoSuchMethodError on Map at runtime.
    switch (res.str('@type')) {
      case 'chatAvailableReactionsAll':
        _mode = _ReactionsMode.all;
        _selected
          ..clear()
          ..addAll(_catalog);
      case 'chatAvailableReactionsSome':
        final emojis = <String>[];
        for (final reaction
            in res.objects('reactions') ?? const <Map<String, dynamic>>[]) {
          final typeMap = reaction.str('@type') == 'reactionTypeEmoji'
              ? reaction
              : reaction.obj('type');
          if (typeMap?.str('@type') != 'reactionTypeEmoji') continue;
          final emoji = typeMap?.str('emoji') ?? reaction.str('emoji');
          if (emoji != null && emoji.isNotEmpty) emojis.add(emoji);
        }
        if (emojis.isEmpty) {
          _mode = _ReactionsMode.none;
          _selected.clear();
        } else {
          // Channels store "All" as Some(all active). Treat a full match as All.
          if (_catalog.isNotEmpty &&
              emojis.length >= _catalog.length &&
              _catalog.every(
                (e) => emojis.any((x) => canonicalActiveEmoji(x, [e]) != null),
              )) {
            _mode = _ReactionsMode.all;
            _selected
              ..clear()
              ..addAll(_catalog);
          } else {
            _mode = _ReactionsMode.some;
            _selected
              ..clear()
              ..addAll(emojis);
            if (_catalog.isEmpty) {
              _applyCatalog(emojis);
            }
          }
        }
      default:
        _mode = _ReactionsMode.none;
        _selected.clear();
    }
  }

  List<String> _canonicalSelection(List<String> active) {
    final chosen = <String>[];
    final seen = <String>{};
    for (final emoji in _selected) {
      final canonical = canonicalActiveEmoji(emoji, active);
      if (canonical == null || !seen.add(canonical)) continue;
      chosen.add(canonical);
    }
    return chosen;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_mode == _ReactionsMode.some && _selected.isEmpty) {
      showToast(context, AppStringKeys.channelManagementReactionsPickOne);
      return;
    }
    setState(() => _saving = true);
    try {
      final active = await loadActiveEmojiReactions();
      debugPrint(
        '[ChannelReactions] save mode=$_mode selected=${_selected.length} '
        'active=${active.length} max=$_maxReactionCount',
      );

      final Map<String, dynamic> available;
      switch (_mode) {
        case _ReactionsMode.all:
          // Channels persist All as Some(all active). Sending the explicit
          // active list is more reliable than chatAvailableReactionsAll.
          if (active.isNotEmpty) {
            available = {
              '@type': 'chatAvailableReactionsSome',
              'reactions': [
                for (final emoji in active)
                  {'@type': 'reactionTypeEmoji', 'emoji': emoji},
              ],
              'max_reaction_count': _maxReactionCount,
            };
          } else {
            available = {
              '@type': 'chatAvailableReactionsAll',
              'max_reaction_count': _maxReactionCount,
            };
          }
        case _ReactionsMode.none:
          available = {
            '@type': 'chatAvailableReactionsSome',
            'reactions': <dynamic>[],
            'max_reaction_count': _maxReactionCount,
          };
        case _ReactionsMode.some:
          if (active.isEmpty) {
            throw TdError({
              'code': 400,
              'message': 'Active emoji reactions are not loaded yet',
            });
          }
          final chosen = _canonicalSelection(active);
          if (chosen.isEmpty) {
            if (mounted) {
              showToast(
                context,
                AppStringKeys.channelManagementReactionsPickOne,
              );
            }
            return;
          }
          debugPrint(
            '[ChannelReactions] saving ${chosen.length} reactions: '
            '${chosen.take(12).join(" ")}',
          );
          available = {
            '@type': 'chatAvailableReactionsSome',
            'reactions': [
              for (final emoji in chosen)
                {'@type': 'reactionTypeEmoji', 'emoji': emoji},
            ],
            'max_reaction_count': _maxReactionCount,
          };
      }

      await _client.query({
        '@type': 'setChatAvailableReactions',
        'chat_id': widget.chatId,
        'available_reactions': available,
      });
      if (!mounted) return;
      Navigator.of(context).pop(_mode.name);
    } catch (error) {
      final message = error is TdError ? error.message : '$error';
      debugPrint('[ChannelReactions] save failed: $message');
      if (mounted) {
        showToast(
          context,
          message.trim().isEmpty
              ? AppStringKeys.groupManagementSetFailed
              : message,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _setMode(_ReactionsMode mode) {
    setState(() {
      _mode = mode;
      if (mode == _ReactionsMode.all) {
        _selected
          ..clear()
          ..addAll(_catalog);
      } else if (mode == _ReactionsMode.none) {
        _selected.clear();
      } else if (_selected.isEmpty) {
        _selected.addAll(_catalog.take(7));
      } else {
        _reselectCanonical();
      }
    });
  }

  /// 主开关：关闭 = 无回应；开启 = 恢复全部（可再选部分）。
  void _toggleEnabled(bool on) {
    if (on) {
      if (_mode == _ReactionsMode.none) _setMode(_ReactionsMode.all);
    } else {
      _setMode(_ReactionsMode.none);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.channelManagementReactions),
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _saving || _loading ? null : _save,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: _saving
                      ? const CupertinoActivityIndicator(radius: 8)
                      : Text(
                          AppStrings.t(AppStringKeys.chatAdminsSave),
                          style: AppTextStyle.body(
                            c.linkBlue,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: NavoBusyIndicator())
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
                      children: [
                        // 官方同款主开关：关闭 = 无回应；开启后再选全部/部分。
                        SettingsCard.rows(
                          children: [
                            SettingsRow(
                              title: AppStringKeys.channelManagementReactions,
                              showChevron: false,
                              trailing: NavoGlassSwitch(
                                value: _mode != _ReactionsMode.none,
                                onChanged: _toggleEnabled,
                              ),
                            ),
                          ],
                        ),
                        if (_mode == _ReactionsMode.none) ...[
                          const SizedBox(height: 18),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                            child: Text(
                              AppStrings.t(
                                AppStringKeys
                                    .channelManagementReactionsNoneHint,
                              ),
                              style: AppTextStyle.footnote(c.textTertiary),
                            ),
                          ),
                        ] else ...[
                          const SizedBox(height: 18),
                          SettingsCard(
                            children: [
                              _modeTile(
                                _ReactionsMode.all,
                                AppStrings.t(
                                  AppStringKeys.channelManagementReactionsAll,
                                ),
                                AppStrings.t(
                                  AppStringKeys
                                      .channelManagementReactionsAllHint,
                                ),
                              ),
                              const InsetDivider(leadingInset: 14),
                              _modeTile(
                                _ReactionsMode.some,
                                AppStrings.t(
                                  AppStringKeys.channelManagementReactionsSome,
                                ),
                                AppStrings.t(
                                  AppStringKeys
                                      .channelManagementReactionsSomeHint,
                                ),
                              ),
                            ],
                          ),
                          if (_mode == _ReactionsMode.some) ...[
                            const SizedBox(height: 18),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys
                                      .channelManagementReactionsChoose,
                                ),
                                style: AppTextStyle.footnote(c.textTertiary),
                              ),
                            ),
                            SettingsCard(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    10,
                                    10,
                                    12,
                                  ),
                                  child: _catalog.isEmpty
                                      ? Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Text(
                                            AppStrings.t(
                                              AppStringKeys
                                                  .channelManagementReactionsLoadFailed,
                                            ),
                                            style: AppTextStyle.footnote(
                                              c.textTertiary,
                                            ),
                                          ),
                                        )
                                      : Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            for (final emoji in _catalog)
                                              _EmojiToggle(
                                                emoji: emoji,
                                                selected: _selected.contains(
                                                  emoji,
                                                ),
                                                onTap: () {
                                                  setState(() {
                                                    if (_selected.contains(
                                                      emoji,
                                                    )) {
                                                      _selected.remove(emoji);
                                                    } else {
                                                      _selected.add(emoji);
                                                    }
                                                  });
                                                },
                                              ),
                                          ],
                                        ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeTile(_ReactionsMode mode, String title, String subtitle) {
    final c = context.colors;
    final selected = _mode == mode;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _setMode(mode),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyle.body(c.textPrimary)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: AppTextStyle.caption(c.textTertiary)),
                ],
              ),
            ),
            Icon(
              selected
                  ? CupertinoIcons.check_mark_circled_solid
                  : CupertinoIcons.circle,
              size: 22,
              color: selected ? c.linkBlue : c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmojiToggle extends StatelessWidget {
  const _EmojiToggle({
    required this.emoji,
    required this.selected,
    required this.onTap,
  });

  final String emoji;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 120),
        ),
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected
              ? context.colors.action.withValues(alpha: 0.16)
              : c.searchFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: Border.all(
            color: selected ? context.colors.action : c.divider,
            width: selected ? 1.4 : 0.8,
          ),
        ),
        child: Text(
          emoji,
          style: const TextStyle(fontSize: AppTextSize.largeDisplay),
        ),
      ),
    );
  }
}
