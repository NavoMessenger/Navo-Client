import '../tdlib/json_helpers.dart';

const _nestableFormattingEntities = {
  'textEntityTypeBold',
  'textEntityTypeItalic',
  'textEntityTypeUnderline',
  'textEntityTypeStrikethrough',
  'textEntityTypeSpoiler',
};

/// Merges TDLib-detected semantic entities without discarding explicit
/// composer formatting, and normalizes explicit date/time entities created by
/// the Date action. TDLib allows semantic entities to be nested with simple
/// formatting, but rejects crossing or competing semantic ranges.
List<Map<String, dynamic>> mergeDetectedTextEntities(
  List<Map<String, dynamic>> explicit,
  Iterable<Map<String, dynamic>> detected,
) {
  final result = explicit.map(_normalizeOutgoingEntity).toList();

  for (final candidate in detected) {
    final offset = candidate.integer('offset');
    final length = candidate.integer('length');
    final type = candidate.obj('type')?.type;
    if (offset == null || length == null || length <= 0 || type == null) {
      continue;
    }
    final end = offset + length;
    var compatible = true;
    for (final existing in result) {
      final existingOffset = existing.integer('offset') ?? 0;
      final existingLength = existing.integer('length') ?? 0;
      final existingEnd = existingOffset + existingLength;
      final existingType = existing.obj('type')?.type;
      if (offset >= existingEnd || end <= existingOffset) continue;
      if (offset == existingOffset &&
          length == existingLength &&
          type == existingType) {
        compatible = false;
        break;
      }
      final nested =
          (offset >= existingOffset && end <= existingEnd) ||
          (existingOffset >= offset && existingEnd <= end);
      if (!nested ||
          !_nestableFormattingEntities.contains(existingType) &&
              !_nestableFormattingEntities.contains(type)) {
        compatible = false;
        break;
      }
    }
    if (compatible) result.add(_normalizeOutgoingEntity(candidate));
  }
  return result;
}

Map<String, dynamic> _normalizeOutgoingEntity(Map<String, dynamic> entity) {
  final normalized = Map<String, dynamic>.from(entity);
  final rawType = entity['type'];
  if (rawType is! Map) return normalized;
  final type = Map<String, dynamic>.from(rawType);
  normalized['type'] = type;
  if (type['@type'] == 'textEntityTypeDateTime') {
    type['unix_time'] = (type['unix_time'] as num?)?.toInt() ?? 0;
    // Do not synthesize formatting_type. TDLib uses a missing/null value to
    // preserve a custom label selected by the user verbatim.
  }
  return normalized;
}
