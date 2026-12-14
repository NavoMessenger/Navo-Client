import 'package:flutter/widgets.dart';

import 'branch_motion.dart';

/// Keeps navigation configuration in go_router while bounding mounted root
/// trees. Nested stacks are protected because they can own unsaved forms or
/// user-controlled media. Their normal pop/dispose path remains authoritative.
class BoundedBranchNavigator extends StatefulWidget {
  const BoundedBranchNavigator({
    super.key,
    required this.index,
    required this.children,
    required this.protectedBranches,
    required this.maxRetainedRoots,
  });

  final int index;
  final List<Widget> children;
  final Set<int> protectedBranches;
  final int maxRetainedRoots;

  static int mountedBranches = 0;
  static int protectedBranchCount = 0;

  @override
  State<BoundedBranchNavigator> createState() => _BoundedBranchNavigatorState();
}

class _BoundedBranchNavigatorState extends State<BoundedBranchNavigator> {
  final List<int> _recent = [];
  int _reported = 0;
  int _reportedProtected = 0;

  @override
  Widget build(BuildContext context) {
    _recent.removeWhere((index) => index >= widget.children.length);
    _recent.remove(widget.index);
    _recent.add(widget.index);
    final roots = _recent
        .where((index) => !widget.protectedBranches.contains(index))
        .toList();
    while (roots.length > widget.maxRetainedRoots) {
      final candidate = roots.firstWhere((index) => index != widget.index);
      roots.remove(candidate);
      _recent.remove(candidate);
    }
    BoundedBranchNavigator.mountedBranches += _recent.length - _reported;
    _reported = _recent.length;
    BoundedBranchNavigator.protectedBranchCount +=
        widget.protectedBranches.length - _reportedProtected;
    _reportedProtected = widget.protectedBranches.length;
    return BranchMotion(
      active: widget.index,
      child: IndexedStack(
        index: widget.index,
        children: [
          for (var i = 0; i < widget.children.length; i++)
            _recent.contains(i)
                ? Offstage(
                    key: ValueKey(i),
                    offstage: i != widget.index,
                    child: TickerMode(
                      enabled: i == widget.index,
                      child: ExcludeFocus(
                        excluding: i != widget.index,
                        child: widget.children[i],
                      ),
                    ),
                  )
                : SizedBox.shrink(key: ValueKey(i)),
        ],
      ),
    );
  }

  @override
  void dispose() {
    BoundedBranchNavigator.mountedBranches -= _reported;
    BoundedBranchNavigator.protectedBranchCount -= _reportedProtected;
    super.dispose();
  }
}
