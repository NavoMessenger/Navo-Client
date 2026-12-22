import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app/navo_router.dart';
import '../call/group/group_call_ui.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/overlay_frame.dart';
import '../components/photo_avatar.dart';
import '../components/viewport_visibility.dart';
import '../gift/gift_purchase_offer_card.dart';
import '../giveaway/giveaway_service.dart';
import '../giveaway/giveaway_view.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/service_message_presentation.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../tdlib/user_read_refresh.dart';
import '../theme/app_theme.dart';
import '../theme/background_store.dart';
import '../theme/td_background_preview.dart';
import 'chat_message_navigation_scope.dart';
import 'full_image_viewer.dart';
import 'link_handler.dart';
import 'message_metadata_updates.dart';
import 'message_presentation.dart';
import 'telegram_rich_text.dart';
import 'message_reaction_chip.dart';
import 'service_message_repository.dart';
import 'service_message_style.dart';

export 'service_message_style.dart';

/// A single repository for a conversation; the widget never owns a ViewModel.
class ServiceMessageScope extends InheritedWidget {
  const ServiceMessageScope({
    super.key,
    required this.repository,
    this.selfId,
    this.isChannel = false,
    required super.child,
  });
  final ServiceMessageRepository repository;
  final int? selfId;
  final bool isChannel;
  static ServiceMessageScope? of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<ServiceMessageScope>();
  @override
  bool updateShouldNotify(ServiceMessageScope old) =>
      old.repository != repository ||
      old.selfId != selfId ||
      old.isChannel != isChannel;
}

class ServiceMessageRow extends StatefulWidget {
  const ServiceMessageRow({
    super.key,
    required this.message,
    this.chatTitle = '',
    this.isChannel,
    this.onLongPress,
    this.repository,
    this.selfId,
    this.onAction,
    this.onOpenTopic,
    this.onToggleReaction,
    this.onShowReactionUsers,
  });
  final ChatMessage message;
  final String chatTitle;
  final bool? isChannel;
  final void Function(Rect?)? onLongPress;
  final ServiceMessageRepository? repository;
  final int? selfId;
  final Future<void> Function(ServiceAction)? onAction;
  final Future<void> Function(int)? onOpenTopic;
  final ValueChanged<MessageReaction>? onToggleReaction;
  final void Function(ChatMessage, MessageReaction)? onShowReactionUsers;
  @override
  State<ServiceMessageRow> createState() => _ServiceMessageRowState();
}

class _ServiceMessageRowState extends State<ServiceMessageRow> {
  final _recognizers = <TapGestureRecognizer>[];
  final _users = <int, String>{};
  StreamSubscription<TelegramEntityChange>? _entities;
  StreamSubscription<Map<String, dynamic>>? _messageUpdates;
  ServiceMessageEvent? _boundEvent;
  ServiceMessageRepository? _ownedRepository;
  ServiceTargetResult? _target;
  String _actor = '';
  int _version = 0, _clientId = 0;
  bool _started = false;
  bool _visible = false;
  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  ServiceMessageEvent get _event =>
      widget.message.serviceEvent ??
      ServiceMessageEvent(
        type: widget.message.contentType ?? 'unknown',
        actorId: widget.message.senderId ?? 0,
        actorIsChat: (widget.message.senderId ?? 0) < 0,
        fields: const {},
        userIds: const [],
      );
  ServiceMessageRepository get _repository =>
      widget.repository ??
      ServiceMessageScope.of(context)?.repository ??
      (_ownedRepository ??= _ServiceSessionPool.acquire(_clientId));
  bool _current(int v) =>
      mounted && v == _version && _clientId == TdClient.shared.requestClientId;
  @override
  void initState() {
    super.initState();
    _boundEvent = widget.message.serviceEvent;
    _clientId = TdClient.shared.requestClientId;
    _messageUpdates = TdClient.shared.subscribe().listen((update) {
      final id = eTarget;
      if (!_current(_version) ||
          id == null ||
          update['chat_id'] != (_event.targetChatId ?? widget.message.chatId))
        return;
      if (update['@type'] == 'updateDeleteMessages' &&
          (update['message_ids'] as List? ?? const []).contains(id)) {
        _repository.invalidate(
          _event.targetChatId ?? widget.message.chatId ?? 0,
          id,
        );
        _version++;
        setState(
          () =>
              _target = const ServiceTargetResult(ServiceTargetStatus.missing),
        );
      } else if (update['@type'] == 'updateMessageContent' &&
          update['message_id'] == id &&
          update['new_content'] is Map<String, dynamic>) {
        final next = TDParse.message({
          '@type': 'message',
          'id': id,
          'chat_id': update['chat_id'],
          'date': _target?.message?.date ?? 0,
          'content': update['new_content'],
        });
        if (next == null) return;
        _repository.invalidate(next.chatId!, id);
        _version++;
        setState(
          () => _target = ServiceTargetResult(ServiceTargetStatus.ready, next),
        );
      }
    });
    _entities = TelegramEntityStore.shared.changes.listen((change) {
      if (!_current(_version) || !_started || _event.isGiveaway) return;
      final e = _event;
      if (change.id == e.actorId || e.userIds.contains(change.id))
        _hydrateEntities(_version);
    });
  }

