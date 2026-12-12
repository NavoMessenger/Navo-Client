import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../tdlib/td_models.dart';

/// Only mounted quote regions subscribe; history rows and media stay untouched.
class ReplyQuoteUpdates {
  ReplyQuoteUpdates({required this.lookup, required this.retry});

  final ChatMessage? Function(int id) lookup;
  final void Function(int id) retry;
  final Map<int, Set<VoidCallback>> _listeners = {};
  final Set<int> _dirty = {};
  Stopwatch? _commitDelay;
  int? _frame;
  bool _disposed = false;

  void add(int id, VoidCallback listener) =>
      (_listeners[id] ??= {}).add(listener);

  void remove(int id, VoidCallback listener) {
    final listeners = _listeners[id];
    listeners?.remove(listener);
    if (listeners?.isEmpty ?? false) _listeners.remove(id);
  }

  void changed(int id) {
    if (_disposed) return;
    _dirty.add(id);
    if (kDebugMode) _commitDelay ??= Stopwatch()..start();
    _frame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _frame = null;
      final ids = _dirty.toList();
      _dirty.clear();
      if (kDebugMode)
        debugPrint(
          '[reply] notify regions=${ids.length} delay=${_commitDelay?.elapsedMilliseconds}ms',
        );
      _commitDelay = null;
      for (final id in ids) {
        for (final listener in List<VoidCallback>.of(_listeners[id] ?? {})) {
          listener();
        }
      }
    });
  }

  void dispose() {
    _disposed = true;
    if (_frame != null)
      SchedulerBinding.instance.cancelFrameCallbackWithId(_frame!);
    _listeners.clear();
    _dirty.clear();
  }
}

class ReplyQuoteRegion extends StatefulWidget {
  const ReplyQuoteRegion({
    super.key,
    required this.message,
    this.updates,
    required this.builder,
  });
  final ChatMessage message;
  final ReplyQuoteUpdates? updates;
  final Widget Function(ChatMessage message) builder;

  @override
  State<ReplyQuoteRegion> createState() => _ReplyQuoteRegionState();
}

class _ReplyQuoteRegionState extends State<ReplyQuoteRegion> {
  bool _updated = false;
  void _changed() {
    if (mounted) setState(() => _updated = true);
  }

  @override
  void initState() {
    super.initState();
    widget.updates?.add(widget.message.id, _changed);
  }

  @override
  void didUpdateWidget(ReplyQuoteRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updates != widget.updates ||
        oldWidget.message.id != widget.message.id) {
      oldWidget.updates?.remove(oldWidget.message.id, _changed);
      widget.updates?.add(widget.message.id, _changed);
    }
  }

  @override
  void dispose() {
    widget.updates?.remove(widget.message.id, _changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kDebugMode && _updated) debugPrint('[reply] quote region rebuilt');
    _updated = false;
    return widget.builder(
      widget.updates?.lookup(widget.message.id) ?? widget.message,
    );
  }
}
