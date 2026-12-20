import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/media_loading_backdrop.dart';
import '../components/toast.dart';
import '../platform/permission_settings_guide.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';

class QrLoginScannerView extends StatefulWidget {
  const QrLoginScannerView({super.key});

  @override
  State<QrLoginScannerView> createState() => _QrLoginScannerViewState();
}

class _QrLoginScannerViewState extends State<QrLoginScannerView> {
  late final MobileScannerController _controller = MobileScannerController(
    // 默认 normal 检测：失败重扫同一二维码时 noDuplicates 不会再次触发
    // 检测，用户只能移动镜头才能重试。
  );
  bool _accepting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!await PermissionSettingsGuide.wasDenied(DevicePermission.camera) ||
          !mounted) {
        return;
      }
      await PermissionSettingsGuide.show(
        context,
        DevicePermission.camera,
        onReturn: () async {
          if (mounted &&
              !await PermissionSettingsGuide.wasDenied(
                DevicePermission.camera,
              )) {
            await _controller.start();
          }
        },
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleCapture(BarcodeCapture capture) async {
    if (_accepting) return;
    final raw = capture.barcodes
        .map((barcode) => barcode.rawValue ?? barcode.displayValue)
        .whereType<String>()
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .firstOrNull;
    if (raw == null) return;

    setState(() => _accepting = true);
    try {
      // 仅接受 Telegram 登录链接（tg://login?token=…），其余二维码直接
      // 提示无效，避免无谓地把任意链接发给 TDLib。
      if (!raw.startsWith('tg://login')) {
        throw const FormatException();
      }
      await _controller.stop();
      await TdClient.shared.acceptLoginQrLink(raw);
      if (!mounted) return;
      showToast(context, AppStringKeys.privacyLoginQrAccepted);
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      showToast(
        context,
        error is FormatException
            ? AppStringKeys.privacyLoginQrInvalid
            : AppStringKeys.privacyLoginQrAcceptFailed,
      );
      setState(() => _accepting = false);
      await _controller.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: MobileScanner(
              controller: _controller,
              onDetect: _handleCapture,
              placeholderBuilder: (context) => const MediaLoadingBackdrop(
                seed: 17,
                child: Center(
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2.4),
                  ),
                ),
              ),
              errorBuilder: (context, error) => MediaLoadingBackdrop(
                seed: 17,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 36),
                    child: Text(
                      error.errorCode == MobileScannerErrorCode.permissionDenied
                          ? AppStrings.t(
                              AppStringKeys.privacyLoginQrCameraPermission,
                            )
                          : AppStrings.t(
                              AppStringKeys.privacyLoginQrAcceptFailed,
                            ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 15,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(child: _ScannerOverlay(accepting: _accepting)),
          // 必须用 Positioned 包裹：Stack 若存在非定位子项，会收缩到该子项
          // 尺寸（按钮行约 54pt），Positioned.fill 的相机预览会被压成顶部
          // 一条带，其余区域露出黑色背景（移动端/桌面端同现）。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  children: [
                    _CircleButton(
                      icon: HeroAppIcons.xmark,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                    const Spacer(),
                    _CircleButton(
                      icon: HeroAppIcons.camera,
                      onTap: _accepting ? null : _controller.switchCamera,
                    ),
                    const SizedBox(width: 12),
                    ValueListenableBuilder<MobileScannerState>(
                      valueListenable: _controller,
                      builder: (context, state, _) => _CircleButton(
                        icon: HeroAppIcons.flash,
                        active: state.torchState == TorchState.on,
                        onTap:
                            _accepting ||
                                state.torchState == TorchState.unavailable
                            ? null
                            : _controller.toggleTorch,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 28,
            right: 28,
            bottom: MediaQuery.of(context).padding.bottom + 34,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppStrings.t(AppStringKeys.privacyScanLoginQr),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  AppStrings.t(AppStringKeys.privacyScanLoginQrSubtitle),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xCCFFFFFF),
                    fontSize: 14,
                    height: 1.35,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ScannerOverlay extends StatelessWidget {
  const _ScannerOverlay({required this.accepting});

  final bool accepting;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = (constraints.maxWidth * 0.68).clamp(230.0, 320.0);
        // 不再全局压暗：相机画面全屏清晰可见（对齐官方扫描页），仅保留
        // 居中圆角扫描框与处理中指示。
        return Center(
          child: AnimatedContainer(
            duration: AppMotion.duration(
              context,
              const Duration(milliseconds: 180),
            ),
            width: side,
            height: side,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: accepting
                    ? context.colors.action
                    : const Color(0x99FFFFFF),
                width: 3,
              ),
            ),
            child: accepting
                ? Center(
                    child: SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator.adaptive(
                        strokeWidth: 2.8,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          context.colors.action,
                        ),
                      ),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  final AppIconData icon;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 160),
        ),
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: active ? context.colors.action : const Color(0x66000000),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        child: Center(
          child: AppIcon(
            icon,
            size: 22,
            color: active
                ? context.colors.onAction.withValues(
                    alpha: onTap == null ? 0.4 : 1,
                  )
                : Colors.white.withValues(alpha: onTap == null ? 0.4 : 1),
          ),
        ),
      ),
    );
  }
}