  @override
  void didUpdateWidget(ServiceMessageRow old) {
    super.didUpdateWidget(old);
    if (old.message.id != widget.message.id ||
        _boundEvent != widget.message.serviceEvent ||
        _clientId != TdClient.shared.requestClientId) {
      _version++;
      _boundEvent = widget.message.serviceEvent;
      _started = false;
      _target = null;
      _users.clear();
      _actor = '';
      if (_ownedRepository != null) _ServiceSessionPool.release(_clientId);
      _ownedRepository = null;
      _clientId = TdClient.shared.requestClientId;
    }
  }

  Future<void> _hydrateEntities(int v) async {
    final e = _event;
    Future<void> one(int id, bool chat) async {
      if (id == 0 || !_current(v)) return;
      try {
        final store = TelegramEntityStore.shared;
        if (id == e.actorId &&
            (widget.message.senderName?.isNotEmpty ?? false) &&
            store.cached(
                  chat ? TelegramEntityType.chat : TelegramEntityType.user,
                  id,
                ) ==
                null)
          return;
        final raw =
            store.cached(
              chat ? TelegramEntityType.chat : TelegramEntityType.user,
              id,
            ) ??
            await (chat ? store.getChat(id) : store.getUser(id)).timeout(
              const Duration(seconds: 2),
            );
        if (!_current(v)) return;
        final name = chat
            ? raw['title'] as String? ?? ''
            : TDParse.userName(raw);
        if (name.isEmpty) return;
        final changed = id == e.actorId && chat == e.actorIsChat
            ? _actor != name
            : _users[id] != name;
        if (changed)
          setState(() {
            if (id == e.actorId && chat == e.actorIsChat) _actor = name;
            _users[id] = name;
          });
      } catch (_) {}
    }

    await one(e.actorId, e.actorIsChat);
    // Bounded member-name batches; only visible rows start this work.
    for (var i = 0; i < e.userIds.length; i += 6) {
      if (!_current(v) || !_visible) return;
      await Future.wait(e.userIds.skip(i).take(6).map((id) => one(id, false)));
    }
  }

  Future<void> _start({bool retry = false}) async {
    if (retry && !isUserReadRefresh)
      return runUserReadRefresh(() => _start(retry: true));
    if (_started && !retry) return;
    _started = true;
    if (_event.isGiveaway) return;
    final v = _version;
    unawaited(_hydrateEntities(v));
    final e = _event, id = eTarget;
    if (id == null || id == 0) return;
    final result = await _repository.target(
      e.targetChatId ?? widget.message.chatId ?? 0,
      id,
      retry: retry,
      isRelevant: () => _current(v) && _visible,
    );
    if (_current(v))
      setState(() {
        _target = result;
        if (!_visible && result.status == ServiceTargetStatus.failed)
          _started = false;
      });
  }

