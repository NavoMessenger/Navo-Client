import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Route-level transparent Scaffolds are intentionally limited to surfaces
/// that paint their own chat wallpaper or are transparent glass dialogs/sheets.
/// This prevents a new mobile page from reintroducing a one-frame transparent
/// background during navigation or asynchronous rebuilds.
void main() {
  test('profile routes use the coordinated elevated page canvas', () {
    for (final path in <String>[
      'lib/chat/chat_info_view.dart',
      'lib/profile/profile_detail_view.dart',
    ]) {
      final source = File(path).readAsStringSync();
      final profileRoute = RegExp(
        r'backgroundColor: opaqueSurfaceColor\(context, elevated: true\),'
        r'[\s\S]*?PeerProfileShell\(',
      );
      expect(
        source,
        matches(profileRoute),
        reason: '$path must keep its profile header and page canvas tonal',
      );
    }
  });

  test('transparent scaffold usage stays on the explicit allowlist', () {
    final allowed = <String>{
      'lib/chat/chat_view.dart',
      'lib/channels/topic_chat_view.dart',
      'lib/chat/chat_input_bar.dart',
      'lib/chat/link_handler.dart',
      'lib/call/call_screen.dart',
      'lib/ads/owner_ad_card.dart',
      'lib/settings/translation_settings_view.dart',
      'lib/components/navo_glass_components.dart',
      // A Dialog draws its own card and must preserve the modal backdrop.
      'lib/components/navo_glass_dialog.dart',
    };
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      if (!source.contains('backgroundColor: Colors.transparent')) continue;
      final relative = file.path.replaceFirst('${Directory.current.path}/', '');
      if (!allowed.contains(relative)) offenders.add(relative);
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'Use opaqueSurfaceColor for independent mobile routes: $offenders',
    );
  });
}
