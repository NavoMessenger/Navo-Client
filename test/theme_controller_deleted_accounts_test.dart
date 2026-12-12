import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deleted-account chat filtering defaults on and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);

    expect(theme.hideDeletedAccounts, isTrue);

    theme.hideDeletedAccounts = false;
    expect(theme.hideDeletedAccounts, isFalse);

    final restored = ThemeController(prefs);
    expect(restored.hideDeletedAccounts, isFalse);
  });
}
