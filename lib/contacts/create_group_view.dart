//
//  create_group_view.dart
//
//  发起群聊 Step 1: pick contacts, then advance to name/avatar final step.
//

import 'package:flutter/material.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';

import 'contact_picker_view.dart';
import 'create_group_final_view.dart';

class CreateGroupView extends StatelessWidget {
  const CreateGroupView({
    super.key,
    this.showBackButton = true,
    this.initiallySelected = const {},
  });

  final Set<int> initiallySelected;

  /// Hide when opened in desktop split detail (sidebar stays visible).
  final bool showBackButton;

  @override
  Widget build(BuildContext context) {
    return ContactPickerView(
      title: AppStrings.t(AppStringKeys.createGroupStartGroupChat),
      doneLabelWhenEmpty: AppStrings.t(AppStringKeys.createGroupNext),
      showBackButton: showBackButton,
      initiallySelected: initiallySelected,
      onDone: (selected) async {
        if (!context.mounted) return;
        await NavoRouter.pushPage<void>(
          context,
          CreateGroupFinalView(members: selected),
        );
      },
    );
  }
}
