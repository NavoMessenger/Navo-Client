import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../tdlib/td_models.dart';

/// View-only UI state for [ChatView].
///
/// Message data remains in [ChatViewModel] and selection remains in
/// [ChatSelectionController]. This controller owns chrome/transient state so
/// the large [ChatView.build] does not have to call [State.setState] for every
/// banner, highlight, reaction, or drag change.
class ChatViewUiController extends ChangeNotifier {
  final jumpRevision = ValueNotifier<int>(0);
  final dragRevision = ValueNotifier<int>(0);
  final highlightRevision = ValueNotifier<int>(0);
  bool _showJumpDown = false;
  bool _skeletonVisible = false;
  int? _highlightMessageId;
  bool _reactionExpanded = false;
  String _reactionTab = 'standard';
  bool _draggingDesktopFiles = false;
  ChatMessage? _actionTarget;
  Rect? _actionRect;
  bool _bannerDismissed = false;
  bool _briefingBannerDismissed = false;
  bool _ownerBannerDismissed = false;

  bool get showJumpDown => _showJumpDown;
  bool get skeletonVisible => _skeletonVisible;
  int? get highlightMessageId => _highlightMessageId;
  bool get reactionExpanded => _reactionExpanded;
  String get reactionTab => _reactionTab;
  bool get draggingDesktopFiles => _draggingDesktopFiles;
  ChatMessage? get actionTarget => _actionTarget;
  Rect? get actionRect => _actionRect;
  bool get bannerDismissed => _bannerDismissed;
  bool get briefingBannerDismissed => _briefingBannerDismissed;
  bool get ownerBannerDismissed => _ownerBannerDismissed;

  // Rebuild the chat shell only when switching into/out of a private
  // preview or when its join action changes, not for every message.
  (bool, bool, bool)? _preview;
  bool get showingJoinPreview => _preview != null;

  void updateJoinPreview({
    required bool visible,
    required bool joining,
    required bool requested,
    required bool approval,
  }) {
    final next = visible ? (joining, requested, approval) : null;
    if (_preview == next) return;
    _preview = next;
    notifyListeners();
  }

  void setShowJumpDown(bool value) {
    if (_showJumpDown == value) return;
    _showJumpDown = value;
    jumpRevision.value++;
  }

  void setSkeletonVisible(bool value) {
    if (_skeletonVisible == value) return;
    _skeletonVisible = value;
    notifyListeners();
  }

  void setHighlightMessageId(int? value) {
    if (_highlightMessageId == value) return;
    _highlightMessageId = value;
    highlightRevision.value++;
  }

  void setReactionExpanded(bool value) {
    if (_reactionExpanded == value) return;
    _reactionExpanded = value;
    notifyListeners();
  }

  void setReactionTab(String value) {
    if (_reactionTab == value) return;
    _reactionTab = value;
    notifyListeners();
  }

  void setDraggingDesktopFiles(bool value) {
    if (_draggingDesktopFiles == value) return;
    _draggingDesktopFiles = value;
    dragRevision.value++;
  }

  void setActionTarget(ChatMessage? message, {Rect? rect}) {
    if (_actionTarget == message && _actionRect == rect) return;
    _actionTarget = message;
    _actionRect = rect;
    notifyListeners();
  }

  void setBannerDismissed(bool value) {
    if (_bannerDismissed == value) return;
    _bannerDismissed = value;
    notifyListeners();
  }

  void setBriefingBannerDismissed(bool value) {
    if (_briefingBannerDismissed == value) return;
    _briefingBannerDismissed = value;
    notifyListeners();
  }

  void setOwnerBannerDismissed(bool value) {
    if (_ownerBannerDismissed == value) return;
    _ownerBannerDismissed = value;
    notifyListeners();
  }
  @override
  void dispose() {
    jumpRevision.dispose();
    dragRevision.dispose();
    highlightRevision.dispose();
    super.dispose();
  }
}
