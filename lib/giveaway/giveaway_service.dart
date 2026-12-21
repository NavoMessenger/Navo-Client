import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

String giveawayCountry(AppLocalizations l, String code) {
  final key = 'country$code';
  final name = l.t(key);
  return name == key ? code : '$name ($code)';
}

String giveawayDate(int unix) => DateFormat(
  'yyyy-MM-dd HH:mm',
).format(DateTime.fromMillisecondsSinceEpoch(unix * 1000));

typedef GiveawayQuery = Future<TdObject> Function(TdObject request);

/// Every read and mutation is pinned, including after a picker or checkout.
class GiveawaySession {
  GiveawaySession(this.clientId, this.current, this._query);

  factory GiveawaySession.capture([TdClient? instance]) {
    final client = instance ?? TdClient.shared;
    final id = client.requestClientId, slot = client.activeSlot;
    return GiveawaySession(
      id,
      () => client.isClientActiveForSlot(slot, id),
      (r) => client.queryTo(
        r,
        id,
        refresh: true,
        timeout: const Duration(seconds: 20),
      ),
    );
  }

  final int clientId;
  final bool Function() current;
  final GiveawayQuery _query;
  bool canOpen(int? expectedClientId) =>
      current() && (expectedClientId == null || expectedClientId == clientId);

  Future<TdObject> ask(TdObject request) async {
    if (!current()) throw StateError('Inactive account');
    final result = await _query(request);
    if (!current()) throw StateError('Inactive account');
    if (result.type == 'error') throw TdError(result);
    return result;
  }

  Future<int> me() async {
    final id = (await ask({'@type': 'getMe'})).int64('id') ?? 0;
    if (id <= 0) throw StateError('Missing account');
    return id;
  }

  Future<GiveawayChat> chat(int id, {int? adminId}) async {
    final chat = await ask({'@type': 'getChat', 'chat_id': id});
    final type = chat.obj('type');
    if (chat.int64('id') != id ||
        type?.type != 'chatTypeSupergroup' ||
        type?.boolean('is_channel') == null) {
      throw const GiveawayPermissionError();
    }
    final groupId = type!.int64('supergroup_id');
    final group = await ask({
      '@type': 'getSupergroup',
      'supergroup_id': groupId,
    });
    if (groupId == null ||
        groupId <= 0 ||
        group.int64('id') != groupId ||
        group.boolean('is_direct_messages_group') == true) {
      throw const GiveawayPermissionError();
    }
    final channel = type.boolean('is_channel') == true;
    TdObject? status = group.obj('status');
    if (adminId != null) {
      final member = await ask({
        '@type': 'getChatMember',
        'chat_id': id,
        'member_id': {'@type': 'messageSenderUser', 'user_id': adminId},
      });
      status = member.obj('status');
      if (member.obj('member_id')?.int64('user_id') != adminId ||
          !canManageGiveaway(channel, status)) {
        throw const GiveawayPermissionError();
      }
    }
    return GiveawayChat(
      id,
      chat.str('title') ?? '$id',
      status?.type == 'chatMemberStatusLeft',
      status?.type == 'chatMemberStatusMember' ||
          status?.type == 'chatMemberStatusAdministrator' ||
          status?.boolean('is_member') == true,
      group.boolean('join_by_request') == true,
    );
  }

  Future<bool> join(int id) async {
    try {
      final reply = await ask({'@type': 'joinChat', 'chat_id': id});
      if (reply.type != 'ok') throw StateError('Join failed');
      return true;
    } on TdError catch (e) {
      if (e.message == 'INVITE_REQUEST_SENT') return false;
      rethrow;
    }
  }

  /// Never send a service message ID or a forwarded copy's ID to getGiveawayInfo.
  Future<GiveawayResult> inspect(ChatMessage message) async {
    final event = message.serviceEvent!;
    final host =
        event.targetChatId ??
        (event.type == 'messageGiveawayCompleted' ? message.chatId : null);
    if (host == null ||
        host >= 0 ||
        !event.isGiveaway ||
        event.type == 'messageGiveawayCreated') {
      throw const GiveawayUnavailable();
    }
    final post = ServiceMessageEvent.normalCardTypes.contains(event.type);
    final direct =
        post &&
        message.chatId == host &&
        message.forwardFromChatId == null &&
        message.forwardFromUserId == null &&
        message.forwardOrigin == null;
    final forwarded =
        post &&
        message.forwardFromChatId == host &&
        (message.forwardFromMessageId ?? 0) > 0;
    final id = direct
        ? message.id
        : forwarded
        ? message.forwardFromMessageId
        : event.targetMessageId;
    if (id == null || id <= 0) throw const GiveawayUnavailable();
    var source = event;
    if (!direct) {
      final original = await ask({
        '@type': 'getMessage',
        'chat_id': host,
        'message_id': id,
      });
      final content = original.obj('content');
      if (original.int64('id') != id ||
          original.int64('chat_id') != host ||
          original.obj('forward_info') != null ||
          content == null ||
          content.type != (forwarded ? event.type : 'messageGiveaway')) {
        throw const GiveawayUnavailable();
      }
      source = ServiceMessageEvent.fromJson(content, null);
      if (source.targetChatId != host) throw const GiveawayUnavailable();
    }
    final info = await ask({
      '@type': 'getGiveawayInfo',
      'chat_id': host,
      'message_id': id,
    });
    if (info.type != 'giveawayInfoOngoing' &&
        info.type != 'giveawayInfoCompleted') {
      throw const GiveawayUnavailable();
    }
    return GiveawayResult(host, id, source, info);
  }

