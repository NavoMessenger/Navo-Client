//
//  unread_badge_model.dart
//
//  Shared unmuted unread totals for the active account's main chat list.
//  Tab bar, desktop tray, and app-icon badge all read from this model.
//

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/td_client.dart';
import '../theme/theme_controller.dart';

/// Global unread badge source for the active account.
class UnreadBadgeModel extends ChangeNotifier {
  UnreadBadgeModel();

  int _chatCount = 0;
  int _messageCount = 0;
  bool _started = false;
  StreamSubscription? _cacheSub;
  int _trackedSlot = -1;

  int get chatCount => _chatCount;
  int get messageCount => _messageCount;

  int countFor(UnreadBadgeMode mode) => switch (mode) {
    UnreadBadgeMode.messages => _messageCount,
    UnreadBadgeMode.chats => _chatCount,
  };

  void start() {
    if (_started) return;
    _started = true;
    _syncFromCache();
    _cacheSub = TdClient.shared.onUnreadCacheChanged.listen((_) {
      _syncFromCache();
    });
  }

  void _syncFromCache() {
    final slot = TdClient.shared.activeSlot;
    final counts = TdClient.shared.unreadCountsForSlot(slot);
    final changed =
        slot != _trackedSlot ||
        counts.chatCount != _chatCount ||
        counts.messageCount != _messageCount;
    _trackedSlot = slot;
    _chatCount = counts.chatCount;
    _messageCount = counts.messageCount;
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _cacheSub?.cancel();
    super.dispose();
  }
}
