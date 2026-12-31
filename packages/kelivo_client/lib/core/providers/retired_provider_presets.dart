part of 'settings_provider.dart';

// Historical data only. Never use these URLs to build a live request.
const _retiredEndpoints = {
  'KelivoIN': 'https://api.psycheas.top/v1',
  'Sean AI': 'https://speed.toter.me/v1',
  'STA1N API': 'https://sta1n.ai/v1',
  '10dian-API': 'https://api.10dianai.com/v1',
  'AIhubmix': 'https://aihubmix.com/v1',
  'LAYSO AI': 'https://api.layso.ai/v1',
  'x6.ai': 'https://api.x6.ai/v1',
  '随想AI中转站': 'https://sui-xiang.com/v1',
  'Mumu API': 'https://api.mutoken.top/v1',
  '芯云': 'https://xinyuntoken.com/v1',
  'MaruCode': 'https://api.muteki.site/v1',
  '砂糖酒馆': 'https://ai.ota1245.top/v1',
};

bool _matchesRetiredPreset(ProviderConfig saved, String key, Object? raw) {
  if (raw is! Map ||
      saved.id != key ||
      saved.baseUrl != _retiredEndpoints[key] ||
      saved.apiKey.isNotEmpty ||
      saved.apiKeys?.isNotEmpty == true ||
      saved.isOAuth) {
    return false;
  }
  final original = ProviderConfig(
    id: key,
    name: key == 'KelivoIN' ? 'api.psycheas.top' : key,
    baseUrl: _retiredEndpoints[key]!,
    apiKey: '',
    enabled: key == 'Sean AI' || key == 'KelivoIN' && saved.enabled,
    providerType: ProviderKind.openai,
    chatPath: '/chat/completions',
    useResponseApi: key == 'MaruCode',
    models: key == 'Sean AI'
        ? const [
            'deepseek-v4.1-flash',
            'deepseek-v4-pro',
            'gemini-3.1-pro',
            '入梦 Flash',
          ]
        : const [],
    modelOverrides: key == 'Sean AI'
        ? const {
            '入梦 Flash': {
              'type': 'chat',
              'input': ['text', 'image'],
              'output': ['text'],
              'abilities': ['tool', 'reasoning'],
            },
          }
        : const {},
    proxyEnabled: false,
    proxyHost: '',
    proxyPort: '8080',
    proxyUsername: '',
    proxyPassword: '',
    multiKeyEnabled: false,
    apiKeys: const [],
    keyManagement: const KeyManagementConfig(),
    aihubmixAppCodeEnabled: key == 'AIhubmix',
    balanceEnabled: key == 'MaruCode',
    balanceApiPath: switch (key) {
      'MaruCode' => '/usage',
      'AIhubmix' => '/user/balance',
      _ => '/credits',
    },
    balanceResultPath: switch (key) {
      'MaruCode' => 'remaining',
      'AIhubmix' => 'balance_infos[0].total_balance',
      _ => 'data.total_usage',
    },
    claudePromptCachingEnabled: false,
  );
  final expected =
      (key == 'KelivoIN'
              ? original.copyWith(
                  models: const [
                    'Qwen/Qwen3-8B',
                    'Qwen/Qwen3.5-4B',
                    'THUDM/GLM-4-9B-0414',
                    'auto',
                  ],
                  modelOverrides: const {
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
                )
              : original)
          .toJson();
  // A newer backup may contain custom fields this build cannot decode.
  if (raw.keys.any((field) => !expected.containsKey(field))) return false;
  return const DeepCollectionEquality().equals(saved.toJson(), expected);
}
