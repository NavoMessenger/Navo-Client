import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';

const _rowDuration = 205;
const _rowDelay = 24;
const _rowCount = 4;
const _total = _rowDuration + (_rowCount - 1) * _rowDelay;

/// One ticker for a tab stack. No entrance on first paint, layout changes,
/// reordering or selecting the same destination. Retained routes keep identity.
class BranchMotion extends StatefulWidget {
  const BranchMotion({super.key, required this.active, required this.child});

  final Object active;
  final Widget child;

  @override
  State<BranchMotion> createState() => _BranchMotionState();
}

class _BranchMotionState extends State<BranchMotion>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: _total),
  );

  @override
  void didUpdateWidget(BranchMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active && !_reduced) {
      _motion.duration = MotionLevel.of(context).time(100, _total, 285);
      _motion.forward(from: 0);
    }
  }

  bool get _reduced =>
      !TickerMode.valuesOf(context).enabled || AppMotion.reduced(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_reduced && _motion.isAnimating) _motion.value = 1;
  }

  @override
  Widget build(BuildContext context) =>
      _BranchClock(animation: _motion, child: widget.child);

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }
}

class _BranchClock extends InheritedWidget {
  const _BranchClock({required this.animation, required super.child});
  final Animation<double> animation;

  @override
  bool updateShouldNotify(_BranchClock oldWidget) =>
      oldWidget.animation != animation;
}

/// Stagger only the leading rows. Scrolling, new data and focus changes never
/// start an animation. Inactive branches detach from the clock.
class BranchRow extends StatelessWidget {
  const BranchRow({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  // Eagerly built, positional lists can omit the wrapper after the leading
  // rows. Keyed lists must keep the same widget tree across reorderings.
  static Widget positional({required int index, required Widget child}) =>
      index < _rowCount ? BranchRow(index: index, child: child) : child;

  @override
  Widget build(BuildContext context) {
    final clock = index < _rowCount
        ? context.dependOnInheritedWidgetOfExactType<_BranchClock>()
        : null;
    final enabled =
        clock != null &&
        TickerMode.valuesOf(context).enabled &&
        !AppMotion.reduced(context);
    return AnimatedBuilder(
      animation: enabled ? clock.animation : kAlwaysCompleteAnimation,
      child: child,
      builder: (context, child) {
        final elapsed = enabled ? clock.animation.value * _total : _total;
        final t = ((elapsed - index * _rowDelay) / _rowDuration).clamp(
          0.0,
          1.0,
        );
        final remaining = enabled
            ? 1 - const Cubic(.18, .85, .28, 1).transform(t)
            : 0.0;
        return Transform.translate(
          offset: Offset(
            0,
            (MotionLevel.of(context).spatial ? 10 : 0) * remaining,
          ),
          child: Opacity(opacity: 1 - .32 * remaining, child: child),
        );
      },
    );
  }
}
