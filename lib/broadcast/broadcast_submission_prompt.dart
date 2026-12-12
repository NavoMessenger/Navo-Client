import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/navo_router.dart';
import '../components/confirm_dialog.dart';
import '../l10n/app_localizations.dart';
import '../plus/plus_entitlement_store.dart';
import '../plus/plus_view.dart';

enum BroadcastSubmitIntent { start, retry }

enum BroadcastPromptChoice { send, plus, cancel }

/// An invitation, never an execution entitlement. No code path sends messages
/// when returning from the subscription page or dismissing the dialog.
class BroadcastSubmissionPrompt {
  BroadcastSubmissionPrompt({
    bool Function()? subscribed,
    this.choose,
    this.openPlus,
  }) : subscribed = subscribed ?? (() => PlusEntitlementStore.shared.active);
  final bool Function() subscribed;
  final Future<BroadcastPromptChoice?> Function(
    BuildContext,
    BroadcastSubmitIntent,
  )?
  choose;
  final Future<void> Function(BuildContext)? openPlus;
  bool _open = false;
  Future<bool> confirm(
    BuildContext context,
    BroadcastSubmitIntent intent,
  ) async {
    if (_open) return false;
    if (subscribed()) return true;
    _open = true;
    try {
      final result =
          await (choose?.call(context, intent) ??
              showGlassDialog<BroadcastPromptChoice>(
                context: context,
                dismissible: true,
                title: AppStrings.t('broadcastSupportTitle'),
                message: AppStrings.t('broadcastSupportMessage'),
                actions: (c) => [
                  glass.GlassDialogAction(
                    label: AppStrings.t('broadcastLearnPlus'),
                    onPressed: () =>
                        Navigator.pop(c, BroadcastPromptChoice.plus),
                  ),
                  glass.GlassDialogAction(
                    label: AppStrings.t('broadcastContinueFree'),
                    isPrimary: true,
                    onPressed: () =>
                        Navigator.pop(c, BroadcastPromptChoice.send),
                  ),
                  glass.GlassDialogAction(
                    label: AppStrings.t('broadcastCancel'),
                    onPressed: () =>
                        Navigator.pop(c, BroadcastPromptChoice.cancel),
                  ),
                ],
              ));
      if (!context.mounted) return false;
      if (result == BroadcastPromptChoice.plus) {
        if (openPlus != null) {
          await openPlus!(context);
        } else {
          await NavoRouter.pushPage<void>(context, const PlusView());
        }
        return false;
      }
      return result == BroadcastPromptChoice.send;
    } finally {
      _open = false;
    }
  }
}
