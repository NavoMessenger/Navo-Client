import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Counts build/layout/paint separately. No account or message data is logged.
class ChatOpenTrace {
  final Stopwatch _clock = Stopwatch()..start();
  int builds = 0, layouts = 0, paints = 0;
  bool _readable = false;
  void stage(String name) {
    if (kReleaseMode || _readable) return;
    developer.Timeline.instantSync(
      'chat.open.$name',
      arguments: {
        'elapsedUs': _clock.elapsedMicroseconds,
        'builds': builds,
        'layouts': layouts,
        'paints': paints,
      },
    );
    if (name == 'readable') {
      _readable = true;
      if (kDebugMode)
        debugPrint(
          '[chat-open] readable=${_clock.elapsedMilliseconds}ms builds=$builds layouts=$layouts paints=$paints',
        );
    }
  }
}

class ChatOpenProbe extends SingleChildRenderObjectWidget {
  const ChatOpenProbe({required this.trace, required super.child, super.key});
  final ChatOpenTrace trace;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderChatOpenProbe(trace);
  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderChatOpenProbe renderObject,
  ) {
    renderObject.trace = trace;
  }
}

class RenderChatOpenProbe extends RenderProxyBox {
  RenderChatOpenProbe(this.trace);
  ChatOpenTrace trace;
  @override
  void performLayout() {
    super.performLayout();
    trace.layouts++;
    trace.stage('layout');
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    trace.paints++;
    super.paint(context, offset);
  }
}
