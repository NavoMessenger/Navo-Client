import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:navo/theme/theme_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('chat font scale defaults to 100 percent and persists', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);

    expect(theme.chatFontScale, 1.0);
    theme.chatFontScale = 1.25;
    expect(theme.chatFontScale, 1.25);

    final restored = ThemeController(await SharedPreferences.getInstance());
    expect(restored.chatFontScale, 1.25);
  });

  test('chat font scale is clamped to the supported range', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final theme = ThemeController(await SharedPreferences.getInstance());

    theme.chatFontScale = 0.1;
    expect(theme.chatFontScale, ThemeController.minChatFontScale);
    theme.chatFontScale = 2.0;
    expect(theme.chatFontScale, ThemeController.maxChatFontScale);
  });

  test('chat font scale notifies listeners', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final theme = ThemeController(await SharedPreferences.getInstance());
    var notifications = 0;
    theme.addListener(() => notifications++);

    theme.chatFontScale = 1.1;

    expect(notifications, 1);
  });
}
