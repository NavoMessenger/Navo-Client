import 'package:flutter_test/flutter_test.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/l10n/telegram_text.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('model previews work before the network language runtime exists', () {
    final previous = TelegramText.resolver;
    addTearDown(() => TelegramText.resolver = previous);
    TelegramText.resolver = null;
    expect(
      ChatMediaCategory.media.title,
      AppStrings.t(AppStringKeys.tdMessagePhotoVideo),
    );
  });
  test('model previews follow the active pack capability and placeholders', () {
    final previous = TelegramText.resolver;
    addTearDown(() => TelegramText.resolver = previous);
    TelegramText.resolver = (key, values) =>
        '$key:${values['count'] ?? 'pack'}';
    expect(
      ChatMediaCategory.media.title,
      '${AppStringKeys.tdMessagePhotoVideo}:pack',
    );
    expect(telegramText('synthetic-count', {'count': 2}), 'synthetic-count:2');
  });
}
