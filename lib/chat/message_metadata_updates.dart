import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../tdlib/td_models.dart';

class MessageMetadataScope extends InheritedWidget {
  const MessageMetadataScope({
    super.key,
    required this.updates,
    required super.child,
  });
  final MessageMetadataUpdates updates;
  static MessageMetadataUpdates? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MessageMetadataScope>()
      ?.updates;
  @override
  bool updateShouldNotify(MessageMetadataScope oldWidget) =>
      oldWidget.updates != updates;
}

/// Only mounted metadata regions subscribe; history rows and media stay untouched.
class MessageMetadataUpdates {
  MessageMetadataUpdates({required this.lookup, required this.isRead});

  final ChatMessage? Function(int id) lookup;
  final bool Function(ChatMessage) isRead;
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
          '[message-meta] notify regions=${ids.length} delay=${_commitDelay?.elapsedMilliseconds}ms',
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

class MessageMetadataRegion extends StatefulWidget {
  const MessageMetadataRegion({
    super.key,
    required this.message,
    this.updates,
    required this.builder,
  });
  final ChatMessage message;
  final MessageMetadataUpdates? updates;
  final Widget Function(ChatMessage message) builder;

  @override
  State<MessageMetadataRegion> createState() => _MessageMetadataRegionState();
}

class _MessageMetadataRegionState extends State<MessageMetadataRegion> {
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
  void didUpdateWidget(MessageMetadataRegion oldWidget) {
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
    if (kDebugMode && _updated)
      debugPrint('[message-meta] metadata region rebuilt');
    _updated = false;
    return widget.builder(
      widget.updates?.lookup(widget.message.id) ?? widget.message,
    );
  }
}
