import 'dart:io';

/// Lightweight CI audit for page roots and ordinary controls.
///
/// Transparent roots are allowed only for experiences that intentionally own a
/// media/wallpaper canvas. Ordinary routes should use NavoGlassScaffold or an
/// opaque `opaqueSurfaceColor` Scaffold background.
void main() {
  const allowed = <String>{
    'lib/chat/chat_view.dart',
    'lib/chat/video_player_view.dart',
    'lib/chat/full_image_viewer.dart',
    'lib/chat/gallery/gallery_preview_page.dart',
    'lib/chat/image_edit_view.dart',
    'lib/chat/media_send_sheet.dart',
    'lib/channels/topic_chat_view.dart',
    'lib/call/call_screen.dart',
    'lib/miniapp/mini_app_page.dart',
    'lib/onboarding/onboarding_view.dart',
    'lib/auth/login_view.dart',
  };

  final violations = <String>[];
  final ordinaryControls = <String, int>{};
  const controlNames = <String>{
    'FilledButton',
    'OutlinedButton',
    'TextButton',
    'IconButton',
    'Switch',
    'Slider',
    'TextField',
    'ListTile',
    'TabBar',
  };
  const controlExceptions = <String>{
    // High-frequency content and platform-specific flows intentionally keep
    // native semantics; they must not be glassified mechanically.
    'lib/chat/chat_view.dart',
    'lib/chat/chat_input_bar.dart',
    'lib/chat/media_send_sheet.dart',
    'lib/chat/gallery/gallery_preview_page.dart',
    'lib/chat/video_player_view.dart',
    'lib/chat/full_image_viewer.dart',
    'lib/call/call_screen.dart',
    'lib/miniapp/mini_app_page.dart',
    'lib/auth/login_view.dart',
    'lib/onboarding/onboarding_view.dart',
  };
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final path = entity.path.replaceAll('\\', '/');
    if (allowed.contains(path)) continue;
    final source = entity.readAsStringSync();
    if (!controlExceptions.contains(path)) {
      for (final name in controlNames) {
        final count = RegExp('\u005cb$name\u005cb').allMatches(source).length;
        if (count > 0) ordinaryControls['$path:$name'] = count;
      }
    }
    final scaffold = RegExp(r'Scaffold\s*\(');
    for (final match in scaffold.allMatches(source)) {
      final end = match.end + 420 > source.length
          ? source.length
          : match.end + 420;
      final snippet = source.substring(match.start, end);
      if (snippet.contains('backgroundColor: Colors.transparent')) {
        violations.add(
          '$path:${source.substring(0, match.start).split('\n').length}',
        );
      }
    }
  }
  if (violations.isNotEmpty) {
    stderr.writeln('Transparent Scaffold roots outside the exception list:');
    stderr.writeln(violations.join('\n'));
    exitCode = 1;
  }
  if (ordinaryControls.isNotEmpty) {
    stderr.writeln('Ordinary controls pending NavoGlass migration:');
    for (final entry in ordinaryControls.entries) {
      stderr.writeln('  ${entry.key} (${entry.value})');
    }
    // This is an inventory by design; migration is incremental. Set
    // AUDIT_STRICT=1 in CI once the allowlist is empty.
    if (Platform.environment['AUDIT_STRICT'] == '1') exitCode = 1;
  }
}
