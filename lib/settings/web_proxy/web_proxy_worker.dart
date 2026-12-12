import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'web_proxy_frame.dart';

const _queueLimit = 8 * 1024 * 1024;
const _itemLimit = 1024;

class _Stream {
  _Stream(this.id, this.socket);
  final int id;
  final RawSocket socket;
  int sendCredit = WebProxyFrame.initialWindow;
  int receiveCredit = WebProxyFrame.initialWindow;
  final down = Queue<Uint8List>();
  int offset = 0;
}

/// Isolate entry: only transformed MTProxy bytes cross the loopback socket.
void webProxyWorker(SendPort parent) async {
  final commands = ReceivePort();
  final server = await RawServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final worker = _Worker(parent, server);
  commands.listen((dynamic message) {
    try {
      final command = message as Map;
      switch (command['t']) {
        case 'init':
          worker.init(command['generation'] as int);
        case 'frame':
          if (command['generation'] == worker.generation) {
            final bytes = command['bytes'] as Uint8List;
            worker.receive(bytes);
            parent.send({
              't': 'received',
              'generation': worker.generation,
              'cost': bytes.length + 256,
            });
          }
        case 'ack':
          if (command['generation'] == worker.generation) {
            worker.ack(command['seq'] as int);
          }
        case 'reset':
          worker.reset();
        case 'stop':
          worker.reset();
          unawaited(server.close());
          commands.close();
      }
    } catch (_) {
      worker.fail();
    }
  });
  server.listen(worker.accept, onError: (Object _) => worker.fail());
  parent.send({
    't': 'listening',
    'port': server.port,
    'commands': commands.sendPort,
  });
}

class _Worker {
  _Worker(this.parent, this.server);
  final SendPort parent;
  final RawServerSocket server;
  final streams = <int, _Stream>{};
  final tombstones = Queue<int>();
  final sent = <int, int>{};
  int queued = 0, downstream = 0, nextId = 1, sequence = 0;
  int generation = 0;
  bool initialized = false, ready = false;

  void init(int value) {
    generation = value;
    if (initialized) throw const FormatException('Duplicate WEB init');
    initialized = true;
    send(WebProxyFrame(WebProxyFrame.hello, 0, Uint8List.fromList([1])));
  }

  void send(WebProxyFrame frame) {
    final bytes = frame.encode();
    final cost = bytes.length + 256;
    if (queued + cost > _queueLimit || sent.length >= _itemLimit) {
      throw const FormatException('WEB queue overflow');
    }
    final seq = ++sequence;
    sent[seq] = cost;
    queued += cost;
    parent.send({
      't': 'send',
      'bytes': bytes,
      'seq': seq,
      'generation': generation,
    });
  }

  void ack(int seq) {
    final cost = sent.remove(seq);
    if (cost == null) return;
    queued -= cost;
    for (final stream in streams.values) {
      _read(stream);
    }
  }

  void accept(RawSocket socket) {
    if (!ready || streams.length >= 128 || nextId > 0xffffff) {
      socket.close();
      return;
    }
    final stream = _Stream(nextId++, socket);
    streams[stream.id] = stream;
    socket.writeEventsEnabled = false;
    try {
      send(WebProxyFrame(WebProxyFrame.open, stream.id, Uint8List(0)));
    } catch (_) {
      socket.close();
      fail();
      return;
    }
    socket.listen(
      (event) {
        if (!identical(streams[stream.id], stream)) return;
        try {
          if (event == RawSocketEvent.read) _read(stream);
          if (event == RawSocketEvent.write) _write(stream);
          if (event == RawSocketEvent.readClosed ||
              event == RawSocketEvent.closed) {
            close(stream.id, notify: true);
          }
        } catch (_) {
          fail();
        }
      },
      onError: (Object _) {
        if (!identical(streams[stream.id], stream)) return;
        try {
          close(stream.id, notify: true);
        } catch (_) {
          fail();
        }
      },
    );
  }

