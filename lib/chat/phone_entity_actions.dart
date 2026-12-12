//
//  phone_entity_actions.dart
//
//  HUD menu when tapping a textEntityTypePhoneNumber span, styled after the
//  long-press message action menu. The menu appears right next to the tapped
//  number (anchored to its right side), with call / copy actions.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/adaptive_anchored_surface.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/toast.dart';
import '../theme/app_theme.dart';
import 'link_handler.dart';

Future<void> showPhoneNumberActions(
  BuildContext context,
  String phoneText, {
  Offset? anchor,
}) async {
  final digits = phoneText.replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.isEmpty || !context.mounted) return;
  final telUri = 'tel:$digits';

  Future<void> runCall() async {
    await openLink(context, telUri);
  }

  Future<void> runCopy() async {
    await Clipboard.setData(ClipboardData(text: digits));
    if (context.mounted) {
      showToast(context, AppStringKeys.topicPostContentCopied);
    }
  }

  final overlay = Overlay.of(context);
  final overlayBox = overlay.context.findRenderObject() as RenderBox?;
  final localAnchor =
      anchor != null && overlayBox != null && overlayBox.attached
      ? overlayBox.globalToLocal(anchor)
      : null;
  final result = Completer<String?>();
  late final OverlayEntry entry;
  var removed = false;

  void dismiss([String? action]) {
    if (!removed) {
      removed = true;
      entry.remove();
    }
    if (!result.isCompleted) result.complete(action);
  }

  entry = OverlayEntry(
    builder: (ctx) {
      final size = overlayBox?.size ?? MediaQuery.sizeOf(ctx);
      final media = MediaQuery.of(ctx);
      final geometry = localAnchor == null
          ? null
          : AnchoredSurfaceGeometry.resolve(
              viewport: Offset.zero & size,
              anchor: Rect.fromLTWH(localAnchor.dx + 6, localAnchor.dy, 1, 1),
              desiredSize: const Size(
                _PhoneHudMenu.menuWidth,
                _PhoneHudMenu.menuHeight,
              ),
              safeInsets: media.padding,
              preferredDirection: AnchoredVerticalDirection.below,
              gap: 0,
            );
      return EscDismissible(
        onEscape: dismiss,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: dismiss,
                child: ColoredBox(color: Colors.black.withValues(alpha: 0.20)),
              ),
            ),
            if (geometry != null)
              Positioned.fromRect(
                rect: geometry.rect,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topLeft,
                  child: _PhoneHudMenu(
                    onCall: () => dismiss('call'),
                    onCopy: () => dismiss('copy'),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  overlay.insert(entry);
  final action = await result.future;
  if (!removed) {
    removed = true;
    entry.remove();
  }
  if (!context.mounted || action == null) return;
  switch (action) {
    case 'call':
      await runCall();
    case 'copy':
      await runCopy();
  }
}

class _PhoneHudMenu extends StatelessWidget {
  const _PhoneHudMenu({required this.onCall, required this.onCopy});

  final VoidCallback onCall;
  final VoidCallback onCopy;

  static const double _itemSize = 58;
  static const double menuWidth = _itemSize * 2 + 20;
  static const double menuHeight = 24 + _itemSize;

  @override
  Widget build(BuildContext context) {
    return glassSurface(
      semantic: GlassSemantic.overlay,
      showShadow: true,
      borderRadius: BorderRadius.circular(AppRadius.sheet),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _tile(
            context,
            HeroAppIcons.phone,
            AppStrings.t(AppStringKeys.peerProfileActionCall),
            onCall,
          ),
          _tile(
            context,
            HeroAppIcons.copy,
            AppStrings.t(AppStringKeys.messageActionCopy),
            onCopy,
          ),
        ],
      ),
    );
  }

  Widget _tile(
    BuildContext context,
    AppIconData glyph,
    String label,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    final ink = c.textPrimary;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: _itemSize,
        height: _itemSize,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(glyph, size: 22, color: ink),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppTextStyle.tiny(ink).copyWith(height: 1.1),
            ),
          ],
        ),
      ),
    );
  }
}