  int? get eTarget => _event.targetMessageId;
  @override
  void dispose() {
    _version++;
    _entities?.cancel();
    _messageUpdates?.cancel();
    if (_ownedRepository != null) _ServiceSessionPool.release(_clientId);
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _open(ServiceAction action) async {
    if (!_current(_version)) return;
    if (widget.onAction != null) return widget.onAction!(action);
    if (action.kind == ServiceActionKind.topic && widget.onOpenTopic != null) {
      return widget.onOpenTopic!(action.id);
    }
    if (action.kind == ServiceActionKind.topic) {
      final chat = action.chatId ?? widget.message.chatId;
      if (chat != null && action.id > 0) {
        NavoRouter.openChatById(
          context,
          chatId: chat,
          title: widget.chatTitle,
          threadId: action.id,
        );
      }
      return;
    }
    if (action.kind == ServiceActionKind.user) {
      await NavoRouter.openUserProfile(
        context,
        userId: action.id,
        name: _users[action.id] ?? _actor,
      );
    } else if (action.kind == ServiceActionKind.chat) {
      await NavoRouter.openChatInfo<void>(
        context,
        chatId: action.id,
        title: _actor,
      );
    } else if (action.kind == ServiceActionKind.message ||
        action.kind == ServiceActionKind.topic) {
      final nav = ChatMessageNavigationScope.maybeOf(context);
      if (nav != null &&
          nav.chatId == (action.chatId ?? widget.message.chatId)) {
        final id = action.id;
        await nav.scrollToMessage(id);
      } else {
        final chatId = action.chatId ?? widget.message.chatId;
        if (chatId != null && action.id > 0) {
          NavoRouter.openChatById(
            context,
            chatId: chatId,
            title: widget.chatTitle,
            messageId: action.kind == ServiceActionKind.message
                ? action.id
                : null,
            threadId: action.kind == ServiceActionKind.topic ? action.id : null,
          );
        } else {
          await _details();
        }
      }
    } else {
      await _details();
    }
  }

  ServiceMessagePresentation _presentation({bool includeOptionText = true}) =>
      ServiceMessagePresentation.resolve(
        _event,
        chinese: _zh,
        includeOptionText: includeOptionText,
        chatId: widget.message.chatId ?? 0,
        isChannel:
            widget.isChannel ??
            ServiceMessageScope.of(context)?.isChannel ??
            false,
        selfId: widget.selfId ?? ServiceMessageScope.of(context)?.selfId,
        actorName: _actor.isNotEmpty ? _actor : widget.message.senderName ?? '',
        users: _users,
        fallbackActor: _event.actorIsChat ? widget.chatTitle : '',
        target: _target?.message,
      );
  Future<void> _details() async {
    if (_event.isGiveaway) {
      if (_event.type == 'messageGiveawayCreated' || !_current(_version))
        return;
      await NavoRouter.pushPage<void>(
        context,
        GiveawayView(
          message: widget.message,
          chatTitle: widget.chatTitle,
          session: GiveawaySession.capture(),
        ),
      );
      return;
    }
    await showOverlayRoute<void>(
      context: context,
      presentation: OverlayPresentation.form,
      builder: (c) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _zh ? '事件详情' : 'Event details',
              style: OverlayVisualSpec.title,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_presentation().text),
                    const SizedBox(height: 12),
                    ..._detailLines().map(Text.new),
                    ..._presentation().parts
                        .where((p) => p.action != null)
                        .map(
                          (p) => TextButton(
                            onPressed: () {
                              Navigator.pop(c);
                              unawaited(_open(p.action!));
                            },
                            child: Text(p.text),
                          ),
                        ),
                    const SizedBox(height: 12),
                    Text(
                      _zh
                          ? '此处仅展示事件记录；操作请通过聊天中相应的功能入口。'
                          : 'This is a read-only event record. Use the corresponding chat feature to perform actions.',
                    ),
                  ],
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(_zh ? '关闭' : 'Close'),
            ),
          ],
        ),
      ),
    );
  }

  String _giveawayChatName(int id) {
    if (id == widget.message.chatId && widget.chatTitle.isNotEmpty) {
      return widget.chatTitle;
    }
    return TelegramEntityStore.shared.cached(
              TelegramEntityType.chat,
              id,
            )?['title']
            as String? ??
        '$id';
  }

  List<String> _detailLines() {
    if (_event.isGiveaway) {
      return giveawayLines(_event, context.l10n, _giveawayChatName);
    }
    final f = _event.fields;
    final lines = <String>[];
    final amount = f['total_amount'], currency = f['currency'];
    if (amount is num && currency is String && currency.isNotEmpty) {
      final format = NumberFormat.simpleCurrency(name: currency);
      final major =
          amount /
          math.pow(10, currency == 'XTR' ? 0 : format.decimalDigits ?? 2);
      lines.add(currency == 'XTR' ? '$amount Stars' : format.format(major));
    }
    final labels = <String, String>{
      'paid_message_star_count': 'Stars',
      'star_count': 'Stars',
      'message_count': _zh ? '消息数' : 'Messages',
      'duration': _zh ? '时长（秒）' : 'Duration (seconds)',
      'boost_count': _zh ? '助力数' : 'Boosts',
      'winner_count': _zh ? '获奖人数' : 'Winners',
      'comment': _zh ? '说明' : 'Comment',
      'button_text': _zh ? '应用入口' : 'App button',
      'gift_title': _zh ? '礼物' : 'Gift',
      'gift_number': _zh ? '编号' : 'Number',
      'prize_description': _zh ? '奖品' : 'Prize',
      'month_count': _zh ? 'Premium 月数' : 'Premium months',
    };
    for (final entry in labels.entries) {
      if (f[entry.key] != null) lines.add('${entry.value}: ${f[entry.key]}');
    }
    final birth = f['birthdate'];
    if (birth is Map && birth['month'] != null && birth['day'] != null) {
      lines.add('${birth['year'] ?? ''} / ${birth['month']} / ${birth['day']}');
    }
    for (final key in [
      'start_date',
      'send_date',
      'subscription_until_date',
      'actual_winners_selection_date',
      'expiration_date',
    ]) {
      final n = f[key];
      if (n is int && n > 0)
        lines.add(
          DateTime.fromMillisecondsSinceEpoch(n * 1000).toLocal().toString(),
        );
    }
    return lines;
  }

  Widget? _preview(bool visible) {
    final thumbnail = _event.fields['sticker_thumbnail'];
    if (thumbnail is Map && thumbnail['file'] is Map) {
      final file = TDParse.fileRef(
        Map<String, dynamic>.from(thumbnail['file'] as Map),
      );
      if (file != null)
        return SizedBox(
          width: 96,
          height: 96,
          child: visible
              ? TDImage(photo: file, cacheWidth: 192, cacheHeight: 192)
              : const SizedBox(),
        );
    }
    final photo = _event.fields['photo'];
    if (photo is Map) {
      final data = Map<String, dynamic>.from(photo);
      final sizes =
          (data['sizes'] as List? ?? const []).whereType<Map>().toList()..sort(
            (a, b) => ((a['width'] as num? ?? 0) * (a['height'] as num? ?? 0))
                .compareTo(
                  (b['width'] as num? ?? 0) * (b['height'] as num? ?? 0),
                ),
          );
      final size =
          sizes.where((s) => (s['width'] as num? ?? 0) >= 192).firstOrNull ??
          sizes.lastOrNull;
      final file = size?['photo'];
      final ref = file is Map
          ? TDParse.fileRef(
              Map<String, dynamic>.from(file),
              miniThumb: TDParse.decodeMiniThumb(
                data['minithumbnail'] is Map
                    ? Map<String, dynamic>.from(data['minithumbnail'] as Map)
                    : null,
              ),
            )
          : TDParse.smallPhoto(data);
      if (ref != null)
        return GestureDetector(
          onTap: () {
            final full = TDParse.bigPhoto(data);
            if (full != null)
              NavoRouter.pushPage<void>(
                context,
                FullImageViewer(items: [full], startIndex: 0),
              );
          },
          child: ClipOval(
            child: SizedBox(
              width: 96,
              height: 96,
              child: visible
                  ? TDImage(photo: ref, cacheWidth: 192, cacheHeight: 192)
                  : const SizedBox(),
            ),
          ),
        );
    }
    final raw = _event.fields['background'];
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final nested = map['background'];
      final bg = TdBackground.fromJson(
        nested is Map ? Map<String, dynamic>.from(nested) : map,
      );
      if (bg != null)
        return SizedBox(
          width: 180,
          height: 120,
          child: GestureDetector(
            onTap: bg.name.isEmpty
                ? _details
                : () => openLink(
                    context,
                    'https://navo.social/bg/${Uri.encodeComponent(bg.name)}',
                  ),
            child: visible
                ? TdBackgroundPreview(background: bg, compact: true)
                : const SizedBox(),
          ),
        );
    }
    return null;
  }

  Widget _withReactions(Widget child, {required bool visible}) {
    final reactions = widget.message.reactions;
    if (reactions.isEmpty) return child;
    final toggle = widget.onToggleReaction;
    final showUsers = widget.onShowReactionUsers;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final reaction in reactions)
                MessageReactionChip(
                  reaction: reaction,
                  outgoing: widget.message.isOutgoing,
                  onBubble: false,
                  onService: true,
                  showAvatars: false,
                  active: visible,
                  onTap: toggle == null ? null : () => toggle(reaction),
                  onLongPress: showUsers == null
                      ? null
                      : () => showUsers(widget.message, reaction),
                  onSecondaryTap: showUsers != null && isDesktopPlatform
                      ? () => showUsers(widget.message, reaction)
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => MessageTypographyScope(
    child: ViewportVisibility(
      useGlobalBounds: true,
      builder: (context, visible) {
        _visible = visible;
        if (visible && !_started)
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_start());
          });
        if (_event.type == 'messageUpgradedGiftPurchaseOffer' ||
            _event.type == 'messageUpgradedGiftPurchaseOfferRejected') {
          return _withReactions(
            GiftPurchaseOfferCard(
              message: widget.message,
              event: _event,
              actor: _actor.isNotEmpty
                  ? _actor
                  : widget.message.senderName ?? widget.chatTitle,
              active: visible,
            ),
            visible: visible,
          );
        }
        final p = _event.isGiveaway
            ? ServiceMessagePresentation([
                ServiceTextPart(giveawayTitle(_event, context.l10n)),
              ], card: true)
            : _presentation(
                includeOptionText: widget.message.richBlocks.isEmpty,
              );
        for (final r in _recognizers) {
          r.dispose();
        }
        _recognizers.clear();
        final parts = <InlineSpan>[];
        for (final part in p.parts) {
          TapGestureRecognizer? tap;
          if (part.action != null) {
            tap = TapGestureRecognizer()
              ..onTap = () => unawaited(_open(part.action!));
            _recognizers.add(tap);
          }
          parts.add(
            TextSpan(
              text: part.text,
              recognizer: tap,
              style: TextStyle(
                fontWeight: part.action == null
                    ? FontWeight.w500
                    : FontWeight.w600,
              ),
            ),
          );
        }
        final foreground = serviceMessageForegroundColor(context);
        final span = TextSpan(
          style: TextStyle(
            fontFamily: DefaultTextStyle.of(context).style.fontFamily,
            fontFamilyFallback: const ['Apple Color Emoji', 'Noto Color Emoji'],
            fontSize: AppTextSize.callout,
            height: 1.25,
            color: foreground,
          ),
          children: parts,
        );
        final background = serviceMessageBackgroundColor(context);
        Widget label = LayoutBuilder(
          builder: (context, c) {
            final painter = TextPainter(
              text: span,
              textDirection: Directionality.of(context),
              textAlign: TextAlign.center,
              textScaler: MediaQuery.textScalerOf(context),
            )..layout(maxWidth: (c.maxWidth - 20).clamp(1, double.infinity));
            final lines = painter
                .computeLineMetrics()
                .map(
                  (l) => Rect.fromLTWH(
                    l.left + 10,
                    l.baseline - l.ascent + 4,
                    l.width,
                    l.height,
                  ),
                )
                .toList();
            final width = painter.width + 20;
            painter.dispose();
            return SizedBox(
              width: width,
              child: CustomPaint(
                painter: p.card ? null : _ServiceBackground(lines, background),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  child: RichText(
                    text: span,
                    textAlign: TextAlign.center,
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                  ),
                ),
              ),
            );
          },
        );
        if (widget.message.isService && widget.message.richBlocks.isNotEmpty) {
          label = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              label,
              for (final field in widget.message.richBlocks)
                Container(
                  margin: const EdgeInsets.only(top: 2),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: background,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                  ),
                  child: TelegramRichText(
                    text: field.text,
                    entities: field.entities,
                    chatId: widget.message.chatId,
                    animationsActive: visible,
                    style: AppTextStyle.callout(foreground),
                    linkColor: foreground,
                  ),
                ),
            ],
          );
        }
        final giveawayPost = _event.type == 'messageGiveaway';
        if (p.card)
          label = Container(
            constraints: giveawayPost
                ? const BoxConstraints(maxWidth: 356)
                : null,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (giveawayPost)
                  _GiveawayPost(
                    event: _event,
                    name: _giveawayChatName,
                    preview: _preview(visible),
                    onOpen: _details,
                  )
                else ...[
                  label,
                  if (_preview(visible) case final preview?)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: preview,
                    ),
                  ..._detailLines().map(
                    (s) => Text(
                      s,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: foreground,
                        fontSize: AppTextSize.callout,
                      ),
                    ),
                  ),
                  if (_event.type != 'messageGiveawayCreated')
                    TextButton(
                      onPressed: _details,
                      child: Text(
                        _event.isGiveaway
                            ? context.l10n.t(AppStringKeys.giveawayDetails)
                            : _zh
                            ? '查看详情'
                            : 'View details',
                        style: TextStyle(color: foreground),
                      ),
                    ),
                ],
                if (ServiceMessageEvent.normalCardTypes.contains(_event.type))
                  MessageMetadataRegion(
                    message: widget.message,
                    updates: MessageMetadataScope.of(context),
                    builder: (m) => MessageMeta(
                      message: MessageMetaSnapshot.fromMessage(m),
                      outgoing: m.isOutgoing,
                      color: foreground,
                      isChannel: widget.isChannel ?? false,
                      isRead:
                          MessageMetadataScope.of(context)?.isRead(m) ?? false,
                    ),
                  ),
              ],
            ),
          );
        if (_target?.status == ServiceTargetStatus.failed)
          label = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              label,
              TextButton(
                onPressed: () => _start(retry: true),
                child: Text(
                  _zh ? '摘要暂未载入 · 重试' : 'Preview unavailable · Retry',
                ),
              ),
            ],
          );
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _withReactions(
                GestureDetector(
                  onTap:
                      _event.isGiveaway &&
                          _event.type != 'messageGiveawayCreated'
                      ? _details
                      : const {
                          'messageVideoChatStarted',
                          'messageVideoChatScheduled',
                          'messageInviteVideoChatParticipants',
                        }.contains(_event.type)
                      ? () {
                          final id = widget.message.chatId;
                          if (id != null) unawaited(openGroupCall(context, id));
                        }
                      : null,
                  onLongPress: widget.onLongPress == null
                      ? null
                      : () => widget.onLongPress!(null),
                  onSecondaryTapDown: widget.onLongPress == null
                      ? null
                      : (d) => widget.onLongPress!(
                          Rect.fromLTWH(
                            d.globalPosition.dx,
                            d.globalPosition.dy,
                            0,
                            0,
                          ),
                        ),
                  child: Focus(
                    onKeyEvent: (_, event) {
                      if (event is KeyDownEvent &&
                          event.logicalKey == LogicalKeyboardKey.enter) {
                        unawaited(_details());
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: label,
                  ),
                ),
                visible: visible,
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Rendering a post uses only its payload and cached titles. Membership and
/// eligibility are checked on the detail page after an explicit action.
class _GiveawayPost extends StatelessWidget {
  const _GiveawayPost({
    required this.event,
    required this.name,
    required this.preview,
    required this.onOpen,
  });

  final ServiceMessageEvent event;
  final String Function(int) name;
  final Widget? preview;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = context.colors;
    final prizes = giveawayPrizeLines(event, l);
    final rules = giveawayRuleLines(event, l, name, compact: true);
    return DefaultTextStyle(
      textAlign: TextAlign.center,
      style: DefaultTextStyle.of(context).style.copyWith(
        color: serviceMessageForegroundColor(context),
        fontSize: AppTextSize.callout,
        height: 1.4,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(
              giveawayTitle(event, l),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
          preview ??
              ExcludeSemantics(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircleAvatar(
                      radius: 29,
                      backgroundColor: colors.action.withValues(alpha: .12),
                      child: Icon(
                        Icons.redeem_rounded,
                        color: colors.action,
                        size: 36,
                      ),
                    ),
                    PositionedDirectional(
                      end: 0,
                      top: 0,
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: colors.warning,
                      ),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: 8),
          for (final (i, line) in prizes.indexed)
            Text(
              line,
              style: TextStyle(
                fontSize: i == 0 ? AppTextSize.sectionTitle : AppTextSize.body,
                fontWeight: i == 0 ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          Divider(color: colors.divider, height: 22),
          for (final line in rules)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Text(line),
            ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final action = l.t(AppStringKeys.giveawayCheck);
              final style = DefaultTextStyle.of(
                context,
              ).style.copyWith(fontWeight: AppTextWeight.semibold);
              final painter = TextPainter(
                text: TextSpan(text: action, style: style),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
              )..layout(maxWidth: math.max(1, constraints.maxWidth - 32));
              final height = math.max(44.0, painter.height + 16);
              painter.dispose();
              return NavoGlassButton(
                width: constraints.maxWidth,
                height: height,
                borderRadius: AppRadius.pill,
                prominent: true,
                label: action,
                onPressed: onOpen,
                child: Text(action, textAlign: TextAlign.center),
              );
            },
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// Fallback for comment lists without a conversation scope. Reference counted:
/// one bounded target queue per native client, released with its last row.
abstract final class _ServiceSessionPool {
  static final _entries = <int, (ServiceMessageRepository, int)>{};
  static ServiceMessageRepository acquire(int clientId) {
    final existing = _entries[clientId];
    if (existing != null) {
      _entries[clientId] = (existing.$1, existing.$2 + 1);
      return existing.$1;
    }
    final repository = ServiceMessageRepository(
      query: (r, t) => TdClient.shared.queryTo(r, clientId, timeout: t),
      lookup: (_, __) => null,
    );
    _entries[clientId] = (repository, 1);
    return repository;
  }

  static void release(int clientId) {
    final entry = _entries[clientId];
    if (entry == null) return;
    if (entry.$2 == 1) {
      _entries.remove(clientId);
      entry.$1.dispose();
    } else {
      _entries[clientId] = (entry.$1, entry.$2 - 1);
    }
  }
}

class _ServiceBackground extends CustomPainter {
  const _ServiceBackground(this.lines, this.color);
  final List<Rect> lines;
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    var path = Path();
    for (final line in lines) {
      final r = Rect.fromLTRB(
        line.left - 7,
        line.top - 2,
        line.right + 7,
        line.bottom + 2,
      );
      path = Path.combine(
        PathOperation.union,
        path,
        Path()..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(7))),
      );
    }
    c.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_ServiceBackground old) =>
      old.color != color || old.lines != lines;
}