  void _read(_Stream stream) {
    if (!ready || !identical(streams[stream.id], stream)) return;
    final room = _queueLimit - 65536 - queued - 264;
    if (stream.sendCredit == 0 || room <= 0 || sent.length >= _itemLimit - 64) {
      stream.socket.readEventsEnabled = false;
      return;
    }
    stream.socket.readEventsEnabled = true;
    final length = [
      stream.sendCredit,
      WebProxyFrame.chunkSize,
      room,
    ].reduce((a, b) => a < b ? a : b);
    final bytes = stream.socket.read(length);
    if (bytes == null || bytes.isEmpty) return;
    stream.sendCredit -= bytes.length;
    send(WebProxyFrame(WebProxyFrame.data, stream.id, bytes));
  }

  void _write(_Stream stream) {
    var drained = 0;
    while (stream.down.isNotEmpty) {
      final bytes = stream.down.first;
      final count = stream.socket.write(bytes, stream.offset);
      if (count == 0) break;
      stream.offset += count;
      drained += count;
      downstream -= count;
      if (stream.offset == bytes.length) {
        stream.down.removeFirst();
        stream.offset = 0;
        downstream -= 256;
      }
    }
    stream.socket.writeEventsEnabled = stream.down.isNotEmpty;
    if (drained != 0) {
      stream.receiveCredit += drained;
      final credit = Uint8List(4);
      ByteData.sublistView(credit).setUint32(0, drained);
      send(WebProxyFrame(WebProxyFrame.window, stream.id, credit));
    }
  }

  void receive(Uint8List bytes) {
    final decoder = WebProxyFrameDecoder();
    final frames = decoder.add(bytes);
    if (decoder.hasPending || frames.length != 1) {
      throw const FormatException('WEB boundary requires one frame');
    }
    final frame = frames.single;
    if (!initialized) throw const FormatException('WEB frame before init');
    if (!ready) {
      if (frame.type != WebProxyFrame.welcome) {
        throw const FormatException('Expected WEB welcome');
      }
      ready = true;
      parent.send({'t': 'ready', 'generation': generation});
      return;
    }
    if (frame.type == WebProxyFrame.ping) {
      send(WebProxyFrame(WebProxyFrame.pong, 0, frame.payload));
      return;
    }
    if (frame.type == WebProxyFrame.bye) {
      fail();
      return;
    }
    if (![
      WebProxyFrame.data,
      WebProxyFrame.window,
      WebProxyFrame.close,
    ].contains(frame.type)) {
      throw const FormatException('Unexpected WEB frame');
    }
    final stream = streams[frame.stream];
    if (stream == null) {
      if (tombstones.contains(frame.stream)) return;
      throw const FormatException('Unknown WEB stream');
    }
    switch (frame.type) {
      case WebProxyFrame.close:
        close(frame.stream, notify: false);
      case WebProxyFrame.data:
        if (frame.payload.length > stream.receiveCredit ||
            downstream + frame.payload.length + 256 > _queueLimit ||
            stream.down.length >= _itemLimit) {
          throw const FormatException('WEB receive overflow');
        }
        stream.receiveCredit -= frame.payload.length;
        stream.down.add(frame.payload);
        downstream += frame.payload.length + 256;
        _write(stream);
      case WebProxyFrame.window:
        final credit = ByteData.sublistView(frame.payload).getUint32(0);
        if (stream.sendCredit + credit > WebProxyFrame.initialWindow) {
          throw const FormatException('WEB invalid credit');
        }
        stream.sendCredit += credit;
        _read(stream);
    }
  }

  void close(int id, {required bool notify}) {
    final stream = streams.remove(id);
    if (stream == null) return;
    for (final bytes in stream.down) {
      downstream -= bytes.length + 256;
    }
    downstream += stream.offset;
    stream.socket.close();
    tombstones.add(id);
    if (tombstones.length > 4096) tombstones.removeFirst();
    if (notify && ready) {
      send(WebProxyFrame(WebProxyFrame.close, id, Uint8List(0)));
    }
  }

  void reset() {
    ready = false;
    initialized = false;
    for (final stream in streams.values.toList()) {
      close(stream.id, notify: false);
    }
    sent.clear();
    queued = 0;
    downstream = 0;
    tombstones.clear();
    nextId = 1;
  }

  void fail() {
    reset();
    parent.send({'t': 'failed', 'generation': generation});
  }
}
