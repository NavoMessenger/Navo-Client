import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/models/provider_oauth.dart';
import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/telegram/runtime.dart';

class _Settings extends Fake implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  String? currentModelId;
  @override
  String? currentModelProvider;
  void add(ProviderConfig c) => providerConfigs[c.id] = c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Telegram hides enabled but unconfigured imported presets and signed out accounts',
    () {
      final settings = _Settings();
      for (final key in ['KelivoIN', 'Sean AI']) {
        // Simulate pre-migration data. Retired names no longer seed models.
        final config = ProviderConfig(
          id: key,
          name: key,
          baseUrl: 'https://personal.example/v1',
          apiKey: '',
          enabled: true,
          models: const ['deepseek-v4.1-flash'],
        );
        expect(config.enabledModels, isNotEmpty);
        settings.add(config);
      }
      settings.add(
        ProviderConfig(
          id: 'out',
          name: 'ChatGPT',
          apiKey: '',
          enabled: true,
          oauthProvider: OAuthProvider.chatgpt,
          baseUrl: OAuthProvider.chatgpt.baseUrl,
          models: const ['gpt-5'],
        ),
      );
      expect(TelegramRuntime.choices(settings), isEmpty);
      final configured = settings.providerConfigs['Sean AI']!.copyWith(
        apiKey: 'fixture',
      );
      settings.add(configured);
      final available = TelegramRuntime.choices(settings);
      expect(available.map((m) => m.provider).toSet(), {'Sean AI'});
      expect(available.map((m) => m.id), contains('deepseek-v4.1-flash'));
    },
  );

  test(
    'configured APIs, subscriptions and local models are kept, current API first',
    () {
      final settings = _Settings()
        ..currentModelProvider = 'personal'
        ..currentModelId = 'selected';
      final login = ProviderConfig(
        id: 'login',
        name: 'ChatGPT',
        apiKey: '',
        enabled: true,
        oauthProvider: OAuthProvider.chatgpt,
        oauthCredentials: ProviderOAuthCredentials(
          sessionId: 'test',
          accessToken: 'fixture',
          refreshToken: 'fixture',
          expiresAt: DateTime.now().add(const Duration(hours: 1)),
        ),
        baseUrl: OAuthProvider.chatgpt.baseUrl,
        models: const ['gpt-5'],
      );
      settings.add(login);
      settings.add(
        ProviderConfig(
          id: 'local',
          name: 'Local',
          apiKey: '',
          enabled: true,
          baseUrl: 'http://127.0.0.1:8000/v1',
          models: const ['local-model'],
        ),
      );
      settings.add(
        ProviderConfig(
          id: 'personal',
          name: 'Personal API',
          apiKey: 'fixture',
          enabled: true,
          baseUrl: 'https://example.test/v1',
          models: const ['second', 'selected', 'selected', 'disabled', ''],
          disabledModels: const {'disabled'},
        ),
      );
      expect(TelegramRuntime.choices(settings).map((m) => m.id), [
        'selected',
        'gpt-5',
        'local-model',
        'second',
      ]);
      settings.add(
        login.copyWith(
          oauthCredentials: login.oauthCredentials!.copyWith(
            requiresLogin: true,
          ),
        ),
      );
      expect(TelegramRuntime.choices(settings).map((m) => m.id), [
        'selected',
        'local-model',
        'second',
      ]);
    },
  );

  test(
    'multi-key mode ignores stale single keys, blank and disabled credentials',
    () {
      final settings = _Settings();
      const key = ApiKeyConfig(
        id: 'k',
        key: 'fixture',
        createdAt: 0,
        updatedAt: 0,
      );
      final config = ProviderConfig(
        id: 'personal',
        name: 'API',
        apiKey: 'old',
        enabled: true,
        multiKeyEnabled: true,
        baseUrl: 'https://example.test/v1',
        models: const ['chat'],
      );
      settings.add(
        config.copyWith(
          apiKeys: [
            key.copyWith(isEnabled: false),
            key.copyWith(key: ' '),
            key.copyWith(status: ApiKeyStatus.disabled),
          ],
        ),
      );
      expect(TelegramRuntime.choices(settings), isEmpty);
      settings.add(config.copyWith(apiKeys: [key]));
      expect(TelegramRuntime.choices(settings).single.id, 'chat');
      settings.add(config.copyWith(apiKeys: [key], enabled: false));
      expect(TelegramRuntime.choices(settings), isEmpty);
    },
  );
}
