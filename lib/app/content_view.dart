//
//  content_view.dart
//
//  Auth gate: shows the tab bar once TDLib reports ready, otherwise login.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/auth_manager.dart';
import '../components/confirm_dialog.dart';
import '../components/display_image.dart';
import '../components/navo_feedback.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'startup_trace.dart';

class SplashView extends StatefulWidget {
  const SplashView({super.key});

  @override
  State<SplashView> createState() => _SplashViewState();
}

class _SplashViewState extends State<SplashView> {
  Timer? _stallTimer;
  bool _stalled = false;
  bool _retrying = false;
  String? _failedStage;

  @override
  void initState() {
    super.initState();
    _armStallTimer();
  }

  @override
  void dispose() {
    _stallTimer?.cancel();
    super.dispose();
  }

  void _armStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = Timer(const Duration(seconds: 12), () {
      if (mounted) setState(() => _stalled = true);
    });
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _failedStage = null;
    });
    try {
      await context.read<AuthManager>().recoverStartup().timeout(
        const Duration(seconds: 25),
      );
    } catch (_) {
      if (mounted) setState(() => _failedStage = TdClient.shared.startupStage);
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      // 与原生启动图一致：品牌蓝 + 白色透明 logo，避免启动过程出现
      // “白底 + 正方形图标”的割裂感（Android/macOS/Windows 同样生效）。
      color: const Color(0xFF0470F7),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    NavoReveal(
                      child: DisplayImage.asset(
                        'assets/splash_logo.png',
                        width: 150,
                        height: 150,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    const NavoBusyIndicator(
                      size: AppMetric.splashSpinnerSize,
                      foreground: Colors.white,
                    ),
                    if (_stalled) ...[
                      if (_failedStage != null)
                        Text(
                          '${AppStrings.t(AppStringKeys.startupIncomplete)}: $_failedStage',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                      const SizedBox(height: AppSpacing.lg),
                      Text(
                        AppStrings.t(AppStringKeys.startupSlow),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: AppTextSize.callout,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        key: const ValueKey('startup-retry'),
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF0658C6),
                          backgroundColor: Colors.white,
                        ),
                        onPressed: _retrying ? null : _retry,
                        child: Text(
                          _retrying
                              ? AppStrings.t(AppStringKeys.startupRetrying)
                              : AppStrings.t(AppStringKeys.startupRetry),
                        ),
                      ),
                      TextButton(
                        onPressed: () => showGlassDialog<void>(
                          context: context,
                          title: AppStringKeys.startupDiagnostics,
                          content: SelectableText(
                            StartupTrace.shared.diagnosticSummary,
                          ),
                          actions: (dialogContext) => [
                            glassDialogAction(
                              label: AppStrings.t(AppStringKeys.confirmOk),
                              emphasized: true,
                              onTap: () => Navigator.of(dialogContext).pop(),
                            ),
                          ],
                        ),
                        child: Text(
                          AppStrings.t(AppStringKeys.startupDiagnostics),
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
