import 'package:flutter/foundation.dart';

/// Async-loaded profile fields and action flags for [ProfileDetailView].
///
/// The view previously kept all of these in [State.setState], so every TDLib
/// update rebuilt the whole profile page. Moving them here lets each section
/// subscribe with a narrow [ListenableBuilder]/[Selector].
class ProfileDetailController extends ChangeNotifier {
  String name = '';
  String phone = '';
  String bio = '';
  bool isOnline = false;
  bool isPremium = false;
  int emojiStatusId = 0;
  String emojiStatusGiftName = '';
  bool emojiStatusIsCollectible = false;
  int emojiStatusSymbolId = 0;
  int profileBackgroundEmojiId = 0;
  int profileAccentColorId = -1;
  bool canGetRevenueStatistics = false;
  bool isBotOwner = false;
  bool isVerified = false;
  bool isScam = false;
  bool isFake = false;
  int brandEmojiId = 0;
  String verificationName = '';
  bool hasBotVerification = false;
  String statusText = '';
  String birthday = '';
  String location = '';
  int personalChatId = 0;
  String personalChannelTitle = '';
  bool isMe = false;
  bool isContact = true;
  bool isBot = false;
  bool hasMainWebApp = false;
  bool canJoinGroups = false;
  int giftCount = 0;
  int groupsInCommonCount = 0;
  bool tabsReady = false;
  int botActiveUserCount = 0;
  bool canBeCalled = false;
  bool supportsVideoCalls = false;
  bool isBlocked = false;
  bool isDeleted = false;
  bool isRestricted = false;
  bool isMuted = false;
  bool isPinned = false;
  bool serverPinned = false;
  bool loading = true;
  String firstName = '';
  String lastName = '';
  String rawPhone = '';
  int chatId = 0;

  int _batchDepth = 0;
  bool _batchChanged = false;

  void batch(VoidCallback action) {
    _batchDepth++;
    try {
      action();
    } finally {
      _batchDepth--;
      if (_batchDepth == 0 && _batchChanged) {
        _batchChanged = false;
        super.notifyListeners();
      }
    }
  }

  @override
  void notifyListeners() {
    if (_batchDepth > 0) {
      _batchChanged = true;
      return;
    }
    super.notifyListeners();
  }

  /// Applies [mutate] and emits a single notification when it changes fields.
  void update(void Function(ProfileDetailController it) mutate) {
    mutate(this);
    notifyListeners();
  }

  void replace(ProfileDetailController next) {
    name = next.name;
    phone = next.phone;
    bio = next.bio;
    isOnline = next.isOnline;
    isPremium = next.isPremium;
    emojiStatusId = next.emojiStatusId;
    emojiStatusGiftName = next.emojiStatusGiftName;
    emojiStatusIsCollectible = next.emojiStatusIsCollectible;
    emojiStatusSymbolId = next.emojiStatusSymbolId;
    profileBackgroundEmojiId = next.profileBackgroundEmojiId;
    profileAccentColorId = next.profileAccentColorId;
    canGetRevenueStatistics = next.canGetRevenueStatistics;
    isBotOwner = next.isBotOwner;
    isVerified = next.isVerified;
    isScam = next.isScam;
    isFake = next.isFake;
    brandEmojiId = next.brandEmojiId;
    verificationName = next.verificationName;
    hasBotVerification = next.hasBotVerification;
    statusText = next.statusText;
    birthday = next.birthday;
    location = next.location;
    personalChatId = next.personalChatId;
    personalChannelTitle = next.personalChannelTitle;
    isMe = next.isMe;
    isContact = next.isContact;
    isBot = next.isBot;
    hasMainWebApp = next.hasMainWebApp;
    canJoinGroups = next.canJoinGroups;
    giftCount = next.giftCount;
    groupsInCommonCount = next.groupsInCommonCount;
    tabsReady = next.tabsReady;
    botActiveUserCount = next.botActiveUserCount;
    canBeCalled = next.canBeCalled;
    supportsVideoCalls = next.supportsVideoCalls;
    isBlocked = next.isBlocked;
    isDeleted = next.isDeleted;
    isRestricted = next.isRestricted;
    isMuted = next.isMuted;
    isPinned = next.isPinned;
    serverPinned = next.serverPinned;
    loading = next.loading;
    firstName = next.firstName;
    lastName = next.lastName;
    rawPhone = next.rawPhone;
    chatId = next.chatId;
    notifyListeners();
  }
}
