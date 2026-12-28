// Offline protocol and account-scoped regression fixtures, Kelivo 2c9c19d.
import 'dart:io';
import 'package:Kelivo/core/models/composer_draft.dart';
import 'package:Kelivo/core/models/chat_input_data.dart';
import 'package:Kelivo/utils/sandbox_path_resolver.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';
import '../packages/kelivo_client/test/core/services/mcp/mcp_oauth_authorization_test.dart'
    as v0;
import '../packages/kelivo_client/test/core/services/mcp/mcp_oauth_discovery_test.dart'
    as v1;
import '../packages/kelivo_client/test/core/services/mcp/mcp_oauth_nonstandard_discovery_test.dart'
    as v2;
import '../packages/kelivo_client/test/core/services/logging/log_redactor_test.dart'
    as v4;
import '../packages/kelivo_client/test/core/services/logging/log_payload_elider_test.dart'
    as v5;
import '../packages/kelivo_client/test/core/services/logging/context_logger_test.dart'
    as v6;
import '../packages/kelivo_client/test/core/services/network/request_logger_cleanup_test.dart'
    as v7;
import '../packages/kelivo_client/test/core/services/chat/chat_service_temporary_conversation_test.dart'
    as v8;
import '../packages/kelivo_client/test/core/services/chat/chat_service_context_continuation_test.dart'
    as v9;
import '../packages/kelivo_client/test/core/services/chat/chat_service_context_revision_test.dart'
    as v10;
import '../packages/kelivo_client/test/features/stats/services/stats_aggregation_service_test.dart'
    as v11;
import '../packages/kelivo_client/test/core/database/usage_ledger_repository_test.dart'
    as v12;
import '../packages/kelivo_client/test/features/home/services/ocr_service_test.dart'
    as v14;
import '../packages/kelivo_client/test/core/services/storage/storage_image_usage_test.dart'
    as v15;
import '../packages/kelivo_client/test/core/services/storage/storage_usage_service_workspace_test.dart'
    as v16;

import '../packages/kelivo_client/test/shared/widgets/desktop_file_drop_target_test.dart'
    as more0;
import '../packages/kelivo_client/test/shared/widgets/desktop_ime_connection_test.dart'
    as more1;
import '../packages/kelivo_client/test/features/home/widgets/chat_input_bar_shortcuts_test.dart'
    as more2;
import '../packages/kelivo_client/test/conversation_request_headers_test.dart'
    as more4;
import '../packages/kelivo_client/test/custom_request_merger_test.dart'
    as more5;
import '../packages/kelivo_client/test/provider_config_custom_request_test.dart'
    as more6;

import '../packages/kelivo_client/test/features/home/services/file_upload_service_test.dart'
    as extra0;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ClientAccess owner;
  setUp(() {
    final tmp = Directory.systemTemp.createTempSync('navo-protocol-');
    owner = ClientAccess(
      directory: tmp,
      namespace: 'test-host',
      isCurrent: () => true,
      reserve: () => true,
    )..activate();
  });
  // Nested chat fixtures must close their databases before account cleanup.
  tearDown(() async {
    owner.revoke();
    final tmp = owner.directory;
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });
  test(
    'draft image, source and document survive iOS container changes',
    () async {
      final first = owner.directory;
      final old = Directory('${first.path}/old');
      final folder = Directory('${old.path}/drafts/owner');
      await folder.create(recursive: true);
      final path = '${folder.path}/review file.txt';
      await File(path).writeAsString('sample');
      SandboxPathResolver.debugSetDirs(docsDir: old.path);
      addTearDown(() => SandboxPathResolver.debugSetDirs());
      final wire = ComposerDraftInput(
        images: [DraftImage(path: path, sourcePath: path)],
        documents: [
          DocumentAttachment(
            path: path,
            fileName: 'review file.txt',
            mime: 'text/plain',
          ),
        ],
      ).toJson();
      expect(wire.toString(), isNot(contains(old.path)));
      final newRoot = await old.rename('${first.path}/new');
      SandboxPathResolver.debugSetDirs(docsDir: newRoot.path);
      final live = '${newRoot.path}/drafts/owner/review file.txt';
      expect(ComposerDraftInput.fromJson(wire).paths, [live, live, live]);
      (wire['documents'] as List).first['path'] = path;
      expect(ComposerDraftInput.fromJson(wire).documents.single.path, live);
    },
  );
  group('mcp_oauth_authorization', v0.main);
  group('mcp_oauth_discovery', v1.main);
  group('mcp_oauth_nonstandard_discovery', v2.main);
  group('log_redactor', v4.main);
  group('log_payload_elider', v5.main);
  group('context_logger', v6.main);
  group('request_logger_cleanup', v7.main);
  group('chat_service_temporary_conversation', v8.main);
  group('chat_service_context_continuation', v9.main);
  group('chat_service_context_revision', v10.main);
  group('stats_aggregation_service', v11.main);
  group('usage_ledger_repository', v12.main);
  group('ocr_service', v14.main);
  group('storage_image_usage', v15.main);
  group('storage_usage_service_workspace', v16.main);
  group('desktop_file_drop_target', more0.main);
  group('desktop_ime_connection', more1.main);
  group('chat_input_bar_shortcuts', more2.main);
  group('conversation_request_headers', more4.main);
  group('custom_request_merger', more5.main);
  group('provider_config_custom_request', more6.main);
  group('file_upload_service', extra0.main);
}
