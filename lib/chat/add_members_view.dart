//
//  add_members_view.dart
//
//  邀请成员: pick contacts and add them to an existing group via addChatMembers.
//  Reached from the member grid's 邀请 tile in Chat Info.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/toast.dart';
import '../contacts/contact_picker_view.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

class AddMembersView extends StatelessWidget {
  const AddMembersView({super.key, required this.chatId});
  final int chatId;

  Future<void> _add(BuildContext context, List<Contact> selected) async {
    try {
      await TdClient.shared.query({
        '@type': 'addChatMembers',
        'chat_id': chatId,
        'user_ids': selected.map((c) => c.id).toList(),
      });
      if (!context.mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (context.mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.addMembersInvitePermissionError),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ContactPickerView(
      title: AppStrings.t(AppStringKeys.addMembersInviteMembersTitle),
      onDone: (selected) => _add(context, selected),
    );
  }
}
