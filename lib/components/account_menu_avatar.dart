//
//  account_menu_avatar.dart
//
//  Header avatar that opens the account drawer. Shows an unread bubble when
//  other (inactive) accounts have unmuted unread.
//

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/account_store.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'desktop.dart';
import 'drawer_controller.dart' as dc;
import 'photo_avatar.dart';
import 'ui_components.dart';

class AccountMenuAvatar extends StatelessWidget {
  const AccountMenuAvatar({
    super.key,
    required this.title,
    this.photo,
    this.size = 28,
  });

  final String title;
  final TdFileRef? photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final mode = context.watch<ThemeController>().unreadBadgeMode;
    final otherUnread = context.select<AccountStore, int>(
      (accounts) => accounts.otherAccountsUnread(mode),
    );

    return DesktopClickable(
      onTap: () => context.read<dc.DrawerController>().open(),
      tooltip: title,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              PhotoAvatar(title: title, photo: photo, size: size),
              if (otherUnread > 0)
                Positioned(
                  right: -6,
                  top: -6,
                  child: UnreadBadge(count: otherUnread),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
