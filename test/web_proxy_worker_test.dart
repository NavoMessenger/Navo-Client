import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/web_proxy/web_proxy_frame.dart';
import 'package:navo/settings/web_proxy/web_proxy_worker.dart';

Uint8List bytes(List<int> value) => Uint8List.fromList(value);

class Harness {
  final events = ReceivePort();
  late final StreamIterator<dynamic> iterator = StreamIterator(events);
  late Isolate isolate;
  late SendPort commands;
  int port = 0;
  Future<Map> next(String type) async {
    while (await iterator.moveNext().timeout(const Duration(seconds: 5))) {
      final value = iterator.current as Map;
      if (value['t'] == type) return value;
    }
    throw StateError('worker ended');
  }

  Future<void> start() async {
    isolate = await Isolate.spawn(webProxyWorker, events.sendPort);
    final value = await next('listening');
    commands = value['commands'] as SendPort;
    port = value['port'] as int;
    commands.send({'t': 'init', 'generation': 7});
    final hello = await next('send');
    expect(decode(hello).type, WebProxyFrame.hello);
    ack(hello);
    receive(WebProxyFrame(WebProxyFrame.welcome, 0, bytes([])));
    await next('ready');
  }

  void ack(Map message) =>
      commands.send({'t': 'ack', 'generation': 7, 'seq': message['seq']});
  void receive(WebProxyFrame frame) =>
      commands.send({'t': 'frame', 'generation': 7, 'bytes': frame.encode()});
  WebProxyFrame decode(Map message) =>
      WebProxyFrameDecoder().add(message['bytes'] as Uint8List).single;
  Future<void> stop() async {
    commands.send({'t': 'stop'});
    await iterator.cancel();
    events.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

void main() {
  test(
    'frame decoder handles fragmented headers, payloads and combined frames',
    () {
      final one = WebProxyFrame(
        WebProxyFrame.data,
        0xabcdef,
        bytes([1, 2, 3]),
      ).encode();
      final two = WebProxyFrame(WebProxyFrame.close, 2, bytes([])).encode();
      final decoder = WebProxyFrameDecoder();
      expect(decoder.add(bytes(one.sublist(0, 5))), isEmpty);
      final decoded = decoder.add(bytes([...one.sublist(5), ...two]));
      expect(decoded.map((f) => f.type), [
        WebProxyFrame.data,
        WebProxyFrame.close,
      ]);
      expect(decoded.first.stream, 0xabcdef);
      expect(decoder.hasPending, isFalse);
      expect(
        () => WebProxyFrameDecoder().add(bytes([2, 0, 0, 1, 0, 0x20, 0, 0])),
        throwsFormatException,
      );
      expect(
        () => WebProxyFrame(
          WebProxyFrame.window,
          1,
          bytes([0, 0, 0, 0]),
        ).encode(),
        throwsFormatException,
      );
      expect(
        () => WebProxyFrame(WebProxyFrame.data, 0, bytes([1])).encode(),
        throwsFormatException,
      );
    },
  );
  test(
    'real loopback sockets multiplex transformed bytes in both directions',
    () async {
      final h = Harness();
      await h.start();
      addTearDown(h.stop);
      final a = await Socket.connect(InternetAddress.loopbackIPv4, h.port);
      final b = await Socket.connect(InternetAddress.loopbackIPv4, h.port);
      addTearDown(a.destroy);
      addTearDown(b.destroy);
      final openA = await h.next('send'), openB = await h.next('send');
      final idA = h.decode(openA).stream, idB = h.decode(openB).stream;
      expect(idA, isNot(idB));
      h.ack(openA);
      h.ack(openB);
      a.add(bytes([7, 8, 9]));
      await a.flush();
      final data = await h.next('send');
      expect(h.decode(data).stream, idA);
      expect(h.decode(data).payload, [7, 8, 9]);
      h.ack(data);
      final received = b.first;
      h.receive(WebProxyFrame(WebProxyFrame.data, idB, bytes([4, 5, 6])));
      expect(await received, [4, 5, 6]);
      final credit = await h.next('send');
      expect(h.decode(credit).type, WebProxyFrame.window);
      h.ack(credit);
      h.receive(WebProxyFrame(WebProxyFrame.close, idA, bytes([])));
      // Well-formed late frames for closed streams must not kill the carrier.
      h.receive(WebProxyFrame(WebProxyFrame.window, idA, bytes([0, 0, 0, 1])));
      h.receive(WebProxyFrame(WebProxyFrame.ping, 0, bytes([42])));
      final pong = await h.next('send');
      expect(h.decode(pong).type, WebProxyFrame.pong);
    },
  );
  test('invalid stream and duplicate welcome fail closed', () async {
    final h = Harness();
    await h.start();
    addTearDown(h.stop);
    h.receive(WebProxyFrame(WebProxyFrame.data, 77, bytes([1])));
    await h.next('failed');
    h.commands.send({'t': 'init', 'generation': 7});
    await h.next('send');
    h.receive(WebProxyFrame(WebProxyFrame.welcome, 0, bytes([])));
    await h.next('ready');
    h.receive(WebProxyFrame(WebProxyFrame.welcome, 0, bytes([])));
    await h.next('failed');
  });
  test('send window pauses reads until relay returns credit', () async {
    final h = Harness();
    await h.start();
    addTearDown(h.stop);
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, h.port);
    addTearDown(socket.destroy);
    final opened = await h.next('send');
    final id = h.decode(opened).stream;
    h.ack(opened);
    socket.add(Uint8List(WebProxyFrame.initialWindow + 1));
    var total = 0;
    while (total < WebProxyFrame.initialWindow) {
      final message = await h.next('send');
      final frame = h.decode(message);
      expect(frame.type, WebProxyFrame.data);
      expect(frame.payload.length, lessThanOrEqualTo(WebProxyFrame.chunkSize));
      total += frame.payload.length;
      h.ack(message);
    }
    expect(total, WebProxyFrame.initialWindow);
    h.receive(WebProxyFrame(WebProxyFrame.window, id, bytes([0, 0, 0, 1])));
    final finalByte = await h.next('send');
    expect(h.decode(finalByte).payload, hasLength(1));
  });
}
