import '../../plus/plus_identity_service.dart';

/// Only the current, verified Telegram account may exchange discovery changes.
/// The backend separately checks that this account owns a production purchase.
abstract final class DiscoveryCloud {
  static Future<Map<String, dynamic>> exchange(
    String owner,
    Map<String, dynamic> request, {
    bool Function()? isCurrent,
  }) async {
    final identity = PlusIdentityService.shared;
    final generation = identity.generation;
    if (identity.telegramId != owner || !identity.signedIn) {
      throw StateError('plusBind');
    }
    final changes = request['changes'];
    if (changes is! List ||
        changes.length > 50 ||
        request['epoch'] is! int ||
        request['after'] is! int ||
        request['clear'] is! bool) {
      throw const FormatException('Invalid discovery request');
    }
    // Freeze the allowed fields before awaiting token refresh.
    final response = await identity.request(
      'plus/discovery',
      {
        'telegram_id': owner,
        'epoch': request['epoch'],
        'after': request['after'],
        'clear': request['clear'],
        'changes': changes.map(_change).toList(),
      },
      isCurrent: () =>
          identity.telegramId == owner &&
          generation == identity.generation &&
          (isCurrent?.call() ?? true),
    );
    if (identity.generation != generation || identity.telegramId != owner) {
      throw StateError('plusBind');
    }
    if (response['epoch'] is! int ||
        response['cursor'] is! int ||
        response['reset'] is! bool ||
        response['more'] is! bool ||
        response['records'] is! List ||
        response['results'] is! List) {
      throw const FormatException('Invalid discovery response');
    }
    return response;
  }

  static final _id = RegExp(
    r'^((rule|series|progress):[a-zA-Z0-9_.:-]+|prefs(:[a-zA-Z0-9_.:-]+)?)$',
  );
  static final _op = RegExp(r'^[a-zA-Z0-9_.:-]{1,200}$');
  static final _source = RegExp(r'^-?[0-9]{1,20}$');

  static Map<String, dynamic> _change(dynamic change) {
    const invalid = FormatException('Invalid discovery change');
    if (change is! Map) throw invalid;
    final id = change['id'], op = change['op'], data = change['data'];
    if (id is! String ||
        id.length > 150 ||
        !_id.hasMatch(id) ||
        op is! String ||
        !_op.hasMatch(op) ||
        change['base'] is! int ||
        change['deleted'] is! bool ||
        data is! Map ||
        (change['deleted'] && data.isNotEmpty)) {
      throw invalid;
    }
    final payload = <String, dynamic>{};
    final kind = id.split(':').first;
    for (final entry in data.entries) {
      final value = entry.value;
      final valid = switch ((kind, entry.key)) {
        (
          'rule' || 'series',
          'title' || 'all' || 'any' || 'exclude' || 'regex' || 'kind',
        ) =>
          value is String && value.length <= 256,
        ('rule' || 'series', 'sources' || 'blocked' || 'senders') ||
        ('prefs', 'muteSources') =>
          value is List &&
              value.every((v) => v is String && _source.hasMatch(v)),
        ('rule' || 'series', 'paused' || 'archived') ||
        ('prefs', 'hideMuted') ||
        ('progress', 'watched') => value is bool,
        ('rule' || 'series', 'created') ||
        (
          'progress',
          'position' || 'duration' || 'updated' || 'rewind',
        ) => value is int && value >= 0,
        _ => false,
      };
      if (!valid) throw invalid;
      payload[entry.key as String] = value is List
          ? List<String>.of(value.cast<String>())
          : value;
    }
    return {
      'id': id,
      'op': op,
      'base': change['base'],
      'deleted': change['deleted'],
      'data': payload,
    };
  }
}
