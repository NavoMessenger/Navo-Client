// Offline Kelivo feature tests from the pinned revision.
import 'dart:io';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import '../packages/kelivo_client/test/core/services/api/builtin_tools_image_generation_test.dart'
    as f0;
import '../packages/kelivo_client/test/core/services/instruction_injection_store_test.dart'
    as f1;
import '../packages/kelivo_client/test/core/services/mcp/workspace_stdio_command_test.dart'
    as f2;
import '../packages/kelivo_client/test/core/services/mcp/workspace_stdio_transport_test.dart'
    as f3;
import '../packages/kelivo_client/test/core/services/sandbox/ios_ish_runtime_test.dart'
    as f4;
import '../packages/kelivo_client/test/core/services/media/adapters/ark_images_test.dart'
    as f5;
import '../packages/kelivo_client/test/core/services/media/adapters/dashscope_images_test.dart'
    as f6;
import '../packages/kelivo_client/test/core/services/media/adapters/gemini_images_test.dart'
    as f7;
import '../packages/kelivo_client/test/core/services/media/adapters/openai_images_test.dart'
    as f8;
import '../packages/kelivo_client/test/core/services/media/adapters/siliconflow_images_test.dart'
    as f9;
import '../packages/kelivo_client/test/features/chat/widgets/chat_selection_export_test.dart'
    as f10;
import '../packages/kelivo_client/test/features/chat/widgets/export_image_processing_test.dart'
    as f11;
import '../packages/kelivo_client/test/features/chat/widgets/message_image_export_quotes_test.dart'
    as f12;
import '../packages/kelivo_client/test/features/translate/translation_languages_test.dart'
    as f13;
import '../packages/kelivo_client/test/features/translate/translation_output_test.dart'
    as f14;
import '../packages/kelivo_client/test/features/home/services/translation_service_test.dart'
    as f15;
import '../packages/kelivo_client/test/features/chat/selection_translation_controller_test.dart'
    as f16;

void main() {
  group('builtin_tools_image_generation', () {
    setUp(() {
      final owner = ClientAccess(
        directory: Directory.systemTemp,
        namespace: 'offline-test',
        isCurrent: () => true,
        reserve: () => false,
      )..activate();
      addTearDown(owner.revoke);
    });
    f0.main();
  });
  group('instruction_injection_store', f1.main);
  group('workspace_stdio_command', f2.main);
  group('workspace_stdio_transport', f3.main);
  group('ios_ish_runtime', f4.main);
  group('ark_images', f5.main);
  group('dashscope_images', f6.main);
  group('gemini_images', f7.main);
  group('openai_images', f8.main);
  group('siliconflow_images', f9.main);
  group('chat_selection_export', f10.main);
  group('export_image_processing', f11.main);
  group('message_image_export_quotes', f12.main);
  group('translation_languages', () {
    setUp(() {
      const channel = MethodChannel('haptic_feedback');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    });
    f13.main();
  });
  group('translation_output', f14.main);
  group('translation_service', f15.main);
  group('selection_translation_controller', f16.main);
}
