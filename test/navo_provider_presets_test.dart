import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/model_spec/model_availability.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/telegram/runtime.dart';

import '../packages/kelivo_client/test/support/business_test_harness.dart';

const _sean = 'Sean AI';
const _old = 'KelivoIN';
const _nv = 'NVIDIA';

// Snapshots from before preset retirement. Do not use the migration to
// generate them: a matching bug in fixture and implementation would pass.
ProviderConfig historical(String id) {
  final sean = id == _sean;
  return ProviderConfig.defaultsFor('OpenAI').copyWith(
    id: id,
    name: id,
    enabled: true,
    baseUrl: sean ? 'https://speed.toter.me/v1' : 'https://api.psycheas.top/v1',
    models: sean
        ? const [
            'deepseek-v4.1-flash',
            'deepseek-v4-pro',
            'gemini-3.1-pro',
            '入梦 Flash',
          ]
        : const [
            'Qwen/Qwen3-8B',
            'Qwen/Qwen3.5-4B',
            'THUDM/GLM-4-9B-0414',
            'auto',
          ],
    modelOverrides: sean
        ? const {
            '入梦 Flash': {
              'type': 'chat',
              'input': ['text', 'image'],
              'output': ['text'],
              'abilities': ['tool', 'reasoning'],
            },
          }
        : const {
            'Qwen/Qwen3-8B': {
              'type': 'chat',
              'input': ['text'],
              'output': ['text'],
              'abilities': ['tool', 'reasoning'],
            },
            'Qwen/Qwen3.5-4B': {
              'abilities': ['tool', 'reasoning'],
            },
            'THUDM/GLM-4-9B-0414': {
              'type': 'chat',
              'input': ['text'],
              'output': ['text'],
              'abilities': ['tool'],
            },
            'auto': {
              'type': 'chat',
              'input': ['text'],
              'output': ['text'],
              'abilities': ['tool', 'reasoning'],
              'reasoning': {'dialect': 'openaiReasoningEffort'},
            },
          },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final tmp = Directory.systemTemp.createTempSync('presets-test-');
    final owner = ClientAccess(
      directory: tmp,
      namespace: 'test',
      isCurrent: () => true,
      reserve: () => true,
    )..activate();
    addTearDown(() async {
      owner.revoke();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
  });

  test(
    'new install and reorder seed only the curated list, never auto-select NVIDIA',
    () async {
      final h = await createBusinessTestHarness();
      final s = SettingsProvider(h.preferences);
      addTearDown(s.dispose);
      await s.loaded;
      expect(s.providersOrder, [
        'OpenAI',
        'Gemini',
        'Claude',
        'DeepSeek',
        'NVIDIA',
        'Grok',
        'OpenRouter',
        'SiliconFlow',
        'Vercel',
        'Aliyun',
        'Zhipu AI',
        'ByteDance',
        'fal',
      ]);
      expect(s.visiblePresetKeys, s.providersOrder);
      await s.setProvidersOrder(s.providersOrder.reversed.toList());
      expect(s.currentModelProvider, isNull);
      expect(TelegramRuntime.choices(s), isEmpty);
      for (final key in [
        _old,
        _sean,
        'STA1N API',
        '10dian-API',
        'AIhubmix',
        'LAYSO AI',
        'x6.ai',
        '随想AI中转站',
        'Mumu API',
        '芯云',
        'MaruCode',
        '砂糖酒馆',
      ]) {
        expect(SettingsProvider.isBuiltInProvider(key), isFalse);
        expect(s.getProviderConfig(key).enabled, isFalse);
        expect(s.getProviderConfig(key).baseUrl, isEmpty);
        expect(s.getProviderConfig(key).models, isEmpty);
      }
    },
  );

  test(
    'restored unmodified historical presets and orphaned references are removed on each load',
    () async {
      final h = await createBusinessTestHarness();
      for (final enabled in [true, false]) {
        await h.preferences.setString(
          'provider_configs_v1',
          jsonEncode({
            _sean: historical(_sean).toJson(),
            _old: historical(_old).copyWith(enabled: enabled).toJson(),
            'STA1N API': ProviderConfig.defaultsFor('OpenAI')
                .copyWith(
                  id: 'STA1N API',
                  name: 'STA1N API',
                  baseUrl: 'https://sta1n.ai/v1',
                  enabled: false,
                )
                .toJson(),
          }),
        );
        await h.preferences.setString(
          'selected_model_v1',
          'Sean AI::deepseek-v4.1-flash',
        );
        await h.preferences.setString('title_model_v1', 'KelivoIN::auto');
        await h.preferences.setStringList('providers_order_v1', [
          _sean,
          'OpenAI',
          _old,
          'Claude',
          'STA1N API',
        ]);
        final s = SettingsProvider(h.preferences);
        addTearDown(s.dispose);
        await s.loaded;
        expect(s.providerConfigs.keys, isEmpty);
        expect(s.providersOrder, isNot(contains(_sean)));
        expect(s.providersOrder, isNot(contains(_old)));
        expect(s.providersOrder.take(2), ['OpenAI', 'Claude']);
        expect(s.currentModelProvider, isNull);
        expect(s.titleModelProvider, isNull);
        expect(
          jsonDecode(h.preferences.getString('provider_configs_v1')!),
          isEmpty,
        );
        expect(TelegramRuntime.choices(s), isEmpty);
      }
    },
  );

  test(
    'customized, grouped, unfamiliar and same-host entries retain exact IDs, keys and bindings',
    () async {
      final h = await createBusinessTestHarness();
      for (final changed in [
        historical(_sean).copyWith(apiKey: 'fixture'),
        historical(_sean).copyWith(models: ['mine']),
        historical(_sean).copyWith(baseUrl: 'https://my.example/v1'),
        historical(_sean).copyWith(enabled: false),
      ]) {
        await h.preferences.setString(
          'provider_configs_v1',
          jsonEncode({
            _sean: changed.toJson(),
            _old: historical(_old).toJson(),
            'user': historical(
              _old,
            ).copyWith(id: 'user', name: 'Mine').toJson(),
          }),
        );
        await h.preferences.setString(
          'provider_group_map_v1',
          jsonEncode({_old: 'group'}),
        );
        await h.preferences.setString(
          'selected_model_v1',
          'Sean AI::${changed.models.first}',
        );
        final s = SettingsProvider(h.preferences);
        addTearDown(s.dispose);
        await s.loaded;
        expect(s.providerConfigs.keys, containsAll([_sean, _old, 'user']));
        expect(s.currentModelProvider, _sean);
        expect(s.getProviderConfig(_sean).toJson(), changed.toJson());
      }
    },
  );

  test(
    'existing NVIDIA endpoint stays unique and Telegram sees only configured chat models',
    () async {
      final h = await createBusinessTestHarness();
      final s = SettingsProvider(h.preferences);
      addTearDown(s.dispose);
      await s.loaded;
      final nv = ProviderConfig.defaultsFor(_nv);
      expect(nv.enabledModels.single, ProviderConfig.nvidiaModel);
      expect(nv.baseUrl, 'https://integrate.api.nvidia.com/v1');
      expect(nv.chatPath, '/chat/completions');
      expect(nv.useResponseApi, isFalse);
      expect(nv.apiKey, isEmpty);
      await s.setProvidersOrder(s.providersOrder);
      final mine = nv.copyWith(
        id: 'custom-123',
        name: 'My API',
        baseUrl: '${nv.baseUrl}/',
        apiKey: 'test-key',
        models: [
          ProviderConfig.nvidiaModel,
          'nvidia/nv-embedqa-mistral-7b-v2',
          'nvidia/embed-qa-4',
          'nvidia/nvclip',
          'nvidia/nemotron-3.5-decision-8b',
          'nvidia/rerank-qa',
          'fastino/gliner2-pii',
        ],
      );
      await s.setProviderConfig(mine.id, mine);
      await s.setCurrentModel(mine.id, ProviderConfig.nvidiaModel);
      final reloaded = SettingsProvider(h.preferences);
      addTearDown(reloaded.dispose);
      await reloaded.loaded;
      expect(reloaded.currentModelProvider, 'custom-123');
      expect(reloaded.visiblePresetKeys, isNot(contains(_nv)));
      expect(
        canUseChatModel(reloaded, mine.id, ProviderConfig.nvidiaModel),
        isTrue,
      );
      expect(TelegramRuntime.choices(reloaded).map((m) => m.id), [
        ProviderConfig.nvidiaModel,
      ]);
      await reloaded.removeProviderConfig(mine.id);
      expect(reloaded.visiblePresetKeys, contains(_nv));
    },
  );
}
