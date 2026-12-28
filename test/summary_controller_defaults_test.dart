import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/ai_gateway.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'invalid edits leave active provider intact; saving does not enable AI',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final controller = SummaryController(prefs);
      addTearDown(controller.dispose);
      var updates = 0;
      controller.addListener(() => updates++);
      expect(
        controller.saveCustomConfiguration(
          baseUrl: 'https://example.com/v1',
          model: 'local-model',
          apiKey: '',
        ),
        false,
      );
      expect(
        controller.saveCustomConfiguration(
          baseUrl: 'https://example.com/v1?token=x',
          model: 'local-model',
          apiKey: 'test-key',
        ),
        false,
      );
      expect(updates, 0);
      expect(controller.baseUrl, SummaryController.defaultBaseUrl);
      expect(
        controller.saveCustomConfiguration(
          baseUrl: 'https://example.com/v1/chat/completions/',
          model: ' local-model ',
          apiKey: 'test-key',
        ),
        true,
      );
      expect(updates, 1);
      expect(controller.enabled, false);
      expect(controller.baseUrl, 'https://example.com/v1');
      expect(controller.model, 'local-model');
      controller.useCustomConfig = false;
      expect(controller.baseUrl, SummaryController.defaultBaseUrl);
      controller.useCustomConfig = true;
      expect(controller.baseUrl, 'https://example.com/v1');
      expect(controller.effectiveApiKey, 'test-key');
    },
  );

  test('partially saved legacy defaults also move to NVIDIA', () async {
    for (final values in [
      {'summary.baseUrl': 'https://ollama.com/v1'},
      {'summary.model': 'gemma4'},
    ]) {
      SharedPreferences.setMockInitialValues(values);
      final controller = SummaryController(
        await SharedPreferences.getInstance(),
      );
      expect(controller.useCustomConfig, false);
      expect(controller.usesNvidiaReasoning, true);
      controller.useCustomConfig = true;
      expect(controller.baseUrl, SummaryController.defaultBaseUrl);
      expect(controller.model, SummaryController.defaultModel);
      controller.dispose();
    }
  });

  test(
    'NVIDIA preset uses the requested model and reasoning parameters',
    () async {
      SharedPreferences.setMockInitialValues({});
      final controller = SummaryController(
        await SharedPreferences.getInstance(),
      );
      addTearDown(controller.dispose);
      expect(controller.baseUrl, 'https://integrate.api.nvidia.com/v1');
      expect(controller.model, 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning');
      for (final stream in [false, true]) {
        final body = AiGateway.requestBodyForTesting(
          controller,
          stream: stream,
        );
        expect(body['stream'], stream);
        expect(body['max_tokens'], 65536);
        expect(body['reasoning_budget'], 16384);
        expect(body['temperature'], 0.6);
        expect(body['top_p'], 0.95);
      }
    },
  );
  test(
    'saved old built-in defaults migrate without being mistaken for custom settings',
    () async {
      for (final flag in [null, false]) {
        SharedPreferences.setMockInitialValues({
          'summary.baseUrl': 'https://ollama.com/v1',
          'summary.model': 'gemma4',
          if (flag != null) 'summary.useCustomConfig': flag,
          'summary.enabled': true,
        });
        final controller = SummaryController(
          await SharedPreferences.getInstance(),
        );
        expect(controller.useCustomConfig, false);
        expect(controller.baseUrl, SummaryController.defaultBaseUrl);
        expect(controller.model, SummaryController.defaultModel);
        expect(controller.isConfigured, false);
        expect(controller.effectiveApiKey, '');
        controller.dispose();
      }
    },
  );
  test(
    'custom credentials stay custom and never receive NVIDIA-only options',
    () async {
      SharedPreferences.setMockInitialValues({
        'summary.baseUrl': 'https://example.com/v1',
        'summary.model': 'custom-model',
        'summary.apiKey': 'synthetic-custom-key',
      });
      final controller = SummaryController(
        await SharedPreferences.getInstance(),
      );
      addTearDown(controller.dispose);
      expect(controller.effectiveApiKey, isEmpty);
      expect(controller.hasLegacyKey, isTrue);
      controller.saveCustomConfiguration(
        baseUrl: 'https://example.com/v1',
        model: 'custom-model',
        apiKey: 'synthetic-custom-key',
      );
      expect(controller.useCustomConfig, true);
      expect(controller.baseUrl, 'https://example.com/v1');
      expect(controller.effectiveApiKey, 'synthetic-custom-key');
      final body = AiGateway.requestBodyForTesting(
        controller,
        temperature: 0.1,
      );
      expect(body['temperature'], 0.1);
      expect(body.containsKey('reasoning_budget'), false);
      expect(body.containsKey('max_tokens'), false);
      controller.apiKey = '';
      expect(controller.effectiveApiKey.isEmpty, true);
      expect(controller.hasConfiguration, false);
    },
  );
  test('the NVIDIA preset requires a user key', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = SummaryController(await SharedPreferences.getInstance());
    addTearDown(controller.dispose);

    expect(
      controller.saveCustomConfiguration(
        baseUrl: SummaryController.defaultBaseUrl,
        model: SummaryController.defaultModel,
        apiKey: '',
      ),
      false,
    );
    expect(controller.hasConfiguration, false);
    expect(controller.effectiveApiKey, '');
    expect(
      controller.saveCustomConfiguration(
        baseUrl: SummaryController.defaultBaseUrl,
        model: SummaryController.defaultModel,
        apiKey: 'test-user-key',
      ),
      true,
    );
    expect(controller.effectiveApiKey, 'test-user-key');
    expect(controller.hasConfiguration, true);
    expect(controller.usesNvidiaReasoning, true);
  });
  test('AI assistant is disabled when no preference was saved', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = SummaryController(await SharedPreferences.getInstance());

    expect(controller.enabled, isFalse);
  });

  test('AI assistant preserves an explicit enabled preference', () async {
    SharedPreferences.setMockInitialValues({'summary.enabled': true});
    final controller = SummaryController(await SharedPreferences.getInstance());

    expect(controller.enabled, isTrue);
  });

  test(
    'legacy global toggle cannot grant manual or automatic Telegram access',
    () async {
      SharedPreferences.setMockInitialValues({'summary.enabled': true});
      final c = SummaryController(await SharedPreferences.getInstance());
      addTearDown(c.dispose);
      c.saveCustomConfiguration(
        baseUrl: 'https://fixture.invalid/v1',
        model: 'test',
        apiKey: 'synthetic',
      );
      expect(c.hasConfiguration, isTrue);
      expect(c.isConfigured, isFalse);
      expect(c.automaticTelegramAllowed, isFalse);
      c.enabled = true;
      expect(c.isConfigured, isTrue);
      expect(c.automaticTelegramAllowed, isFalse);
      c.aiRequestsPaused = true;
      expect(c.tryReserveAiRequest(), isFalse);
      expect(c.aiUsageRequests, 0);
      expect(c.isConfigured, isFalse);
    },
  );

  test('restoring defaults disables the AI assistant', () async {
    SharedPreferences.setMockInitialValues({'summary.enabled': true});
    final prefs = await SharedPreferences.getInstance();
    final controller = SummaryController(prefs);

    controller.restoreDefaults();

    expect(controller.enabled, isFalse);
    expect(prefs.getBool('summary.enabled'), isFalse);
  });
}
