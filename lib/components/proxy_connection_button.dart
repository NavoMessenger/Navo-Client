//
//  proxy_connection_button.dart
//
//  Chat-list proxy control. When Telegram is not Connected, renders as a clear
// brand CTA so users are nudged to open ProxyView / public proxies.
//

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../settings/proxy_config.dart';
import '../tdlib/connection_status.dart';
import '../theme/app_theme.dart';
import 'app_icons.dart';
import 'desktop.dart';

class ProxyConnectionButton extends StatefulWidget {
  const ProxyConnectionButton({
    super.key,
    required this.onTap,
    this.proxyEnabled = false,
    this.compact = false,
  });

  final VoidCallback onTap;
  final bool proxyEnabled;

  /// Keeps the proxy action available in compact desktop sidebars without
  /// forcing the surrounding header to overflow.
  final bool compact;

  @override
  State<ProxyConnectionButton> createState() => _ProxyConnectionButtonState();
}

class _ProxyConnectionButtonState extends State<ProxyConnectionButton>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _spin;
  bool _motionAllowed = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
    WidgetsBinding.instance.addObserver(this);
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    ConnectionStatus.shared.addListener(_syncAnimations);
    ProxyConfig.usableListenable.addListener(_syncAnimations);
    _syncAnimations();
  }

  @override
  void dispose() {
    ConnectionStatus.shared.removeListener(_syncAnimations);
    ProxyConfig.usableListenable.removeListener(_syncAnimations);
    _spin.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ProxyConnectionButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.proxyEnabled != widget.proxyEnabled) _syncAnimations();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motionAllowed =
        !AppMotion.reduced(context) && TickerMode.valuesOf(context).enabled;
    _syncAnimations();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncAnimations();
  }

  bool get _proxyOn =>
      widget.proxyEnabled || ProxyConfig.usableListenable.value;

  void _syncAnimations() {
    final status = ConnectionStatus.shared;
    final shouldSpin =
        _foreground && _motionAllowed && _proxyOn && !status.isProxyConnected;

    if (shouldSpin) {
      if (!_spin.isAnimating) _spin.repeat();
    } else if (_spin.isAnimating) {
      _spin.stop();
      _spin.value = 0;
    }

    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final status = ConnectionStatus.shared;
    final proxyOn = _proxyOn;
    final connected = status.isProxyConnected;
    final cta = status.hasTitleOverlay;
    final tooltip = cta
        ? AppStrings.t(AppStringKeys.proxyTapForPublicProxy)
        : (!proxyOn
              ? AppStrings.t(AppStringKeys.proxyDisabled)
              : (connected
                    ? AppStrings.t(AppStringKeys.proxyConnected)
                    : AppStrings.t(AppStringKeys.proxyConnecting)));

    final extent = widget.compact ? 40.0 : AppMetric.hitTarget;
    return DesktopClickable(
      onTap: widget.onTap,
      tooltip: tooltip,
      borderRadius: BorderRadius.circular(extent / 2),
      child: SizedBox(
        width: extent,
        height: extent,
        child: AnimatedBuilder(
          animation: _spin,
          builder: (context, _) {
            if (cta) return _buildCta(c);
            return _buildIdle(c, proxyOn: proxyOn, connected: connected);
          },
        ),
      ),
    );
  }

  /// Connection problem → solid brand button + glow so it reads as “tap me”.
  Widget _buildCta(AppColors c) {
    const t = 0.5;
    final brand = AppTheme.brand;
    const scale = 0.94 + 0.08 * t;
    const glow = 0.35 + 0.45 * t;

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        // Static accent: connection progress alone animates.
        Container(
          width: 34 + 10 * t,
          height: 34 + 10 * t,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: brand.withValues(alpha: 0.18 * glow),
          ),
        ),
        Transform.scale(
          scale: scale,
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: AppTheme.brandGradient,
              boxShadow: [
                BoxShadow(
                  color: brand.withValues(alpha: 0.55 * glow),
                  blurRadius: 10 + 6 * t,
                  spreadRadius: 0.5,
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                AppIcon(
                  HeroAppIcons.globe,
                  size: AppIconSize.toolbar,
                  color: AppTheme.brandGradientForeground,
                ),
                if (_proxyOn && !ConnectionStatus.shared.isProxyConnected)
                  CustomPaint(
                    size: const Size(32, 32),
                    painter: _ProxySpinPainter(
                      progress: _spin.value,
                      color: AppTheme.brandGradientForeground.withValues(
                        alpha: 0.95,
                      ),
                      strokeWidth: 2.2,
                    ),
                  ),
              ],
            ),
          ),
        ),
        // Mini “+” badge — suggests adding / picking a public proxy.
        Positioned(
          right: 4,
          bottom: 4,
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: brand, width: 1.2),
              boxShadow: [
                BoxShadow(color: brand.withValues(alpha: 0.35), blurRadius: 3),
              ],
            ),
            child: Icon(Icons.add, size: 11, color: brand),
          ),
        ),
      ],
    );
  }

  Widget _buildIdle(
    AppColors c, {
    required bool proxyOn,
    required bool connected,
  }) {
    return Stack(
      alignment: Alignment.center,
      children: [
        AppIcon(
          HeroAppIcons.globe,
          size: AppIconSize.toolbar,
          color: c.textPrimary,
        ),
        if (proxyOn && !connected)
          Positioned.fill(
            child: CustomPaint(
              painter: _ProxySpinPainter(
                progress: _spin.value,
                color: c.textPrimary,
              ),
            ),
          )
        else
          Positioned(
            right: 8,
            bottom: 8,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: proxyOn
                    ? AppTheme.onlineDot
                    : c.textTertiary.withValues(alpha: 0.55),
                shape: BoxShape.circle,
                border: Border.all(color: c.listHeaderTint, width: 1.2),
              ),
            ),
          ),
      ],
    );
  }
}

class _ProxySpinPainter extends CustomPainter {
  _ProxySpinPainter({
    required this.progress,
    required this.color,
    this.strokeWidth = 1.66,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    const r = 5.0;
    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: center, radius: r);
    final start = -math.pi / 2 + progress * 2 * math.pi;
    canvas.drawArc(rect, start, math.pi / 2, false, paint);
  }

  @override
  bool shouldRepaint(covariant _ProxySpinPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
