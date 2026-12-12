/// Normalize native/aux-window device lists once before offering a selection.
/// Keep source IDs intact: desktop screen IDs may be serialized native data.
List<Map<String, dynamic>> callMediaDevices(
  dynamic raw, {
  bool screens = false,
}) {
  if (raw is! List) return const [];
  final seen = <String>{};
  return [
    for (final item in raw.whereType<Map>())
      if (item['id'] is String &&
          (item['id'] as String).isNotEmpty &&
          item['name'] is String &&
          seen.add(item['id'] as String))
        {
          'id': item['id'],
          'name': item['name'],
          if (screens) 'isDisplay': item['isDisplay'] == true,
        },
  ];
}
