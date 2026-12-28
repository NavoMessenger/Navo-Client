import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../navo/access.dart';
import '../../../utils/windows_explorer.dart';
import 'workspace_runtime.dart';
import 'desktop_shell.dart';
import 'desktop_process.dart';

/// Native execution in Navo is restricted to one managed workspace.
class DesktopProcessRuntime extends WorkspaceRuntime
    implements WorkspaceStdioRuntime {
  DesktopProcessRuntime() : _owner = ClientAccess.current;
  final ClientAccess _owner;
  final DesktopShellResolver shellResolver = DesktopShellResolver();

  void refreshShell() => _whichCache.clear();

  final Map<String, _LiveRun> _live = <String, _LiveRun>{};
  final Set<String> _starting = <String>{};
  final Set<String> _pendingCancel = <String>{};
  final Map<String, String?> _whichCache = <String, String?>{};

  static const _profile = r"""(version 1)
(deny default)
(import "system.sb")
(allow process-fork)
(allow process-exec (subpath "/bin") (subpath "/usr/bin"))
(allow file-read* (subpath "/System") (subpath "/usr/lib") (subpath "/bin") (subpath "/usr/bin") (subpath "/usr/share") (subpath "/private/var/db/dyld") (literal "/dev/null") (literal "/dev/urandom"))
(allow file-read-metadata (literal "/") (literal "/private") (literal "/usr"))
(allow file-write* (literal "/dev/null"))
(allow file-read* file-write* (subpath (param "WORK")))
(allow sysctl-read)
""";
  static const _launcher = '/usr/bin/sandbox-exec';

  static String get _windowsHelper =>
      p.join(p.dirname(Platform.resolvedExecutable), 'navo_workspace.exe');

  static Map<String, String> get _windowsEnvironment {
    final root = Platform.environment['SystemRoot']!;
    final system = p.join(root, 'System32');
    return {
      'SystemRoot': root,
      'WINDIR': root,
      'PATH': '$system;${p.join(system, 'WindowsPowerShell', 'v1.0')}',
    };
  }

  static Future<bool> available() async {
    if (Platform.isWindows) {
      try {
        if (!await File(_windowsHelper).exists()) return false;
        final result = await Process.run(
          _windowsHelper,
          ['--probe'],
          environment: _windowsEnvironment,
          includeParentEnvironment: false,
        ).timeout(const Duration(seconds: 16));
        return result.exitCode == 0;
      } catch (_) {
        return false;
      }
    }
    if (!Platform.isMacOS || !await File(_launcher).exists()) return false;
    try {
      final result = await Process.run(_launcher, [
        '-D',
        'WORK=/dev/null',
        '-p',
        _profile,
        '/usr/bin/true',
      ], includeParentEnvironment: false).timeout(const Duration(seconds: 3));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeStdin(String runId, Uint8List data) async {
    _owner.check();
    final run = _live[runId];
    if (run == null || run.cancelled || run.finished)
      throw StateError('Process stopped');
    final write = run.writes.then((_) async {
      _owner.check();
      if (run.cancelled || run.processExited)
        throw StateError('Process stopped');
      run.process.stdin.add(data);
      await run.process.stdin.flush();
    });
    run.writes = write.catchError((Object _) {});
    await write;
  }

  @override
  bool get supportsPty => false;

  @override
  bool get supportsSystemTerminal => true;

  @override
  bool get supportsFileManager => true;

  @override
  Future<RuntimeStatus> status() async {
    try {
      final shell = await _shell();
      return RuntimeStatus(
        ready: true,
        engine: 'process',
        sandboxed: true,
        shell: shell,
      );
    } on Exception catch (error) {
      return RuntimeStatus(
        ready: false,
        reason: error.toString(),
        engine: 'process',
        sandboxed: false,
      );
    }
  }

  @override
  Stream<CommandEvent> run(CommandRequest request) {
    final controller = StreamController<CommandEvent>();
    controller.onCancel = () => cancel(request.runId);
    unawaited(_execute(request, controller));
    return controller.stream;
  }

  @override
  Future<void> cancel(String runId) async {
    final live = _live[runId];
    if (live != null) {
      live.cancelled = true;
      await _killTree(live);
      return;
    }
    if (_starting.contains(runId)) {
      _pendingCancel.add(runId);
    }
  }

  @override
  Future<void> openInSystemTerminal(String hostDir) async {
    if (Platform.isMacOS) {
      final result = await Process.run('open', ['-a', 'Terminal', hostDir]);
      if (result.exitCode != 0) {
        throw ProcessException(
          'open',
          ['-a', 'Terminal', hostDir],
          result.stderr.toString(),
          result.exitCode,
        );
      }
      return;
    }
    if (Platform.isLinux) {
      await _openLinuxTerminal(hostDir);
      return;
    }
    if (Platform.isWindows) {
      await _openWindowsTerminal(hostDir);
      return;
    }
    throw UnsupportedError(
      'System terminal is only supported on macOS, Linux, and Windows',
    );
  }

  /// Reveals [hostPath] in the platform file manager.
  @override
  Future<void> revealInFileManager(String hostPath) async {
    final isDir = FileSystemEntity.isDirectorySync(hostPath);
    if (Platform.isMacOS) {
      final args = isDir ? <String>[hostPath] : <String>['-R', hostPath];
      final result = await Process.run('open', args);
      if (result.exitCode != 0) {
        throw ProcessException(
          'open',
          args,
          result.stderr.toString(),
          result.exitCode,
        );
      }
      return;
    }
    if (Platform.isLinux) {
      final dir = isDir ? hostPath : p.dirname(hostPath);
      final result = await Process.run('xdg-open', [dir]);
      if (result.exitCode != 0) {
        throw ProcessException(
          'xdg-open',
          [dir],
          result.stderr.toString(),
          result.exitCode,
        );
      }
      return;
    }
    if (Platform.isWindows) {
      final args = windowsExplorerArguments(hostPath, isDirectory: isDir);
      // Explorer can return a nonzero exit code after opening the location.
      // Only a failure to start the process should fail this action.
      await Process.start('explorer', args, mode: ProcessStartMode.detached);
      return;
    }
    throw UnsupportedError(
      'File manager reveal is only supported on macOS, Linux, and Windows',
    );
  }

  Future<void> _execute(
    CommandRequest request,
    StreamController<CommandEvent> controller,
  ) async {
    final watch = Stopwatch()..start();
    Timer? timer;
    StreamSubscription<List<int>>? stdoutSubscription;
    StreamSubscription<List<int>>? stderrSubscription;
    var emittedExit = false;
    var started = false;

    void emitExit({
      required int exitCode,
      required bool timedOut,
      required bool cancelled,
    }) {
      if (emittedExit || controller.isClosed) return;
      emittedExit = true;
      controller.add(
        CommandExited(
          exitCode: exitCode,
          timedOut: timedOut,
          cancelled: cancelled && !timedOut,
          interrupted: false,
          duration: watch.elapsed,
        ),
      );
    }

    if (!_starting.add(request.runId)) {
      controller.addError(StateError('Command is already running'));
      await controller.close();
      return;
    }
    void stop() => unawaited(cancel(request.runId));
    try {
      _owner.track(stop);
      final spec = request.shell ?? await _shell();
      if (_pendingCancel.remove(request.runId)) {
        emitExit(exitCode: -1, timedOut: false, cancelled: true);
        return;
      }

      final launched = await _startProcess(spec, request);
      final process = launched.process;
      started = true;
      final live = _LiveRun(process, processGroup: launched.processGroup);
      _live[request.runId] = live;

      if (_pendingCancel.remove(request.runId) ||
          request.isCancelled?.call() == true) {
        live.cancelled = true;
        unawaited(_killTree(live));
      }

      final stdoutDone = Completer<void>();
      final stderrDone = Completer<void>();
      stdoutSubscription = launched.stdout.listen(
        (data) {
          if (controller.isClosed) return;
          controller.add(
            CommandOutput(OutputStreamKind.stdout, Uint8List.fromList(data)),
          );
        },
        onDone: () {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
        onError: (_) {
          if (!stdoutDone.isCompleted) stdoutDone.complete();
        },
        cancelOnError: false,
      );
      stderrSubscription = process.stderr.listen(
        (data) {
          if (controller.isClosed) return;
          controller.add(
            CommandOutput(OutputStreamKind.stderr, Uint8List.fromList(data)),
          );
        },
        onDone: () {
          if (!stderrDone.isCompleted) stderrDone.complete();
        },
        onError: (_) {
          if (!stderrDone.isCompleted) stderrDone.complete();
        },
        cancelOnError: false,
      );

      if (request.timeout > Duration.zero)
        timer = Timer(request.timeout, () {
          if (live.finished) return;
          live.timedOut = true;
          unawaited(_killTree(live));
        });

      if (live.processGroup != null && !live.cancelled) {
        // The launcher waits until its group is registered before running any
        // user code, so a cancellation during startup cannot lose its children.
        process.stdin.writeln();
        await process.stdin.flush();
      }

      if (!live.cancelled) {
        controller.add(CommandStarted(pid: live.processGroup ?? process.pid));
      }
      final code = await process.exitCode;
      live.processExited = true;
      await process.stdin.close();
      // Background children can retain these pipes after the shell exits.
      // The process group still owns those children after the shell exits.
      // Keep the deadline active until their output drains or they are stopped.
      await Future.any<void>([
        Future.wait<void>([stdoutDone.future, stderrDone.future]),
        live.stopped.future,
      ]);
      await live.stopping;
      live.finished = true;

      final timedOut = live.timedOut;
      emitExit(exitCode: code, timedOut: timedOut, cancelled: live.cancelled);
    } catch (error, stack) {
      if (!started && !emittedExit && !controller.isClosed) {
        controller.addError(error, stack);
      } else {
        emitExit(exitCode: -1, timedOut: false, cancelled: false);
      }
    } finally {
      _owner.untrack(stop);
      timer?.cancel();
      await stdoutSubscription?.cancel();
      await stderrSubscription?.cancel();
      _starting.remove(request.runId);
      _pendingCancel.remove(request.runId);
      _live.remove(request.runId);
      if (!controller.isClosed) {
        await controller.close();
      }
    }
  }

  Future<({Process process, Stream<List<int>> stdout, int? processGroup})>
  _startProcess(DesktopShell spec, CommandRequest request) async {
    if (!(Platform.isMacOS && spec.executable == '/bin/bash') &&
        !(Platform.isWindows && spec.kind == DesktopShellKind.powerShell)) {
      throw UnsupportedError('Restricted execution is unavailable');
    }
    _owner.check();
    final base = p.join(
      await _owner.directory.resolveSymbolicLinks(),
      'workspaces',
    );
    String cwd = request.cwd;
    final mount = request.mounts
        .where((m) => m.guest == '/workspace')
        .firstOrNull;
    if (mount == null && cwd == '/root') {
      final fallback = Directory(p.join(base, '_mcp', 'files'));
      // Only create the fallback under an account-owned physical directory.
      for (final dir in [Directory(base), fallback.parent, fallback]) {
        if (await FileSystemEntity.isLink(dir.path))
          throw StateError('Invalid workspace');
        await dir.create();
      }
      cwd = fallback.path;
    } else if (mount != null &&
        (cwd == '/workspace' || cwd.startsWith('/workspace/'))) {
      cwd = mount.host + cwd.substring('/workspace'.length);
    }
    cwd = await Directory(cwd).resolveSymbolicLinks();
    final path = p.split(p.relative(cwd, from: base));
    if (!p.isWithin(base, cwd) || path.length < 2 || path[1] != 'files') {
      throw StateError('Choose a managed Navo workspace to run commands.');
    }
    final root = p.join(base, path.first, 'files');
    if (mount != null &&
        (mount.readOnly ||
            await Directory(mount.host).resolveSymbolicLinks() != root)) {
      throw StateError('Invalid workspace');
    }
    _owner.check();
    if (Platform.isWindows) {
      if (request.env.isNotEmpty) {
        throw UnsupportedError(
          'Custom environment is disabled for this workspace.',
        );
      }
      // The launcher always chooses the OS copy of PowerShell, never an
      // executable from the workspace, PATH, or a user-provided shell.
      if (!p.equals(root, await Directory(root).resolveSymbolicLinks())) {
        throw StateError('Invalid workspace');
      }
      await for (final entry in Directory(
        root,
      ).list(recursive: true, followLinks: false)) {
        _owner.check();
        if (entry is Link) throw StateError('Workspace links are disabled');
      }
      _owner.check();
      return startDesktopProcess(
        _windowsHelper,
        [root, cwd, (await _shell()).arguments(request.command).last],
        environment: {..._windowsEnvironment, 'TEMP': root, 'TMP': root},
        includeParentEnvironment: false,
      );
    }
    final name = RegExp(r'^[A-Z_][A-Z0-9_]*$');
    const reserved = {
      'ENV',
      'IFS',
      'SHELLOPTS',
      'PS4',
      'CDPATH',
      'GLOBIGNORE',
      'POSIXLY_CORRECT',
      'LANGUAGE',
      'LOCPATH',
      'NLSPATH',
    };
    return startDesktopProcess(
      _launcher,
      [
        '-D',
        'WORK=$root',
        '-p',
        _profile,
        '/bin/bash',
        '--noprofile',
        '--norc',
        '-c',
        request.command,
      ],
      workingDirectory: cwd,
      environment: {
        for (final e in request.env.entries)
          if (name.hasMatch(e.key) &&
              !reserved.contains(e.key) &&
              !e.key.startsWith(
                RegExp(r'^(DYLD|LD_|BASH|LC_|__|XPC_|Malloc|NS|SHELL)'),
              ))
            e.key: e.value,
        'HOME': root,
        'TMPDIR': root,
        'PATH': '/usr/bin:/bin',
        'LANG': 'en_US.UTF-8',
      },
      includeParentEnvironment: false,
    );
  }

  Future<void> _killTree(_LiveRun live) => live.stopping ??= _stopProcess(live);

  Future<void> _stopProcess(_LiveRun live) async {
    try {
      final group = live.processGroup;
      if (group != null) {
        await stopDesktopProcessGroup(group);
        return;
      }
      // The launcher owns an atomic kill-on-close Job for all descendants.
      if (Platform.isWindows && !live.processExited) live.process.kill();
    } finally {
      try {
        await live.process.stdin.close();
      } catch (_) {
        // The child can close its input as it is terminated.
      }
      live.stopped.complete();
    }
  }

  Future<DesktopShell> _shell() async => Platform.isWindows
      ? const DesktopShell(
          'powershell.exe',
          DesktopShellKind.powerShell,
          version: '5.1',
        )
      : const DesktopShell('/bin/bash', DesktopShellKind.posix);

  Future<void> _openLinuxTerminal(String hostDir) async {
    final candidates = <({String name, List<String> args})>[
      (name: 'x-terminal-emulator', args: const <String>[]),
      (name: 'gnome-terminal', args: <String>['--working-directory=$hostDir']),
      (name: 'konsole', args: <String>['--workdir', hostDir]),
      (name: 'xfce4-terminal', args: <String>['--working-directory=$hostDir']),
      (name: 'alacritty', args: <String>['--working-directory', hostDir]),
      (name: 'kitty', args: <String>['-d', hostDir]),
      (
        name: 'xterm',
        args: <String>[
          '-e',
          'sh',
          '-c',
          'cd ${_shSingleQuote(hostDir)} && exec ${_shSingleQuote(Platform.environment['SHELL'] ?? '/bin/sh')}',
        ],
      ),
    ];
    for (final candidate in candidates) {
      final exe = await _which(candidate.name);
      if (exe == null) continue;
      try {
        await Process.start(
          exe,
          candidate.args,
          workingDirectory: hostDir,
          mode: ProcessStartMode.detached,
        );
        return;
      } catch (_) {
        continue;
      }
    }
    throw UnsupportedError(
      'No supported terminal emulator found. Install x-terminal-emulator, '
      'gnome-terminal, konsole, xfce4-terminal, alacritty, kitty, or xterm.',
    );
  }

  Future<void> _openWindowsTerminal(String hostDir) async {
    final wt = await _which('wt');
    if (wt != null) {
      try {
        await Process.start(
          wt,
          ['-d', hostDir],
          workingDirectory: hostDir,
          mode: ProcessStartMode.detached,
        );
        return;
      } catch (_) {}
    }
    final cmd = await _which('cmd') ?? 'cmd';
    // Inherit the directory instead of passing a quoted cd command through
    // both Dart's Windows argument escaping and cmd's command parser.
    await Process.start(
      cmd,
      ['/d', '/c', 'start', '', 'cmd', '/d'],
      workingDirectory: hostDir,
      mode: ProcessStartMode.detached,
    );
  }

  Future<String?> _which(String name) async {
    if (_whichCache.containsKey(name)) return _whichCache[name];
    final found = await shellResolver.findExecutable(name);
    _whichCache[name] = found;
    return found;
  }

  String _shSingleQuote(String value) {
    return "'${value.replaceAll("'", "'\\''")}'";
  }
}

class _LiveRun {
  _LiveRun(this.process, {this.processGroup});

  final Process process;
  final int? processGroup;
  bool cancelled = false;
  bool timedOut = false;
  Future<void> writes = Future<void>.value();
  Future<void>? stopping;
  final stopped = Completer<void>();
  bool processExited = false;
  bool finished = false;
}
