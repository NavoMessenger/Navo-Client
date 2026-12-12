import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../proxy_config.dart';
import '../proxy_ping_cancellation.dart';
import 'web_proxy_address.dart';
import 'web_proxy_bridge.dart';
import 'web_proxy_store.dart';
import 'web_proxy_worker.dart';

enum WebProxyState { stopped, connecting, ready, reconnecting, unavailable }

/// One application-owned carrier, shared by all TDLib accounts.
class WebProxyTransport with WidgetsBindingObserver {
  WebProxyTransport._(this._channel, this._probe) {
    _channel.setMethodCallHandler(_nativeEvent);
    WidgetsBinding.instance.addObserver(this);
  }
  static final shared = WebProxyTransport._(
    const MethodChannel('navo/web_proxy'),
    false,
  );
  final MethodChannel _channel;
  final bool _probe;
  static int _nextProbe = DateTime.now().microsecondsSinceEpoch;
  final state = ValueNotifier(WebProxyState.stopped);
  ProxyConfig? _config;
  ProxyConfig? _runtime;
  ProxyConfig? get runtime => _runtime;
  String? get identity => _config?.pingIdentity;
  Future<void> _tail = Future.value();
  Future<ProxyConfig> prepare(
    ProxyConfig config, {
    bool Function()? isCurrent,
  }) {
    final result = _tail.then((_) {
      if (!(isCurrent?.call() ?? true)) {
        throw StateError('WEB selection superseded');
      }
      return _prepare(config);
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Isolate? _worker;
  ReceivePort? _events;
  SendPort? _commands;
  Timer? _watchdog, _retry;
  int _generation = 0, _selection = 0, _retryStep = 0;
  bool _foreground = true, _initialized = false, _attempting = false;
  String _nonce = '';
  DateTime _started = DateTime.now(),
      _lastMessage = DateTime.now(),
      _deadline = DateTime.now();
  int _pendingReadBytes = 0, _pendingReadItems = 0;
  final _pendingWrites = <int, DateTime>{};
  bool get _canRetry => _foreground || !(Platform.isAndroid || Platform.isIOS);

  Future<ProxyConfig> _prepare(ProxyConfig config) async {
    if (_config?.pingIdentity == config.pingIdentity && _runtime != null) {
      return _runtime!;
    }
    await _stop();
    final address = WebProxyAddress.tryParse(config.server);
    if (!config.copy(enabled: true).isUsable || address == null) {
      throw const FormatException('Invalid WEB proxy');
    }
    _config = config;
    final selection = _selection;
    final listening = Completer<int>();
    _events = ReceivePort();
    _events!.listen((dynamic event) {
      if (selection != _selection) return;
      if (event is! Map) {
        if (!listening.isCompleted) {
          listening.completeError(StateError('WEB worker failed'));
        }
        _failed();
        return;
      }
      final message = event;
      if (message['t'] == 'listening') {
        _commands = message['commands'] as SendPort;
        if (!listening.isCompleted) listening.complete(message['port'] as int);
        return;
      }
      if (message['t'] == 'worker-error') {
        if (!listening.isCompleted) {
          listening.completeError(StateError('WEB worker failed'));
        }
        _failed();
        return;
      }
      if (message['generation'] != _generation) return;
      switch (message['t']) {
        case 'send':
          final seq = message['seq'] as int;
          _pendingWrites[seq] = DateTime.now();
          if (_pendingWrites.length > 1024) {
            _failed();
            return;
          }
          _send({
            'kind': 'frame',
            'value': base64Encode(message['bytes'] as Uint8List),
            'seq': seq,
          });
        case 'received':
          _pendingReadBytes -= message['cost'] as int;
          _pendingReadItems--;
        case 'ready':
          _retryStep = 0;
          state.value = WebProxyState.ready;
        case 'failed':
          _failed();
      }
    });
    try {
      _worker = await Isolate.spawn(
        webProxyWorker,
        _events!.sendPort,
        onError: _events!.sendPort,
      );
      final port = await listening.future.timeout(const Duration(seconds: 10));
      _runtime = config.copy(
        type: 'mtproto',
        server: '127.0.0.1',
        port: port,
        enabled: true,
      );
      if (!_probe) await WebProxyStore.rememberRuntime(_runtime!);
      await _attempt();
      return _runtime!;
    } catch (_) {
      await _stop();
      state.value = WebProxyState.unavailable;
      rethrow;
    }
  }

  Future<void> _attempt() async {
    if (_config == null || _attempting || !_canRetry) return;
    _attempting = true;
    final generation = ++_generation;
    _commands?.send({'t': 'reset'});
    _initialized = false;
    _pendingWrites.clear();
    _pendingReadBytes = 0;
    _pendingReadItems = 0;
    _nonce = base64Url
        .encode(List.generate(32, (_) => Random.secure().nextInt(256)))
        .replaceAll('=', '');
    _started = _lastMessage = DateTime.now();
    _deadline = _started.add(const Duration(seconds: 10));
    state.value = _retryStep == 0
        ? WebProxyState.connecting
        : WebProxyState.reconnecting;
    final address = WebProxyAddress.tryParse(_config!.server)!;
    try {
      await _channel
          .invokeMethod<void>('start', {
            'generation': generation,
            'origin': address.origin,
            'url': address.bridgeUrl(_config!.secret, _nonce),
            'nonce': _nonce,
            'script': webProxyBridgeScript(
              address.origin,
              _nonce,
              Platform.isAndroid
                  ? 'android'
                  : Platform.isWindows
                  ? 'windows'
                  : 'apple',
            ),
          })
          .timeout(const Duration(seconds: 10));
      if (generation != _generation) return;
      _watchdog?.cancel();
      _watchdog = Timer.periodic(const Duration(seconds: 3), (_) {
        final now = DateTime.now();
        if (!_canRetry) return;
        if (state.value != WebProxyState.ready && now.isAfter(_deadline) ||
            state.value == WebProxyState.ready &&
                now.difference(_lastMessage).inSeconds >= 10 ||
            _pendingWrites.values.any(
              (time) => now.difference(time).inSeconds >= 10,
            )) {
          _failed();
          return;
        }
        if (_initialized) _send({'kind': 'probe', 'value': ''});
      });
    } catch (error) {
      if (generation == _generation) {
        _failed(
          retry:
              error is! MissingPluginException &&
              !(error is PlatformException &&
                  error.code == 'web_proxy_unavailable'),
        );
      }
    } finally {
      _attempting = false;
    }
  }

  Future<void> _nativeEvent(MethodCall call) async {
    if (call.method != 'event' || call.arguments is! Map) return;
    final event = call.arguments as Map;
    if (event['generation'] != _generation || _config == null) return;
    if (event['kind'] == 'failed') {
      _failed();
      return;
    }
    try {
      final raw = event['message'];
      if (raw is! String || raw.length > 1400000) {
        throw const FormatException('WEB boundary size');
      }
      final message = jsonDecode(raw) as Map;
      if (message['n'] != _nonce) return;
      _lastMessage = DateTime.now();
      switch (message['kind']) {
        case 'control':
          final control = jsonDecode(message['value'] as String) as Map;
          if (control['t'] == 'tproxy-android-init') {
            if (_initialized ||
                control['v'] != 1 ||
                control['nonce'] != _nonce) {
              throw const FormatException('WEB initialization');
            }
            _initialized = true;
            _commands?.send({'t': 'init', 'generation': _generation});
          } else if (!_initialized && control['t'] != 'status') {
            throw const FormatException('WEB control before initialization');
          } else if (control['t'] == 'close' ||
              control['t'] == 'status' && control['state'] == 'failed') {
            _failed();
          } else if (control['t'] == 'status' &&
              ['connecting', 'reconnecting'].contains(control['state']) &&
              state.value != WebProxyState.ready) {
            final extended = DateTime.now().add(const Duration(seconds: 10));
            final limit = _started.add(const Duration(seconds: 45));
            _deadline = extended.isBefore(limit) ? extended : limit;
          }
        case 'frame':
          if (!_initialized) {
            throw const FormatException('WEB frame before initialization');
          }
          final bytes = base64Decode(message['value'] as String);
          final cost = bytes.length + 256;
          if (_pendingReadBytes + cost > 8 * 1024 * 1024 ||
              _pendingReadItems >= 1024) {
            throw const FormatException('WEB incoming queue overflow');
          }
          _pendingReadBytes += cost;
          _pendingReadItems++;
          _commands?.send({
            't': 'frame',
            'generation': _generation,
            'bytes': bytes,
          });
        case 'ack':
          final seq = message['seq'];
          if (seq is int && _pendingWrites.remove(seq) != null) {
            _commands?.send({
              't': 'ack',
              'generation': _generation,
              'seq': seq,
            });
          }
        case 'probe':
          break;
        default:
          throw const FormatException('WEB boundary type');
      }
    } catch (_) {
      _failed();
    }
  }

  void _send(Map<String, dynamic> message) {
    final generation = _generation;
    unawaited(
      _channel
          .invokeMethod<void>('send', {
            'generation': generation,
            'message': jsonEncode({...message, 'n': _nonce}),
          })
          .catchError((Object _) {
            if (generation == _generation) _failed();
          }),
    );
  }

  void _failed({bool retry = true}) {
    if (_config == null || _retry != null) return;
    ++_generation; // Invalidates every old platform callback and worker frame.
    _watchdog?.cancel();
    _pendingWrites.clear();
    _pendingReadBytes = 0;
    _pendingReadItems = 0;
    _initialized = false;
    _commands?.send({'t': 'reset'});
    unawaited(_channel.invokeMethod<void>('stop').catchError((Object _) {}));
    state.value = retry && !_probe
        ? WebProxyState.reconnecting
        : WebProxyState.unavailable;
    if (!retry || _probe || !_canRetry) return;
    const delays = [1, 2, 4, 8, 16, 30];
    final delay = delays[_retryStep.clamp(0, delays.length - 1)];
    _retryStep++;
    _retry = Timer(Duration(seconds: delay), () {
      _retry = null;
      unawaited(_attempt());
    });
  }

  /// Explicit latency tests get their own carrier when the selected carrier
  /// cannot be reused. No account proxy, preferences or inventory are changed.
  Future<T> withPingRuntime<T>(
    ProxyConfig config,
    Future<T> Function(ProxyConfig runtime) measure, {
    ProxyPingCancellation? cancellation,
  }) async {
    if (cancellation?.isCancelled ?? false) throw const ProxyPingCancelled();
    if (!config.isWebProxy || !config.copy(enabled: true).isUsable) {
      throw const FormatException('Invalid WEB proxy');
    }
    if (identity == config.pingIdentity &&
        runtime != null &&
        state.value == WebProxyState.ready) {
      final operation = measure(runtime!);
      return cancellation == null ? operation : cancellation.race(operation);
    }
    final id = '${++_nextProbe}';
    try {
      await _channel
          .invokeMethod<void>('createProbe', {'id': id})
          .timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // Creation may complete late on a busy UI thread. Dispose in channel
      // order so a timed-out caller cannot consume a native probe slot.
      unawaited(
        _channel
            .invokeMethod<void>('disposeProbe', {'id': id})
            .catchError((Object _) {}),
      );
      rethrow;
    }
    final probe = WebProxyTransport._(
      MethodChannel('navo/web_proxy/probe/$id'),
      true,
    );
    try {
      if (cancellation?.isCancelled ?? false) throw const ProxyPingCancelled();
      final preparation = probe.prepare(
        config,
        isCurrent: () => !(cancellation?.isCancelled ?? false),
      );
      final runtime = cancellation == null
          ? await preparation
          : await cancellation.race(preparation);
      final ready = probe._waitUntilReady();
      if (cancellation == null) {
        await ready;
      } else {
        await cancellation.race(ready);
      }
      final operation = measure(runtime);
      return cancellation == null
          ? await operation
          : await cancellation.race(operation);
    } finally {
      await probe.stop();
      probe._channel.setMethodCallHandler(null);
      WidgetsBinding.instance.removeObserver(probe);
      probe.state.dispose();
      await _channel.invokeMethod<void>('disposeProbe', {'id': id});
    }
  }

  Future<void> _waitUntilReady() async {
    final done = Completer<void>();
    void changed() {
      if (done.isCompleted) return;
      if (state.value == WebProxyState.ready) {
        done.complete();
      } else if (state.value == WebProxyState.unavailable ||
          state.value == WebProxyState.stopped) {
        done.completeError(StateError('WEB probe unavailable'));
      }
    }

    state.addListener(changed);
    try {
      changed();
      await done.future.timeout(const Duration(seconds: 45));
    } finally {
      state.removeListener(changed);
    }
  }

  Future<void> retryNow() async {
    if (_config == null) return;
    _retry?.cancel();
    _retry = null;
    await _attempt();
  }

  Future<void> stop() {
    final result = _tail.then((_) => _stop());
    _tail = result.catchError((Object _) {});
    return result;
  }

  Future<void> _stop() async {
    ++_selection;
    ++_generation;
    _retry?.cancel();
    _retry = null;
    _watchdog?.cancel();
    _commands?.send({'t': 'stop'});
    _commands = null;
    _events?.close();
    _events = null;
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _config = null;
    _runtime = null;
    _pendingWrites.clear();
    _pendingReadBytes = 0;
    _pendingReadItems = 0;
    _retryStep = 0;
    _attempting = false;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
    state.value = WebProxyState.stopped;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _retry?.cancel();
      _retry = null;
    } else if (_config != null) {
      if (this.state.value != WebProxyState.ready) {
        unawaited(_attempt());
      } else {
        _send({'kind': 'probe', 'value': ''});
      }
    }
  }
}
