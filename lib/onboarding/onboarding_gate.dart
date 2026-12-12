//
//  onboarding_gate.dart
//
//  First-launch gate: show onboarding until navo.onboarding.seen.v1 is set.
//

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/prefs_migration.dart';
import 'onboarding_view.dart';

/// Wraps [child] until the user finishes or skips first-launch onboarding.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate({super.key, required this.prefs, required this.child});

  static const seenKey = 'navo.onboarding.seen.v1';

  final SharedPreferences prefs;
  final Widget child;

  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  late bool _seen;

  @override
  void initState() {
    super.initState();
    _seen =
        PrefsMigration.getBool(widget.prefs, OnboardingGate.seenKey) ?? false;
  }

  @override
  void didUpdateWidget(covariant OnboardingGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prefs != widget.prefs) {
      _seen =
          PrefsMigration.getBool(widget.prefs, OnboardingGate.seenKey) ?? false;
    }
  }

  Future<void> _complete() async {
    await widget.prefs.setBool(OnboardingGate.seenKey, true);
    if (!mounted) return;
    setState(() => _seen = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_seen) return widget.child;
    return OnboardingView(onFinished: _complete);
  }
}
