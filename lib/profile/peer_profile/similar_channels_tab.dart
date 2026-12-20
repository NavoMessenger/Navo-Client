import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/navo_router.dart';
import '../../components/entity_name_line.dart';
import '../../components/desktop.dart';
import '../../components/photo_avatar.dart';
import '../../l10n/app_localizations.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../tdlib/telegram_entity_store.dart';
import '../../theme/app_theme.dart';

@immutable
class SimilarChannelTileModel {
  const SimilarChannelTileModel({
    required this.chatId,
    required this.title,
    required this.supergroupId,
    this.photo,
    this.subscriberCount,
    this.isVerified = false,
    this.isScam = false,
    this.isFake = false,
    this.brandEmojiId = 0,
    this.isJoined = false,
  });

  factory SimilarChannelTileModel.fromTd(
    Map<String, dynamic> chat,
    Map<String, dynamic>? group,
  ) {
    final id = chat.int64('id') ?? 0;
    final title = chat.str('title')?.trim() ?? '';
    if (id == 0 || title.isEmpty) throw const FormatException('Invalid chat');
    final badges = TDParse.verificationBadges(group ?? const {});
    final status = group?.obj('status');
    final count = group?.integer('member_count');
    return SimilarChannelTileModel(
      chatId: id,
      title: title,
      supergroupId: chat.obj('type')?.int64('supergroup_id') ?? 0,
      photo: TDParse.smallPhoto(chat.obj('photo')),
      // TDLib uses zero when the count is unknown.
      subscriberCount: count != null && count > 0 ? count : null,
      isVerified: badges.verified,
      isScam: badges.scam,
      isFake: badges.fake,
      brandEmojiId: badges.brandEmojiId,
      isJoined: switch (status?.type) {
        'chatMemberStatusMember' || 'chatMemberStatusAdministrator' => true,
        'chatMemberStatusCreator' ||
        'chatMemberStatusRestricted' => status?.boolean('is_member') ?? false,
        _ => false,
      },
    );
  }

  final int chatId;
  final String title;
  final int supergroupId;
  final TdFileRef? photo;
  final int? subscriberCount;
  final bool isVerified;
  final bool isScam;
  final bool isFake;
  final int brandEmojiId;
  final bool isJoined;
}

/// Page-owned loader. Dependencies are injectable to exercise real ordering,
/// partial failure and cancellation without a running TDLib account.
class SimilarChannelsController extends ChangeNotifier {
  SimilarChannelsController({
    required this.loadIds,
    required this.loadChat,
    required this.loadGroup,
    required this.isCurrent,
  });

  final Future<List<int>> Function() loadIds;
  final Future<Map<String, dynamic>> Function(int) loadChat;
  final Future<Map<String, dynamic>> Function(int) loadGroup;
  final bool Function() isCurrent;
  final Map<int, ValueNotifier<SimilarChannelTileModel>> rows = {};
  final Set<int> _failedIds = {};
  List<int> _ids = const [];
  bool loading = false;
  bool failed = false;
  bool _hasIds = false;
  bool _disposed = false;
  int _generation = 0;

  List<int> get visibleIds => _ids.where(rows.containsKey).toList();
  bool get hasFailures => failed || _failedIds.isNotEmpty;
  bool _current(int generation) =>
      !_disposed && generation == _generation && isCurrent();

