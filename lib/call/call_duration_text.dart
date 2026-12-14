import 'dart:async';

import 'package:flutter/widgets.dart';

import '../app/visual_activity.dart';

/// Only the elapsed label ticks; video, avatars and glass remain unchanged.
class CallDurationText extends StatefulWidget {
  const CallDurationText({
    super.key,
    required this.startedAt,
    this.style,
    this.maxSeconds,
  });
  final DateTime? startedAt;
  final TextStyle? style;
  final int? maxSeconds;

  @override
  State<CallDurationText> createState() => _CallDurationTextState();
}

class _CallDurationTextState extends State<CallDurationText>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _foreground = true;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    _foreground = isVisualForegroundLifecycle(
      WidgetsBinding.instance.lifecycleState,
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(CallDurationText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isVisualForegroundLifecycle(state);
    _sync();
    if (_foreground && mounted) setState(() {});
  }

  void _sync() {
    _timer?.cancel();
    _timer = null;
    if (!_foreground || widget.startedAt == null || !_tickerEnabled) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final started = widget.startedAt;
    final raw = started == null
        ? 0
        : DateTime.now().difference(started).inSeconds;
    final seconds = raw.clamp(0, widget.maxSeconds ?? 0x7fffffffffffffff);
    return Text(
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}',
      maxLines: 1,
      textDirection: TextDirection.ltr,
      style: (widget.style ?? const TextStyle()).copyWith(
        fontFeatures: [
          ...?widget.style?.fontFeatures,
          const FontFeature.tabularFigures(),
        ],
      ),
    );
  }
}
