import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bot command button reuses slash suggestions without legacy surfaces',
    () {
      final source = File('lib/chat/chat_input_bar.dart').readAsStringSync();
      final start = source.indexOf('  void _showBotMenu()');
      final end = source.indexOf('  Widget _botMenuContent(', start);

      expect(start, greaterThanOrEqualTo(0));
      expect(end, greaterThan(start));
      final handler = source.substring(start, end);
      expect(handler, contains('_commandMenuOpen = true;'));
      expect(handler, isNot(contains('_controller.value =')));
      expect(handler, contains('_updateBotCommandSuggestions();'));
      expect(handler, contains('_restoreKeyboardFocus();'));
      expect(handler, isNot(contains('showAdaptiveSheet')));
      expect(source, isNot(contains('_showDesktopBotMenu')));
      expect(source, isNot(contains('_botMenuRow(')));
      expect(source, isNot(contains('showGlassPopupMenu<int>')));
    },
  );
}
