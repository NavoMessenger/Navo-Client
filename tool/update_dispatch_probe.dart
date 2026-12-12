// Synthetic, content-free producer fan-out benchmark. No Flutter/TDLib startup.
import 'dart:async';
import 'dart:convert';
import '../lib/tdlib/typed_update_dispatcher.dart';

Future<void> main(List<String> args) async {
  final mode = args.first;
  final count = args.length > 1 ? int.parse(args[1]) : 20000;
  final wildcardCount = args.length > 2 ? int.parse(args[2]) : 20;
  final baseline = StreamController<String>.broadcast(sync: true);
  final typed = TypedUpdateDispatcher<String>((event) => event);
  final subscriptions = <StreamSubscription<String>>[];
  var callbacks = 0, matches = 0;
  void listen(String? type) {
    final stream = mode == 'baseline'
        ? baseline.stream
        : typed.watch(types: type == null ? null : {type});
    subscriptions.add(
      stream.listen((event) {
        callbacks++;
        if (type == null || event == type) matches++;
      }),
    );
  }

  for (var i = 0; i < 100; i++) {
    listen('topic-$i');
  }
  for (var i = 0; i < wildcardCount; i++) {
    listen(null);
  }
  listen('file');
  final add = mode == 'baseline' ? baseline.add : typed.add;
  for (var i = 0; i < 1000; i++) {
    add('file');
  }
  callbacks = 0;
  matches = 0;
  final timer = Stopwatch()..start();
  for (var i = 0; i < count; i++) {
    add('file');
  }
  timer.stop();
  print(
    jsonEncode({
      'mode': mode,
      'events': count,
      'wildcards': wildcardCount,
      'callbacks': callbacks,
      'matches': matches,
      'elapsedMicros': timer.elapsedMicroseconds,
    }),
  );
  for (final subscription in subscriptions) {
    await subscription.cancel();
  }
  typed.close();
  await baseline.close();
}