  Future<void> load() async {
    if (_disposed || loading || !isCurrent()) return;
    final generation = ++_generation;
    loading = true;
    failed = false;
    notifyListeners();
    try {
      if (!_hasIds) {
        final ids = await loadIds();
        if (!_current(generation)) return;
        _ids = ids.where((id) => id != 0).toSet().toList();
        _hasIds = true;
      }
      final pending = _ids
          .where((id) => !rows.containsKey(id) || _failedIds.contains(id))
          .toList();
      var cursor = 0;
      Future<void> worker() async {
        while (_current(generation) && cursor < pending.length) {
          final id = pending[cursor++];
          try {
            final chat = await loadChat(id);
            if (!_current(generation)) return;
            final shell = SimilarChannelTileModel.fromTd(chat, null);
            if (shell.chatId != id) throw const FormatException('Wrong chat');
            final existed = rows.containsKey(id);
            if (!existed) {
              rows[id] = ValueNotifier(shell);
              notifyListeners();
            }
            final group = shell.supergroupId == 0
                ? null
                : await loadGroup(shell.supergroupId);
            if (!_current(generation)) return;
            rows[id]!.value = SimilarChannelTileModel.fromTd(chat, group);
            _failedIds.remove(id);
          } catch (_) {
            if (!_current(generation)) return;
            _failedIds.add(id);
          }
        }
      }

      await Future.wait(
        List.generate(pending.length.clamp(0, 6), (_) => worker()),
      );
    } catch (_) {
      if (_current(generation)) failed = true;
    } finally {
      if (_current(generation)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void update(Map<String, dynamic> chat, Map<String, dynamic>? group) {
    if (_disposed || !isCurrent()) return;
    final id = chat.int64('id');
    final row = rows[id];
    if (row == null) return;
    try {
      row.value = SimilarChannelTileModel.fromTd(chat, group);
    } on FormatException {
      // Keep the last valid row when receiving an incomplete entity update.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    for (final row in rows.values) {
      row.dispose();
    }
    super.dispose();
  }
}

class SimilarChannelsTab extends StatefulWidget {
  const SimilarChannelsTab({super.key, required this.chatId, this.controller});

  final int chatId;
  @visibleForTesting
  final SimilarChannelsController? controller;

  @override
  State<SimilarChannelsTab> createState() => _SimilarChannelsTabState();
}

class _SimilarChannelsTabState extends State<SimilarChannelsTab> {
  late SimilarChannelsController _controller;
  StreamSubscription<TelegramEntityChange>? _entities;
  StreamSubscription<Map<String, dynamic>>? _updates;
  late int _slot;
  int? _clientId;
  final _store = TelegramEntityStore.shared;

  bool get _isCurrent =>
      mounted &&
      TdClient.shared.activeSlot == _slot &&
      TdClient.shared.clientId(_slot) == _clientId;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _slot = TdClient.shared.activeSlot;
    _clientId = TdClient.shared.clientId(_slot);
    _controller =
        widget.controller ??
        SimilarChannelsController(
          loadIds: () async {
            if (_clientId == null) throw StateError('Account unavailable');
            final result = await TdClient.shared.queryTo({
              '@type': 'getChatSimilarChats',
              'chat_id': widget.chatId,
            }, _clientId!);
            return result.int64Array('chat_ids') ?? const [];
          },
          loadChat: _store.getChat,
          loadGroup: (id) async {
            final group = await _store.getSupergroup(id);
            if (!_isCurrent) return group;
            return {
              ...group,
              if (_store.memberCount(TelegramEntityType.supergroup, id)
                  case final int count)
                'member_count': count,
            };
          },
          isCurrent: () => _isCurrent,
        );
    if (widget.controller == null) {
      _entities = _store.changes.listen(_entityChanged);
      _updates = TdClient.shared.subscribe().listen(_chatChanged);
    }
    unawaited(_controller.load());
  }

  @override
  void didUpdateWidget(SimilarChannelsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chatId == widget.chatId &&
        oldWidget.controller == widget.controller) {
      return;
    }
    _entities?.cancel();
    _updates?.cancel();
    if (oldWidget.controller == null) _controller.dispose();
    _start();
  }

  void _entityChanged(TelegramEntityChange change) {
    if (!_isCurrent || change.accountSlot != _slot) return;
    for (final row in _controller.rows.values) {
      final model = row.value;
      if ((change.type == TelegramEntityType.chat &&
              change.id == model.chatId) ||
          ((change.type == TelegramEntityType.supergroup ||
                  change.type == TelegramEntityType.supergroupFullInfo) &&
              change.id == model.supergroupId)) {
        final chat = _store.cached(TelegramEntityType.chat, model.chatId);
        if (chat != null) {
          _controller.update(chat, {
            ...?_store.cached(
              TelegramEntityType.supergroup,
              model.supergroupId,
            ),
            if (_store.memberCount(
                  TelegramEntityType.supergroup,
                  model.supergroupId,
                )
                case final int count)
              'member_count': count,
          });
        }
      }
    }
  }

  void _chatChanged(Map<String, dynamic> update) {
    if (!_isCurrent) return;
    final id = update.int64('chat_id');
    if (id == null || !_controller.rows.containsKey(id)) return;
    final field = switch (update.type) {
      'updateChatTitle' => 'title',
      'updateChatPhoto' => 'photo',
      _ => null,
    };
    if (field == null) return;
    final previous = _store.cached(TelegramEntityType.chat, id);
    if (previous != null) {
      _store.put(TelegramEntityType.chat, id, {
        ...previous,
        field: update[field],
      });
    }
  }

  @override
  void dispose() {
    _entities?.cancel();
    _updates?.cancel();
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (context, _) {
      final ids = _controller.visibleIds;
      final retry = TextButton(
        onPressed: _controller.loading ? null : _controller.load,
        child: Text(AppStrings.t(AppStringKeys.resourceCatalogRetry)),
      );
      if (ids.isEmpty) {
        return Center(
          child: _controller.loading
              ? const CircularProgressIndicator.adaptive()
              : _controller.hasFailures
              ? retry
              : Text(AppStrings.t(AppStringKeys.sharedMediaEmpty)),
        );
      }
      return Material(
        color: context.colors.card.withAlpha(255),
        child: ListView.separated(
          key: PageStorageKey('similar-channels-${widget.chatId}'),
          primary: true,
          padding: const EdgeInsets.only(bottom: 32),
          itemCount: ids.length + (_controller.hasFailures ? 1 : 0),
          separatorBuilder: (_, _) =>
              Divider(height: 1, indent: 80, color: context.colors.divider),
          itemBuilder: (context, index) {
            if (index == ids.length) return Center(child: retry);
            return ValueListenableBuilder<SimilarChannelTileModel>(
              key: ValueKey(ids[index]),
              valueListenable: _controller.rows[ids[index]]!,
              builder: (context, channel, _) => ListTile(
                shape: DesktopRowStyle.shape,
                minTileHeight: 64,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                leading: PhotoAvatar(
                  title: channel.title,
                  photo: channel.photo,
                  size: 48,
                ),
                title: EntityNameLine(
                  name: channel.title,
                  isVerified: channel.isVerified,
                  isScam: channel.isScam,
                  isFake: channel.isFake,
                  brandEmojiId: channel.brandEmojiId,
                ),
                subtitle: channel.subscriberCount == null
                    ? null
                    : Text(
                        AppStrings.t(AppStringKeys.chatInfoSubscriberCount, {
                          'value1': channel.subscriberCount,
                        }),
                        style: TextStyle(
                          color: context.colors.textSecondary,
                          fontSize: AppTextSize.callout,
                        ),
                      ),
                onTap: () => NavoRouter.openChatById(
                  context,
                  chatId: channel.chatId,
                  title: channel.title,
                ),
              ),
            );
          },
        ),
      );
    },
  );
}
