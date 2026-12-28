// Isolated upstream contracts. No remote services or personal credentials.
import 'dart:io';

import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';

import '../packages/kelivo_client/test/core/services/search/anysearch_search_service_test.dart'
    as c0;
import '../packages/kelivo_client/test/core/services/search/bing_search_service_test.dart'
    as c1;
import '../packages/kelivo_client/test/core/services/search/brave_search_service_test.dart'
    as c2;
import '../packages/kelivo_client/test/core/services/search/deepseek_search_service_test.dart'
    as c3;
import '../packages/kelivo_client/test/core/services/search/doubao_search_service_test.dart'
    as c4;
import '../packages/kelivo_client/test/core/services/search/duckduckgo_search_service_test.dart'
    as c5;
import '../packages/kelivo_client/test/core/services/search/exa_mcp_search_service_test.dart'
    as c6;
import '../packages/kelivo_client/test/core/services/search/four_get_search_service_test.dart'
    as c7;
import '../packages/kelivo_client/test/core/services/search/grok_search_service_test.dart'
    as c8;
import '../packages/kelivo_client/test/core/services/search/kagi_search_service_test.dart'
    as c9;
import '../packages/kelivo_client/test/core/services/search/keenable_search_service_test.dart'
    as c10;
import '../packages/kelivo_client/test/core/services/search/kimi_search_service_test.dart'
    as c11;
import '../packages/kelivo_client/test/core/services/search/parallel_search_service_test.dart'
    as c12;
import '../packages/kelivo_client/test/core/services/search/provider_web_fetch_test.dart'
    as c13;
import '../packages/kelivo_client/test/core/services/search/querit_search_service_test.dart'
    as c14;
import '../packages/kelivo_client/test/core/services/search/search_api_key_rotator_test.dart'
    as c15;
import '../packages/kelivo_client/test/core/services/search/search_service_usage_service_test.dart'
    as c16;
import '../packages/kelivo_client/test/core/services/search/serper_search_service_test.dart'
    as c17;
import '../packages/kelivo_client/test/core/services/search/stepfun_firecrawl_tinyfish_search_test.dart'
    as c18;
import '../packages/kelivo_client/test/core/services/search/you_search_service_test.dart'
    as c19;
import '../packages/kelivo_client/test/core/services/tts/network_tts_test.dart'
    as c20;
import '../packages/kelivo_client/test/core/services/tts/tts_playback_timeline_test.dart'
    as c21;
import '../packages/kelivo_client/test/core/services/tts/tts_text_chunker_test.dart'
    as c22;
import '../packages/kelivo_client/test/core/services/tts/tts_text_selection_test.dart'
    as c23;
import '../packages/kelivo_client/test/core/services/tts/volcengine_tts_test.dart'
    as c24;
import '../packages/kelivo_client/test/core/services/asr/asr_service_options_test.dart'
    as c25;
import '../packages/kelivo_client/test/core/services/asr/audio_transcription_asr_test.dart'
    as c26;
import '../packages/kelivo_client/test/core/services/asr/cloud_asr_service_test.dart'
    as c27;
import '../packages/kelivo_client/test/core/services/asr/qwen_audio_http_asr_test.dart'
    as c28;
import '../packages/kelivo_client/test/core/services/backup/backup_zip_directory_test.dart'
    as c29;
import '../packages/kelivo_client/test/core/services/backup/chatbox_backup_archive_test.dart'
    as c30;
import '../packages/kelivo_client/test/core/services/backup/chatbox_importer_isolate_parse_test.dart'
    as c31;
import '../packages/kelivo_client/test/core/services/backup/cherry_importer_isolate_parse_test.dart'
    as c32;
import '../packages/kelivo_client/test/core/services/backup/local_snapshot_schedule_test.dart'
    as c33;
import '../packages/kelivo_client/test/core/services/backup/restore_archive_pruner_test.dart'
    as c34;
import '../packages/kelivo_client/test/core/services/backup/s3_bucket_list_fallback_test.dart'
    as c35;
import '../packages/kelivo_client/test/core/services/workspace/edit_matchers_test.dart'
    as c36;
import '../packages/kelivo_client/test/core/services/workspace/environment_output_redactor_test.dart'
    as c37;
import '../packages/kelivo_client/test/core/services/workspace/output_buffer_test.dart'
    as c38;
import '../packages/kelivo_client/test/core/services/workspace/unified_diff_test.dart'
    as c39;
import '../packages/kelivo_client/test/core/services/workspace/workspace_paths_test.dart'
    as c40;

class _LocalOnly extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (!ClientAccess.isLoopback(uri))
            throw StateError('external_test_endpoint');
          return 'DIRECT';
        };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late HttpOverrides? previous;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('navo-ai-module-');
    previous = HttpOverrides.current;
    HttpOverrides.global = _LocalOnly();
    ClientAccess(
      directory: Directory('${root.path}/data'),
      namespace: 'test.1',
      isCurrent: () => true,
      reserve: () => true,
    ).activate();
  });
  tearDown(() async {
    ClientAccess.active?.revoke();
    HttpOverrides.global = previous;
    await root.delete(recursive: true);
  });
  group('search/anysearch_search_service', c0.main);
  group('search/bing_search_service', c1.main);
  group('search/brave_search_service', c2.main);
  group('search/deepseek_search_service', c3.main);
  group('search/doubao_search_service', c4.main);
  group('search/duckduckgo_search_service', c5.main);
  group('search/exa_mcp_search_service', c6.main);
  group('search/four_get_search_service', c7.main);
  group('search/grok_search_service', c8.main);
  group('search/kagi_search_service', c9.main);
  group('search/keenable_search_service', c10.main);
  group('search/kimi_search_service', c11.main);
  group('search/parallel_search_service', c12.main);
  group('search/provider_web_fetch', c13.main);
  group('search/querit_search_service', c14.main);
  group('search/search_api_key_rotator', c15.main);
  group('search/search_service_usage_service', c16.main);
  group('search/serper_search_service', c17.main);
  group('search/stepfun_firecrawl_tinyfish_search', c18.main);
  group('search/you_search_service', c19.main);
  group('tts/network_tts', c20.main);
  group('tts/tts_playback_timeline', c21.main);
  group('tts/tts_text_chunker', c22.main);
  group('tts/tts_text_selection', c23.main);
  group('tts/volcengine_tts', c24.main);
  group('asr/asr_service_options', c25.main);
  group('asr/audio_transcription_asr', c26.main);
  group('asr/cloud_asr_service', c27.main);
  group('asr/qwen_audio_http_asr', c28.main);
  group('backup/backup_zip_directory', c29.main);
  group('backup/chatbox_backup_archive', c30.main);
  group('backup/chatbox_importer_isolate_parse', c31.main);
  group('backup/cherry_importer_isolate_parse', c32.main);
  group('backup/local_snapshot_schedule', c33.main);
  group('backup/restore_archive_pruner', c34.main);
  group('backup/s3_bucket_list_fallback', c35.main);
  group('workspace/edit_matchers', c36.main);
  group('workspace/environment_output_redactor', c37.main);
  group('workspace/output_buffer', c38.main);
  group('workspace/unified_diff', c39.main);
  group('workspace/workspace_paths', c40.main);
}
