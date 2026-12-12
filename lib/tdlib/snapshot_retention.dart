/// A conservative retention weight, not a measurement of the Dart/native heap.
/// No JSON encoding, copied payload or content logging is needed to budget a
/// decoded TDLib snapshot. Traversal is bounded even for malformed input.
int snapshotRetentionBytes(Object? value) {
  var remaining = 200000;
  var exceeded = false;
  int visit(Object? value, int depth) {
    if (--remaining < 0 || depth > 24) {
      exceeded = true;
      return 0;
    }
    if (value == null) return 8;
    if (value is String) return 32 + value.length * 2;
    if (value is Map) {
      var bytes = 64 + value.length * 32;
      for (final entry in value.entries) {
        bytes += visit(entry.key, depth + 1) + visit(entry.value, depth + 1);
        if (exceeded) break;
      }
      return bytes;
    }
    if (value is List) {
      var bytes = 32 + value.length * 8;
      for (final child in value) {
        bytes += visit(child, depth + 1);
        if (exceeded) break;
      }
      return bytes;
    }
    return 16;
  }

  final bytes = visit(value, 0);
  return exceeded ? 1 << 30 : bytes;
}

abstract final class SnapshotRetention {
  static const entries = 8192;
  static const bytes = 48 << 20;
  static const pressureEntries = 4096;
  static const pressureBytes = 24 << 20;
  static const backgroundEntries = 1024;
  static const backgroundBytes = 8 << 20;
}

enum SnapshotRetentionMode {
  foreground(SnapshotRetention.entries, SnapshotRetention.bytes),
  pressure(SnapshotRetention.pressureEntries, SnapshotRetention.pressureBytes),
  background(
    SnapshotRetention.backgroundEntries,
    SnapshotRetention.backgroundBytes,
  );

  const SnapshotRetentionMode(this.entries, this.bytes);

  final int entries;
  final int bytes;
}
