import '../../tdlib/json_helpers.dart';

String groupParticipantKey(Map<String, dynamic> sender) =>
    '${sender.type}:${sender.int64('user_id') ?? sender.int64('chat_id') ?? 0}';

class GroupCallStore {
  Map<String, dynamic> call = {};
  final Map<String, Map<String, dynamic>> _participants = {};
  List<Map<String, dynamic>>? _ordered;
  void reset() {
    _ordered = null;
    call = {};
    _participants.clear();
  }

  void updateCall(Map<String, dynamic> value) => call = Map.of(value);
  void updateParticipant(Map<String, dynamic> value) {
    final sender = value.obj('participant_id');
    if (sender == null) return;
    final key = groupParticipantKey(sender);
    _ordered = null;
    if ((value.str('order') ?? '').isEmpty) {
      _participants.remove(key);
    } else {
      _participants[key] = Map.of(value);
    }
  }

  List<Map<String, dynamic>> get participants {
    final cached = _ordered;
    if (cached != null) return cached;
    final items = _participants.values.toList();
    items.sort(
      (a, b) => (b.str('order') ?? '').compareTo(a.str('order') ?? ''),
    );
    return _ordered = List.unmodifiable(items);
  }

  Map<String, dynamic>? get self {
    for (final p in _participants.values) {
      if (p.boolean('is_current_user') == true) return p;
    }
    return null;
  }

  bool get isRtmp => call.boolean('is_rtmp_stream') == true;
  bool get canManage => call.boolean('can_be_managed') == true;
  // can_enable_video describes call video capacity, not the listener's role.
  // Publishing also requires the server to allow this participant to speak.
  bool get canSpeak =>
      !isRtmp &&
      (self?.boolean('can_unmute_self') == true ||
          self?.boolean('is_muted_for_all_users') == false);
  bool get canUnmute => canSpeak;
  bool get canBroadcastVideo =>
      canSpeak && call.boolean('can_enable_video') == true;
  List<Map<String, dynamic>> videos({
    String? pinned,
    int offset = 0,
    int limit = 4,
  }) {
    final all = <Map<String, dynamic>>[];
    for (final p in participants) {
      if (p.boolean('is_current_user') == true) continue;
      for (final field in ['screen_sharing_video_info', 'video_info']) {
        final info = p.obj(field);
        if (info == null || info.boolean('is_paused') == true) continue;
        all.add({
          ...info,
          'participant_id': p['participant_id'],
          'screen': field.startsWith('screen'),
        });
      }
    }
    all.sort((a, b) {
      final ap = a['endpoint_id'] == pinned
          ? 2
          : a['screen'] == true
          ? 1
          : 0;
      final bp = b['endpoint_id'] == pinned
          ? 2
          : b['screen'] == true
          ? 1
          : 0;
      return bp.compareTo(ap);
    });
    final priority = all
        .where((v) => v['endpoint_id'] == pinned || v['screen'] == true)
        .take(limit)
        .toList();
    final rest = all
        .where((v) => !priority.contains(v))
        .skip(offset)
        .take(limit - priority.length);
    return [...priority, ...rest];
  }
}
