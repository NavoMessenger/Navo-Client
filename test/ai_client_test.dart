import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/services/logging/context_logger.dart';
import 'package:Kelivo/core/services/chat/conversation_titles.dart';
import 'package:Kelivo/core/services/network/request_logger.dart';
import 'package:Kelivo/core/services/sandbox/rootfs_disk_usage.dart';
import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/api_keys.dart';
import 'package:Kelivo/core/services/api_key_manager.dart';
import 'package:Kelivo/core/models/backup.dart';
import 'package:Kelivo/core/models/backup_scope.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/backup/data_sync.dart';
import 'package:Kelivo/features/provider/widgets/share_provider_sheet.dart'
    show encodeProviderConfig;
import 'package:Kelivo/core/models/tool_permission_mode.dart';
import 'package:Kelivo/core/services/conversation_tool_permissions.dart';
import 'package:Kelivo/core/services/workspace/workspace_file_access.dart';
import 'package:Kelivo/core/services/workspace/workspace_paths.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/core/models/mobile_background_settings.dart';
import 'package:Kelivo/core/services/mobile_background.dart';
import 'package:Kelivo/l10n/app_localizations_en.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:Kelivo/navo/session.dart';
import 'package:Kelivo/navo/service_transport.dart';
import 'package:Kelivo/core/services/tts/tts_replay_cache.dart';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/client/client_store.dart';
import 'package:navo/ai/client/draft_return.dart';
import 'package:navo/ai/client/notification_inbox.dart';
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LoopbackNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..findProxy = (uri) {
        if (uri.host != '127.0.0.1') throw StateError('external_test_endpoint');
        return 'DIRECT';
      };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory base;
  var calls = 0;
  var limit = 3;
  ClientAccess access(int slot) => ClientAccess(
    directory: AccountAiVault(base, slot).data,
    namespace: 'test.$slot',
    isCurrent: () => true,
    reserve: () => ++calls <= limit,
  );
  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Navo',
      packageName: 'im.navo.test',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    base = await Directory.systemTemp.createTemp('navo-client-');
    calls = 0;
    limit = 3;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => base.path,
        );
  });
  tearDown(() async {
    ClientAccess.active?.revoke();
    await base.delete(recursive: true);
  });

  test(
    'iOS rootfs and diagnostic files stay in their selected scope',
    () async {
      final owner = access(1);
      final session = ClientSession(owner, AccountAiVault(base, 1));
      await session.open();
      try {
        final root = await iosAlpineRootfsDir();
        expect(root.path, '${owner.directory.path}/environment/alpine-rootfs');
        await root.create(recursive: true);
        await File('${root.path}/meta.db').writeAsString('sample');
        expect(await measureDirectorySize(root), 6);
        final chat = session.chat;
        final first = await chat.createConversation(title: 'One');
        await RequestLogger.setEnabled(true);
        await ContextLogger.setEnabled(true);
        const secret = 'sk-1234567890abcdefghijklmno';
        RequestLogger.logLine('{"api_key":"$secret","value":"public"}');
        void record(String id, String content) => ContextLogger.logPrepared(
          apiMessages: [
            {'role': 'user', 'content': content},
          ],
          conversationId: id,
          assistantName: 'QA',
          provider: 'loopback',
          model: 'offline',
        );
        record(first.id, 'public $secret');
        record('another', 'cross-scope text');
        await chat.createDraftConversation(temporary: true);
        expect(RequestLogger.enabled, isFalse);
        expect(ContextLogger.enabled, isFalse);
        expect(owner.permitsDiagnostics(), isFalse);
        RequestLogger.logLine('temporary text');
        record(chat.currentConversationId!, 'temporary text');
        await RequestLogger.setEnabled(false);
        await ContextLogger.setEnabled(false);
        final dir = Directory('${owner.directory.path}/logs');
        for (final name in ['logs.txt', ContextLogger.activeFileName]) {
          final file = File('${dir.path}/$name');
          final data = await file.readAsString();
          expect(data, contains('public'));
          expect(data, isNot(contains(secret)));
          expect(data, isNot(contains('temporary text')));
          expect(data, isNot(contains('cross-scope text')));
          if (name == ContextLogger.activeFileName)
            expect(jsonDecode(data), isMap);
          await file.setLastModified(
            DateTime.now().subtract(const Duration(days: 9)),
          );
        }
        await RequestLogger.cleanupLogs(
          autoDeleteDays: 7,
          maxSizeMB: 0,
          includeClosed: true,
        );
        expect(await dir.list().isEmpty, isTrue);
      } finally {
        await session.close();
      }
    },
  );

  test('AI taps wait for the matching account and leave Telegram alone', () {
    final queue = AiNotificationInbox();
    addTearDown(queue.dispose);
    expect(queue.handle('{"chat_id":123}'), isFalse);
    expect(queue.handle('navo-ai-task:navo.ai.v1.2.run-id'), isTrue);
    expect(queue.matches(2), isTrue);
    expect(queue.take(1), isNull);
    expect(queue.take(2), isNull);
    queue.handle('navo-ai-task:navo.ai.v1.2.run-id');
    expect(queue.take(2), (slot: 2, task: true, id: 'run-id'));
    expect(queue.take(2), isNull);
    queue.handle('navo-ai-chat:navo.ai.v1.2.chat-id');
    expect(queue.take(2), (slot: 2, task: false, id: 'chat-id'));
    expect(queue.handle('navo-ai-chat:navo.ai.v1.2.../invalid'), isTrue);
    expect(queue.pending, isFalse);
  });
  test(
    'workspace approvals expire on conversation change and exclude private paths',
    () async {
      final owner = access(1);
      final session = ClientSession(owner, AccountAiVault(base, 1));
      await session.open();
      try {
        final chat = session.chat;
        final first = await chat.createConversation(title: 'Workspace');
        final grants = ConversationToolPermissions.forChat(chat);
        await chat.updateConversationExtras(
          first.id,
          (extras) => ToolPermissionMode.fullAccess.applyTo(extras),
        );
        expect(grants.read(first.id)?.mode, ToolPermissionMode.requestApproval);
        await grants.setMode(first.id, ToolPermissionMode.fullAccess);
        expect(grants.read(first.id)?.mode, ToolPermissionMode.fullAccess);
        final workspace = await Directory('${base.path}/work').create();
        final file = await File('${workspace.path}/note').writeAsString('ok');
        final private = await File(
          '${base.path}/private',
        ).writeAsString('hidden');
        final paths = WorkspacePaths.native(
          workspaceHostRoot: workspace.path,
          sessionHostDir: '${base.path}/chat',
          skillsHostDir: '${base.path}/skills',
        );
        final permission = ToolCallPermission(
          toolName: 'read_file',
          toolCallId: 'sample',
          conversationId: first.id,
          readState: () => grants.read(first.id),
        );
        final scope = WorkspaceFileAccess(
          paths: paths,
          permission: permission,
          arguments: const {},
        );
        final result = await scope.resolve('note', null);
        expect(await File(result.hostPath).readAsString(), 'ok');
        expect(await file.exists(), isTrue);
        await expectLater(
          scope.resolve(private.path, null),
          throwsA(isA<ToolPermissionException>()),
        );
        if (!Platform.isWindows) {
          await Link('${workspace.path}/outside').create(private.path);
          await expectLater(
            scope.resolve('outside', null),
            throwsA(isA<ToolPermissionException>()),
          );
        }
        await chat.createConversation(title: 'Other');
        expect(grants.read(first.id)?.mode, ToolPermissionMode.requestApproval);
        await expectLater(
          grants.setMode(first.id, ToolPermissionMode.fullAccess),
          throwsStateError,
        );
        owner.revoke();
        expect(permission.check, throwsA(isA<ToolPermissionException>()));
        expect(calls, 0);
      } finally {
        await session.close();
      }
    },
  );

  test(
    'model key rotation is account-local and never falls back to a disabled key',
    () {
      const first = ApiKeyConfig(
        id: 'first',
        key: 'test-1',
        createdAt: 0,
        updatedAt: 0,
      );
      final second = first.copyWith(id: 'second', key: 'test-2');
      final cfg = ProviderConfig.defaultsFor('OpenAI').copyWith(
        multiKeyEnabled: true,
        apiKey: 'not-for-rotation',
        apiKeys: [first, second],
      );
      final a = access(1)..activate();
      expect(ApiKeyManager().effectiveKeyForProvider(cfg), first.key);
      a.revoke();
      access(2).activate();
      expect(ApiKeyManager().effectiveKeyForProvider(cfg), first.key);
      expect(ApiKeyManager().effectiveKeyForProvider(cfg), second.key);
      expect(
        () => ApiKeyManager().effectiveKeyForProvider(
          cfg.copyWith(
            apiKeys: [
              first.copyWith(isEnabled: false),
              second.copyWith(status: ApiKeyStatus.disabled),
            ],
          ),
        ),
        throwsStateError,
      );
    },
  );
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test(
      'background generation on $platform is opt-in, private and revoked on account close',
      () async {
        final a = access(1)..activate();
        const channel = MethodChannel('test.ai.background');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final snapshots = <Map>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'sync') return null;
          snapshots.add(call.arguments as Map);
          return {'serviceActive': true};
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final service = MobileBackgroundCoordinator(
          channel: channel,
          platform: platform,
        );
        final l = AppLocalizationsEn();
        await service.configure(const MobileBackgroundSettings(), l);
        var cancelled = 0;
        await service.start(
          id: 'transfer',
          conversationId: 'private-conversation',
          title: 'private-title',
          cancel: () async {
            cancelled++;
          },
        );
        expect(snapshots.last['enabled'], false);
        expect(snapshots.last['ids'], isEmpty);
        await service.configure(
          const MobileBackgroundSettings(
            androidEnabled: true,
            iosEnabled: true,
          ),
          l,
        );
        expect(snapshots.last['enabled'], true);
        expect(snapshots.last['ids'], ['transfer']);
        if (platform == TargetPlatform.iOS) {
          expect(snapshots.last['liveActivity'], isFalse);
          await service.configure(
            const MobileBackgroundSettings(
              iosEnabled: true,
              liveActivitiesEnabled: true,
            ),
            l,
          );
          final count = snapshots.length;
          await service.retryLiveActivity();
          expect(snapshots.length, count + 1);
          expect(snapshots.last['liveActivity'], isTrue);
          expect(snapshots.last['ids'], ['transfer']);
          expect(cancelled, 0);
        }
        expect(snapshots.toString(), isNot(contains('private-')));
        await messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('interrupted', {
              'ids': ['transfer'],
              'reason': 'expired',
            }),
          ),
          (_) {},
        );
        expect(cancelled, 1);
        a.revoke();
        await service.shutdown();
        expect(snapshots.last['enabled'], false);
        expect(snapshots.last['ids'], isEmpty);
        final count = snapshots.length;
        await service.finish('transfer', BackgroundTaskOutcome.completed);
        expect(snapshots.length, count);
        expect(calls, 0);
      },
    );
  }

  test(
    'per-account encrypted secrets survive reopen without leaking to backups',
    () async {
      final first = AccountAiVault(base, 1), second = AccountAiVault(base, 2);
      const key = 'provider_configs_v1';
      final config = jsonEncode({
        'demo': 'fixture-credential',
        AccountAiVault.personal: 'linked-only',
      });
      await first.write({key: config});
      expect(jsonDecode((await first.read())[key] as String), {
        'demo': 'fixture-credential',
      });
      expect(await second.read(), isEmpty);
      final file = File('${first.directory.path}/services.bin');
      expect(
        latin1.decode(await file.readAsBytes()),
        isNot(contains('fixture-credential')),
      );
      await second.directory.create(recursive: true);
      await file.copy('${second.directory.path}/services.bin');
      await expectLater(second.read(), throwsStateError);
    },
  );
  test('conversation titles remove filler and avoid placeholder responses', () {
    expect(ConversationTitles.local('你好，请帮我规划西安三日游！'), '规划西安三日游');
    expect(ConversationTitles.clean('标题：**西安三日游**\n其他说明'), '西安三日游');
    expect(ConversationTitles.clean('新对话'), isEmpty);
    expect(ConversationTitles.clean('New Chat'), isEmpty);
    expect(
      ConversationTitles.clean('<think>irrelevant</think>「iOS 电池优化」'),
      'iOS 电池优化',
    );
    expect(ConversationTitles.clean('🌲' * 60), '${'🌲' * 35}…');
  });
  test(
    'offline repair names old conversations without moving them or making requests',
    () async {
      final session = ClientSession(access(1), AccountAiVault(base, 1));
      await session.open();
      try {
        final chat = session.chat;
        final old = await chat.createConversation(title: '新对话');
        await chat.addMessage(
          conversationId: old.id,
          role: 'user',
          content: '请帮我规划西安三日游',
        );
        final untouched = await chat.createConversation(title: 'My own title');
        await chat.addMessage(
          conversationId: untouched.id,
          role: 'user',
          content: 'hello',
        );
        final ids = chat.getAllConversations().map((c) => c.id).toList();
        final stamp = chat.getConversation(old.id)!.updatedAt;
        await ConversationTitles.backfill(chat, () => true);
        expect(chat.getConversation(old.id)!.title, '规划西安三日游');
        expect(chat.getConversation(old.id)!.updatedAt, stamp);
        expect(chat.getConversation(untouched.id)!.title, 'My own title');
        expect(chat.getAllConversations().map((c) => c.id), ids);
        await chat.renameConversation(old.id, '自己命名');
        await chat.renameConversation(
          old.id,
          '迟到的结果',
          expectedTitle: '规划西安三日游',
          preserveUpdatedAt: true,
        );
        expect(chat.getConversation(old.id)!.title, '自己命名');
        expect(calls, 0);
      } finally {
        await session.close();
      }
    },
  );

  test(
    'a real session keeps conversation, credentials and usage account-local',
    () async {
      ClientSession build(int slot) =>
          ClientSession(access(slot), AccountAiVault(base, slot));
      const key = 'provider_configs_v1';
      const config = '{"demo":"test-only-credential"}';
      final one = build(1);
      await one.open();
      try {
        await one.preferences.setString(key, config);
        await one.preferences.setString(
          'assistants_v1',
          Assistant.encodeList([
            const Assistant(
              id: 'a',
              name: 'local',
              customHeaders: [
                {'name': 'x-custom', 'value': 'test-only-credential'},
              ],
              customBody: [
                {'name': 'arg', 'value': 'test-only-credential'},
              ],
            ),
          ]),
        );
        final c = await one.chat.createConversation(title: 'local test');
        await one.chat.addMessage(
          conversationId: c.id,
          role: 'assistant',
          content: 'answer',
        );
        expect(one.lastAnswer, 'answer');
      } finally {
        await one.close();
      }
      expect(one.lastAnswer, isNull);
      final two = build(2);
      await two.open();
      try {
        expect(two.preferences.getString(key), isNull);
        expect(two.lastAnswer, isNull);
        await two.chat.init();
        expect(two.chat.currentConversationId, isNull);
      } finally {
        await two.close();
      }
      final again = build(1);
      await again.open();
      try {
        expect(again.preferences.getString(key), config);
        final restored = Assistant.decodeList(
          again.preferences.getString('assistants_v1')!,
        ).single;
        expect(restored.name, 'local');
        expect(restored.customHeaders.single['value'], 'test-only-credential');
        expect(restored.customBody.single['value'], 'test-only-credential');
        expect(calls, 0);
      } finally {
        await again.close();
      }
      await for (final f in one.access.directory.list(recursive: true)) {
        if (f is File)
          expect(
            latin1
                .decode(await f.readAsBytes())
                .contains('test-only-credential'),
            isFalse,
            reason: f.path,
          );
      }
    },
  );
  test(
    'local backup excludes service secrets and restores after a cold reopen',
    () async {
      ClientSession create(int slot) =>
          ClientSession(access(slot), AccountAiVault(base, slot));
      DataSync service(ClientSession c) => DataSync(
        chatService: c.chat,
        businessRepository: c.lease.businessRepository,
        businessPreferences: c.preferences,
      );
      const config = WebDavConfig();
      final first = create(3);
      final output = File('${base.path}/transfer.zip');
      await first.open();
      try {
        final chat = await first.chat.createConversation(title: 'backed up');
        await first.chat.addMessage(
          conversationId: chat.id,
          role: 'user',
          content: 'test chat',
        );
        await first.preferences.setString(
          'provider_configs_v1',
          '{"p":{"apiKey":"test-private-key"}}',
        );
        final zip = await service(first).exportToFile(config);
        await zip.copy(output.path);
        final archive = ZipDecoder().decodeBytes(await output.readAsBytes());
        final manifest = jsonDecode(
          utf8.decode(archive.findFile('manifest.json')!.content),
        );
        expect(manifest['secretsIncluded'], false);
        for (final entry in archive.files.where((e) => e.isFile)) {
          expect(
            latin1.decode(entry.content).contains('test-private-key'),
            isFalse,
            reason: entry.name,
          );
        }
      } finally {
        await first.close();
      }
      final other = create(4);
      await other.open();
      try {
        await other.chat.init();
        await other.preferences.setString(
          'provider_configs_v1',
          '{"p":{"apiKey":"kept-local"}}',
        );
        await service(other).restoreFromLocalFile(output, config);
      } finally {
        await other.close();
      }
      final restored = create(4);
      await restored.open();
      try {
        await restored.chat.init();
        expect(
          restored.chat.getAllConversations().any(
            (c) => c.title == 'backed up',
          ),
          isTrue,
        );
        expect(
          restored.preferences.getString('provider_configs_v1'),
          contains('kept-local'),
        );
        expect(calls, 0);
      } finally {
        await restored.close();
      }
    },
  );
  test(
    'speech HTTP, replay and sockets are scoped to the active account',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final closed = Completer<void>();
      var requests = 0;
      server.listen((req) async {
        requests++;
        if (WebSocketTransformer.isUpgradeRequest(req)) {
          final socket = await WebSocketTransformer.upgrade(req);
          socket.listen((_) {}, onDone: () => closed.complete());
          return;
        }
        await req.drain<void>();
        req.response.write('sample');
        await req.response.close();
      });
      final uri = Uri.parse('http://127.0.0.1:${server.port}/audio');
      final first = access(1)..activate();
      final http = ServiceTransport(first);
      expect((await http.post(uri)).body, 'sample');
      expect(calls, 1);
      await expectLater(
        ServiceTransport.connect(first, Uri.parse('ws://example.org'), {}),
        throwsStateError,
      );
      expect(calls, 1);
      await ServiceTransport.connect(first, uri.replace(scheme: 'ws'), {});
      expect(calls, 2);
      Future<File> render() => TtsReplayCache().audioFile(
        key: 'same-utterance',
        generate: (path, client, cancelled) async {
          final response = await client.post(uri);
          return File('$path.wav').writeAsBytes(response.bodyBytes);
        },
      );
      final one = await render();
      expect(await render().then((f) => f.path), one.path);
      expect(calls, 3);
      await expectLater(http.post(uri), throwsStateError);
      first.revoke();
      await closed.future.timeout(const Duration(seconds: 3));
      limit = 9;
      access(2).activate();
      await expectLater(http.post(uri), throwsStateError);
      final two = await render();
      expect(two.path, isNot(one.path));
      expect(requests, 4);
    }, _LoopbackNetwork()),
  );
  test(
    'real SSE request uses personal key, quota and revocation before dispatch',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var sent = 0;
      server.listen((req) async {
        sent++;
        expect(req.headers.value('authorization'), 'Bearer local-fixture');
        final body = jsonDecode(await utf8.decoder.bind(req).join());
        expect(body['messages'].last['content'], 'hello');
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.write(
          'data: {"choices":[{"index":0,"delta":{"content":"hi"}}]}\n\ndata: [DONE]\n\n',
        );
        await req.response.close();
      });
      limit = 1;
      final a = access(1)..activate();
      Stream<StreamChunk> call(String baseUrl, String key) =>
          ChatApiService.sendMessageStream(
            config: ProviderConfig.defaultsFor('OpenAI').copyWith(
              baseUrl: baseUrl,
              apiKey: key,
              enabled: true,
              models: ['fixture'],
            ),
            modelId: 'fixture',
            messages: [
              {'role': 'user', 'content': 'hello'},
            ],
          );
      final endpoint = 'http://127.0.0.1:${server.port}/v1';
      await expectLater(
        call('https://invalid.test', '').toList(),
        throwsStateError,
      );
      await expectLater(
        call('http://invalid.test', 'x').toList(),
        throwsStateError,
      );
      expect(calls, 0);
      final result = await call(endpoint, 'local-fixture').toList();
      expect(result.whereType<TextDelta>().map((c) => c.text).join(), 'hi');
      await expectLater(
        call(endpoint, 'local-fixture').toList(),
        throwsA(anything),
      );
      a.revoke();
      await expectLater(
        call(endpoint, 'local-fixture').toList(),
        throwsStateError,
      );
      expect(sent, 1);
      expect(calls, 2);
    }, _LoopbackNetwork()),
  );
  test(
    'sharing never exports a key or URL credential, even in a QR payload',
    () {
      final cfg = ProviderConfig.defaultsFor('OpenAI').copyWith(
        apiKey: 'private-key',
        baseUrl: 'https://server.invalid/v1?token=confidential',
        customHeaders: [
          {'name': 'x-secret', 'value': 'hidden'},
        ],
      );
      final code = encodeProviderConfig(cfg);
      final data = jsonDecode(utf8.decode(base64Decode(code.split(':').last)));
      expect(data, {'name': 'OpenAI', 'apiKey': '', 'type': 'openai'});
      final all = BackupScope.fromJson({
        for (final c in BackupCategory.values) c.name: true,
      });
      for (final c in BackupScope.privateCategories) {
        expect(all.withCategory(c, true).includes(c), isFalse);
      }
      expect(all.includes(BackupCategory.chats), isTrue);
    },
  );

  test(
    'linked personal configuration is resolved only for the original server',
    () {
      final a = ClientAccess(
        directory: base,
        namespace: 'test',
        isCurrent: () => true,
        reserve: () => true,
        resolveCredential: (uri) =>
            uri.host == 'original.test' ? 'linked-secret' : null,
      )..activate();
      final headers = {
        'Authorization': 'Bearer ${ClientAccess.credentialReference}',
      };
      expect(
        () =>
            a.applyCredential(Uri.parse('https://changed.test/path'), headers),
        throwsStateError,
      );
      a.applyCredential(
        Uri.parse('https://original.test/v1/chat/completions'),
        headers,
      );
      expect(headers['Authorization'], 'Bearer linked-secret');
      a.revoke();
      expect(
        () => a.applyCredential(Uri.parse('https://original.test/v1/'), {}),
        throwsStateError,
      );
    },
  );

  test(
    'protocol adapters can stream locally and cannot silently drop an image',
    () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}/v1';
      server.listen((request) async {
        await request.drain();
        final path = request.uri.path;
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        if (path.endsWith('/messages')) {
          request.response.write(
            'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}\n\nevent: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"claude"}}\n\nevent: message_stop\ndata: {"type":"message_stop"}\n\n',
          );
        } else if (path.endsWith('/responses')) {
          request.response.write(
            'event: response.output_text.delta\ndata: {"type":"response.output_text.delta","delta":"responses","output_index":0,"content_index":0}\n\nevent: response.completed\ndata: {"type":"response.completed","response":{"id":"local","status":"completed","output":[]}}\n\n',
          );
        } else if (path.contains('streamGenerateContent')) {
          request.response.write(
            'data: {"candidates":[{"content":{"parts":[{"text":"gemini"}],"role":"model"},"finishReason":"STOP"}]}\n\n',
          );
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      access(1).activate();
      Future<String> invoke(
        String name,
        String model, {
        bool responses = false,
        bool media = false,
      }) async {
        final cfg = ProviderConfig.defaultsFor(name).copyWith(
          enabled: true,
          baseUrl: url,
          apiKey: 'loopback-credential',
          models: [model],
          useResponseApi: responses,
        );
        final chunks = await ChatApiService.sendMessageStream(
          config: cfg,
          modelId: model,
          userImagePaths: media ? ['fixture.png'] : null,
          messages: [
            {'role': 'user', 'content': 'Hello'},
          ],
        ).toList();
        return chunks.whereType<TextDelta>().map((c) => c.text).join();
      }

      await expectLater(
        invoke('DeepSeek', 'deepseek-chat', media: true),
        throwsUnsupportedError,
      );
      expect(calls, 0);
      expect(await invoke('Claude', 'claude-sonnet-4-5'), 'claude');
      expect(
        await invoke('OpenAI', 'gpt-4o-mini', responses: true),
        'responses',
      );
      expect(await invoke('Gemini', 'gemini-2.5-flash'), 'gemini');
      expect(calls, 3);
    }, _LoopbackNetwork()),
  );
  test(
    'appended plain text does not extend a final link and undo is versioned',
    () {
      final input = EmojiTextEditingController()..insertText('link');
      addTearDown(input.dispose);
      input.applyTextUrl('https://example.test', start: 0, end: 4);
      final draft = DraftReturn(input, 1);
      expect(draft.append(input, 1, 'plain'), isTrue);
      expect(input.toFormatted().$2.single['length'], 4);
      final after = input.value;
      input.insertText('x');
      input.value = after;
      expect(draft.undo(input, 1), isFalse);
    },
  );
  test(
    'draft return preserves entities and refuses stale, oversized or repeated writes',
    () {
      final input = EmojiTextEditingController()
        ..insertText('hello')
        ..insertCustomEmoji(42, '😀');
      addTearDown(input.dispose);
      input.formatRange(0, 5, 'textEntityTypeBold');
      final before = input.toFormatted();
      final draft = DraftReturn(input, 'chat');
      expect(draft.append(input, 'other', 'world'), isFalse);
      expect(draft.append(input, 'chat', 'x' * 4096), isFalse);
      expect(draft.append(input, 'chat', 'world'), isTrue);
      expect(input.toFormatted().$1, 'hello😀\nworld');
      expect(input.toFormatted().$2, before.$2);
      expect(draft.append(input, 'chat', 'again'), isFalse);
      expect(draft.undo(input, 'chat'), isTrue);
      expect(input.toFormatted().$1, before.$1);
      expect(input.toFormatted().$2, before.$2);
      final pending = DraftReturn(input, 1);
      input.insertText('updated');
      expect(pending.append(input, 1, 'lost'), isFalse);
    },
  );
}
