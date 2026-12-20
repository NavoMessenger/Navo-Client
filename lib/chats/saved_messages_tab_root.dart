//
//  saved_messages_tab_root.dart
//
//  Bottom-tab root that opens the Saved Messages chat.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../components/navo_feedback.dart';
import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/chat_view.dart';
import '../components/app_icons.dart';
import '../components/modern_ui.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/chat_wallpaper.dart';

class SavedMessagesTabRoot extends StatefulWidget {
  const SavedMessagesTabRoot({
    super.key,
    this.sidebarOnly = false,
    this.showBackButton = false,
    this.onBack,
  });

  /// The desktop shell owns the two columns. The sidebar copy is a passive
  /// label while the branch route itself owns the saved chat in the detail
  /// outlet; it must never navigate on behalf of the router.
  final bool sidebarOnly;
  final bool showBackButton;
  final VoidCallback? onBack;

  @override
  State<SavedMessagesTabRoot> createState() => _SavedMessagesTabRootState();
}

class _SavedMessagesTabRootState extends State<SavedMessagesTabRoot> {
  int? _chatId;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (!widget.sidebarOnly) unawaited(_resolve());
  }

  Future<void> _resolve() async {
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final userId = me.int64('id') ?? 0;
      final chat = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': userId,
        'force': false,
      });
      if (!mounted) return;
      setState(() {
        _chatId = chat.int64('id') ?? userId;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = AppStrings.t(AppStringKeys.savedMessagesTitle);
    if (widget.sidebarOnly) {
      return Scaffold(
        backgroundColor: opaqueSurfaceColor(context),
        body: ChatWallpaperLayer(
          child: Column(
            children: [
              NavHeader(title: title, automaticallyImplyBack: false),
              Expanded(
                child: EmptyState(title: title, icon: HeroAppIcons.thumbtack),
              ),
            ],
          ),
        ),
      );
    }
    if (_loading) {
      return _statusPage(
        context,
        title: title,
        child: const Center(child: NavoBusyIndicator()),
      );
    }
    final chatId = _chatId;
    if (chatId == null || _error != null) {
      return _statusPage(
        context,
        title: title,
        child: EmptyState(title: title, icon: HeroAppIcons.thumbtack),
      );
    }

    return ChatView(
      chatId: chatId,
      title: title,
      showBackButton: widget.showBackButton,
      onBack: widget.onBack,
      showHeaderDivider: false,
    );
  }

  Widget _statusPage(
    BuildContext context, {
    required String title,
    required Widget child,
  }) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            if (widget.showBackButton)
              NavHeader(title: title, onBack: widget.onBack),
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}
