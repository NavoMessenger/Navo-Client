import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

import 'update_key.dart';

const releases = 'https://github.com/NavoMessenger/Navo/releases';
const latestApi =
    'https://api.github.com/repos/NavoMessenger/Navo/releases/latest';
const daily = Duration(days: 1);

enum Priority { normal, important, required }

const suffixes = {
  'arm64-v8a': 'arm64-v8a-release.apk',
  'armeabi-v7a': 'armeabi-v7a-release.apk',
  'windows': 'windows-setup.exe',
  'macos': 'macos-arm64.dmg',
};

bool newer(
  String candidate,
  String installed, {
  int build = 0,
  int current = 0,
}) {
  List<int> parts(String value) {
    if (!RegExp(r'^\d+(\.\d+){0,3}$').hasMatch(value)) {
      throw const FormatException();
    }
    return value.split('.').map(int.parse).toList();
  }

  final a = parts(candidate), b = parts(installed);
  for (var index = 0; index < 4; index++) {
    final diff =
        (index < a.length ? a[index] : 0) - (index < b.length ? b[index] : 0);
    if (diff != 0) return diff > 0;
  }
  return build > current;
}

class Release {
  const Release(
    this.channel,
    this.version, {
    this.build = 0,
    this.priority = Priority.normal,
    this.notes = const {},
    this.name = '',
    this.size = 0,
    this.hash = '',
    this.store,
    this.ready = false,
    this.resume = false,
  });
  final String channel, version, name, hash;
  final int build, size;
  final Map<String, String> notes;
  final Priority priority;
  final Uri? store;
  final bool ready, resume;
  bool get direct => suffixes.containsKey(channel);
  bool get downloadable => direct && channel != 'macos';
  String get id => '$channel-$version-$build';
  String get tag => 'v$version-build.$build';
  Uri get url =>
      Uri.parse('$releases/download/$tag/${Uri.encodeComponent(name)}');
  bool get required => priority == Priority.required;
  bool get skippable =>
      priority == Priority.normal && !ready && channel != 'microsoft';
  String get label => switch (channel) {
    'microsoft' => 'Microsoft Store',
    'play' => 'Google Play · $version',
    _ => version,
  };
  String description(String language) =>
      notes[language] ?? notes['en'] ?? notes.values.firstOrNull ?? '';

  static Future<Release> verify(
    List<int> bytes,
    String signature,
    String channel, {
    String key = updatePublicKey,
  }) async {
    if (bytes.length > 65536 ||
        signature.length > 128 ||
        !suffixes.containsKey(channel)) {
      throw const FormatException();
    }
    final valid = await Ed25519().verify(
      bytes,
      signature: Signature(
        base64Decode(signature.trim()),
        publicKey: SimplePublicKey(
          base64Decode(key),
          type: KeyPairType.ed25519,
        ),
      ),
    );
    if (!valid) throw const FormatException('Invalid update signature');
    final data = jsonDecode(utf8.decode(bytes)) as Map;
    final version = data['version'] as String;
    final build = data['build'] as int;
    final asset = data['files'][channel] as Map;
    final name = asset['name'] as String;
    final size = asset['size'] as int;
    final hash = asset['sha256'] as String;
    if (data['schema'] != 1 ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        build <= 0 ||
        name != 'navo-$version+$build-${suffixes[channel]}' ||
        size <= 0 ||
        size > 2147483648 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Invalid update package');
    }
    return Release(
      channel,
      version,
      build: build,
      name: name,
      size: size,
      hash: hash,
      priority: Priority.values.byName(data['priority'] as String),
      notes: Map<String, String>.from(data['notes'] as Map),
    );
  }
}

bool trusted(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    const {
      'github.com',
      'api.github.com',
      'release-assets.githubusercontent.com',
      'objects.githubusercontent.com',
      'github-releases.githubusercontent.com',
      'itunes.apple.com',
    }.contains(uri.host);

Future<HttpClientResponse> _get(
  HttpClient client,
  Uri uri, {
  int offset = 0,
}) async {
  for (var count = 0; count <= 5 && trusted(uri); count++) {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 12));
    request.followRedirects = false;
    if (offset > 0) request.headers.set('Range', 'bytes=$offset-');
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (!response.isRedirect) return response;
    uri = uri.resolve(response.headers.value('location')!);
    await response.drain<void>().timeout(const Duration(seconds: 5));
  }
  throw const HttpException('Invalid redirect');
}

