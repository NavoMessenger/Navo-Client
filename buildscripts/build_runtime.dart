import 'dart:io';

/// Render configuration names, never values, in command logs.
List<String> redactedCommand(List<String> command) {
  var hideNext = false;
  return command.map((argument) {
    if (hideNext) {
      hideNext = false;
      return '<redacted>';
    }
    if (argument == '--dart-define' || argument == '--dart-define-from-file') {
      hideNext = true;
      return argument;
    }
    if (argument.startsWith('--dart-define=')) {
      final keyEnd = argument.indexOf('=', '--dart-define='.length);
      return keyEnd < 0
          ? '--dart-define=<redacted>'
          : '${argument.substring(0, keyEnd)}=<redacted>';
    }
    if (argument.startsWith('--dart-define-from-file='))
      return '--dart-define-from-file=<redacted>';
    if (RegExp(
      r'(password|token|secret|api[_-]?key)',
      caseSensitive: false,
    ).hasMatch(argument)) {
      final equals = argument.indexOf('=');
      if (equals >= 0) return '${argument.substring(0, equals)}=<redacted>';
      if (argument.startsWith('-')) hideNext = true;
    }
    return argument;
  }).toList();
}

String utcBuildNumber(DateTime time) {
  final utc = time.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(utc.year % 100)}${two(utc.month)}${two(utc.day)}${two(utc.hour)}';
}

void validateBuildNumber(String value) {
  if (RegExp(r'^[0-9]{8}$').hasMatch(value)) {
    final year = 2000 + int.parse(value.substring(0, 2));
    final month = int.parse(value.substring(2, 4));
    final day = int.parse(value.substring(4, 6));
    final hour = int.parse(value.substring(6, 8));
    if (utcBuildNumber(DateTime.utc(year, month, day, hour)) == value) return;
  }
  throw ArgumentError(
    'build-number must be a valid UTC hour in YYMMDDHH format',
  );
}

/// An interrupted transfer never becomes a reusable download. A sidecar records
/// the completed size; legacy/unverified caches are downloaded once again.
Future<File> downloadCached(
  Uri url,
  File destination, {
  int minimumBytes = 1,
  int attempts = 3,
  Duration timeout = const Duration(minutes: 5),
  Duration retryDelay = const Duration(seconds: 2),
}) async {
  final receipt = File('${destination.path}.complete');
  if (await destination.exists() && await receipt.exists()) {
    final expected = int.tryParse((await receipt.readAsString()).trim());
    if (expected != null &&
        expected >= minimumBytes &&
        await destination.length() == expected)
      return destination;
  }
  await destination.parent.create(recursive: true);
  // Independent partial names also prevent concurrent downloads sharing bytes.
  final partial = File(
    '${destination.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.partial',
  );
  for (var attempt = 1; attempt <= attempts; attempt++) {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      await (() async {
        final request = await client.getUrl(url).timeout(timeout);
        final response = await request.close().timeout(timeout);
        if (response.statusCode != HttpStatus.ok)
          throw HttpException('Download HTTP ${response.statusCode}');
        final expected = response.contentLength;
        final sink = partial.openWrite();
        try {
          await sink.addStream(response.timeout(timeout));
        } finally {
          await sink.close();
        }
        final size = await partial.length();
        if (size < minimumBytes || (expected >= 0 && size != expected))
          throw const HttpException('Incomplete download');
        if (await destination.exists()) await destination.delete();
        await partial.rename(destination.path);
        await receipt.writeAsString('$size\n', flush: true);
      })();
      return destination;
    } catch (_) {
      client.close(force: true);
      // Close any failed connection before retrying.
      if (attempt == attempts) rethrow;
      await Future<void>.delayed(retryDelay);
    } finally {
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
    }
  }
  throw StateError('No download attempts');
}
