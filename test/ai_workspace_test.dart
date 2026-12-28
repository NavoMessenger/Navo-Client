import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/models/assistant.dart';
import 'package:Kelivo/core/models/environment_state.dart';
import 'package:Kelivo/core/models/tool_permission_mode.dart';
import 'package:Kelivo/core/providers/environment_provider.dart';
import 'package:Kelivo/core/services/api/google_service_account_auth.dart';
import 'package:Kelivo/core/services/conversation_tool_permissions.dart';
import 'package:Kelivo/core/services/incoming_share_service.dart';
import 'package:Kelivo/core/services/sandbox/environment_manager.dart';
import 'package:Kelivo/core/services/sandbox/workspace_channel.dart';
import 'package:Kelivo/core/services/workspace/desktop_process_runtime.dart';
import 'package:Kelivo/core/services/workspace/workspace_runtime.dart';
import 'package:Kelivo/features/home/services/health_data_selection.dart';
import 'package:Kelivo/features/home/services/local_tools_service.dart';
import 'package:Kelivo/features/home/services/tool_approval_service.dart';
import 'package:Kelivo/features/workspace/widgets/environment/environment_labels.dart';
import 'package:Kelivo/l10n/app_localizations_zh.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory data;
  late Directory folder;
  late ClientAccess owner;
  late int requests;
  setUp(() async {
    data = await Directory.systemTemp.createTemp('navo-ai-check');
    folder = await Directory(
      '${data.path}/workspaces/test/files',
    ).create(recursive: true);
    requests = 0;
    owner = ClientAccess(
      directory: data,
      namespace: 'local',
      isCurrent: () => true,
      reserve: () {
        requests++;
        return true;
      },
    )..activate();
  });
  tearDown(() async {
    owner.revoke();
    await data.delete(recursive: true);
  });

  test('folder summary counts active grants and flags lost access', () {
    final labels = AppLocalizationsZh();
    const read = Mount(host: '/a', guest: '/mounts/a', readOnly: true);
    const write = Mount(host: '/b', guest: '/mounts/b');
    expect(workspaceMountSummary(labels, [], 0), '尚未挂载文件夹');
    expect(workspaceMountSummary(labels, [read], 1), '只读 1');
    expect(workspaceMountSummary(labels, [read, write], 2), '只读 1 · 读写 1');
    expect(
      workspaceMountSummary(labels, [write], 2),
      '读写 1 · ${labels.workspaceMountInactive}',
    );
    expect(workspaceMountSummary(labels, [], 1), labels.workspaceMountInactive);
  });

  test(
    'Vertex rejects a substituted token URL before signing or charging',
    () async {
      final value = GoogleServiceAccountCredentials(
        clientEmail: 'example@test.invalid',
        privateKey: 'not a key',
        tokenUri: 'https://invalid.example/token',
      );
      await expectLater(
        GoogleServiceAccountAuth.getAccessToken(value),
        throwsStateError,
      );
      expect(requests, 0);
    },
  );
  test(
    'iSH status is bound to the active account and revoked on exit',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const method = MethodChannel(kWorkspaceMethodChannel);
      final channel = WorkspaceChannel();
      messenger.setMockMethodCallHandler(method, (call) async {
        expect(call.method, 'probe');
        expect(call.arguments['navoOwner'], owner.runtimeToken);
        return {
          'supported': true,
          'engine': 'ish',
          'installed': true,
          'abi': 'arm64',
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(method, null));
      expect((await channel.probe()).supported, isTrue);
      owner.revoke();
      await expectLater(channel.probe(), throwsStateError);
    },
  );
  test(
    'a 4 MiB share becomes a draft and stays pending until acknowledged',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.incoming_share');
      final service = IncomingShareService();
      // Same content as the attachment used by the iPhone share extension test.
      final fixture = 'A' * (4 * 1024 * 1024 + 17);
      final source = await File(
        '${data.path}/sample.txt',
      ).writeAsString(fixture);
      final acknowledged = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'acknowledgeShares') {
          acknowledged.addAll(List<String>.from(call.arguments as List));
          return null;
        }
        expect(call.method, 'getPendingShares');
        return [
          if (acknowledged.isEmpty)
            {
              'id': 'delivery-1',
              'text': 'Navo',
              'files': [
                {
                  'path': source.path,
                  'name': '../sample.txt',
                  'mime': 'text/plain',
                },
              ],
            },
        ];
      });
      addTearDown(() {
        service.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect((await service.pending()).single.id, 'delivery-1');
      final replay = await service.pending();
      final draft = await service.prepare(replay, uploadDirectory: folder);
      expect(draft.text, 'Navo');
      expect(draft.documents.single.fileName, 'sample.txt');
      final copy = File(draft.documents.single.path);
      expect(copy.parent.path, folder.path);
      expect(await copy.readAsString() == fixture, isTrue);
      expect(acknowledged, isEmpty);
      await service.acknowledge(replay);
      expect(acknowledged, ['delivery-1']);
      expect(await service.pending(), isEmpty);
      expect(await source.readAsString() == fixture, isTrue);
      expect(requests, 0);
    },
  );

  test(
    'folder cancellation keeps the picker reusable and foreign grants never reach native code',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      const method = MethodChannel(kWorkspaceMethodChannel);
      final channel = WorkspaceChannel();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(method, null);
      });
      var attempts = 0;
      messenger.setMockMethodCallHandler(method, (call) async {
        expect(call.arguments['navoOwner'], owner.runtimeToken);
        expect(call.method, 'pickDirectory');
        if (++attempts == 1) return null;
        return {'path': folder.path, 'token': 'scoped-token'};
      });
      expect(await channel.pickDirectory(), isNull);
      final grant = (await channel.pickDirectory())!;
      expect(grant.access.platform, 'iOS');
      expect(grant.access.token, 'scoped-token');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await expectLater(
        channel.resolveDirectory(grant.access),
        throwsA(isA<WorkspaceChannelException>()),
      );
      await channel.releaseDirectory(grant.access);
      expect(attempts, 2);
      owner.revoke();
      await expectLater(channel.pickDirectory(), throwsStateError);
      expect(requests, 0);
    },
  );

  test(
    'iOS reconciles the account installation and refreshed container without reinstalling',
    () async {
      final env = _Environment();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const method = MethodChannel(kWorkspaceMethodChannel);
      var installed = true;
      var root = '/first/Alpine';
      var supported = true;
      var needsRestart = false;
      var probes = 0;
      messenger.setMockMethodCallHandler(method, (call) async {
        expect(call.method, 'probe');
        expect(call.arguments['navoOwner'], owner.runtimeToken);
        probes++;
        return {
          'supported': supported,
          'installed': installed,
          'engine': 'ish',
          'rootfsDir': root,
          'rootfsVersion': 'alpine-test',
          'needsRestart': needsRestart,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(method, null));
      final manager = IosRootfsManager(channel: WorkspaceChannel(), env: env);
      await manager.recoverInterruptedInstall();
      expect(env.state.phase, EnvironmentPhase.ready);
      expect(env.state.rootfsDir, root);
      final installedAt = env.state.installedAt;
      root = '/moved/Alpine';
      await manager.recoverInterruptedInstall();
      expect(env.state.rootfsDir, root);
      expect(env.state.installedAt, installedAt);
      await manager.recoverInterruptedInstall();
      expect(env.writes, 2);
      supported = false;
      installed = false;
      await manager.recoverInterruptedInstall();
      expect(env.state.phase, EnvironmentPhase.ready);
      supported = true;
      await manager.recoverInterruptedInstall();
      expect(env.state.phase, EnvironmentPhase.notInstalled);
      needsRestart = true;
      await manager.recoverInterruptedInstall();
      expect(env.state.phase, EnvironmentPhase.needsRestart);
      expect(probes, 6);
      expect(requests, 0);
    },
  );

  test(
    'HealthKit requires single-use approval even in full access mode',
    () async {
      final approvals = ToolApprovalService();
      addTearDown(approvals.dispose);
      var assistant = const Assistant(
        id: 'me',
        name: 'test',
        healthDataTypeIds: ['steps', 'sleep'],
        localToolIds: [LocalToolNames.healthSummary],
      );
      Future<Assistant> ask() => HealthDataSelection.authorizeSummary(
        ToolCallPermission(
          toolCallId: 'request',
          toolName: LocalToolNames.healthSummary,
          conversationId: 'chat',
          assistantId: 'me',
          approvals: approvals,
          readState: () => const ToolPermissionState(
            mode: ToolPermissionMode.fullAccess,
            assistantId: 'me',
          ),
        ),
        () => assistant,
        ['steps', 'weight'],
      );
      final first = ask();
      expect(approvals.pendingRequests.single.allowFullAccess, isFalse);
      expect(approvals.pendingRequests.single.arguments, {
        'types': ['steps'],
      });
      approvals.approve('request', conversationId: 'chat');
      expect((await first).healthDataTypeIds, ['steps']);
      final changed = ask();
      assistant = assistant.copyWith(healthDataTypeIds: ['steps', 'weight']);
      approvals.approve('request', conversationId: 'chat');
      await expectLater(changed, throwsA(isA<ToolPermissionException>()));
      final denied = ask();
      approvals.deny('request', conversationId: 'chat');
      await expectLater(denied, throwsA(isA<ToolPermissionException>()));
      expect(requests, 0);
    },
  );

  group('Mac workspace', () {
    test('file access stays inside the selected workspace', () async {
      final runner = DesktopProcessRuntime();
      final private = await File(
        '${data.path}/private.txt',
      ).writeAsString('not visible');
      await Link('${folder.path}/outside').create(private.path);
      final command = CommandRequest(
        runId: 'safe',
        cwd: folder.path,
        command: r'echo "$TEST_NAME" > a && cat a && ! cat outside',
        env: const {'TEST_NAME': 'inside', 'BASH_ENV': 'outside'},
      );
      final events = await runner.run(command).toList();
      final stdout = events
          .whereType<CommandOutput>()
          .where((e) => e.kind == OutputStreamKind.stdout)
          .expand((e) => e.bytes)
          .toList();
      expect(utf8.decode(stdout), 'inside\n');
      expect((events.last as CommandExited).exitCode, 0);
      await expectLater(
        runner
            .run(
              CommandRequest(runId: 'escape', cwd: data.path, command: 'pwd'),
            )
            .drain<void>(),
        throwsStateError,
      );
      expect(requests, 0);
    });
    test('STDIO persists until account revocation', () async {
      final runner = DesktopProcessRuntime();
      final ready = Completer<void>();
      final output = Completer<void>();
      final done = runner
          .run(
            const CommandRequest(
              runId: 'pipe',
              cwd: '/root',
              command: 'cat',
              keepStdinOpen: true,
              timeout: Duration.zero,
            ),
          )
          .map((e) {
            if (e is CommandStarted) ready.complete();
            if (e is CommandOutput && utf8.decode(e.bytes).contains('ping')) {
              output.complete();
            }
            return e;
          })
          .last;
      await ready.future.timeout(const Duration(seconds: 4));
      await runner.writeStdin(
        'pipe',
        Uint8List.fromList(utf8.encode('ping\n')),
      );
      await output.future.timeout(const Duration(seconds: 4));
      owner.revoke();
      expect(((await done) as CommandExited).cancelled, isTrue);
      await expectLater(
        runner.writeStdin('pipe', Uint8List(1)),
        throwsStateError,
      );
    });
  }, skip: !Platform.isMacOS || !File('/usr/bin/sandbox-exec').existsSync());
}

class _Environment extends Fake implements EnvironmentProvider {
  @override
  final Future<void> loaded = Future<void>.value();

  @override
  EnvironmentState state = const EnvironmentState();
  int writes = 0;

  @override
  Future<void> setState(EnvironmentState value) async {
    state = value;
    writes++;
  }
}