Future<Uint8List> readSmall(Uri uri, {int limit = 65536}) async {
  final client = HttpClient()..userAgent = 'Navo-Updater';
  try {
    final response = await _get(client, uri);
    if (response.statusCode != 200 || response.contentLength > limit) {
      throw HttpException('Update lookup failed (${response.statusCode})');
    }
    final bytes = BytesBuilder(copy: false);
    await response
        .forEach((chunk) {
          if (bytes.length + chunk.length > limit) {
            throw const FormatException();
          }
          bytes.add(chunk);
        })
        .timeout(const Duration(seconds: 12));
    return bytes.takeBytes();
  } finally {
    client.close(force: true);
  }
}

typedef Feed = ({Release release, String cache});

Future<Feed> fetchFeed(String channel) async {
  Future<Feed> load(String base, [String? tag]) async {
    final data = await Future.wait([
      readSmall(Uri.parse('$base/update.json')),
      readSmall(Uri.parse('$base/update.json.sig'), limit: 128),
    ]);
    final sig = ascii.decode(data.last);
    final release = await Release.verify(data.first, sig, channel);
    if (tag != null && release.tag != tag) throw const FormatException();
    return (release: release, cache: '${base64Encode(data.first)}.$sig');
  }

  try {
    return await load('$releases/latest/download');
  } catch (_) {
    // A publish between requests can pair a manifest with the next signature.
    final api = jsonDecode(
      utf8.decode(await readSmall(Uri.parse(latestApi), limit: 262144)),
    );
    final tag = api['tag_name'] as String;
    if (api['draft'] != false ||
        api['prerelease'] != false ||
        !RegExp(r'^v\d+\.\d+\.\d+-build\.\d+$').hasMatch(tag)) {
      throw const FormatException();
    }
    return load('$releases/download/$tag', tag);
  }
}

Future<bool> _validFile(String path, String digest) async =>
    (await sha256.bind(File(path).openRead()).first).toString() == digest;

Future<bool> validFile(File file, Release release) {
  final path = file.path, hash = release.hash;
  return Isolate.run(() => _validFile(path, hash));
}

class Transfer {
  final _client = HttpClient()..autoUncompress = false;
  bool cancelled = false;
  void cancel() {
    cancelled = true;
    _client.close(force: true);
  }

  Future<File> download(
    Release release,
    Directory directory,
    void Function(int) progress, {
    Future<HttpClientResponse> Function(int)? request,
  }) async {
    if (!release.downloadable) throw StateError('Invalid channel');
    final file = File('${directory.path}/${release.name}');
    final partial = File('${file.path}.part');
    try {
      await directory.create(recursive: true);
      if (await file.exists()) {
        if (await file.length() == release.size &&
            await validFile(file, release)) {
          return file;
        }
        await file.delete();
      }
      var offset = await partial.exists() ? await partial.length() : 0;
      if (offset > release.size) {
        await partial.delete();
        offset = 0;
      }
      if (offset < release.size) {
        final response =
            await (request?.call(offset) ??
                _get(_client, release.url, offset: offset));
        if (response.statusCode == 200) {
          offset = 0;
        } else if (response.statusCode != 206 ||
            response.headers.value('content-range') !=
                'bytes $offset-${release.size - 1}/${release.size}') {
          throw const HttpException('Invalid range');
        }
        if (response.contentLength >= 0 &&
            response.contentLength != release.size - offset) {
          throw const HttpException('Invalid size');
        }
        final sink = await partial.open(
          mode: offset == 0 ? FileMode.write : FileMode.append,
        );
        final clock = Stopwatch()..start();
        try {
          await for (final chunk in response.timeout(
            const Duration(seconds: 30),
          )) {
            offset += chunk.length;
            if (cancelled || offset > release.size) {
              throw const HttpException('Transfer interrupted');
            }
            await sink.writeFrom(chunk);
            if (clock.elapsedMilliseconds >= 200 || offset == release.size) {
              progress(offset);
              clock.reset();
            }
          }
        } finally {
          await sink.close();
        }
      }
      if (cancelled || offset != release.size) {
        throw const HttpException('Incomplete download');
      }
      if (!await validFile(partial, release)) {
        await partial.delete();
        throw const FormatException('Checksum mismatch');
      }
      return await partial.rename(file.path);
    } finally {
      _client.close(force: true);
    }
  }
}
