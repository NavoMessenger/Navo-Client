import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../auth/account_store.dart';
import '../chat/chat_state_store.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/conversation_appearance.dart';
import '../theme/theme_controller.dart';
import 'navo_router.dart';

/// Resolves the selected conversation at the window's single backdrop layer.
/// The chat pane and sidebar then sample the same wallpaper at their positions.
class WindowChatWallpaper extends StatefulWidget {
  const WindowChatWallpaper({
    super.key,
    required this.accountSlot,
    required this.navigation,
    required this.split,
  });

  final int accountSlot;
  final ValueListenable<VisibleNavigationSnapshot> navigation;
  final bool split;

  @override
  State<WindowChatWallpaper> createState() => _WindowChatWallpaperState();
}

class _WindowChatWallpaperState extends State<WindowChatWallpaper> {
  StreamSubscription<ChatStateChange>? _chatChanges;
  StreamSubscription<TdScopedUpdate>? _themeChanges;
  int? _chatId;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant WindowChatWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.split == widget.split &&
        oldWidget.accountSlot == widget.accountSlot &&
        identical(oldWidget.navigation, widget.navigation)) {
      return;
    }
    _unsubscribe(oldWidget.navigation);
    _subscribe();
  }

  void _subscribe() {
    _chatId = widget.split ? widget.navigation.value.chatId : null;
    if (!widget.split) return;
    widget.navigation.addListener(_onNavigation);
    _chatChanges = ChatStateStore.shared.changes.listen((change) {
      if (change.key.accountSlot == widget.accountSlot &&
          change.key.chatId == _chatId &&
          (change.fields.contains('theme') ||
              change.fields.contains('background'))) {
        _refresh();
      }
    });
    _themeChanges = TdClient.shared
        .subscribeAll(types: const {'updateEmojiChatThemes'})
        .listen((update) {
          if (_chatId != null && update.slot == widget.accountSlot) {
            _refresh();
          }
        });
  }

  void _unsubscribe(ValueListenable<VisibleNavigationSnapshot> navigation) {
    navigation.removeListener(_onNavigation);
    unawaited(_chatChanges?.cancel());
    unawaited(_themeChanges?.cancel());
    _chatChanges = null;
    _themeChanges = null;
  }

  void _onNavigation() {
    final id = widget.navigation.value.chatId;
    if (id == _chatId) return;
    _chatId = id;
    _refresh();
  }

  void _refresh() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    // Chat state may be seeded synchronously while the Navigator is building.
    scheduleMicrotask(() {
      _refreshScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _unsubscribe(widget.navigation);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = context.select<AppLockController?, bool>(
      (lock) => lock != null && (lock.locked || lock.decoyMode),
    );
    final chatId = hidden ? null : _chatId;
    final slot = widget.accountSlot;
    final accountId = context.select<AccountStore?, int?>(
      (accounts) =>
          accounts?.activeSlot == slot ? accounts?.activeSummary?.userId : null,
    );
    final local = context
        .select<ThemeController, ({String path, bool blur, bool isMoving})?>(
          (theme) => accountId == null || chatId == null
              ? null
              : theme.conversationWallpaper(accountId, chatId),
        );
    final client = TdClient.shared;
    final clientId = client.clientId(slot);
    final raw = chatId == null
        ? null
        : ChatStateStore.shared.state(chatId, accountSlot: slot)?.raw ??
              (clientId == null
                  ? null
                  : client.cachedRead({
                      '@type': 'getChat',
                      'chat_id': chatId,
                    }, clientId: clientId));
    final appearance = ConversationAppearance(
      theme: raw?.obj('theme'),
      background: raw?.obj('background'),
    );
    final catalog = raw == null || clientId == null
        ? const <Map<String, dynamic>>[]
        : client
                  .latestUpdate('updateEmojiChatThemes', clientId: clientId)
                  ?.objects('chat_themes') ??
              const [];
    return ChatWallpaperLayer(
      forceBackdrop: true,
      conversationWallpaper: local,
      serverWallpaper: appearance.effectiveBackground(
        catalog,
        Theme.of(context).brightness,
      ),
      darkThemeDimming:
          appearance.background?.integer('dark_theme_dimming') ?? 0,
    );
  }
}
