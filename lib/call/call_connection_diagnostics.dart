import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Bounded, local diagnostics: no peer IDs, addresses, credentials or payloads.
class CallConnectionDiagnostics {
  CallConnectionDiagnostics({this.persist = true});
  final bool persist;
  final List<Map<String, Object>> _entries = [];
  Future<void> _writing = Future.value();
  File? _file;
  List<Map<String, Object>> get entries => List.unmodifiable(_entries);

  void record(
    String stage,
    int session, {
    String? state,
    int? code,
    int? count,
  }) {
    final entry = <String, Object>{
      'time': DateTime.now().toUtc().toIso8601String(),
      'stage': stage,
      'session': session,
      if (state != null) 'state': state,
      if (code != null) 'code': code,
      if (count != null) 'count': count,
    };
    _entries.add(Map.unmodifiable(entry));
    if (_entries.length > 256) _entries.removeAt(0);
    final line = jsonEncode(entry);
    debugPrint('[call-connection] $line');
    if (!persist) return;
    _writing = _writing
        .then((_) async {
          final root = await getApplicationSupportDirectory();
          _file ??= File('${root.path}/call-connection.log');
          if (await _file!.exists() && await _file!.length() > 64 * 1024) {
            await _file!.writeAsString('');
          }
          await _file!.writeAsString(
            '$line\n',
            mode: FileMode.append,
            flush: true,
          );
        })
        .catchError((Object _) {});
  }

  Future<void> flush() => _writing;
}
