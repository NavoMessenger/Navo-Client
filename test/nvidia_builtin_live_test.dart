// Opt-in smoke test. Uses synthetic text only; never uses chat contents.
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/ai/ai_gateway.dart';
import 'package:navo/summary/summary_controller.dart';

class _LiveHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'NVIDIA completion and SSE both return final answer',
    () async {
      SharedPreferences.setMockInitialValues({'summary.enabled': true});
      final controller = SummaryController(
        await SharedPreferences.getInstance(),
      );
      controller.saveCustomConfiguration(
        baseUrl: SummaryController.defaultBaseUrl,
        model: SummaryController.defaultModel,
        apiKey: Platform.environment['NAVO_TEST_PERSONAL_API_KEY'] ?? '',
      );
      controller.enabled = true;
      addTearDown(controller.dispose);
      if (!controller.hasConfiguration) {
        throw StateError('Set NAVO_TEST_PERSONAL_API_KEY for the live test.');
      }
      await HttpOverrides.runWithHttpOverrides(() async {
        final answer = await AiGateway.complete(
          controller: controller,
          system: 'Reply with exactly OK.',
          user: 'Connection test.',
          allowRetry: false,
        );
        expect(answer.trim() == 'OK', true);
        final streamed = await AiGateway.streamComplete(
          controller: controller,
          system: 'Reply with exactly OK.',
          user: 'Connection test.',
        ).join();
        expect(streamed.trim() == 'OK', true);
      }, _LiveHttp());
    },
    skip: Platform.environment['NAVO_NVIDIA_LIVE'] != '1',
    timeout: const Timeout(Duration(minutes: 7)),
  );
}
