import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/models/provider_oauth.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/media/media_models.dart';
import 'package:Kelivo/features/media/widgets/chatgpt_images.dart';
import 'package:Kelivo/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Account extends Fake implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};

  ({String providerKey, String modelId})? selected;
  @override
  ({String providerKey, String modelId})? creationModel(
    CreationModelSlot slot,
  ) => selected;
}

void main() {
  test(
    'A saved plan selection cannot silently fall back to a metered provider',
    () {
      final settings = _Account();
      final plan = ProviderConfig(
        id: 'subscription',
        name: 'ChatGPT',
        enabled: true,
        baseUrl: OAuthProvider.chatgpt.baseUrl,
        apiKey: '',
        models: const ['gpt-6.3-astra', 'gpt-image-2'],
        oauthProvider: OAuthProvider.chatgpt,
      );
      final other = ProviderConfig(
        id: 'openai',
        name: 'OpenAI',
        enabled: true,
        baseUrl: 'https://api.openai.com/v1',
        apiKey: 'fixture',
        models: const ['gpt-image-2'],
      );
      settings.providerConfigs[plan.id] = plan;
      expect(offerChatGptImages(settings), isTrue);
      settings.providerConfigs[other.id] = other;
      settings.selected = (providerKey: plan.id, modelId: 'gpt-6.3-astra');
      expect(offerChatGptImages(settings), isTrue);
      expect(resolveDefaultImageModel(settings), isNull);
      settings.selected = (providerKey: other.id, modelId: 'gpt-image-2');
      expect(offerChatGptImages(settings), isFalse);
      expect(resolveDefaultImageModel(settings)?.provider.id, other.id);
    },
  );
  for (final action in ['取消', '仅打开 ChatGPT', '复制提示词并打开 ChatGPT', '选择其他生图服务']) {
    testWidgets('iPhone ChatGPT Images $action', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 667);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const prompt = '把杯子改成红色，保持构图';
      final clipboard = <String>[];
      final urls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      messenger.setMockMethodCallHandler(launcher, (method) async {
        urls.add(method.arguments['url'] as String);
        return true;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (
        method,
      ) async {
        if (method.method == 'Clipboard.setData') {
          clipboard.add(method.arguments['text'] as String);
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(launcher, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      });
      bool? selectOther;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selectOther = await showChatGptImages(
                    context,
                    prompt: prompt,
                    allowOther: true,
                  );
                },
                child: const Text('打开面板'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开面板'));
      await tester.pumpAndSettle();
      expect(find.text('ChatGPT 图片'), findsOneWidget);
      expect(find.text(prompt), findsOneWidget);
      expect(clipboard, isEmpty);
      expect(urls, isEmpty);
      if (action == '取消') {
        await tester.tapAt(const Offset(10, 10));
      } else {
        await tester.ensureVisible(find.text(action));
        await tester.tap(find.text(action));
      }
      await tester.pumpAndSettle();
      expect(selectOther, action == '选择其他生图服务');
      expect(clipboard, action.startsWith('复制') ? [prompt] : isEmpty);
      expect(
        urls,
        action.endsWith('ChatGPT') ? ['https://chatgpt.com/images'] : isEmpty,
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  }
}
