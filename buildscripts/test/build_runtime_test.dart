import 'dart:convert';
import 'dart:io';
import '../build_runtime.dart';
import '../setup.dart';

void check(bool value, String message) {
  if (!value) throw StateError(message);
}

Future<void> main() async {
  final temp = await Directory.systemTemp.createTemp(
    'navo-build-runtime-test-',
  );
  HttpServer? server;
  try {
    final clock = DateTime.parse('2026-12-11T01:17:23+08:00').toLocal();
    check(utcBuildNumber(clock) == '26121017', 'use UTC across date rollover');
    check(
      utcBuildNumber(clock.add(const Duration(minutes: 40))) == '26121017',
      'repeated builds in the same UTC hour must reuse the number',
    );
    check(
      utcBuildNumber(clock.add(const Duration(minutes: 43))) == '26121018',
      'advance at the UTC hour boundary',
    );
    check(
      utcBuildNumber(DateTime.utc(2027)) == '27010100',
      'pad the month, day and hour',
    );
    validateBuildNumber('24022900');
    for (final invalid in [
      '0',
      '-1',
      '2100000001',
      'abc',
      '26121017\n',
      '25022900',
      '26130000',
      '26123124',
      '26113123',
    ]) {
      var rejected = false;
      try {
        validateBuildNumber(invalid);
      } on ArgumentError {
        rejected = true;
      }
      check(rejected, 'invalid UTC build number accepted: $invalid');
    }
    final logged = redactedCommand([
      'flutter',
      '--dart-define=KEY=private=value',
      '--dart-define',
      'OTHER=secret',
      '--dart-define-from-file=/private/config.env',
      '--password',
      'hidden',
      '--release',
    ]).join(' ');
    for (final secret in [
      'private=value',
      'OTHER=secret',
      '/private/config.env',
      'hidden',
    ]) {
      check(!logged.contains(secret), 'configuration leaked');
    }
    check(
      logged.contains('--release') && logged.contains('KEY=<redacted>'),
      'useful log missing',
    );
    final artifact = File('${temp.path}/release.zip')
      ..writeAsStringSync('existing');
    var collision = false;
    try {
      Build.requireUnusedArtifact(artifact.path);
    } on StateError {
      collision = true;
    }
    check(
      collision && artifact.readAsStringSync() == 'existing',
      'artifact protection',
    );
    Build.overwriteArtifacts = true;
    Build.requireUnusedArtifact(artifact.path);
    Build.overwriteArtifacts = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    var mode = 'retry';
    server.listen((request) async {
      requests++;
      if (mode == 'truncated') {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.add(
          utf8.encode(
            'HTTP/1.1 200 OK\r\nContent-Length: 100\r\nConnection: close\r\n\r\nshort',
          ),
        );
        await socket.close();
        socket.destroy();
      } else {
        if (mode == 'retry' && requests == 1) request.response.statusCode = 503;
        request.response.add(List.filled(32, 65));
        await request.response.close();
      }
    });
    final url = Uri.parse('http://127.0.0.1:${server.port}/runtime');
    final downloaded = File('${temp.path}/runtime.exe');
    await downloaded.writeAsBytes(List.filled(32, 66));
    await downloadCached(
      url,
      downloaded,
      minimumBytes: 16,
      retryDelay: Duration.zero,
    );
    check(
      requests == 2 && (await downloaded.readAsBytes()).first == 65,
      'retry or legacy cache',
    );
    await downloadCached(url, downloaded, minimumBytes: 16);
    check(requests == 2, 'valid cache downloaded again');
    await downloaded.writeAsString('damaged');
    mode = 'ok';
    await downloadCached(url, downloaded, minimumBytes: 16);
    check(requests == 3, 'invalid cache trusted');
    mode = 'truncated';
    final incomplete = File('${temp.path}/broken.exe');
    var failed = false;
    try {
      await downloadCached(
        url,
        incomplete,
        attempts: 2,
        retryDelay: Duration.zero,
        timeout: const Duration(seconds: 2),
      );
    } catch (_) {
      failed = true;
    }
    check(failed && !incomplete.existsSync(), 'truncated transfer published');
    check(
      !temp.listSync().any((f) => f.path.endsWith('.partial')),
      'partial leaked',
    );
    print('Build runtime regression checks passed');
  } finally {
    await server?.close(force: true);
    await temp.delete(recursive: true);
  }
}