  Future<({List<TdObject> deposits, String next})> deposits(
    int host,
    int messageId,
    String offset, {
    ServiceMessageEvent? prize,
  }) async {
    final byCredit = prize?.hasStarsCredit == true;
    if (host >= 0 ||
        (messageId <= 0 && !byCredit) ||
        (byCredit &&
            (prize?.targetChatId != host ||
                prize?.type != 'messageGiveawayPrizeStars'))) {
      throw const GiveawayUnavailable();
    }
    final page = await ask({
      '@type': 'getStarTransactions',
      'owner_id': {'@type': 'messageSenderUser', 'user_id': await me()},
      'subscription_id': '',
      'direction': {'@type': 'transactionDirectionIncoming'},
      'offset': offset,
      'limit': 50,
    });
    final deposits = <TdObject>[];
    for (final row in page.objects('transactions') ?? const <TdObject>[]) {
      final type = row.obj('type');
      final sourceId = type?.int64('giveaway_message_id') ?? 0;
      final matches = byCredit
          ? prize!.matchesStarsCredit(row.str('id')) &&
                (sourceId == 0 || messageId == 0 || sourceId == messageId)
          : sourceId == messageId;
      if (matches &&
          type?.type == 'starTransactionTypeGiveawayDeposit' &&
          type?.int64('chat_id') == host &&
          row.boolean('is_refund') == false &&
          (row.integer('date') ?? 0) > 0 &&
          (row.obj('star_amount')?.int64('star_count') ?? 0) > 0) {
        deposits.add({
          'date': row.integer('date'),
          'star_amount': {
            'star_count': row.obj('star_amount')!.int64('star_count'),
          },
        });
      }
    }
    return (deposits: deposits, next: page.str('next_offset') ?? '');
  }
}

class GiveawayPermissionError implements Exception {
  const GiveawayPermissionError();
}

class GiveawayUnavailable implements Exception {
  const GiveawayUnavailable();
}

bool canManageGiveaway(bool channel, TdObject? status) =>
    status?.type == 'chatMemberStatusCreator' ||
    status?.type == 'chatMemberStatusAdministrator' &&
        (!channel ||
            status?.obj('rights')?.boolean('can_post_messages') == true);

class GiveawayChat {
  const GiveawayChat(
    this.id,
    this.name,
    this.canJoin,
    this.member,
    this.approval,
  );
  final int id;
  final String name;
  final bool canJoin, member, approval;
}

class GiveawayResult {
  const GiveawayResult(this.host, this.messageId, this.source, this.info);
  final int host, messageId;
  final ServiceMessageEvent source;
  final TdObject info;
  bool get ended => info.type == 'giveawayInfoCompleted';
  bool get winner =>
      ended &&
      info.boolean('was_refunded') != true &&
      info.boolean('is_winner') == true;
  bool get eligible =>
      !ended &&
      info.boolean('is_ended') != true &&
      info.obj('status')?.type == 'giveawayParticipantStatusEligible';
  String get code => winner ? info.str('gift_code') ?? '' : '';
  int get won => winner ? info.int64('won_star_count') ?? 0 : 0;
  List<int> get requiredChats => [
    host,
    ...?source.fields['additional_chat_ids'] as List<int>?,
  ];

  String status(AppLocalizations l, Map<int, GiveawayChat> chats) {
    if (info.boolean('was_refunded') == true) {
      return l.t(AppStringKeys.giveawayRefunded);
    }
    if (ended) {
      if (winner) {
        return won > 0
            ? l.t(AppStringKeys.giveawayWonStars, {'value1': won})
            : l.t(AppStringKeys.giveawayWon);
      }
      if (info.integer('winner_count') == 0) {
        return l.t(AppStringKeys.giveawayNoneSelected);
      }
      return l.t(AppStringKeys.giveawayLost);
    }
    if (info.boolean('is_ended') == true) {
      return l.t(AppStringKeys.giveawaySelecting);
    }
    final status = info.obj('status');
    final date = status?.integer('joined_chat_date') ?? 0;
    final admin = status?.int64('chat_id');
    final country = status?.str('user_country_code') ?? '';
    return switch (status?.type) {
      'giveawayParticipantStatusEligible' => l.t(
        AppStringKeys.giveawayEligible,
      ),
      'giveawayParticipantStatusParticipating' => l.t(
        AppStringKeys.giveawayParticipating,
      ),
      'giveawayParticipantStatusAlreadyWasMember' =>
        l.t(AppStringKeys.giveawayEarly) +
            (date > 0 ? ' · ${giveawayDate(date)}' : ''),
      'giveawayParticipantStatusAdministrator' =>
        '${l.t(AppStringKeys.giveawayAdminExcluded)} · ${chats[admin]?.name ?? admin}',
      'giveawayParticipantStatusDisallowedCountry' =>
        '${l.t(AppStringKeys.giveawayWrongRegion)} · ${giveawayCountry(l, country)}',
      _ => l.t(AppStringKeys.giveawayUnknown),
    };
  }
}
