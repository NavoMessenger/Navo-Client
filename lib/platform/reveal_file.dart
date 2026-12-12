//
//  reveal_file.dart
//
//  Reveal a local file in the system file manager (Finder / Explorer).
//

import 'dart:io';

import 'package:flutter/foundation.dart';

import 'resolve_downloaded_path.dart';

/// Opens the system file manager and selects [path] when possible.
/// Returns `true` when the reveal command was launched successfully.
Future<bool> revealFileInFolder(String path) async {
  if (kIsWeb) return false;
  final file = File(path);
  if (!await file.exists()) return false;

  try {
    if (Platform.isMacOS) {
      final result = await Process.run('open', ['-R', path]);
      return result.exitCode == 0;
    }
    if (Platform.isWindows) {
      // Two-arg form: `/select,` + path. A single `/select,"path"` argv often
      // treats quotes as literal and fails to select the file.
      final result = await Process.run(
        'explorer.exe',
        windowsExplorerSelectArgs(path),
      );
      // explorer often returns 1 even on success when selecting a file.
      return result.exitCode == 0 || result.exitCode == 1;
    }
    if (Platform.isLinux) {
      final parent = file.parent.path;
      final result = await Process.run('xdg-open', [parent]);
      return result.exitCode == 0;
    }
  } catch (_) {
    return false;
  }
  return false;
}
