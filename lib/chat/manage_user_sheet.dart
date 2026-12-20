//
//  manage_user_sheet.dart
//
//  Official-style “Manage User” sheet for blocking a stranger DM peer.
//

import 'package:flutter/material.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../theme/app_theme.dart';

class ManageUserResult {
  const ManageUserResult({required this.reportSpam, required this.deleteChat});

  final bool reportSpam;
  final bool deleteChat;
}

Future<ManageUserResult?> showManageUserSheet(
  BuildContext context, {
  required String peerName,
}) {
  return showGlassSheet<ManageUserResult>(
    context: context,
    builder: (ctx) => _ManageUserSheet(peerName: peerName),
  );
}

class _ManageUserSheet extends StatefulWidget {
  const _ManageUserSheet({required this.peerName});

  final String peerName;

  @override
  State<_ManageUserSheet> createState() => _ManageUserSheetState();
}

class _ManageUserSheetState extends State<_ManageUserSheet> {
  bool _reportSpam = true;
  bool _deleteChat = true;

  String get _name => widget.peerName.trim();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bottom = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, 12 + bottom),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 40,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _CloseButton(
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  Text(
                    AppStringKeys.manageUserTitle.l10n(context),
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _Card(
              color: surfaceFill(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    AppStrings.t(AppStringKeys.manageUserBlockPrompt, {
                      'name': _name,
                    }),
                    style: AppTextStyle.bodyLarge(
                      c.textPrimary,
                    ).copyWith(height: 1.35),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _Card(
              color: surfaceFill(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _OptionRow(
                    label: AppStringKeys.manageUserReportSpam.l10n(context),
                    selected: _reportSpam,
                    onTap: () => setState(() => _reportSpam = !_reportSpam),
                  ),
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 16,
                    color: c.divider.withValues(alpha: 0.7),
                  ),
                  _OptionRow(
                    label: AppStringKeys.manageUserDeleteChat.l10n(context),
                    selected: _deleteChat,
                    onTap: () => setState(() => _deleteChat = !_deleteChat),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: NavoGlassButton(
                prominent: true,
                onPressed: () {
                  Navigator.of(context).pop(
                    ManageUserResult(
                      reportSpam: _reportSpam,
                      deleteChat: _deleteChat,
                    ),
                  );
                },
                child: Text(
                  AppStrings.t(AppStringKeys.manageUserBlockAction, {
                    'name': _name,
                  }),
                  style: const TextStyle(
                    fontSize: AppTextSize.title,
                    fontWeight: AppTextWeight.semibold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return NavoGlassIconButton(
      size: 30,
      icon: const Icon(NavoGlyph.xmark, size: 18),
      semanticLabel: MaterialLocalizations.of(context).closeButtonTooltip,
      onPressed: onTap,
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(AppRadius.card),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: DesktopRowStyle.borderRadius,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: AppTextStyle.bodyLarge(c.textPrimary)),
            ),
            AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 140),
              ),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? context.colors.action : Colors.transparent,
                border: selected
                    ? null
                    : Border.all(color: c.divider, width: 1.5),
              ),
              child: selected
                  ? Icon(
                      NavoGlyph.check,
                      size: 16,
                      color: context.colors.onAction,
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
