import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'country_names.dart';
import 'messages/de.dart';
import 'messages/en.dart';
import 'messages/es.dart';
import 'messages/fr.dart';
import 'messages/ja.dart';
import 'messages/ko.dart';
import 'messages/zh_hans.dart';
import 'messages/zh_hant.dart';

class AppLocalizations {
  const AppLocalizations(this.locale);

  final Locale locale;

  static const fallbackLocale = Locale('en');
  static const supportedLocales = [
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale('ja'),
    Locale('ko'),
    Locale('en'),
    Locale('fr'),
    Locale('es'),
    Locale('de'),
  ];

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static bool isSupportedLocale(Locale locale) =>
      supportedLocales.any((supported) {
        if (supported.languageCode != locale.languageCode) return false;
        if (supported.scriptCode == null) return true;
        return supported.scriptCode == locale.scriptCode ||
            (supported.scriptCode == 'Hans' &&
                locale.languageCode == 'zh' &&
                locale.scriptCode == null);
      });

  static Locale resolve(Locale locale) {
    if (locale.languageCode == 'zh') {
      final isTraditional =
          locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO';
      return isTraditional
          ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
          : const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
    }
    return supportedLocales.firstWhere(
      (supported) => supported.languageCode == locale.languageCode,
      orElse: () => fallbackLocale,
    );
  }

  static Locale? localeFromTag(String? tag) {
    final normalized = tag?.trim().replaceAll('_', '-');
    if (normalized == null || normalized.isEmpty || normalized == 'system') {
      return null;
    }
    final parts = normalized
        .split('-')
        .where((part) => part.trim().isNotEmpty)
        .toList();
    if (parts.isEmpty) return null;

    final language = parts.first.toLowerCase();
    String? script;
    String? country;
    for (final part in parts.skip(1)) {
      if (part.length == 4 && script == null) {
        script =
            part.substring(0, 1).toUpperCase() +
            part.substring(1).toLowerCase();
      } else if ((part.length == 2 || part.length == 3) && country == null) {
        country = part.toUpperCase();
      }
    }

    return Locale.fromSubtags(
      languageCode: language,
      scriptCode: script,
      countryCode: country,
    );
  }

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations) ??
      const AppLocalizations(fallbackLocale);

  static String localeKeyFor(Locale locale) {
    if (locale.languageCode == 'zh') {
      return locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK' ||
              locale.countryCode == 'MO'
          ? 'zhHant'
          : 'zhHans';
    }
    return locale.languageCode;
  }

  String get _key => localeKeyFor(locale);

  String t(String key, [Map<String, Object?> placeholders = const {}]) =>
      AppStrings.tForLocale(_key, key, placeholders);

  String format(String key, String value) =>
      t(key, {'value1': value, 'value': value});
}

extension LocalizedString on String {
  String l10n(BuildContext context) => AppLocalizations.of(context).t(this);
}

extension AppLocalizationsContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

abstract final class AppStringKeys {
  static const loginStoreRequired = 'loginStoreRequired';
  static const loginStoreDuration = 'loginStoreDuration';
  static const giveawayRefunded = 'giveawayRefunded';
  static const giveawayStars = 'giveawayStars';
  static const giveawayPool = 'giveawayPool';
  static const giveawayMonths = 'giveawayMonths';
  static const giveawayPrizes = 'giveawayPrizes';
  static const giveawayWinners = 'giveawayWinners';
  static const giveawayUnallocated = 'giveawayUnallocated';
  static const giveawayHost = 'giveawayHost';
  static const giveawayJoinHost = 'giveawayJoinHost';
  static const giveawayAllMembers = 'giveawayAllMembers';
  static const giveawayAllRegions = 'giveawayAllRegions';
  static const giveawayNewMembers = 'giveawayNewMembers';
  static const giveawayRegions = 'giveawayRegions';
  static const giveawayPublic = 'giveawayPublic';
  static const giveawayPrivate = 'giveawayPrivate';
  static const giveawayDraw = 'giveawayDraw';
  static const giveawayExtraPrize = 'giveawayExtraPrize';
  static const giveawaySeePost = 'giveawaySeePost';
  static const giveawayChangedAccount = 'giveawayChangedAccount';
  static const giveawayNoAccess = 'giveawayNoAccess';
  static const giveawayMissingPost = 'giveawayMissingPost';
  static const giveawayRetry = 'giveawayRetry';
  static const giveawayDrawn = 'giveawayDrawn';
  static const giveawaySelected = 'giveawaySelected';
  static const giveawayCheckCode = 'giveawayCheckCode';
  static const giveawayJoinFailed = 'giveawayJoinFailed';
  static const giveawayJoined = 'giveawayJoined';
  static const giveawayRequested = 'giveawayRequested';
  static const giveawayNotJoined = 'giveawayNotJoined';
  static const giveawayOpenChat = 'giveawayOpenChat';
  static const giveawayRequestJoin = 'giveawayRequestJoin';
  static const giveawayUnavailableList = 'giveawayUnavailableList';
  static const giveawayPartialList = 'giveawayPartialList';
  static const giveawayCredit = 'giveawayCredit';
  static const giveawayTransactionError = 'giveawayTransactionError';
  static const giveawayMissingCredit = 'giveawayMissingCredit';
  static const giveawayTransactions = 'giveawayTransactions';
  static const giveawayOlder = 'giveawayOlder';
  static const giveawayRefresh = 'giveawayRefresh';
  static const giveawayOriginal = 'giveawayOriginal';
  static const giveawayWonStars = 'giveawayWonStars';
  static const giveawayWon = 'giveawayWon';
  static const giveawayNoneSelected = 'giveawayNoneSelected';
  static const giveawayLost = 'giveawayLost';
  static const giveawaySelecting = 'giveawaySelecting';
  static const giveawayEligible = 'giveawayEligible';
  static const giveawayParticipating = 'giveawayParticipating';
  static const giveawayEarly = 'giveawayEarly';
  static const giveawayAdminExcluded = 'giveawayAdminExcluded';
  static const giveawayWrongRegion = 'giveawayWrongRegion';
  static const giveawayUnknown = 'giveawayUnknown';
  static const giveawayRights = 'giveawayRights';
  static const giveawayInvalid = 'giveawayInvalid';
  static const giveawayOfferChanged = 'giveawayOfferChanged';
  static const giveawayVerifyError = 'giveawayVerifyError';
  static const giveawayRemoved = 'giveawayRemoved';
  static const giveawayVerifyPayment = 'giveawayVerifyPayment';
  static const giveawayPending = 'giveawayPending';
  static const giveawayVerifying = 'giveawayVerifying';
  static const giveawayNoRetry = 'giveawayNoRetry';
  static const giveawayPaid = 'giveawayPaid';
  static const giveawayPublished = 'giveawayPublished';
  static const giveawayCanceled = 'giveawayCanceled';
  static const giveawayFailed = 'giveawayFailed';
  static const giveawayPrepaid = 'giveawayPrepaid';
  static const giveawayDue = 'giveawayDue';
  static const giveawayAlsoJoin = 'giveawayAlsoJoin';
  static const giveawayPreview = 'giveawayPreview';
  static const giveawayLaunch = 'giveawayLaunch';
  static const giveawayContinue = 'giveawayContinue';
  static const giveawayContinueCheck = 'giveawayContinueCheck';
  static const giveawayVerify = 'giveawayVerify';
  static const giveawayLoadError = 'giveawayLoadError';
  static const giveawayHistory = 'giveawayHistory';
  static const giveawayPastOrders = 'giveawayPastOrders';
  static const giveawayChannelBlocked = 'giveawayChannelBlocked';
  static const giveawayPurchaseBlocked = 'giveawayPurchaseBlocked';
  static const giveawayStarsBlocked = 'giveawayStarsBlocked';
  static const giveawayPartialCatalog = 'giveawayPartialCatalog';
  static const giveawayPrepaidList = 'giveawayPrepaidList';
  static const giveawayNoOffers = 'giveawayNoOffers';
  static const giveawayLocalDraw = 'giveawayLocalDraw';
  static const giveawayMoreChats = 'giveawayMoreChats';
  static const giveawayAllowedRegions = 'giveawayAllowedRegions';
  static const giveawayOptionalPrize = 'giveawayOptionalPrize';
  static const giveawayReturned = 'giveawayReturned';
  static const giveawayReceived = 'giveawayReceived';
  static const giveawayStarted = 'giveawayStarted';
  static const giveawayEnded = 'giveawayEnded';
  static const giveawayTitle = 'giveawayTitle';
  static const giveawayResults = 'giveawayResults';
  static const giveawayCheck = 'giveawayCheck';
  static const giveawayDetails = 'giveawayDetails';
  static const giveawayEach = 'giveawayEach';
  static const giveawaySingle = 'giveawaySingle';
  static const giveawaySingleWinner = 'giveawaySingleWinner';
  static const boostGroupLinkHint = 'boostGroupLinkHint';
  static const boostGroupPerksTitle = 'boostGroupPerksTitle';
  static const invoiceReviewTransactions = 'invoiceReviewTransactions';
  static const invoiceSeparateOrder = 'invoiceSeparateOrder';
  static const botInviteRequired = 'botInviteRequired';
  static const botGrantedRights = 'botGrantedRights';
  static const botNewRights = 'botNewRights';
  static const botAuthorizeShare = 'botAuthorizeShare';
  static const botInviteShare = 'botInviteShare';
  static const botShareLimit = 'botShareLimit';
  static const boostFreeMedia = 'boostFreeMedia';
  static const boostNeedEmojiSet = 'boostNeedEmojiSet';
  static const boostDirectGift = 'boostDirectGift';
  static const boostGiftSelect = 'boostGiftSelect';
  static const storyPostAs = 'storyPostAs';
  static const storyMyProfile = 'storyMyProfile';
  static const storyNoPostChats = 'storyNoPostChats';
  static const navoVideoExport = 'navoVideoExport';
  static const navoVideoNote = 'navoVideoNote';
  static const navoVideoFirstMinute = 'navoVideoFirstMinute';
  static const navoLocationSaveFailure = 'navoLocationSaveFailure';
  static const navoEnable = 'navoEnable';
  static const navoDisable = 'navoDisable';
  static const navoStoryKeep = 'navoStoryKeep';
  static const navoStoryHide = 'navoStoryHide';
  static const navoStoryProtect = 'navoStoryProtect';
  static const navoStoryCover = 'navoStoryCover';
  static const navoStoryDelete = 'navoStoryDelete';
  static const navoStoryPrivacyChange = 'navoStoryPrivacyChange';
  static const navoBidRecipient = 'navoBidRecipient';
  static const navoBidMe = 'navoBidMe';
  static const navoAuctionWins = 'navoAuctionWins';
  static const navoCodeChecking = 'navoCodeChecking';
  static const navoCodeUnknown = 'navoCodeUnknown';
  static const navoCodeUnclaimed = 'navoCodeUnclaimed';
  static const navoCodeGiveaway = 'navoCodeGiveaway';
  static const navoCodeAgain = 'navoCodeAgain';
  static const navoBotPossibleFields = 'navoBotPossibleFields';
  static const navoShareUnknown = 'navoShareUnknown';
  static const navoBidPrivacy = 'navoBidPrivacy';
  static const navoBidPublic = 'navoBidPublic';
  static const navoShareBot = 'navoShareBot';
  static const navoShareBotInfo = 'navoShareBotInfo';
  static const navoLiveLocation = 'navoLiveLocation';
  static const navoLocationEnded = 'navoLocationEnded';
  static const navoQuizAnswer = 'navoQuizAnswer';
  static const navoTonTransfer = 'navoTonTransfer';
  static const navoPasskeys = 'navoPasskeys';
  static const navoRemovePasskey = 'navoRemovePasskey';
  static const navoNoPasskeys = 'navoNoPasskeys';
  static const navoBoostReview = 'navoBoostReview';
  static const navoStyleAdd = 'navoStyleAdd';
  static const navoBotCreate = 'navoBotCreate';
  static const navoBotManager = 'navoBotManager';
  static const navoAffiliateJoin = 'navoAffiliateJoin';
  static const navoAffiliateRate = 'navoAffiliateRate';
  static const navoAttachBot = 'navoAttachBot';
  static const navoAttachConsent = 'navoAttachConsent';
  static const navoMonths = 'navoMonths';
  static const navoCreateGiveaway = 'navoCreateGiveaway';
  static const navoStoreUnavailable = 'navoStoreUnavailable';
  static const oneTimeNote = 'oneTimeNote';
  static const oneTimeConfirm = 'oneTimeConfirm';
  static const navoNewStory = 'navoNewStory';
  static const navoStorySent = 'navoStorySent';
  static const navoStoryPending = 'navoStoryPending';
  static const navoCallHistory = 'navoCallHistory';
  static const navoInstantView = 'navoInstantView';
  static const navoGiftAuction = 'navoGiftAuction';
  static const navoBid = 'navoBid';
  static const navoBidMinimum = 'navoBidMinimum';
  static const navoBidConfirm = 'navoBidConfirm';
  static const navoBidPending = 'navoBidPending';
  static const listAllowAdd = 'listAllowAdd';
  static const listAllowMark = 'listAllowMark';
  static const privateReadTime = 'privateReadTime';
  static const privateReadHidden = 'privateReadHidden';
  static const privateReadOwnHidden = 'privateReadOwnHidden';
  static const privateReadOld = 'privateReadOld';
  static const privateReadNotYet = 'privateReadNotYet';
  static const shareReadTime = 'shareReadTime';
  static const shareReadTimeNote = 'shareReadTimeNote';
  static const boostToSend = 'boostToSend';
  static const boostToUnlock = 'boostToUnlock';
  static const boostLeftToSend = 'boostLeftToSend';
  static const invoicePaid = 'invoicePaid';
  static const invoicePending = 'invoicePending';
  static const invoiceFailed = 'invoiceFailed';
  static const membersBatchLoaded = 'membersBatchLoaded';
  static const membersBatchRemove = 'membersBatchRemove';
  static const membersBatchBan = 'membersBatchBan';
  static const membersBatchResult = 'membersBatchResult';
  static const telegramIdentityBindingTitle = 'telegramIdentityBindingTitle';
  static const telegramIdentityBindingSubtitle =
      'telegramIdentityBindingSubtitle';
  static const loginBackupToICloud = 'loginBackupToICloud';
  static const loginICloudBackupInfoTitle = 'loginICloudBackupInfoTitle';
  static const loginICloudBackupInfoMessage = 'loginICloudBackupInfoMessage';
  static const loginICloudBackupProgress = 'loginICloudBackupProgress';
  static const loginICloudBackupFailed = 'loginICloudBackupFailed';
  static const permissionSettingsGuideTitle = 'permissionSettingsGuideTitle';
  static const permissionSettingsGuideBody = 'permissionSettingsGuideBody';
  static const permissionSettingsOpen = 'permissionSettingsOpen';
  static const permissionSettingsUnavailable = 'permissionSettingsUnavailable';
  static const permissionFeatureMicrophone = 'permissionFeatureMicrophone';
  static const permissionFeatureCamera = 'permissionFeatureCamera';
  static const permissionFeatureLocation = 'permissionFeatureLocation';
  static const permissionFeaturePhotos = 'permissionFeaturePhotos';
  static const permissionFeatureNotifications =
      'permissionFeatureNotifications';
  static const permissionFeatureCalendar = 'permissionFeatureCalendar';
  static const permissionFeatureReminders = 'permissionFeatureReminders';
  static const permissionFeatureScreen = 'permissionFeatureScreen';
  static const aboutContact = 'aboutContact';
  static const aboutOpenSourceLicenses = 'aboutOpenSourceLicenses';
  static const aboutPrivacyPolicy = 'aboutPrivacyPolicy';
  static const aboutTelegramChannel = 'aboutTelegramChannel';
  static const aboutTermsOfService = 'aboutTermsOfService';
  static const aboutTitle = 'aboutTitle';
  static const aboutUnofficialDisclaimer = 'aboutUnofficialDisclaimer';
  static const aboutVersion = 'aboutVersion';
  static const aboutWebsite = 'aboutWebsite';
  static const accentColorPickerSave = 'accentColorPickerSave';
  static const accountBackupCopied = 'accountBackupCopied';
  static const accountBackupCopyPyrogramMessage =
      'accountBackupCopyPyrogramMessage';
  static const accountBackupCopyPyrogramSession =
      'accountBackupCopyPyrogramSession';
  static const accountBackupCopyPyrogramTitle =
      'accountBackupCopyPyrogramTitle';
  static const accountBackupCreate = 'accountBackupCreate';
  static const accountBackupICloudTitle = 'accountBackupICloudTitle';
  static const accountBackupICloudEnabled = 'accountBackupICloudEnabled';
  static const accountBackupICloudDisableTitle =
      'accountBackupICloudDisableTitle';
  static const accountBackupICloudDisableMessage =
      'accountBackupICloudDisableMessage';
  static const accountBackupICloudLastSync = 'accountBackupICloudLastSync';
  static const accountBackupICloudPasswordMessage =
      'accountBackupICloudPasswordMessage';
  static const accountBackupICloudCreate = 'accountBackupICloudCreate';
  static const accountBackupICloudUnlock = 'accountBackupICloudUnlock';
  static const accountBackupICloudSaved = 'accountBackupICloudSaved';
  static const accountBackupICloudNotice = 'accountBackupICloudNotice';
  static const accountBackupICloudEmpty = 'accountBackupICloudEmpty';
  static const accountBackupICloudAuthReason = 'accountBackupICloudAuthReason';
  static const accountBackupICloudDeleteTitle =
      'accountBackupICloudDeleteTitle';
  static const accountBackupICloudDeleteMessage =
      'accountBackupICloudDeleteMessage';
  static const accountBackupDisableConfirmMessage =
      'accountBackupDisableConfirmMessage';
  static const accountBackupDisableConfirmTitle =
      'accountBackupDisableConfirmTitle';
  static const accountBackupDeleteMessage = 'accountBackupDeleteMessage';
  static const accountBackupDeleteTitle = 'accountBackupDeleteTitle';
  static const accountBackupDeleteInvalidSession =
      'accountBackupDeleteInvalidSession';
  static const accountBackupEmpty = 'accountBackupEmpty';
  static const accountBackupEnabled = 'accountBackupEnabled';
  static const accountBackupFreshSessionCreate =
      'accountBackupFreshSessionCreate';
  static const accountBackupFreshSessionInteractive =
      'accountBackupFreshSessionInteractive';
  static const accountBackupFreshSessionMessage =
      'accountBackupFreshSessionMessage';
  static const accountBackupFreshSessionReady =
      'accountBackupFreshSessionReady';
  static const accountBackupFreshSessionTitle =
      'accountBackupFreshSessionTitle';
  static const accountBackupFreshSessionUseRestored =
      'accountBackupFreshSessionUseRestored';
  static const accountBackupFreshSessionWaiting =
      'accountBackupFreshSessionWaiting';
  static const accountBackupInvalidImportedMessage =
      'accountBackupInvalidImportedMessage';
  static const accountBackupInvalidMessage = 'accountBackupInvalidMessage';
  static const accountBackupInvalidTitle = 'accountBackupInvalidTitle';
  static const accountBackupICloudFallbackAction =
      'accountBackupICloudFallbackAction';
  static const accountBackupICloudFallbackMessage =
      'accountBackupICloudFallbackMessage';
  static const accountBackupImported = 'accountBackupImported';
  static const accountBackupIOSOnly = 'accountBackupIOSOnly';
  static const accountBackupLastError = 'accountBackupLastError';
  static const accountBackupLoadPyrogramConfirm =
      'accountBackupLoadPyrogramConfirm';
  static const accountBackupLoadPyrogramMessage =
      'accountBackupLoadPyrogramMessage';
  static const accountBackupLoadPyrogramPaste =
      'accountBackupLoadPyrogramPaste';
  static const accountBackupLoadPyrogramPlaceholder =
      'accountBackupLoadPyrogramPlaceholder';
  static const accountBackupLoadPyrogramSession =
      'accountBackupLoadPyrogramSession';
  static const accountBackupLoadPyrogramTitle =
      'accountBackupLoadPyrogramTitle';
  static const accountBackupNotice = 'accountBackupNotice';
  static const accountBackupNoticeAndroid = 'accountBackupNoticeAndroid';
  static const accountBackupNoticeApple = 'accountBackupNoticeApple';
  static const accountBackupNoticeWindows = 'accountBackupNoticeWindows';
  static const accountBackupUndecryptable = 'accountBackupUndecryptable';
  static const accountBackupUnsupportedPlatform =
      'accountBackupUnsupportedPlatform';
  static const accountBackupRestore = 'accountBackupRestore';
  static const accountBackupRestoreAccount = 'accountBackupRestoreAccount';
  static const accountBackupRestored = 'accountBackupRestored';
  static const accountBackupRestoreMessage = 'accountBackupRestoreMessage';
  static const accountBackupRestoreTitle = 'accountBackupRestoreTitle';
  static const accountBackupSaved = 'accountBackupSaved';
  static const accountBackupSessions = 'accountBackupSessions';
  static const accountBackupTitle = 'accountBackupTitle';
  static const accountBackupUserId = 'accountBackupUserId';
  static const addMembersDone = 'addMembersDone';
  static const addMembersDoneWithCount = 'addMembersDoneWithCount';
  static const addMembersInviteMembersTitle = 'addMembersInviteMembersTitle';
  static const addMembersInvitePermissionError =
      'addMembersInvitePermissionError';
  static const addPeopleFindGroups = 'addPeopleFindGroups';
  static const addPeopleFindPeople = 'addPeopleFindPeople';
  static const addPeopleGroupNameOrLinkPlaceholder =
      'addPeopleGroupNameOrLinkPlaceholder';
  static const addPeopleNoGroupsOrChannelsFound =
      'addPeopleNoGroupsOrChannelsFound';
  static const addPeopleNoUsersFound = 'addPeopleNoUsersFound';
  static const addPeopleUsernameOrPhonePlaceholder =
      'addPeopleUsernameOrPhonePlaceholder';
  static const apiCredentialsCustomClientApi = 'apiCredentialsCustomClientApi';
  static const apiCredentialsDescription = 'apiCredentialsDescription';
  static const apiCredentialsTitle = 'apiCredentialsTitle';
  static const appIconBlueGradient = 'appIconBlueGradient';
  static const appIconChangeFailed = 'appIconChangeFailed';
  static const appIconDefault = 'appIconDefault';
  static const appIconMacOSHint = 'appIconMacOSHint';
  static const appIconPixel = 'appIconPixel';
  static const appIconPurpleGradient = 'appIconPurpleGradient';
  static const appIconTitle = 'appIconTitle';
  static const appIconUnsupported = 'appIconUnsupported';
  static const appIconWhite = 'appIconWhite';
  static const appLockChangePin = 'appLockChangePin';
  static const appLockClearDecoy = 'appLockClearDecoy';
  static const appLockConfirmPin = 'appLockConfirmPin';
  static const appLockDecoyChatEmpty = 'appLockDecoyChatEmpty';
  static const appLockDecoyHint = 'appLockDecoyHint';
  static const appLockDecoyTitle = 'appLockDecoyTitle';
  static const appLockEnable = 'appLockEnable';
  static const appLockEnterPin = 'appLockEnterPin';
  static const appLockForgotPin = 'appLockForgotPin';
  static const appLockForgotPinConfirm = 'appLockForgotPinConfirm';
  static const appLockForgotPinMessage = 'appLockForgotPinMessage';
  static const appLockForgotPinTitle = 'appLockForgotPinTitle';
  static const appLockMismatch = 'appLockMismatch';
  static const appLockSetPin = 'appLockSetPin';
  static const appLockTitle = 'appLockTitle';
  static const appLockUnlocked = 'appLockUnlocked';
  static const appLockWrongPin = 'appLockWrongPin';
  static const appearanceAddFont = 'appearanceAddFont';
  static const appearanceAddTextFont = 'appearanceAddTextFont';
  static const appearanceCacheCleaned = 'appearanceCacheCleaned';
  static const appearanceCacheFiles = 'appearanceCacheFiles';
  static const appearanceCacheRefreshed = 'appearanceCacheRefreshed';
  static const appearanceCapUnreadCountAt99 = 'appearanceCapUnreadCountAt99';
  static const appearanceChatList = 'appearanceChatList';
  static const appearanceChatView = 'appearanceChatView';
  static const appearanceCleanableSize = 'appearanceCleanableSize';
  static const appearanceCleanUnusedFonts = 'appearanceCleanUnusedFonts';
  static const appearanceClearTextFonts = 'appearanceClearTextFonts';
  static const appearanceColor = 'appearanceColor';
  static const appearanceDisplay = 'appearanceDisplay';
  static const appearanceDownloadFailed = 'appearanceDownloadFailed';
  static const appearanceEmojiFont = 'appearanceEmojiFont';
  static const appearanceEmojiFontCatalogDescription =
      'appearanceEmojiFontCatalogDescription';
  static const appearanceFileCount = 'appearanceFileCount';
  static const appearanceFont = 'appearanceFont';
  static const appearanceFontCache = 'appearanceFontCache';
  static const appearanceFontCacheDescription =
      'appearanceFontCacheDescription';
  static const appearanceFontChainDescription =
      'appearanceFontChainDescription';
  static const appearanceFontDownloadFailedName =
      'appearanceFontDownloadFailedName';
  static const appearanceFontInUse = 'appearanceFontInUse';
  static const appearanceFontLoadFailed = 'appearanceFontLoadFailed';
  static const appearanceFontSize = 'appearanceFontSize';
  static const appearanceChatFontSize = 'appearanceChatFontSize';
  static const appearanceFontUnused = 'appearanceFontUnused';
  static const appearanceGoogleDownloaded = 'appearanceGoogleDownloaded';
  static const appearanceHidePhoneInSidebar = 'appearanceHidePhoneInSidebar';
  static const appearanceInterfaceSize = 'appearanceInterfaceSize';
  static const appearanceInUseSize = 'appearanceInUseSize';
  static const appearanceManage = 'appearanceManage';
  static const appearanceMergeConsecutiveImages =
      'appearanceMergeConsecutiveImages';
  static const appearanceMode = 'appearanceMode';
  static const appearanceMonospaceFont = 'appearanceMonospaceFont';
  static const appearanceChatWallpaper = 'appearanceChatWallpaper';
  static const appearanceReduceTransparency = 'appearanceReduceTransparency';
  static const appearanceGlassEffect = 'appearanceGlassEffect';
  static const appearanceGlassEffectControl = 'appearanceGlassEffectControl';
  static const appearanceGlassPowerSave = 'appearanceGlassPowerSave';
  static const appearanceGlassStandard = 'appearanceGlassStandard';
  static const appearanceGlassImmersive = 'appearanceGlassImmersive';
  static const appearanceGlassPreview = 'appearanceGlassPreview';
  static const appearanceGlassInteractivePreview =
      'appearanceGlassInteractivePreview';
  static const appearanceGlassQualityOff = 'appearanceGlassQualityOff';
  static const appearanceGlassQualityLow = 'appearanceGlassQualityLow';
  static const appearanceGlassQualityHigh = 'appearanceGlassQualityHigh';
  static const wallpaperGradient = 'wallpaperGradient';
  static const wallpaperAurora = 'wallpaperAurora';
  static const wallpaperDusk = 'wallpaperDusk';
  static const wallpaperMist = 'wallpaperMist';
  static const wallpaperFusion = 'wallpaperFusion';
  static const wallpaperDefault = 'wallpaperDefault';
  static const wallpaperInUse = 'wallpaperInUse';
  static const wallpaperPickFromPhotos = 'wallpaperPickFromPhotos';
  static const wallpaperOfficial = 'wallpaperOfficial';
  static const wallpaperOfficialTitle = 'wallpaperOfficialTitle';
  static const wallpaperOfficialEmpty = 'wallpaperOfficialEmpty';
  static const wallpaperCustom = 'wallpaperCustom';
  static const wallpaperApplyTitle = 'wallpaperApplyTitle';
  static const wallpaperApplyMessage = 'wallpaperApplyMessage';
  static const wallpaperApplyConfirm = 'wallpaperApplyConfirm';
  static const wallpaperPreviewBlur = 'wallpaperPreviewBlur';
  static const wallpaperIntensity = 'wallpaperIntensity';
  static const wallpaperMotion = 'wallpaperMotion';
  static const wallpaperPreviewIncoming = 'wallpaperPreviewIncoming';
  static const wallpaperPreviewOutgoing = 'wallpaperPreviewOutgoing';
  static const wallpaperApplied = 'wallpaperApplied';
  static const wallpaperImportFailed = 'wallpaperImportFailed';
  static const wallpaperPasteBgLink = 'wallpaperPasteBgLink';
  static const wallpaperDelete = 'wallpaperDelete';
  static const wallpaperDeleteConfirm = 'wallpaperDeleteConfirm';
  static const wallpaperDeleted = 'wallpaperDeleted';
  static const appearanceNoCleanableFonts = 'appearanceNoCleanableFonts';
  static const appearanceNoDownloadedFontCache =
      'appearanceNoDownloadedFontCache';
  static const appearanceNoMatchingFonts = 'appearanceNoMatchingFonts';
  static const appearanceRefreshCacheList = 'appearanceRefreshCacheList';
  static const appearanceRoundGroupAvatars = 'appearanceRoundGroupAvatars';
  static const appearanceSearchFont = 'appearanceSearchFont';
  static const appearanceShowEditAndReadMarks =
      'appearanceShowEditAndReadMarks';
  static const appearanceShowGroupMemberTitles =
      'appearanceShowGroupMemberTitles';
  static const appearanceShowPremiumNameColor =
      'appearanceShowPremiumNameColor';
  static const appearanceShowPremiumStatusEmoji =
      'appearanceShowPremiumStatusEmoji';
  static const appearanceShowUnreadChatCount = 'appearanceShowUnreadChatCount';
  static const appearanceSize = 'appearanceSize';
  static const appearanceSystem = 'appearanceSystem';
  static const appearanceSystemEmojiFont = 'appearanceSystemEmojiFont';
  static const appearanceTextFont = 'appearanceTextFont';
  static const appearanceTextFontOrderHint = 'appearanceTextFontOrderHint';
  static const appearanceTextFontUnsetHint = 'appearanceTextFontUnsetHint';
  static const appearanceTitle = 'appearanceTitle';
  static const appearanceTotalSize = 'appearanceTotalSize';
  static const appearanceUnreadBadge = 'appearanceUnreadBadge';
  static const appLocaleArabic = 'appLocaleArabic';
  static const appLocaleEnglish = 'appLocaleEnglish';
  static const appLocaleFollowSystem = 'appLocaleFollowSystem';
  static const appLocaleFrench = 'appLocaleFrench';
  static const appLocaleGerman = 'appLocaleGerman';
  static const appLocaleHindi = 'appLocaleHindi';
  static const appLocaleIndonesian = 'appLocaleIndonesian';
  static const appLocaleItalian = 'appLocaleItalian';
  static const appLocaleJapanese = 'appLocaleJapanese';
  static const appLocaleKorean = 'appLocaleKorean';
  static const appLocaleMalay = 'appLocaleMalay';
  static const appLocalePortuguese = 'appLocalePortuguese';
  static const appLocaleRussian = 'appLocaleRussian';
  static const appLocaleSimplifiedChinese = 'appLocaleSimplifiedChinese';
  static const appLocaleSpanish = 'appLocaleSpanish';
  static const appLocaleThai = 'appLocaleThai';
  static const appLocaleTraditionalChinese = 'appLocaleTraditionalChinese';
  static const appLocaleTurkish = 'appLocaleTurkish';
  static const appLocaleUkrainian = 'appLocaleUkrainian';
  static const appLocaleVietnamese = 'appLocaleVietnamese';
  static const archiveCollapse = 'archiveCollapse';
  static const archiveExpand = 'archiveExpand';
  static const archiveTitle = 'archiveTitle';
  static const archivedChatsGroupAssistant = 'archivedChatsGroupAssistant';
  static const audioSearchChatTab = 'audioSearchChatTab';
  static const audioSearchFailed = 'audioSearchFailed';
  static const audioSearchFetchingSource = 'audioSearchFetchingSource';
  static const audioSearchNoResults = 'audioSearchNoResults';
  static const audioSearchPlaceholder = 'audioSearchPlaceholder';
  static const audioSearchSendAudioFailed = 'audioSearchSendAudioFailed';
  static const audioSearchTelegramAudioTitle = 'audioSearchTelegramAudioTitle';
  static const authCodeExpiredRetry = 'authCodeExpiredRetry';
  static const authCodeSent = 'authCodeSent';
  static const authCodeSentByFlashCall = 'authCodeSentByFlashCall';
  static const authCodeSentByPhoneCall = 'authCodeSentByPhoneCall';
  static const authCodeSentBySms = 'authCodeSentBySms';
  static const authCodeSentToTelegramDevices = 'authCodeSentToTelegramDevices';
  static const authInvalidPassword = 'authInvalidPassword';
  static const authInvalidPhoneNumber = 'authInvalidPhoneNumber';
  static const authInvalidVerificationCode = 'authInvalidVerificationCode';
  static const authInvalidEmailAddress = 'authInvalidEmailAddress';
  static const authCodeResendUnavailable = 'authCodeResendUnavailable';
  static const authSessionDuplicated = 'authSessionDuplicated';
  static const authNetworkHint = 'authNetworkHint';
  static const authActionUnexpected = 'authActionUnexpected';
  static const proxySelectThenRetry = 'proxySelectThenRetry';
  static const autoDeleteAfterOneDay = 'autoDeleteAfterOneDay';
  static const autoDeleteAfterOneMonth = 'autoDeleteAfterOneMonth';
  static const autoDeleteAfterOneWeek = 'autoDeleteAfterOneWeek';
  static const autoDeleteDescription = 'autoDeleteDescription';
  static const callAccept = 'callAccept';
  static const callCamera = 'callCamera';
  static const callCloseWindow = 'callCloseWindow';
  static const callConnecting = 'callConnecting';
  static const callDecline = 'callDecline';
  static const callDisableCamera = 'callDisableCamera';
  static const callEnded = 'callEnded';
  static const callEnableCamera = 'callEnableCamera';
  static const callEndToEndEncrypted = 'callEndToEndEncrypted';
  static const callFrontCamera = 'callFrontCamera';
  static const callHangUp = 'callHangUp';
  static const callIncomingCallInvite = 'callIncomingCallInvite';
  static const callMediaUnavailable = 'callMediaUnavailable';
  static const callMediaUnavailableDesktop = 'callMediaUnavailableDesktop';
  static const callMediaUnavailableIOS = 'callMediaUnavailableIOS';
  static const callMute = 'callMute';
  static const callRearCamera = 'callRearCamera';
  static const callSelectCamera = 'callSelectCamera';
  static const callSelectScreenSource = 'callSelectScreenSource';
  static const callScreenShare = 'callScreenShare';
  static const callScreenShareDisplays = 'callScreenShareDisplays';
  static const callScreenShareFailed = 'callScreenShareFailed';
  static const callScreenShareNoSources = 'callScreenShareNoSources';
  static const callStopScreenShare = 'callStopScreenShare';
  static const callScreenShareWindows = 'callScreenShareWindows';
  static const callSpeakerphone = 'callSpeakerphone';
  static const callUnmute = 'callUnmute';
  static const callWaitingForInviteAccept = 'callWaitingForInviteAccept';
  static const callWindowTitle = 'callWindowTitle';
  static const callWindowOpenFailed = 'callWindowOpenFailed';
  static const channelsFileAttachment = 'channelsFileAttachment';
  static const channelsLoading = 'channelsLoading';
  static const channelsNoTopicChannels = 'channelsNoTopicChannels';
  static const channelManagementChannelName = 'channelManagementChannelName';
  static const channelManagementDangerSection =
      'channelManagementDangerSection';
  static const channelManagementDeleteChannel =
      'channelManagementDeleteChannel';
  static const channelManagementDeleteConfirm =
      'channelManagementDeleteConfirm';
  static const channelManagementDeleteFailed = 'channelManagementDeleteFailed';
  static const channelManagementDiscussionFailed =
      'channelManagementDiscussionFailed';
  static const channelManagementDiscussionSection =
      'channelManagementDiscussionSection';
  static const channelManagementInfoSection = 'channelManagementInfoSection';
  static const channelManagementInviteIntro = 'channelManagementInviteIntro';
  static const channelManagementInviteAdditional =
      'channelManagementInviteAdditional';
  static const channelManagementInviteByAdmins =
      'channelManagementInviteByAdmins';
  static const channelManagementInviteCreateNew =
      'channelManagementInviteCreateNew';
  static const channelManagementInviteShare = 'channelManagementInviteShare';
  static const channelManagementInviteNobodyJoined =
      'channelManagementInviteNobodyJoined';
  static const channelManagementInviteAdminCount =
      'channelManagementInviteAdminCount';
  static const channelManagementInviteRevokePrimary =
      'channelManagementInviteRevokePrimary';
  static const channelManagementInvitePublicNoRevoke =
      'channelManagementInvitePublicNoRevoke';
  static const channelManagementReactionsLoadFailed =
      'channelManagementReactionsLoadFailed';
  static const channelManagementInviteCreateTitle =
      'channelManagementInviteCreateTitle';
  static const channelManagementInviteNameHint =
      'channelManagementInviteNameHint';
  static const channelManagementInviteNameHelp =
      'channelManagementInviteNameHelp';
  static const channelManagementInviteRequestApproval =
      'channelManagementInviteRequestApproval';
  static const channelManagementInviteRequestHelp =
      'channelManagementInviteRequestHelp';
  static const channelManagementInviteExpire = 'channelManagementInviteExpire';
  static const channelManagementInviteExpireNever =
      'channelManagementInviteExpireNever';
  static const channelManagementInviteExpireHelp =
      'channelManagementInviteExpireHelp';
  static const channelManagementInviteLimit = 'channelManagementInviteLimit';
  static const channelManagementInviteLimitNone =
      'channelManagementInviteLimitNone';
  static const channelManagementInviteLimitHelp =
      'channelManagementInviteLimitHelp';
  static const channelManagementInviteDetailHint =
      'channelManagementInviteDetailHint';
  static const channelManagementInviteAdminCanSee =
      'channelManagementInviteAdminCanSee';
  static const channelManagementInviteCopied = 'channelManagementInviteCopied';
  static const channelManagementInviteCopy = 'channelManagementInviteCopy';
  static const channelManagementInviteCreate = 'channelManagementInviteCreate';
  static const channelManagementInviteCreateFailed =
      'channelManagementInviteCreateFailed';
  static const channelManagementInviteEmpty = 'channelManagementInviteEmpty';
  static const channelManagementInviteJoinedCount =
      'channelManagementInviteJoinedCount';
  static const channelManagementInviteLinks = 'channelManagementInviteLinks';
  static const channelManagementInviteLoadFailed =
      'channelManagementInviteLoadFailed';
  static const channelManagementInvitePrimary =
      'channelManagementInvitePrimary';
  static const channelManagementInviteRevoke = 'channelManagementInviteRevoke';
  static const channelManagementInviteRevokeConfirm =
      'channelManagementInviteRevokeConfirm';
  static const channelManagementInviteRevokeFailed =
      'channelManagementInviteRevokeFailed';
  static const channelDmNotEnabled = 'channelDmNotEnabled';
  static const channelDmButtonTooltip = 'channelDmButtonTooltip';
  static const channelDmSettingsTitle = 'channelDmSettingsTitle';
  static const channelDmSettingsEnable = 'channelDmSettingsEnable';
  static const channelDmSettingsPrice = 'channelDmSettingsPrice';
  static const channelDmSettingsPriceHint = 'channelDmSettingsPriceHint';
  static const channelDmSettingsOpen = 'channelDmSettingsOpen';
  static const channelDmTopicUnread = 'channelDmTopicUnread';
  static const channelDmTopicUnreadClear = 'channelDmTopicUnreadClear';
  static const channelDmTopicDelete = 'channelDmTopicDelete';
  static const channelDmTopicAllowUnpaid = 'channelDmTopicAllowUnpaid';
  static const channelDmTopicDisallowUnpaid = 'channelDmTopicDisallowUnpaid';
  static const channelDmTopicEmpty = 'channelDmTopicEmpty';
  static const channelDmSelectUserHint = 'channelDmSelectUserHint';
  static const forumTopicSelectHint = 'forumTopicSelectHint';
  static const peerProfileActionDmMessage = 'peerProfileActionDmMessage';
  static const channelManagementLeaveConfirm = 'channelManagementLeaveConfirm';
  static const channelManagementLinkDiscussion =
      'channelManagementLinkDiscussion';
  static const channelManagementLinksSection = 'channelManagementLinksSection';
  static const channelManagementLoadFailed = 'channelManagementLoadFailed';
  static const channelManagementManage = 'channelManagementManage';
  static const channelManagementMoreSection = 'channelManagementMoreSection';
  static const channelManagementNoDiscussionGroups =
      'channelManagementNoDiscussionGroups';
  static const channelManagementOpenDiscussion =
      'channelManagementOpenDiscussion';
  static const channelManagementPeopleSection =
      'channelManagementPeopleSection';
  static const channelManagementReactions = 'channelManagementReactions';
  static const channelManagementReactionsAll = 'channelManagementReactionsAll';
  static const channelManagementReactionsNone =
      'channelManagementReactionsNone';
  static const channelManagementReactionsSome =
      'channelManagementReactionsSome';
  static const channelManagementRecentActions =
      'channelManagementRecentActions';
  static const recentActionsAllActions = 'recentActionsAllActions';
  static const recentActionsFiltered = 'recentActionsFiltered';
  static const recentActionsSettings = 'recentActionsSettings';
  static const recentActionsDone = 'recentActionsDone';
  static const recentActionsSearchHint = 'recentActionsSearchHint';
  static const recentActionsEventsSection = 'recentActionsEventsSection';
  static const recentActionsFilterMembers = 'recentActionsFilterMembers';
  static const recentActionsFilterChannelSettings =
      'recentActionsFilterChannelSettings';
  static const recentActionsFilterGroupSettings =
      'recentActionsFilterGroupSettings';
  static const recentActionsFilterMessages = 'recentActionsFilterMessages';
  static const recentActionsShowAllAdmins = 'recentActionsShowAllAdmins';
  static const recentActionsHelpBody = 'recentActionsHelpBody';
  static const recentActionsJoinedChannel = 'recentActionsJoinedChannel';
  static const recentActionsLeftChannel = 'recentActionsLeftChannel';
  static const recentActionsInvitedUser = 'recentActionsInvitedUser';
  static const recentActionsChangedChannelName =
      'recentActionsChangedChannelName';
  static const recentActionsChangedChannelPhoto =
      'recentActionsChangedChannelPhoto';
  static const recentActionsChangedChannelDescription =
      'recentActionsChangedChannelDescription';
  static const recentActionsSetDiscussionGroup =
      'recentActionsSetDiscussionGroup';
  static const recentActionsRemovedDiscussionGroup =
      'recentActionsRemovedDiscussionGroup';
  static const recentActionsEnabledAllReactions =
      'recentActionsEnabledAllReactions';
  static const recentActionsDisabledReactions =
      'recentActionsDisabledReactions';
  static const recentActionsUpdatedReactions = 'recentActionsUpdatedReactions';
  static const recentActionsEditedMessage = 'recentActionsEditedMessage';
  static const recentActionsDeletedMessage = 'recentActionsDeletedMessage';
  static const recentActionsPinnedMessage = 'recentActionsPinnedMessage';
  static const recentActionsUnpinnedMessage = 'recentActionsUnpinnedMessage';
  static const channelManagementReactionsAllHint =
      'channelManagementReactionsAllHint';
  static const channelManagementReactionsSomeHint =
      'channelManagementReactionsSomeHint';
  static const channelManagementReactionsNoneHint =
      'channelManagementReactionsNoneHint';
  static const channelManagementReactionsChoose =
      'channelManagementReactionsChoose';
  static const channelManagementReactionsPickOne =
      'channelManagementReactionsPickOne';
  static const channelManagementRemovedEmpty = 'channelManagementRemovedEmpty';
  static const channelManagementRemovedUsers = 'channelManagementRemovedUsers';
  static const channelManagementSubscribers = 'channelManagementSubscribers';
  static const channelManagementSubscribersWithCount =
      'channelManagementSubscribersWithCount';
  static const channelManagementUnban = 'channelManagementUnban';
  static const channelManagementUnbanConfirm = 'channelManagementUnbanConfirm';
  static const channelManagementUnbanFailed = 'channelManagementUnbanFailed';
  static const channelManagementUnbanTitle = 'channelManagementUnbanTitle';
  static const channelManagementUnlinkDiscussion =
      'channelManagementUnlinkDiscussion';
  static const channelStatsActionsPerformed = 'channelStatsActionsPerformed';
  static const channelStatsActions = 'channelStatsActions';
  static const channelStatsActivityDay = 'channelStatsActivityDay';
  static const channelStatsActivityWeek = 'channelStatsActivityWeek';
  static const channelStatsBans = 'channelStatsBans';
  static const channelStatsCharactersPerMessage =
      'channelStatsCharactersPerMessage';
  static const channelStatsDeletions = 'channelStatsDeletions';
  static const channelStatsEmpty = 'channelStatsEmpty';
  static const channelStatsEnabledNotifications =
      'channelStatsEnabledNotifications';
  static const channelStatsFollowers = 'channelStatsFollowers';
  static const channelStatsGroupLanguage = 'channelStatsGroupLanguage';
  static const channelStatsGroupMembers = 'channelStatsGroupMembers';
  static const channelStatsInvitedMembers = 'channelStatsInvitedMembers';
  static const channelStatsInvitations = 'channelStatsInvitations';
  static const channelStatsIVInteractions = 'channelStatsIVInteractions';
  static const channelStatsJoinBySource = 'channelStatsJoinBySource';
  static const channelStatsJoinLeave = 'channelStatsJoinLeave';
  static const channelStatsLanguages = 'channelStatsLanguages';
  static const channelStatsLoadFailed = 'channelStatsLoadFailed';
  static const channelStatsLoading = 'channelStatsLoading';
  static const channelStatsMeanReactions = 'channelStatsMeanReactions';
  static const channelStatsMeanShares = 'channelStatsMeanShares';
  static const channelStatsMeanViews = 'channelStatsMeanViews';
  static const channelStatsMemberGrowth = 'channelStatsMemberGrowth';
  static const channelStatsMembers = 'channelStatsMembers';
  static const channelStatsMessageContent = 'channelStatsMessageContent';
  static const channelStatsMessageInteractions =
      'channelStatsMessageInteractions';
  static const channelStatsMessageReactions = 'channelStatsMessageReactions';
  static const channelStatsMessages = 'channelStatsMessages';
  static const channelStatsMessagesSent = 'channelStatsMessagesSent';
  static const channelStatsMessageStats = 'channelStatsMessageStats';
  static const channelStatsNotifications = 'channelStatsNotifications';
  static const channelStatsOverview = 'channelStatsOverview';
  static const channelStatsPeriod24h = 'channelStatsPeriod24h';
  static const channelStatsPeriod7d = 'channelStatsPeriod7d';
  static const channelStatsPeriod30d = 'channelStatsPeriod30d';
  static const channelStatsPeriod90d = 'channelStatsPeriod90d';
  static const channelStatsPostingMembers = 'channelStatsPostingMembers';
  static const channelStatsPrivateShares = 'channelStatsPrivateShares';
  static const channelStatsPublicShares = 'channelStatsPublicShares';
  static const channelStatsReactions = 'channelStatsReactions';
  static const channelStatsRecentPosts = 'channelStatsRecentPosts';
  static const channelStatsRestrictions = 'channelStatsRestrictions';
  static const channelStatsSenders = 'channelStatsSenders';
  static const channelStatsShares = 'channelStatsShares';
  static const channelStatsStory = 'channelStatsStory';
  static const channelStatsStoryInteractions = 'channelStatsStoryInteractions';
  static const channelStatsStoryReactions = 'channelStatsStoryReactions';
  static const channelStatsStoryStats = 'channelStatsStoryStats';
  static const channelStatsTitle = 'channelStatsTitle';
  static const channelStatsTopAdmins = 'channelStatsTopAdmins';
  static const channelStatsTopDaysOfWeek = 'channelStatsTopDaysOfWeek';
  static const channelStatsTopInviters = 'channelStatsTopInviters';
  static const channelStatsTopSenders = 'channelStatsTopSenders';
  static const channelStatsViewers = 'channelStatsViewers';
  static const channelStatsViewingMembers = 'channelStatsViewingMembers';
  static const channelStatsViews = 'channelStatsViews';
  static const channelStatsViewsByHour = 'channelStatsViewsByHour';
  static const channelStatsViewsBySource = 'channelStatsViewsBySource';
  static const channelStatsViewsPerStory = 'channelStatsViewsPerStory';
  static const channelStatsZoomOut = 'channelStatsZoomOut';
  static const monetizationTitle = 'monetizationTitle';
  static const monetizationTonBalance = 'monetizationTonBalance';
  static const monetizationStarsBalance = 'monetizationStarsBalance';
  static const monetizationWithdraw = 'monetizationWithdraw';
  static const monetizationWithdrawViaFragment =
      'monetizationWithdrawViaFragment';
  static const monetizationBuyAds = 'monetizationBuyAds';
  static const monetizationWithdrawAmountHint =
      'monetizationWithdrawAmountHint';
  static const monetizationWithdrawPasswordHint =
      'monetizationWithdrawPasswordHint';
  static const monetizationWithdrawPasswordRequired =
      'monetizationWithdrawPasswordRequired';
  static const monetizationWithdrawMin = 'monetizationWithdrawMin';
  static const monetizationWithdrawExceeds = 'monetizationWithdrawExceeds';
  static const monetizationWithdrawNotEnabled =
      'monetizationWithdrawNotEnabled';
  static const monetizationWithdrawNeedTwoStep =
      'monetizationWithdrawNeedTwoStep';
  static const monetizationWithdrawTooFresh = 'monetizationWithdrawTooFresh';
  static const monetizationWithdrawFailed = 'monetizationWithdrawFailed';
  static const monetizationRevenueGraph = 'monetizationRevenueGraph';
  static const monetizationWithdrawInfo = 'monetizationWithdrawInfo';
  static const monetizationTransactions = 'monetizationTransactions';
  static const monetizationEmptyTransactions = 'monetizationEmptyTransactions';
  static const monetizationLoadFailed = 'monetizationLoadFailed';
  static const monetizationOpenAdsFailed = 'monetizationOpenAdsFailed';
  static const monetizationTxSale = 'monetizationTxSale';
  static const monetizationTxPurchase = 'monetizationTxPurchase';
  static const monetizationTxSubscription = 'monetizationTxSubscription';
  static const monetizationTxWithdrawal = 'monetizationTxWithdrawal';
  static const monetizationTxDeposit = 'monetizationTxDeposit';
  static const monetizationTxGift = 'monetizationTxGift';
  static const monetizationTxRefund = 'monetizationTxRefund';
  static const monetizationTxOther = 'monetizationTxOther';
  static const monetizationImpressions = 'monetizationImpressions';
  static const monetizationAdRevenue = 'monetizationAdRevenue';
  static const monetizationStarsRevenue = 'monetizationStarsRevenue';
  static const monetizationOverview = 'monetizationOverview';
  static const monetizationClaimable = 'monetizationClaimable';
  static const monetizationTotalEarned = 'monetizationTotalEarned';
  static const monetizationThisWeek = 'monetizationThisWeek';
  static const monetizationLastWeek = 'monetizationLastWeek';
  static const monetizationRange1Month = 'monetizationRange1Month';
  static const monetizationRange3Months = 'monetizationRange3Months';
  static const monetizationRange1Year = 'monetizationRange1Year';
  static const monetizationRange3Years = 'monetizationRange3Years';
  static const monetizationRangeAll = 'monetizationRangeAll';
  static const monetizationAvailableReward = 'monetizationAvailableReward';
  static const monetizationAvailableBalance = 'monetizationAvailableBalance';
  static const monetizationNoData = 'monetizationNoData';
  static const monetizationWithdrawnTotal = 'monetizationWithdrawnTotal';
  static const monetizationTxAll = 'monetizationTxAll';
  static const monetizationTxIncoming = 'monetizationTxIncoming';
  static const monetizationTxOutgoing = 'monetizationTxOutgoing';
  static const monetizationTonUnavailable = 'monetizationTonUnavailable';
  static const chatAdminsOnlyPosting = 'chatAdminsOnlyPosting';
  static const chatAdminsTitle = 'chatAdminsTitle';
  static const chatAdminsTitleWithCount = 'chatAdminsTitleWithCount';
  static const chatAdminsAdd = 'chatAdminsAdd';
  static const chatAdminsEdit = 'chatAdminsEdit';
  static const chatAdminsSearchHint = 'chatAdminsSearchHint';
  static const chatAdminsCustomTitle = 'chatAdminsCustomTitle';
  static const chatAdminsCustomTitleHint = 'chatAdminsCustomTitleHint';
  static const chatAdminsCustomTitleHintOwner =
      'chatAdminsCustomTitleHintOwner';
  static const chatAdminsOwnerDefaultTag = 'chatAdminsOwnerDefaultTag';
  static const chatAdminsRightsSection = 'chatAdminsRightsSection';
  static const chatAdminsSave = 'chatAdminsSave';
  static const chatAdminsDismiss = 'chatAdminsDismiss';
  static const chatTransferGroup = 'chatTransferGroup';
  static const chatTransferChannel = 'chatTransferChannel';
  static const chatTransferAction = 'chatTransferAction';
  static const chatTransferConfirm = 'chatTransferConfirm';
  static const chatTransferVerification = 'chatTransferVerification';
  static const chatTransferPasswordNeeded = 'chatTransferPasswordNeeded';
  static const chatTransferPasswordFresh = 'chatTransferPasswordFresh';
  static const chatTransferSessionFresh = 'chatTransferSessionFresh';
  static const chatTransferFloodWait = 'chatTransferFloodWait';
  static const chatTransferTryLater = 'chatTransferTryLater';
  static const chatTransferPasswordInvalid = 'chatTransferPasswordInvalid';
  static const chatTransferAccountChanged = 'chatTransferAccountChanged';
  static const chatTransferRecipientChanged = 'chatTransferRecipientChanged';
  static const chatTransferCheckFailed = 'chatTransferCheckFailed';
  static const chatTransferFailed = 'chatTransferFailed';
  static const chatTransferCheckTimeout = 'chatTransferCheckTimeout';
  static const chatTransferRecipientTimeout = 'chatTransferRecipientTimeout';
  static const chatTransferRecipientCheckFailed =
      'chatTransferRecipientCheckFailed';
  static const chatTransferSubmitTimeout = 'chatTransferSubmitTimeout';
  static const chatTransferRecipientAlreadyOwner =
      'chatTransferRecipientAlreadyOwner';
  static const chatTransferMutualContact = 'chatTransferMutualContact';
  static const chatTransferRecipientPrivacy = 'chatTransferRecipientPrivacy';
  static const chatTransferRecipientLimit = 'chatTransferRecipientLimit';
  static const chatTransferPublicLimit = 'chatTransferPublicLimit';
  static const chatTransferMemberLimit = 'chatTransferMemberLimit';
  static const chatTransferOwnerRequired = 'chatTransferOwnerRequired';
  static const chatTransferRecipientInvalid = 'chatTransferRecipientInvalid';
  static const chatTransferChatUnavailable = 'chatTransferChatUnavailable';
  static const chatTransferUnsupported = 'chatTransferUnsupported';
  static const chatTransferVerificationExpired =
      'chatTransferVerificationExpired';
  static const chatTransferUnchanged = 'chatTransferUnchanged';
  static const chatTransferTelegramError = 'chatTransferTelegramError';
  static const chatTransferRecipientAddFailed =
      'chatTransferRecipientAddFailed';
  static const chatTransferSuccess = 'chatTransferSuccess';
  static const chatAdminsDismissTitle = 'chatAdminsDismissTitle';
  static const chatAdminsDismissConfirm = 'chatAdminsDismissConfirm';
  static const chatAdminsSaveFailed = 'chatAdminsSaveFailed';
  static const chatAdminRightEditGroupInfo = 'chatAdminRightEditGroupInfo';
  static const chatAdminRightEditChannelInfo = 'chatAdminRightEditChannelInfo';
  static const chatAdminRightManageMessages = 'chatAdminRightManageMessages';
  static const chatAdminRightEditPosts = 'chatAdminRightEditPosts';
  static const chatAdminRightPostStories = 'chatAdminRightPostStories';
  static const chatAdminRightEditStories = 'chatAdminRightEditStories';
  static const chatAdminRightDeleteStories = 'chatAdminRightDeleteStories';
  static const chatAdminRightAddMembers = 'chatAdminRightAddMembers';
  static const chatAdminRightAddSubscribers = 'chatAdminRightAddSubscribers';
  static const chatAdminRightManageTopics = 'chatAdminRightManageTopics';
  static const chatAdminRightManageWelcome = 'chatAdminRightManageWelcome';
  static const chatAdminRightAddAdminsHint = 'chatAdminRightAddAdminsHint';
  static const chatAdminRightsDone = 'chatAdminRightsDone';
  static const chatAdminRightManageChat = 'chatAdminRightManageChat';
  static const chatAdminRightDeleteMessages = 'chatAdminRightDeleteMessages';
  static const chatAdminRightInviteUsers = 'chatAdminRightInviteUsers';
  static const chatAdminRightBanUsers = 'chatAdminRightBanUsers';
  static const chatAdminRightAddAdmins = 'chatAdminRightAddAdmins';
  static const chatAdminRightManageCalls = 'chatAdminRightManageCalls';
  static const chatAdminRightAnonymous = 'chatAdminRightAnonymous';
  static const chatAdminRightManageStories = 'chatAdminRightManageStories';
  static const chatAdminRightPostMessages = 'chatAdminRightPostMessages';
  static const chatAdminRightEditMessages = 'chatAdminRightEditMessages';
  static const chatAdminRightManageDirectMessages =
      'chatAdminRightManageDirectMessages';
  static const chatActionChoosingContact = 'chatActionChoosingContact';
  static const chatActionChoosingLocation = 'chatActionChoosingLocation';
  static const chatActionChoosingSticker = 'chatActionChoosingSticker';
  static const chatActionPlayingGame = 'chatActionPlayingGame';
  static const chatActionRecordingVideo = 'chatActionRecordingVideo';
  static const chatActionRecordingVideoNote = 'chatActionRecordingVideoNote';
  static const chatActionRecordingVoice = 'chatActionRecordingVoice';
  static const chatActionUploadingFile = 'chatActionUploadingFile';
  static const chatActionUploadingPhoto = 'chatActionUploadingPhoto';
  static const chatActionUploadingVideo = 'chatActionUploadingVideo';
  static const chatActionUploadingVideoNote = 'chatActionUploadingVideoNote';
  static const chatActionUploadingVoice = 'chatActionUploadingVoice';
  static const chatActionWatchingAnimations = 'chatActionWatchingAnimations';
  static const chatAllMembersMuted = 'chatAllMembersMuted';
  static const chatAndOthersCount = 'chatAndOthersCount';
  static const chatAutoDeleteCountdown = 'chatAutoDeleteCountdown';
  static const chatAutoDeleteOneWeek = 'chatAutoDeleteOneWeek';
  static const chatAutoDeleteWeeks = 'chatAutoDeleteWeeks';
  static const chatAutoDeleteSave = 'chatAutoDeleteSave';
  static const chatAutoDeleteDisable = 'chatAutoDeleteDisable';
  static const chatButtonUnsupported = 'chatButtonUnsupported';
  static const chatCannotSendMessages = 'chatCannotSendMessages';
  static const chatContactCallsOnly = 'chatContactCallsOnly';
  static const chatDelete = 'chatDelete';
  static const chatDeleteActionsDone = 'chatDeleteActionsDone';
  static const chatDeleteActionsFailed = 'chatDeleteActionsFailed';
  static const chatDeleteBanHint = 'chatDeleteBanHint';
  static const chatDeleteBannedByCommunity = 'chatDeleteBannedByCommunity';
  static const chatDeleteMessagesCountTitle = 'chatDeleteMessagesCountTitle';
  static const chatDeleteMessagesQuestion = 'chatDeleteMessagesQuestion';
  static const chatDeleteOptionBanUser = 'chatDeleteOptionBanUser';
  static const chatDeleteOptionBlockSender = 'chatDeleteOptionBlockSender';
  static const chatDeleteOptionDeleteAllFromSender =
      'chatDeleteOptionDeleteAllFromSender';
  static const chatDeleteOptionDeleteAllMessagesOfUser =
      'chatDeleteOptionDeleteAllMessagesOfUser';
  static const chatDeleteOptionDeleteAllReactions =
      'chatDeleteOptionDeleteAllReactions';
  static const chatDeleteOptionDeleteForBoth = 'chatDeleteOptionDeleteForBoth';
  static const chatDeleteOptionDeleteForEveryone =
      'chatDeleteOptionDeleteForEveryone';
  static const chatDeleteOptionDeleteMessage = 'chatDeleteOptionDeleteMessage';
  static const chatDeleteOptionReportSpam = 'chatDeleteOptionReportSpam';
  static const chatDeleteSelectedMessagesConfirmation =
      'chatDeleteSelectedMessagesConfirmation';
  static const chatDeleteSingleMessageQuestion =
      'chatDeleteSingleMessageQuestion';
  static const chatEditMessageTitle = 'chatEditMessageTitle';
  static const chatBlockUserConfirm = 'chatBlockUserConfirm';
  static const chatBlockUserDone = 'chatBlockUserDone';
  static const chatBlockUserFailed = 'chatBlockUserFailed';
  static const chatBlockUserMessage = 'chatBlockUserMessage';
  static const chatBlockUserTitle = 'chatBlockUserTitle';
  static const chatForwardedToName = 'chatForwardedToName';
  static const chatForwardFailed = 'chatForwardFailed';
  static const chatForwardProtected = 'chatForwardProtected';
  static const chatForwardRemoveCaption = 'chatForwardRemoveCaption';
  static const chatForwardRemoveSender = 'chatForwardRemoveSender';
  static const chatForwardToTitle = 'chatForwardToTitle';
  static const chatInfoAlbum = 'chatInfoAlbum';
  static const chatInfoAutoDeleteMessages = 'chatInfoAutoDeleteMessages';
  static const chatInfoAutoDeleteOff = 'chatInfoAutoDeleteOff';
  static const chatInfoAutoDeleteOneDay = 'chatInfoAutoDeleteOneDay';
  static const chatInfoAutoDeleteOneMonth = 'chatInfoAutoDeleteOneMonth';
  static const chatInfoAutoDeleteSevenDays = 'chatInfoAutoDeleteSevenDays';
  static const chatInfoChatFolders = 'chatInfoChatFolders';
  static const chatFoldersManageTitle = 'chatFoldersManageTitle';
  static const chatFoldersLayout = 'chatFoldersLayout';
  static const chatFoldersLayoutTop = 'chatFoldersLayoutTop';
  static const chatFoldersLayoutSide = 'chatFoldersLayoutSide';
  static const chatFoldersEditTitle = 'chatFoldersEditTitle';
  static const chatFoldersIcon = 'chatFoldersIcon';
  static const chatFoldersColor = 'chatFoldersColor';
  static const chatFoldersColorPremiumHint = 'chatFoldersColorPremiumHint';
  static const chatFoldersIncludeTypes = 'chatFoldersIncludeTypes';
  static const chatFoldersExcludeTypes = 'chatFoldersExcludeTypes';
  static const chatFoldersIncludeContacts = 'chatFoldersIncludeContacts';
  static const chatFoldersIncludeNonContacts = 'chatFoldersIncludeNonContacts';
  static const chatFoldersIncludeBots = 'chatFoldersIncludeBots';
  static const chatFoldersIncludeGroups = 'chatFoldersIncludeGroups';
  static const chatFoldersIncludeChannels = 'chatFoldersIncludeChannels';
  static const chatFoldersExcludeMuted = 'chatFoldersExcludeMuted';
  static const chatFoldersExcludeRead = 'chatFoldersExcludeRead';
  static const chatFoldersExcludeArchived = 'chatFoldersExcludeArchived';
  static const chatFoldersIncludeChats = 'chatFoldersIncludeChats';
  static const chatFoldersExcludeChats = 'chatFoldersExcludeChats';
  static const chatFoldersLoadFailed = 'chatFoldersLoadFailed';
  static const chatFoldersSaveFailed = 'chatFoldersSaveFailed';
  static const chatFoldersDeleteTitle = 'chatFoldersDeleteTitle';
  static const chatFoldersDeleteMessage = 'chatFoldersDeleteMessage';
  static const chatFoldersDeleteFailed = 'chatFoldersDeleteFailed';
  static const chatFoldersReorderFailed = 'chatFoldersReorderFailed';
  static const chatInfoClear = 'chatInfoClear';
  static const chatInfoClearHistory = 'chatInfoClearHistory';
  static const chatInfoClearHistoryDescription =
      'chatInfoClearHistoryDescription';
  static const chatInfoClearHistoryIrreversibleWarning =
      'chatInfoClearHistoryIrreversibleWarning';
  static const chatInfoClearHistoryQuestion = 'chatInfoClearHistoryQuestion';
  static const chatInfoClearForEveryone = 'chatInfoClearForEveryone';
  static const chatInfoClearForMe = 'chatInfoClearForMe';
  static const chatInfoConfirmAgain = 'chatInfoConfirmAgain';
  static const chatInfoConfirmClearHistory = 'chatInfoConfirmClearHistory';
  static const chatInfoCreate = 'chatInfoCreate';
  static const chatInfoCreateFolderFailed = 'chatInfoCreateFolderFailed';
  static const chatInfoCreateFolderTitle = 'chatInfoCreateFolderTitle';
  static const chatInfoDiscussionGroup = 'chatInfoDiscussionGroup';
  static const chatInfoDisableExplicitFolderWarning =
      'chatInfoDisableExplicitFolderWarning';
  static const chatInfoFolderName = 'chatInfoFolderName';
  static const chatInfoFolderNameLabel = 'chatInfoFolderNameLabel';
  static const chatInfoGroupAlbum = 'chatInfoGroupAlbum';
  static const chatInfoGroupApps = 'chatInfoGroupApps';
  static const chatInfoGroupChat = 'chatInfoGroupChat';
  static const chatInfoGroupFiles = 'chatInfoGroupFiles';
  static const chatInfoGroupId = 'chatInfoGroupId';
  static const chatInfoGroupMembers = 'chatInfoGroupMembers';
  static const chatInfoGroupVideos = 'chatInfoGroupVideos';
  static const chatInfoLeaveGroup = 'chatInfoLeaveGroup';
  static const chatInfoLoadFoldersFailed = 'chatInfoLoadFoldersFailed';
  static const chatInfoManageGroup = 'chatInfoManageGroup';
  static const chatInfoMoveToGroupAssistant = 'chatInfoMoveToGroupAssistant';
  static const chatInfoNewFolder = 'chatInfoNewFolder';
  static const chatInfoNoFolders = 'chatInfoNoFolders';
  static const chatInfoNotSearchable = 'chatInfoNotSearchable';
  static const chatInfoPin = 'chatInfoPin';
  static const chatInfoPinChat = 'chatInfoPinChat';
  static const chatInfoPinFailed = 'chatInfoPinFailed';
  static const chatInfoPinFailedWithReason = 'chatInfoPinFailedWithReason';
  static const chatInfoPinLimit = 'chatInfoPinLimit';
  static const chatInfoPinLimitReachedError = 'chatInfoPinLimitReachedError';
  static const chatInfoPinnedHighlights = 'chatInfoPinnedHighlights';
  static const chatListLocalPinOnlyNotice = 'chatListLocalPinOnlyNotice';
  static const chatInfoRemove = 'chatInfoRemove';
  static const chatInfoSearchHistory = 'chatInfoSearchHistory';
  static const chatInfoSection = 'chatInfoSection';
  static const chatInfoShareLink = 'chatInfoShareLink';
  static const chatInfoPeerId = 'chatInfoPeerId';
  static const chatInfoSubscriberCount = 'chatInfoSubscriberCount';
  static const chatInfoTitle = 'chatInfoTitle';
  static const chatInlineSwitchButtonUnsupported =
      'chatInlineSwitchButtonUnsupported';
  static const chatJoinChannel = 'chatJoinChannel';
  static const chatJoinGroup = 'chatJoinGroup';
  static const chatJoinRequestPending = 'chatJoinRequestPending';
  static const chatJoinRequestSent = 'chatJoinRequestSent';
  static const chatJoinRequestApprove = 'chatJoinRequestApprove';
  static const chatJoinRequestDecline = 'chatJoinRequestDecline';
  static const chatJoinRequestApproved = 'chatJoinRequestApproved';
  static const chatJoinRequestDeclined = 'chatJoinRequestDeclined';
  static const chatJoinRequestActionFailed = 'chatJoinRequestActionFailed';
  static const chatJoinRequestsTitle = 'chatJoinRequestsTitle';
  static const chatJoinRequestsTitleWithCount =
      'chatJoinRequestsTitleWithCount';
  static const chatJoinRequestsBanner = 'chatJoinRequestsBanner';
  static const chatJoinRequestsEmpty = 'chatJoinRequestsEmpty';
  static const chatJoinRequestsLoadFailed = 'chatJoinRequestsLoadFailed';
  static const chatJoinRequestsApproveAll = 'chatJoinRequestsApproveAll';
  static const chatJoinRequestsDeclineAll = 'chatJoinRequestsDeclineAll';
  static const chatJoinRequestsApprovedAll = 'chatJoinRequestsApprovedAll';
  static const chatJoinRequestsDeclinedAll = 'chatJoinRequestsDeclinedAll';
  static const chatJoinRequestNotificationBody =
      'chatJoinRequestNotificationBody';
  static const chatJumpToMessageFailed = 'chatJumpToMessageFailed';
  static const chatListAddFriendOrGroup = 'chatListAddFriendOrGroup';
  static const chatListBlockedPlaceholder = 'chatListBlockedPlaceholder';
  static const chatListChannelName = 'chatListChannelName';
  static const chatListCreateChannel = 'chatListCreateChannel';
  static const chatListCreateChannelFailed = 'chatListCreateChannelFailed';
  static const chatListCreateGroup = 'chatListCreateGroup';
  static const chatListDeleteChatQuestion = 'chatListDeleteChatQuestion';
  static const chatListLeaveAndDeleteGroupConfirmation =
      'chatListLeaveAndDeleteGroupConfirmation';
  static const chatListMarkRead = 'chatListMarkRead';
  static const chatListMarkAllRead = 'chatListMarkAllRead';
  static const chatListMarkUnread = 'chatListMarkUnread';
  static const chatListMute = 'chatListMute';
  static const chatListMuteFor1Hour = 'chatListMuteFor1Hour';
  static const chatListMuteFor8Hours = 'chatListMuteFor8Hours';
  static const chatListMuteFor2Days = 'chatListMuteFor2Days';
  static const chatListMuteForever = 'chatListMuteForever';
  static const chatListArchive = 'chatListArchive';
  static const chatListUnarchive = 'chatListUnarchive';
  static const chatListAddToFolder = 'chatListAddToFolder';
  static const chatListDeleteChat = 'chatListDeleteChat';
  static const chatListNoChats = 'chatListNoChats';
  static const chatListProxySponsor = 'chatListProxySponsor';
  static const chatListProxySponsorJoin = 'chatListProxySponsorJoin';
  static const chatListUnpin = 'chatListUnpin';
  static const chatLoadingTopics = 'chatLoadingTopics';
  static const chatMeLabel = 'chatMeLabel';
  static const chatMemberCount = 'chatMemberCount';
  static const chatMemberCountOnline = 'chatMemberCountOnline';
  static const chatMembersRemoveFailedPermission =
      'chatMembersRemoveFailedPermission';
  static const chatMembersRemoveMemberConfirmation =
      'chatMembersRemoveMemberConfirmation';
  static const chatMembersRemoveMemberTitle = 'chatMembersRemoveMemberTitle';
  static const chatMembersTitleWithCount = 'chatMembersTitleWithCount';
  static const chatMenu = 'chatMenu';
  static const chatMessageInputPlaceholder = 'chatMessageInputPlaceholder';
  static const chatMessageRequired = 'chatMessageRequired';
  static const chatMessagesForwardedCount = 'chatMessagesForwardedCount';
  static const chatMessagesSavedCount = 'chatMessagesSavedCount';
  static const chatAppearanceColorful = 'chatAppearanceColorful';
  static const chatAppearanceSelectTheme = 'chatAppearanceSelectTheme';
  static const chatAppearanceNoTheme = 'chatAppearanceNoTheme';
  static const chatAppearanceSharedTheme = 'chatAppearanceSharedTheme';
  static const chatAppearanceShareWallpaper = 'chatAppearanceShareWallpaper';
  static const chatAppearanceBoostRequired = 'chatAppearanceBoostRequired';
  static const chatExportMedia = 'chatExportMedia';
  static const chatExportVoice = 'chatExportVoice';
  static const chatExportAnimations = 'chatExportAnimations';
  static const chatExportMaxSize = 'chatExportMaxSize';
  static const chatExportFrom = 'chatExportFrom';
  static const chatExportTo = 'chatExportTo';
  static const chatExportEarliest = 'chatExportEarliest';
  static const chatExportNow = 'chatExportNow';
  static const chatMenuDeleteConfirmation = 'chatMenuDeleteConfirmation';
  static const chatMenuMore = 'chatMenuMore';
  static const chatMenuExportText = 'chatMenuExportText';
  static const chatMenuExportArchive = 'chatMenuExportArchive';
  static const chatMenuEdit = 'chatMenuEdit';
  static const chatMenuExport = 'chatMenuExport';
  static const chatMenuExportPreparing = 'chatMenuExportPreparing';
  static const chatMenuExportFailed = 'chatMenuExportFailed';
  static const chatMenuWallpaper = 'chatMenuWallpaper';
  static const chatMenuTranslate = 'chatMenuTranslate';
  static const chatMoreActionsUnsupported = 'chatMoreActionsUnsupported';
  static const chatReportConfirm = 'chatReportConfirm';
  static const chatReportDetailsHint = 'chatReportDetailsHint';
  static const chatReportDetailsTitle = 'chatReportDetailsTitle';
  static const chatReportFailed = 'chatReportFailed';
  static const chatReportMessage = 'chatReportMessage';
  static const chatReportSelectMessages = 'chatReportSelectMessages';
  static const chatReportSent = 'chatReportSent';
  static const chatReportSkip = 'chatReportSkip';
  static const chatReportTitle = 'chatReportTitle';
  static const chatNewMessagesCount = 'chatNewMessagesCount';
  static const chatNewMessagesDivider = 'chatNewMessagesDivider';
  static const chatNoTopics = 'chatNoTopics';
  static const chatOffline = 'chatOffline';
  static const entityBadgeScam = 'entityBadgeScam';
  static const entityBadgeFake = 'entityBadgeFake';
  static const chatOnline = 'chatOnline';
  static const chatOnlineWithinMonth = 'chatOnlineWithinMonth';
  static const chatOnlineWithinWeek = 'chatOnlineWithinWeek';
  static const chatPeopleTyping = 'chatPeopleTyping';
  static const chatPeopleDoingAction = 'chatPeopleDoingAction';
  static const chatPickerChooseChat = 'chatPickerChooseChat';
  static const chatRecentlyOnline = 'chatRecentlyOnline';
  static const chatRequestToJoin = 'chatRequestToJoin';
  static const chatRestrictedAcknowledge = 'chatRestrictedAcknowledge';
  static const chatRestrictedLeaveFailed = 'chatRestrictedLeaveFailed';
  static const chatRestrictedTelegramTosMessage =
      'chatRestrictedTelegramTosMessage';
  static const chatRestrictedTitle = 'chatRestrictedTitle';
  static const chatPeerBlockedMessage = 'chatPeerBlockedMessage';
  static const chatPeerUnavailableMessage = 'chatPeerUnavailableMessage';
  static const deletedAccountName = 'deletedAccountName';
  static const deletedAccountStatus = 'deletedAccountStatus';
  static const chatDeletedAccountMessage = 'chatDeletedAccountMessage';
  static const chatUnblockUser = 'chatUnblockUser';
  static const chatActionBarAddContact = 'chatActionBarAddContact';
  static const chatActionBarBlock = 'chatActionBarBlock';
  static const chatActionBarBlockConfirmTitle =
      'chatActionBarBlockConfirmTitle';
  static const chatActionBarBlockConfirmMessage =
      'chatActionBarBlockConfirmMessage';
  static const chatActionBarReport = 'chatActionBarReport';
  static const chatActionBarReportSpam = 'chatActionBarReportSpam';
  static const chatActionBarSharePhone = 'chatActionBarSharePhone';
  static const chatActionBarDismiss = 'chatActionBarDismiss';
  static const manageUserTitle = 'manageUserTitle';
  static const manageUserBlockPrompt = 'manageUserBlockPrompt';
  static const manageUserReportSpam = 'manageUserReportSpam';
  static const manageUserDeleteChat = 'manageUserDeleteChat';
  static const manageUserBlockAction = 'manageUserBlockAction';
  static const accountInfoRegistered = 'accountInfoRegistered';
  static const accountInfoPhone = 'accountInfoPhone';
  static const accountInfoUnofficial = 'accountInfoUnofficial';
  static const addContactSheetTitle = 'addContactSheetTitle';
  static const addContactSheetHint = 'addContactSheetHint';
  static const addContactSheetNote = 'addContactSheetNote';
  static const addContactPhoneHidden = 'addContactPhoneHidden';
  static const addContactSharePhone = 'addContactSharePhone';
  static const addContactFailed = 'addContactFailed';
  static const contactEditTitle = 'contactEditTitle';
  static const contactNameRequired = 'contactNameRequired';
  static const contactNoteInfo = 'contactNoteInfo';
  static const contactSaved = 'contactSaved';
  static const contactDelete = 'contactDelete';
  static const contactDeleteConfirmMessage = 'contactDeleteConfirmMessage';
  static const contactSuggestPhoto = 'contactSuggestPhoto';
  static const contactSuggestPhotoSent = 'contactSuggestPhotoSent';
  static const contactSuggestPhotoFailed = 'contactSuggestPhotoFailed';
  static const contactSuggestBirthday = 'contactSuggestBirthday';
  static const contactSuggestBirthdaySent = 'contactSuggestBirthdaySent';
  static const chatSavedToSavedMessages = 'chatSavedToSavedMessages';
  static const chatSaveFailed = 'chatSaveFailed';
  static const chatSearchHistoryTitle = 'chatSearchHistoryTitle';
  static const chatSearchMessagePlaceholder = 'chatSearchMessagePlaceholder';
  static const chatSearchMessageResultLabel = 'chatSearchMessageResultLabel';
  static const chatSearchNoMessagesFound = 'chatSearchNoMessagesFound';
  static const chatSelectedMessagesCount = 'chatSelectedMessagesCount';
  static const chatSelectUntilHere = 'chatSelectUntilHere';
  static const chatsSearchBots = 'chatsSearchBots';
  static const chatsSearchClearRecent = 'chatsSearchClearRecent';
  static const chatsSearchClearRecentTitle = 'chatsSearchClearRecentTitle';
  static const chatsSearchClearRecentMessage = 'chatsSearchClearRecentMessage';
  static const chatsSearchNoResults = 'chatsSearchNoResults';
  static const chatsSearchFrequentContacts = 'chatsSearchFrequentContacts';
  static const chatsSearchPeople = 'chatsSearchPeople';
  static const chatsSearchPlaceholder = 'chatsSearchPlaceholder';
  static const chatsSearchPublicGroupsAndChannels =
      'chatsSearchPublicGroupsAndChannels';
  static const chatsSearchRecent = 'chatsSearchRecent';
  static const chatsSearchSectionChats = 'chatsSearchSectionChats';
  static const chatsSearchSectionMessages = 'chatsSearchSectionMessages';
  static const chatStickerAddSuccess = 'chatStickerAddSuccess';
  static const chatTodoSetFailed = 'chatTodoSetFailed';
  static const chatTodoSetSuccess = 'chatTodoSetSuccess';
  static const chatTodoUnsetFailed = 'chatTodoUnsetFailed';
  static const chatTodoUnsetSuccess = 'chatTodoUnsetSuccess';
  static const chatPinForBoth = 'chatPinForBoth';
  static const chatPinForMe = 'chatPinForMe';
  static const chatPinMessageTitle = 'chatPinMessageTitle';
  static const chatPinNotifyAll = 'chatPinNotifyAll';
  static const chatPinSilently = 'chatPinSilently';
  static const chatPinnedCount = 'chatPinnedCount';
  static const chatPinnedMessageBar = 'chatPinnedMessageBar';
  static const chatUnpinFailed = 'chatUnpinFailed';
  static const chatUnpinMessage = 'chatUnpinMessage';
  static const chatUnpinned = 'chatUnpinned';
  static const chatTranslateFailed = 'chatTranslateFailed';
  static const chatTyping = 'chatTyping';
  static const chatUnmute = 'chatUnmute';
  static const chatUserFallbackName = 'chatUserFallbackName';
  static const chatUserLeftGroup = 'chatUserLeftGroup';
  static const chatUsersJoinedGroup = 'chatUsersJoinedGroup';
  static const chatUserTyping = 'chatUserTyping';
  static const chatUserDoingAction = 'chatUserDoingAction';
  static const chatVideoPlaceholder = 'chatVideoPlaceholder';
  static const chatYouAreMuted = 'chatYouAreMuted';
  static const chatYouWereRemovedFromGroup = 'chatYouWereRemovedFromGroup';
  static const checklistComposerAddTask = 'checklistComposerAddTask';
  static const checklistComposerNewChecklistTitle =
      'checklistComposerNewChecklistTitle';
  static const checklistComposerPremiumLimitHint =
      'checklistComposerPremiumLimitHint';
  static const checklistComposerTaskLabel = 'checklistComposerTaskLabel';
  static const checklistComposerTitleLabel = 'checklistComposerTitleLabel';
  static const checklistGroupLabel = 'checklistGroupLabel';
  static const checklistProgress = 'checklistProgress';
  static const pollQuizLabel = 'pollQuizLabel';
  static const pollAnonymousLabel = 'pollAnonymousLabel';
  static const pollPublicLabel = 'pollPublicLabel';
  static const pollMultipleLabel = 'pollMultipleLabel';
  static const pollEndedLabel = 'pollEndedLabel';
  static const pollCorrectLabel = 'pollCorrectLabel';
  static const pollWrongLabel = 'pollWrongLabel';
  static const pollSubmitVotes = 'pollSubmitVotes';
  static const paidMediaLabel = 'paidMediaLabel';
  static const testInvoiceLabel = 'testInvoiceLabel';
  static const checklistMarkDone = 'checklistMarkDone';
  static const checklistToggleFailed = 'checklistToggleFailed';
  static const commonUiDraftBadge = 'commonUiDraftBadge';
  static const commonUiGroupOwner = 'commonUiGroupOwner';
  static const commonUiMentionedBySomeoneBadge =
      'commonUiMentionedBySomeoneBadge';
  static const commonUiMentionMeBadge = 'commonUiMentionMeBadge';
  static const commonUiNewFileBadge = 'commonUiNewFileBadge';
  static const commonUiUnreadReactionBadge = 'commonUiUnreadReactionBadge';
  static const composerAnimatedEmojiPreview = 'composerAnimatedEmojiPreview';
  static const composerAudio = 'composerAudio';
  static const composerCamera = 'composerCamera';
  static const desktopCameraRecordingHint = 'desktopCameraRecordingHint';
  static const desktopCameraUnavailable = 'desktopCameraUnavailable';
  static const composerChecklist = 'composerChecklist';
  static const composerClipboardNoImage = 'composerClipboardNoImage';
  static const composerDropToSend = 'composerDropToSend';
  static const composerFilePreview = 'composerFilePreview';
  static const composerFormatBold = 'composerFormatBold';
  static const composerFormatClear = 'composerFormatClear';
  static const composerFormatDate = 'composerFormatDate';
  static const composerFormatDateAndTime = 'composerFormatDateAndTime';
  static const composerFormatDateIncludeTime = 'composerFormatDateIncludeTime';
  static const composerFormatDateOnly = 'composerFormatDateOnly';
  static const dateEntityCreateReminder = 'dateEntityCreateReminder';
  static const dateEntityAddToCalendar = 'dateEntityAddToCalendar';
  static const dateEntityActionFailed = 'dateEntityActionFailed';
  static const composerFormatItalic = 'composerFormatItalic';
  static const composerFormatLink = 'composerFormatLink';
  static const composerFormatLinkConfirm = 'composerFormatLinkConfirm';
  static const composerFormatLinkHint = 'composerFormatLinkHint';
  static const composerFormatLinkInvalid = 'composerFormatLinkInvalid';
  static const composerFormatLinkTitle = 'composerFormatLinkTitle';
  static const composerFormatMonospace = 'composerFormatMonospace';
  static const composerFormatQuote = 'composerFormatQuote';
  static const composerFormatSpoiler = 'composerFormatSpoiler';
  static const composerFormatStrikethrough = 'composerFormatStrikethrough';
  static const composerFormatUnderline = 'composerFormatUnderline';
  static const composerHoldToTalk = 'composerHoldToTalk';
  static const composerImage = 'composerImage';
  static const composerImagePreview = 'composerImagePreview';
  static const composerLoadingEmoji = 'composerLoadingEmoji';
  static const composerLocation = 'composerLocation';
  static const composerLocationPreview = 'composerLocationPreview';
  static const composerMarkdownSupportHint = 'composerMarkdownSupportHint';
  static const composerMicrophonePermissionRequired =
      'composerMicrophonePermissionRequired';
  static const composerMicrophonePermissionSettings =
      'composerMicrophonePermissionSettings';
  static const composerNoEmoji = 'composerNoEmoji';
  static const composerOpenAttachmentFailed = 'composerOpenAttachmentFailed';
  static const composerMessageTypeNotAllowed = 'composerMessageTypeNotAllowed';
  static const composerOpenMenu = 'composerOpenMenu';
  static const composerPaidMessageCost = 'composerPaidMessageCost';
  static const composerPastedImageReadFailed = 'composerPastedImageReadFailed';
  static const composerTextNotAllowed = 'composerTextNotAllowed';
  static const composerPickerEmoji = 'composerPickerEmoji';
  static const composerShowKeyboard = 'composerShowKeyboard';
  static const composerPickerFavorites = 'composerPickerFavorites';
  static const composerPickerGif = 'composerPickerGif';
  static const composerPickerGifEmpty = 'composerPickerGifEmpty';
  static const composerPickerRecent = 'composerPickerRecent';
  static const composerPickerSearch = 'composerPickerSearch';
  static const composerPickerStickers = 'composerPickerStickers';
  static const composerPoll = 'composerPoll';
  static const composerReleaseFingerToCancel = 'composerReleaseFingerToCancel';
  static const composerReleaseToSendSlideToCancel =
      'composerReleaseToSendSlideToCancel';
  static const composerRichText = 'composerRichText';
  static const composerRichTextMessageTitle = 'composerRichTextMessageTitle';
  static const composerScheduleCancelled = 'composerScheduleCancelled';
  static const composerScheduleConfirm = 'composerScheduleConfirm';
  static const composerSchedulePickTime = 'composerSchedulePickTime';
  static const composerScheduleSend = 'composerScheduleSend';
  static const composerScheduleSet = 'composerScheduleSet';
  static const composerLinkPreviewLoading = 'composerLinkPreviewLoading';
  static const composerLinkPreviewOff = 'composerLinkPreviewOff';
  static const composerLinkPreviewRestore = 'composerLinkPreviewRestore';
  static const resourcePlazaTitle = 'resourcePlazaTitle';
  static const resourceTabMine = 'resourceTabMine';
  static const resourceSearchHint = 'resourceSearchHint';
  static const resourceCatAll = 'resourceCatAll';
  static const resourceCatTech = 'resourceCatTech';
  static const resourceCatTools = 'resourceCatTools';
  static const resourceCatNews = 'resourceCatNews';
  static const resourceCatLearning = 'resourceCatLearning';
  static const resourceCatLife = 'resourceCatLife';
  static const resourceCatCommunity = 'resourceCatCommunity';
  static const resourceCatBots = 'resourceCatBots';
  static const resourceCatEntertainment = 'resourceCatEntertainment';
  static const resourceCatGaming = 'resourceCatGaming';
  static const resourceCatAnime = 'resourceCatAnime';
  static const resourceCatMusic = 'resourceCatMusic';
  static const resourceCatMovies = 'resourceCatMovies';
  static const resourceCatCrypto = 'resourceCatCrypto';
  static const resourceCatProgramming = 'resourceCatProgramming';
  static const resourceCatDesign = 'resourceCatDesign';
  static const resourceCatFood = 'resourceCatFood';
  static const resourceCatTravel = 'resourceCatTravel';
  static const resourceCatSports = 'resourceCatSports';
  static const resourceFavorites = 'resourceFavorites';
  static const resourceRecent = 'resourceRecent';
  static const resourceMyGroups = 'resourceMyGroups';
  static const resourceEmpty = 'resourceEmpty';
  static const resourceCatalogLoading = 'resourceCatalogLoading';
  static const resourceCatalogRetry = 'resourceCatalogRetry';
  static const resourcePromoted = 'resourcePromoted';
  static const resourcePromoDaysLeft = 'resourcePromoDaysLeft';
  static const resourcePromoEnded = 'resourcePromoEnded';
  static const resourceJoin = 'resourceJoin';
  static const resourceOpen = 'resourceOpen';
  static const resourceJoined = 'resourceJoined';
  static const resourceFavorite = 'resourceFavorite';
  static const resourceRecommended = 'resourceRecommended';
  static const resourcePromoCopied = 'resourcePromoCopied';
  static const resourceOpenFailed = 'resourceOpenFailed';
  static const resourcePromoteGroup = 'resourcePromoteGroup';
  static const resourcePromoteHint = 'resourcePromoteHint';
  static const resourcePromoDefault = 'resourcePromoDefault';
  static const resourcePromoFooter = 'resourcePromoFooter';
  static const resourceCopyPromo = 'resourceCopyPromo';
  static const resourceSharePromo = 'resourceSharePromo';
  static const resourceApplyListing = 'resourceApplyListing';
  static const resourceApplyCategory = 'resourceApplyCategory';
  static const resourceApplyDescription = 'resourceApplyDescription';
  static const resourceApplySubmitted = 'resourceApplySubmitted';
  static const resourceSubmitUpdate = 'resourceSubmitUpdate';
  static const resourceApplyUpdated = 'resourceApplyUpdated';
  static const resourceAvatarRefresh = 'resourceAvatarRefresh';
  static const resourceAvatarRefreshed = 'resourceAvatarRefreshed';
  static const resourceAvatarRefreshFailed = 'resourceAvatarRefreshFailed';
  static const resourceRefreshBotRequired = 'resourceRefreshBotRequired';
  static const resourceSubmissionPending = 'resourceSubmissionPending';
  static const resourceSubmissionListed = 'resourceSubmissionListed';
  static const resourceBindingTitle = 'resourceBindingTitle';
  static const resourceBindingSubtitle = 'resourceBindingSubtitle';
  static const resourceBindingBoundAs = 'resourceBindingBoundAs';
  static const resourceBindingDone = 'resourceBindingDone';
  static const resourceBindingUnbind = 'resourceBindingUnbind';
  static const resourceBindingUnbindConfirm = 'resourceBindingUnbindConfirm';
  static const resourceBindingCancel = 'resourceBindingCancel';
  static const resourceBindingSuccess = 'resourceBindingSuccess';
  static const resourceBindingExpired = 'resourceBindingExpired';
  static const resourceBindingExpiredHint = 'resourceBindingExpiredHint';
  static const resourceBindingRetry = 'resourceBindingRetry';
  static const resourceBindingWaiting = 'resourceBindingWaiting';
  static const resourceBindingWaitingHint = 'resourceBindingWaitingHint';
  static const resourceBindingSteps = 'resourceBindingSteps';
  static const resourceBindingOpen = 'resourceBindingOpen';
  static const resourceBindingCopyLink = 'resourceBindingCopyLink';
  static const resourceBindingCopied = 'resourceBindingCopied';
  static const resourceBindingStep1 = 'resourceBindingStep1';
  static const resourceBindingStep2 = 'resourceBindingStep2';
  static const resourceBindingStep3 = 'resourceBindingStep3';
  static const resourceBindingStart = 'resourceBindingStart';
  static const resourceBindingFailed = 'resourceBindingFailed';
  static const resourceBindingOpenFailed = 'resourceBindingOpenFailed';
  static const resourcePromoBindHint = 'resourcePromoBindHint';
  static const resourcePromoBindNow = 'resourcePromoBindNow';
  static const resourcePromoBoundNote = 'resourcePromoBoundNote';
  static const resourceRefreshStatus = 'resourceRefreshStatus';
  static const resourceSubmissionDetail = 'resourceSubmissionDetail';
  static const resourceSubmissionReviewNote = 'resourceSubmissionReviewNote';
  static const resourceSubmissionCategory = 'resourceSubmissionCategory';
  static const resourceSubmissionTime = 'resourceSubmissionTime';
  static const resourceReferralCopy = 'resourceReferralCopy';
  static const resourceReferralCopied = 'resourceReferralCopied';
  static const resourceReferralCreateFailed = 'resourceReferralCreateFailed';
  static const resourceMetricsTitle = 'resourceMetricsTitle';
  static const resourceMetricsOpens = 'resourceMetricsOpens';
  static const resourceMetricsViews = 'resourceMetricsViews';
  static const resourceMetricsJoins = 'resourceMetricsJoins';
  static const resourceMetricsInstalls = 'resourceMetricsInstalls';
  static const resourceMetricsScore = 'resourceMetricsScore';
  static const resourceMetricsRefresh = 'resourceMetricsRefresh';
  static const resourceMetricsEmpty = 'resourceMetricsEmpty';
  static const resourceKindGroup = 'resourceKindGroup';
  static const resourceKindChannel = 'resourceKindChannel';
  static const resourceKindBot = 'resourceKindBot';
  static const resourcePromoBindRequired = 'resourcePromoBindRequired';
  static const resourcePromoteOwnerOnly = 'resourcePromoteOwnerOnly';
  static const resourcePromoteGuideTitle = 'resourcePromoteGuideTitle';
  static const resourcePromoteGuideHint = 'resourcePromoteGuideHint';
  static const resourcePromoteGuideListedTitle =
      'resourcePromoteGuideListedTitle';
  static const resourcePromoteGuideListedHint =
      'resourcePromoteGuideListedHint';
  static const resourcePromoteGuideOpen = 'resourcePromoteGuideOpen';
  static const resourcePromoteGuideBot = 'resourcePromoteGuideBot';
  static const resourceSourceCollected = 'resourceSourceCollected';
  static const resourceSourceSubmitted = 'resourceSourceSubmitted';
  static const resourcePromoteGuideCollectedTitle =
      'resourcePromoteGuideCollectedTitle';
  static const resourcePromoteGuideCollectedHint =
      'resourcePromoteGuideCollectedHint';
  static const resourcePrepTitle = 'resourcePrepTitle';
  static const resourcePrepBindDone = 'resourcePrepBindDone';
  static const resourcePrepBindTodo = 'resourcePrepBindTodo';
  static const resourcePrepBotDone = 'resourcePrepBotDone';
  static const resourcePrepBotTodo = 'resourcePrepBotTodo';
  static const resourcePrepBotSkip = 'resourcePrepBotSkip';
  static const resourcePrepOwnerDone = 'resourcePrepOwnerDone';
  static const resourcePrepOwnerTodo = 'resourcePrepOwnerTodo';
  static const resourcePrepGo = 'resourcePrepGo';
  static const resourceLanguage = 'resourceLanguage';
  static const resourceLanguageZh = 'resourceLanguageZh';
  static const resourceLanguageEn = 'resourceLanguageEn';
  static const resourceLanguageOther = 'resourceLanguageOther';
  static const resourcePrepBotFirst = 'resourcePrepBotFirst';
  static const resourcePrepOwnerFailed = 'resourcePrepOwnerFailed';
  static const peerProfileActionPromote = 'peerProfileActionPromote';
  static const peerProfileActionRefreshListing =
      'peerProfileActionRefreshListing';
  static const resourceBindingMismatch = 'resourceBindingMismatch';
  static const resourceBindingMismatchHint = 'resourceBindingMismatchHint';
  static const resourcePrimaryKind = 'resourcePrimaryKind';
  static const resourceKindLockedHint = 'resourceKindLockedHint';
  static const resourceSecondaryCategory = 'resourceSecondaryCategory';
  static const resourceAiPolish = 'resourceAiPolish';
  static const resourceAiPolishing = 'resourceAiPolishing';
  static const resourceAiPolishDone = 'resourceAiPolishDone';
  static const resourceAiPolishFailed = 'resourceAiPolishFailed';
  static const resourceAiNoContent = 'resourceAiNoContent';
  static const resourceDescEmpty = 'resourceDescEmpty';
  static const resourceInviteLink = 'resourceInviteLink';
  static const resourceInviteLinkHint = 'resourceInviteLinkHint';
  static const resourceInviteInvalid = 'resourceInviteInvalid';
  static const resourceCaptchaTitle = 'resourceCaptchaTitle';
  static const resourceCaptchaHint = 'resourceCaptchaHint';
  static const resourceCaptchaAnswer = 'resourceCaptchaAnswer';
  static const resourceCaptchaConfirm = 'resourceCaptchaConfirm';
  static const resourceCaptchaCancel = 'resourceCaptchaCancel';
  static const resourceCaptchaFailed = 'resourceCaptchaFailed';
  static const resourceSubmitCancelled = 'resourceSubmitCancelled';
  static const resourceApplyFailed = 'resourceApplyFailed';
  static const resourceInstallAsk = 'resourceInstallAsk';
  static const resourceInstallHint = 'resourceInstallHint';
  static const resourceInstallPick = 'resourceInstallPick';
  static const resourceInstallThanked = 'resourceInstallThanked';
  static const resourceInstallSkipped = 'resourceInstallSkipped';
  static const resourceInstallLink = 'resourceInstallLink';
  static const resourceInstallLinkCopied = 'resourceInstallLinkCopied';
  static const resourceMotivationPending = 'resourceMotivationPending';
  static const resourceMotivationListed = 'resourceMotivationListed';
  static const resourceClaimTitle = 'resourceClaimTitle';
  static const resourceClaimHint = 'resourceClaimHint';
  static const resourceClaimedByMe = 'resourceClaimedByMe';
  static const resourceClaimedOther = 'resourceClaimedOther';
  static const resourceClaimPending = 'resourceClaimPending';
  static const resourceClaimRejected = 'resourceClaimRejected';
  static const resourceClaimBindFirst = 'resourceClaimBindFirst';
  static const resourceClaimOwnerOnly = 'resourceClaimOwnerOnly';
  static const resourceClaimPickChat = 'resourceClaimPickChat';
  static const resourceClaimChatMismatch = 'resourceClaimChatMismatch';
  static const resourceClaimSubmit = 'resourceClaimSubmit';
  static const resourceClaimSubmitted = 'resourceClaimSubmitted';
  static const resourceClaimAlready = 'resourceClaimAlready';
  static const resourceClaimFailed = 'resourceClaimFailed';
  static const starsReactionTitle = 'starsReactionTitle';
  static const starsReactionSend = 'starsReactionSend';
  static const starsReactionRemove = 'starsReactionRemove';
  static const starsReactionRegular = 'starsReactionRegular';
  static const starsReactionAnonymous = 'starsReactionAnonymous';
  static const starsReactionOnBehalfOf = 'starsReactionOnBehalfOf';
  static const starsReactionInsufficient = 'starsReactionInsufficient';
  static const starsReactionUnavailable = 'starsReactionUnavailable';
  static const ownerAdsTitle = 'ownerAdsTitle';
  static const ownerAdsTitleField = 'ownerAdsTitleField';
  static const ownerAdsText = 'ownerAdsText';
  static const ownerAdsNew = 'ownerAdsNew';
  static const ownerAdsDelete = 'ownerAdsDelete';
  static const ownerAdsDragHint = 'ownerAdsDragHint';
  static const ownerAdsLabel = 'ownerAdsLabel';
  static const ownerAdsReport = 'ownerAdsReport';
  static const ownerAdsReported = 'ownerAdsReported';
  static const ownerAdsImage = 'ownerAdsImage';
  static const ownerAdsCta = 'ownerAdsCta';
  static const ownerAdsLink = 'ownerAdsLink';
  static const ownerAdsEmpty = 'ownerAdsEmpty';
  static const ownerAdsSlotBanner = 'ownerAdsSlotBanner';
  static const ownerAdsSlotFeed = 'ownerAdsSlotFeed';
  static const ownerAdsSlotInterstitial = 'ownerAdsSlotInterstitial';
  static const ownerAdsSlotBottom = 'ownerAdsSlotBottom';
  static const ownerAdsEditBottom = 'ownerAdsEditBottom';
  static const ownerAdsActionLink = 'ownerAdsActionLink';
  static const ownerAdsActionSendText = 'ownerAdsActionSendText';
  static const ownerAdsSendTextHint = 'ownerAdsSendTextHint';
  static const ownerAdsChatPreview = 'ownerAdsChatPreview';
  static const ownerAdsBackToEdit = 'ownerAdsBackToEdit';
  static const ownerAdsAddToSlot = 'ownerAdsAddToSlot';
  static const ownerAdsLinkInvalid = 'ownerAdsLinkInvalid';
  static const ownerAdsSaved = 'ownerAdsSaved';
  static const ownerAdsLinkPlaceholder = 'ownerAdsLinkPlaceholder';
  static const ownerAdsTitleRequired = 'ownerAdsTitleRequired';
  static const resourceClaimReviewNote = 'resourceClaimReviewNote';
  static const resourceClaimedHint = 'resourceClaimedHint';
  static const resourceMyClaims = 'resourceMyClaims';
  static const resourceClaimSource = 'resourceClaimSource';
  static const resourceLangAll = 'resourceLangAll';
  static const resourceLangZh = 'resourceLangZh';
  static const resourceLangEn = 'resourceLangEn';
  static const resourceLangOther = 'resourceLangOther';
  static const resourceOpenLoginRequired = 'resourceOpenLoginRequired';
  static const resourceOpenRetry = 'resourceOpenRetry';
  static const resourceOpenRateLimited = 'resourceOpenRateLimited';
  static const resourceBotInviteTitle = 'resourceBotInviteTitle';
  static const resourceBotInviteSubtitle = 'resourceBotInviteSubtitle';
  static const resourceBotInviteStep1 = 'resourceBotInviteStep1';
  static const resourceBotInviteStep1Channel = 'resourceBotInviteStep1Channel';
  static const resourceBotInviteStep2 = 'resourceBotInviteStep2';
  static const resourceBotInviteStep3 = 'resourceBotInviteStep3';
  static const resourceBotInviteCopy = 'resourceBotInviteCopy';
  static const resourceBotInviteCopied = 'resourceBotInviteCopied';
  static const resourceBotInviteOpen = 'resourceBotInviteOpen';
  static const resourceBotInviteOpenFailed = 'resourceBotInviteOpenFailed';
  static const resourceBotInviteVerify = 'resourceBotInviteVerify';
  static const resourceBotInviteVerifying = 'resourceBotInviteVerifying';
  static const resourceBotInviteNeedAdmin = 'resourceBotInviteNeedAdmin';
  static const resourceBotInviteTimeout = 'resourceBotInviteTimeout';
  static const peerProfileActionAddToGroupOrChannel =
      'peerProfileActionAddToGroupOrChannel';
  static const botPermTitle = 'botPermTitle';
  static const botPermGroupMember = 'botPermGroupMember';
  static const botPermGroupAdmin = 'botPermGroupAdmin';
  static const botPermChannelAdmin = 'botPermChannelAdmin';
  static const botPermMemberHint = 'botPermMemberHint';
  static const botPermConfirm = 'botPermConfirm';
  static const botPermCancel = 'botPermCancel';
  static const botPermAdded = 'botPermAdded';
  static const botPermFailed = 'botPermFailed';
  static const botPermAddFailed = 'botPermAddFailed';
  static const botPermPromoteFailed = 'botPermPromoteFailed';
  static const botPermPostMessages = 'botPermPostMessages';
  static const botPermEditMessages = 'botPermEditMessages';
  static const botPermDeleteMessages = 'botPermDeleteMessages';
  static const botPermInviteUsers = 'botPermInviteUsers';
  static const botPermPinMessages = 'botPermPinMessages';
  static const botPermRestrictMembers = 'botPermRestrictMembers';
  static const botPermChangeInfo = 'botPermChangeInfo';
  static const botPermManageVideoChats = 'botPermManageVideoChats';
  static const botPermManageChat = 'botPermManageChat';
  static const botEditTitle = 'botEditTitle';
  static const botEditSave = 'botEditSave';
  static const botEditSaved = 'botEditSaved';
  static const botEditSaveFailed = 'botEditSaveFailed';
  static const botEditNameRequired = 'botEditNameRequired';
  static const botEditNoUsernames = 'botEditNoUsernames';
  static const botEditChangePhoto = 'botEditChangePhoto';
  static const botEditChangeVideoPhoto = 'botEditChangeVideoPhoto';
  static const botEditRemovePhoto = 'botEditRemovePhoto';
  static const botEditPhotoUpdated = 'botEditPhotoUpdated';
  static const botEditPhotoFailed = 'botEditPhotoFailed';
  static const botEditName = 'botEditName';
  static const botEditAbout = 'botEditAbout';
  static const botEditDescription = 'botEditDescription';
  static const botEditUsernames = 'botEditUsernames';
  static const botEditPrimary = 'botEditPrimary';
  static const botEditCommands = 'botEditCommands';
  static const botEditMediaPreviews = 'botEditMediaPreviews';
  static const botEditBotFather = 'botEditBotFather';
  static const botEditBotFatherSettings = 'botEditBotFatherSettings';
  static const botEditMoveUp = 'botEditMoveUp';
  static const botEditMoveDown = 'botEditMoveDown';
  static const composerScheduledEmpty = 'composerScheduledEmpty';
  static const composerScheduledMessages = 'composerScheduledMessages';
  static const composerScheduleIn1Hour = 'composerScheduleIn1Hour';
  static const composerScheduleTonight = 'composerScheduleTonight';
  static const composerScheduleTomorrowMorning =
      'composerScheduleTomorrowMorning';
  static const composerScheduleWhenOnline = 'composerScheduleWhenOnline';
  static const composerScheduleReschedule = 'composerScheduleReschedule';
  static const composerScheduleFailed = 'composerScheduleFailed';
  static const composerSend = 'composerSend';
  static const composerSendPaidMessageQuestion =
      'composerSendPaidMessageQuestion';
  static const composerVideoCall = 'composerVideoCall';
  static const composerVoiceCall = 'composerVoiceCall';
  static const composerVoicePreview = 'composerVoicePreview';
  static const confirmOk = 'confirmOk';
  static const connectionConnecting = 'connectionConnecting';
  static const connectionConnectingToProxy = 'connectionConnectingToProxy';
  static const connectionUpdating = 'connectionUpdating';
  static const connectionWaitingForNetwork = 'connectionWaitingForNetwork';
  static const contactsFriends = 'contactsFriends';
  static const contactsLoading = 'contactsLoading';
  static const contactsNoBots = 'contactsNoBots';
  static const contactsLoadFailed = 'contactsLoadFailed';
  static const contactsNoChannels = 'contactsNoChannels';
  static const contactsNoContacts = 'contactsNoContacts';
  static const contactsNoGroupChats = 'contactsNoGroupChats';
  static const countryAD = 'countryAD';
  static const countryAE = 'countryAE';
  static const countryAF = 'countryAF';
  static const countryAL = 'countryAL';
  static const countryAM = 'countryAM';
  static const countryAO = 'countryAO';
  static const countryAR = 'countryAR';
  static const countryAT = 'countryAT';
  static const countryAU = 'countryAU';
  static const countryAZ = 'countryAZ';
  static const countryBA = 'countryBA';
  static const countryBD = 'countryBD';
  static const countryBE = 'countryBE';
  static const countryBF = 'countryBF';
  static const countryBG = 'countryBG';
  static const countryBH = 'countryBH';
  static const countryBJ = 'countryBJ';
  static const countryBN = 'countryBN';
  static const countryBO = 'countryBO';
  static const countryBR = 'countryBR';
  static const countryBT = 'countryBT';
  static const countryBW = 'countryBW';
  static const countryBY = 'countryBY';
  static const countryBZ = 'countryBZ';
  static const countryCA = 'countryCA';
  static const countryCD = 'countryCD';
  static const countryCG = 'countryCG';
  static const countryCH = 'countryCH';
  static const countryCI = 'countryCI';
  static const countryCL = 'countryCL';
  static const countryCM = 'countryCM';
  static const countryCN = 'countryCN';
  static const countryCO = 'countryCO';
  static const countryCR = 'countryCR';
  static const countryCU = 'countryCU';
  static const countryCY = 'countryCY';
  static const countryCZ = 'countryCZ';
  static const countryDE = 'countryDE';
  static const countryDK = 'countryDK';
  static const countryDZ = 'countryDZ';
  static const countryEC = 'countryEC';
  static const countryEE = 'countryEE';
  static const countryEG = 'countryEG';
  static const countryES = 'countryES';
  static const countryET = 'countryET';
  static const countryFI = 'countryFI';
  static const countryFJ = 'countryFJ';
  static const countryFR = 'countryFR';
  static const countryGA = 'countryGA';
  static const countryGB = 'countryGB';
  static const countryGE = 'countryGE';
  static const countryGH = 'countryGH';
  static const countryGN = 'countryGN';
  static const countryGR = 'countryGR';
  static const countryGT = 'countryGT';
  static const countryGY = 'countryGY';
  static const countryHK = 'countryHK';
  static const countryHN = 'countryHN';
  static const countryHR = 'countryHR';
  static const countryHT = 'countryHT';
  static const countryHU = 'countryHU';
  static const countryID = 'countryID';
  static const countryIE = 'countryIE';
  static const countryIL = 'countryIL';
  static const countryIN = 'countryIN';
  static const countryIQ = 'countryIQ';
  static const countryIR = 'countryIR';
  static const countryIS = 'countryIS';
  static const countryIT = 'countryIT';
  static const countryJO = 'countryJO';
  static const countryJP = 'countryJP';
  static const countryKE = 'countryKE';
  static const countryKG = 'countryKG';
  static const countryKH = 'countryKH';
  static const countryKP = 'countryKP';
  static const countryKR = 'countryKR';
  static const countryKW = 'countryKW';
  static const countryKZ = 'countryKZ';
  static const countryLA = 'countryLA';
  static const countryLB = 'countryLB';
  static const countryLI = 'countryLI';
  static const countryLK = 'countryLK';
  static const countryLT = 'countryLT';
  static const countryLU = 'countryLU';
  static const countryLV = 'countryLV';
  static const countryLY = 'countryLY';
  static const countryMA = 'countryMA';
  static const countryMC = 'countryMC';
  static const countryMD = 'countryMD';
  static const countryME = 'countryME';
  static const countryMG = 'countryMG';
  static const countryMK = 'countryMK';
  static const countryML = 'countryML';
  static const countryMM = 'countryMM';
  static const countryMN = 'countryMN';
  static const countryMO = 'countryMO';
  static const countryMR = 'countryMR';
  static const countryMT = 'countryMT';
  static const countryMU = 'countryMU';
  static const countryMV = 'countryMV';
  static const countryMW = 'countryMW';
  static const countryMX = 'countryMX';
  static const countryMY = 'countryMY';
  static const countryMZ = 'countryMZ';
  static const countryNA = 'countryNA';
  static const countryNE = 'countryNE';
  static const countryNG = 'countryNG';
  static const countryNI = 'countryNI';
  static const countryNL = 'countryNL';
  static const countryNO = 'countryNO';
  static const countryNP = 'countryNP';
  static const countryNZ = 'countryNZ';
  static const countryOM = 'countryOM';
  static const countryPA = 'countryPA';
  static const countryPE = 'countryPE';
  static const countryPG = 'countryPG';
  static const countryPH = 'countryPH';
  static const countryPickerCancel = 'countryPickerCancel';
  static const countryPickerSearchPlaceholder =
      'countryPickerSearchPlaceholder';
  static const countryPickerSelectCountryOrRegion =
      'countryPickerSelectCountryOrRegion';
  static const countryPK = 'countryPK';
  static const countryPL = 'countryPL';
  static const countryPS = 'countryPS';
  static const countryPT = 'countryPT';
  static const countryPY = 'countryPY';
  static const countryQA = 'countryQA';
  static const countryRO = 'countryRO';
  static const countryRS = 'countryRS';
  static const countryRU = 'countryRU';
  static const countryRW = 'countryRW';
  static const countrySA = 'countrySA';
  static const countrySB = 'countrySB';
  static const countrySD = 'countrySD';
  static const countrySE = 'countrySE';
  static const countrySG = 'countrySG';
  static const countrySI = 'countrySI';
  static const countrySK = 'countrySK';
  static const countrySM = 'countrySM';
  static const countrySN = 'countrySN';
  static const countrySO = 'countrySO';
  static const countrySR = 'countrySR';
  static const countrySS = 'countrySS';
  static const countrySV = 'countrySV';
  static const countrySY = 'countrySY';
  static const countryTD = 'countryTD';
  static const countryTG = 'countryTG';
  static const countryTH = 'countryTH';
  static const countryTJ = 'countryTJ';
  static const countryTL = 'countryTL';
  static const countryTM = 'countryTM';
  static const countryTN = 'countryTN';
  static const countryTO = 'countryTO';
  static const countryTR = 'countryTR';
  static const countryTW = 'countryTW';
  static const countryTZ = 'countryTZ';
  static const countryUA = 'countryUA';
  static const countryUG = 'countryUG';
  static const countryUS = 'countryUS';
  static const countryUY = 'countryUY';
  static const countryUZ = 'countryUZ';
  static const countryVE = 'countryVE';
  static const countryVN = 'countryVN';
  static const countryVU = 'countryVU';
  static const countryWS = 'countryWS';
  static const countryXK = 'countryXK';
  static const countryYE = 'countryYE';
  static const countryZA = 'countryZA';
  static const countryZM = 'countryZM';
  static const countryZW = 'countryZW';
  static const createChannelCopied = 'createChannelCopied';
  static const createChannelDescription = 'createChannelDescription';
  static const createChannelDescriptionHint = 'createChannelDescriptionHint';
  static const createChannelInviteLink = 'createChannelInviteLink';
  static const createChannelInviteSubscribers =
      'createChannelInviteSubscribers';
  static const createChannelPrivate = 'createChannelPrivate';
  static const createChannelPrivateHint = 'createChannelPrivateHint';
  static const createChannelPublic = 'createChannelPublic';
  static const createChannelPublicHint = 'createChannelPublicHint';
  static const createChannelSettings = 'createChannelSettings';
  static const createChannelUsername = 'createChannelUsername';
  static const createChannelUsernameAvailable =
      'createChannelUsernameAvailable';
  static const createChannelUsernameChecking = 'createChannelUsernameChecking';
  static const createChannelUsernameHint = 'createChannelUsernameHint';
  static const createChannelUsernameInvalid = 'createChannelUsernameInvalid';
  static const createChannelUsernameUnavailable =
      'createChannelUsernameUnavailable';
  static const contactPickerSearchHint = 'contactPickerSearchHint';
  static const createGroupAddMembersPartial = 'createGroupAddMembersPartial';
  static const createGroupFailed = 'createGroupFailed';
  static const createGroupNameRequired = 'createGroupNameRequired';
  static const createGroupNext = 'createGroupNext';
  static const createGroupOptionalLabel = 'createGroupOptionalLabel';
  static const createGroupPhotoFailed = 'createGroupPhotoFailed';
  static const createGroupSetNameTitle = 'createGroupSetNameTitle';
  static const createGroupStartGroupChat = 'createGroupStartGroupChat';
  static const createWizardCreate = 'createWizardCreate';
  static const createWizardSkip = 'createWizardSkip';
  static const downloadManagerActive = 'downloadManagerActive';
  static const downloadManagerAdded = 'downloadManagerAdded';
  static const downloadManagerCancel = 'downloadManagerCancel';
  static const downloadManagerClearRecent = 'downloadManagerClearRecent';
  static const downloadManagerClearFailed = 'downloadManagerClearFailed';
  static const downloadManagerEmpty = 'downloadManagerEmpty';
  static const downloadManagerPause = 'downloadManagerPause';
  static const downloadManagerPauseAll = 'downloadManagerPauseAll';
  static const downloadManagerPaused = 'downloadManagerPaused';
  static const downloadManagerQueued = 'downloadManagerQueued';
  static const downloadManagerRecent = 'downloadManagerRecent';
  static const downloadManagerRemove = 'downloadManagerRemove';
  static const downloadManagerSaveToDevice = 'downloadManagerSaveToDevice';
  static const downloadManagerSaveAs = 'downloadManagerSaveAs';
  static const downloadManagerDeleteOffline = 'downloadManagerDeleteOffline';
  static const generalAutoDownloadDesktop = 'generalAutoDownloadDesktop';
  static const messageActionOfflineDownload = 'messageActionOfflineDownload';
  static const downloadManagerSavedToDevice = 'downloadManagerSavedToDevice';
  static const downloadManagerOffline = 'downloadManagerOffline';
  static const downloadManagerCached = 'downloadManagerCached';
  static const downloadManagerTransferFailed = 'downloadManagerTransferFailed';
  static const downloadManagerSaveFailed = 'downloadManagerSaveFailed';
  static const downloadManagerResume = 'downloadManagerResume';
  static const downloadManagerResumeAll = 'downloadManagerResumeAll';
  static const downloadManagerTitle = 'downloadManagerTitle';
  static const editProfileAvatarUpdated = 'editProfileAvatarUpdated';
  static const editProfileAvatarUpdateFailed = 'editProfileAvatarUpdateFailed';
  static const editProfileAnimatedAvatar = 'editProfileAnimatedAvatar';
  static const editProfileAnimatedAvatarDescription =
      'editProfileAnimatedAvatarDescription';
  static const editProfileBio = 'editProfileBio';
  static const editProfileBioPlaceholder = 'editProfileBioPlaceholder';
  static const editProfileBirthDay = 'editProfileBirthDay';
  static const editProfileBirthMonth = 'editProfileBirthMonth';
  static const editProfileBirthYear = 'editProfileBirthYear';
  static const editProfileChangeAvatar = 'editProfileChangeAvatar';
  static const editProfileChooseAvatarType = 'editProfileChooseAvatarType';
  static const editProfileChangeBio = 'editProfileChangeBio';
  static const editProfileChangeName = 'editProfileChangeName';
  static const editProfileChangeUsername = 'editProfileChangeUsername';
  static const editProfileChangePhoneOfficialOnly =
      'editProfileChangePhoneOfficialOnly';
  static const editProfileClearBirthday = 'editProfileClearBirthday';
  static const editProfileColorPremiumRequired =
      'editProfileColorPremiumRequired';
  static const editProfileDefault = 'editProfileDefault';
  static const editProfileInvalidAvatarFile = 'editProfileInvalidAvatarFile';
  static const editProfileNameColor = 'editProfileNameColor';
  static const editProfileNameColorDescription =
      'editProfileNameColorDescription';
  static const editProfileNoBirthYear = 'editProfileNoBirthYear';
  static const editProfileNotBound = 'editProfileNotBound';
  static const editProfilePersonalChannel = 'editProfilePersonalChannel';
  static const editProfilePersonalChannelEmpty =
      'editProfilePersonalChannelEmpty';
  static const editProfilePersonalChannelRemove =
      'editProfilePersonalChannelRemove';
  static const editProfilePersonalChannelUnset =
      'editProfilePersonalChannelUnset';
  static const editProfilePhone = 'editProfilePhone';
  static const editProfileProfileColor = 'editProfileProfileColor';
  static const editProfileProfileColorDescription =
      'editProfileProfileColorDescription';
  static const editProfileSaveFailed = 'editProfileSaveFailed';
  static const editProfileSetUsername = 'editProfileSetUsername';
  static const editProfileStaticAvatar = 'editProfileStaticAvatar';
  static const editProfileStaticAvatarDescription =
      'editProfileStaticAvatarDescription';
  static const editProfileTapToFillBio = 'editProfileTapToFillBio';
  static const editProfileTapToSet = 'editProfileTapToSet';
  static const editProfileTitle = 'editProfileTitle';
  static const editProfileUsername = 'editProfileUsername';
  static const editProfileUsernameUnavailable =
      'editProfileUsernameUnavailable';
  static const editProfileUsernameUnsetHandle =
      'editProfileUsernameUnsetHandle';
  static const emojiCategoryActivitiesAndSports =
      'emojiCategoryActivitiesAndSports';
  static const emojiCategoryAnimalsAndNature = 'emojiCategoryAnimalsAndNature';
  static const emojiCategoryFoodAndDrink = 'emojiCategoryFoodAndDrink';
  static const emojiCategoryObjects = 'emojiCategoryObjects';
  static const emojiCategoryPeopleAndBody = 'emojiCategoryPeopleAndBody';
  static const emojiCategorySmileysAndEmotion =
      'emojiCategorySmileysAndEmotion';
  static const emojiCategorySymbols = 'emojiCategorySymbols';
  static const emojiCategoryTravelAndPlaces = 'emojiCategoryTravelAndPlaces';
  static const emojiFontCatalogSystemDefault = 'emojiFontCatalogSystemDefault';
  static const emojiPreviewFaceWithTearsOfJoy =
      'emojiPreviewFaceWithTearsOfJoy';
  static const emojiStatusClear = 'emojiStatusClear';
  static const emojiStatusNoAvailableStatuses =
      'emojiStatusNoAvailableStatuses';
  static const emojiStatusNoAvailableStatusesPremiumRequired =
      'emojiStatusNoAvailableStatusesPremiumRequired';
  static const emojiStatusSetRequiresPremiumFailed =
      'emojiStatusSetRequiresPremiumFailed';
  static const emojiStatusSetTitle = 'emojiStatusSetTitle';
  static const emojiStatusDetailPrefix = 'emojiStatusDetailPrefix';
  static const emojiStatusDetailMid = 'emojiStatusDetailMid';
  static const emojiStatusDetailNoSource = 'emojiStatusDetailNoSource';
  static const emojiStatusDetailPremiumHint = 'emojiStatusDetailPremiumHint';
  static const emojiStatusDetailViewPremium = 'emojiStatusDetailViewPremium';
  static const emojiStatusDetailOpenPack = 'emojiStatusDetailOpenPack';
  static const featureHighlights = 'featureHighlights';
  static const featureHighlightsHint = 'featureHighlightsHint';
  static const featureHideArchived = 'featureHideArchived';
  static const featureHideDeletedAccounts = 'featureHideDeletedAccounts';
  static const growthPromptBody = 'growthPromptBody';
  static const growthPromptClean = 'growthPromptClean';
  static const growthPromptLater = 'growthPromptLater';
  static const growthPromptProxy = 'growthPromptProxy';
  static const growthPromptSummary = 'growthPromptSummary';
  static const growthPromptTitle = 'growthPromptTitle';
  static const premiumFeatureServerDenied = 'premiumFeatureServerDenied';
  static const premiumTitle = 'premiumTitle';
  static const premiumStatusActive = 'premiumStatusActive';
  static const premiumStatusInactive = 'premiumStatusInactive';
  static const premiumSubscribeViaOfficial = 'premiumSubscribeViaOfficial';
  static const premiumFeatureIncreasedLimits = 'premiumFeatureIncreasedLimits';
  static const premiumFeatureIncreasedUploadLimit =
      'premiumFeatureIncreasedUploadLimit';
  static const premiumFeatureImprovedDownloadSpeed =
      'premiumFeatureImprovedDownloadSpeed';
  static const premiumFeatureVoiceToText = 'premiumFeatureVoiceToText';
  static const premiumFeatureDisabledAds = 'premiumFeatureDisabledAds';
  static const premiumFeatureCustomEmoji = 'premiumFeatureCustomEmoji';
  static const premiumFeatureAdvancedChatManagement =
      'premiumFeatureAdvancedChatManagement';
  static const premiumFeatureProfileBadge = 'premiumFeatureProfileBadge';
  static const premiumFeatureEmojiStatus = 'premiumFeatureEmojiStatus';
  static const premiumFeatureAnimatedProfilePhoto =
      'premiumFeatureAnimatedProfilePhoto';
  static const premiumFeatureForumTopicIcon = 'premiumFeatureForumTopicIcon';
  static const premiumFeatureAppIcons = 'premiumFeatureAppIcons';
  static const premiumFeatureTranslation = 'premiumFeatureTranslation';
  static const giftSendTitle = 'giftSendTitle';
  static const giftSearchHint = 'giftSearchHint';
  static const giftTabAll = 'giftTabAll';
  static const giftTabCollectibles = 'giftTabCollectibles';
  static const giftCollectiblesEmpty = 'giftCollectiblesEmpty';
  static const giftLimited = 'giftLimited';
  static const giftConfirmTitle = 'giftConfirmTitle';
  static const giftCatalogEmpty = 'giftCatalogEmpty';
  static const giftSendTo = 'giftSendTo';
  static const giftMessageHint = 'giftMessageHint';
  static const giftHideName = 'giftHideName';
  static const giftSendAction = 'giftSendAction';
  static const giftSendSuccess = 'giftSendSuccess';
  static const giftInsufficientStars = 'giftInsufficientStars';
  static const giftSoldOut = 'giftSoldOut';
  static const giftStarsTopUpHint = 'giftStarsTopUpHint';
  static const giftWallTitle = 'giftWallTitle';
  static const giftWallEmpty = 'giftWallEmpty';
  static const giftWallLocalBadge = 'giftWallLocalBadge';
  static const giftWallLocalOnWall = 'giftWallLocalOnWall';
  static const giftWallLocalToggleHint = 'giftWallLocalToggleHint';
  static const giftWallLoadMore = 'giftWallLoadMore';
  static const giftHideFromProfile = 'giftHideFromProfile';
  static const giftShowOnProfile = 'giftShowOnProfile';
  static const giftPreviewPremium = 'giftPreviewPremium';
  static const giftPreviewPremiumMonths = 'giftPreviewPremiumMonths';
  static const giftPreviewStars = 'giftPreviewStars';
  static const giftBubblePremium = 'giftBubblePremium';
  static const premiumGiftClaim = 'premiumGiftClaim';
  static const premiumGiftClaimed = 'premiumGiftClaimed';
  static const premiumGiftActive = 'premiumGiftActive';
  static const premiumGiftNotForYou = 'premiumGiftNotForYou';
  static const premiumGiftMonths = 'premiumGiftMonths';
  static const premiumGiftDays = 'premiumGiftDays';
  static const giftBubbleStars = 'giftBubbleStars';
  static const giftBubbleTon = 'giftBubbleTon';
  static const giftBubbleUpgraded = 'giftBubbleUpgraded';
  static const giftBubbleRegular = 'giftBubbleRegular';
  static const giftDetailLoadFailed = 'giftDetailLoadFailed';
  static const giftWearAsStatus = 'giftWearAsStatus';
  static const giftWearSuccess = 'giftWearSuccess';
  static const giftPin = 'giftPin';
  static const giftUnpin = 'giftUnpin';
  static const giftUpgradeTitle = 'giftUpgradeTitle';
  static const giftUpgradeConfirm = 'giftUpgradeConfirm';
  static const giftUpgradeAction = 'giftUpgradeAction';
  static const giftUpgradeSuccess = 'giftUpgradeSuccess';
  static const giftTransferTitle = 'giftTransferTitle';
  static const giftTransferAction = 'giftTransferAction';
  static const giftTransferSuccess = 'giftTransferSuccess';
  static const giftSellTitle = 'giftSellTitle';
  static const giftSellConfirm = 'giftSellConfirm';
  static const giftSellAction = 'giftSellAction';
  static const giftSellSuccess = 'giftSellSuccess';
  static const giftResaleTitle = 'giftResaleTitle';
  static const giftResalePriceHint = 'giftResalePriceHint';
  static const giftResaleAction = 'giftResaleAction';
  static const giftResaleSet = 'giftResaleSet';
  static const giftResaleCleared = 'giftResaleCleared';
  static const giftExportFragment = 'giftExportFragment';
  static const giftExportNeedPassword = 'giftExportNeedPassword';
  static const giftOwnedBy = 'giftOwnedBy';
  static const giftAttrModel = 'giftAttrModel';
  static const giftAttrSymbol = 'giftAttrSymbol';
  static const giftAttrBackdrop = 'giftAttrBackdrop';
  static const giftOwner = 'giftOwner';
  static const giftIssued = 'giftIssued';
  static const giftIssuedProgress = 'giftIssuedProgress';
  static const giftValue = 'giftValue';
  static const giftValueTon = 'giftValueTon';
  static const giftLearnMore = 'giftLearnMore';
  static const giftConfirmOk = 'giftConfirmOk';
  static const giftDone = 'giftDone';
  static const giftFrom = 'giftFrom';
  static const giftDate = 'giftDate';
  static const giftSendGiftChip = 'giftSendGiftChip';
  static const giftStarsTermsBefore = 'giftStarsTermsBefore';
  static const giftStarsTermsLink = 'giftStarsTermsLink';
  static const giftStarsTermsAfter = 'giftStarsTermsAfter';
  static const giftAnonymousSender = 'giftAnonymousSender';
  static const giftRarityUncommon = 'giftRarityUncommon';
  static const giftRarityRare = 'giftRarityRare';
  static const giftRarityEpic = 'giftRarityEpic';
  static const giftRarityLegendary = 'giftRarityLegendary';
  static const giftStatusCollectibles = 'giftStatusCollectibles';
  static const galleryEmpty = 'galleryEmpty';
  static const galleryAddPhotos = 'galleryAddPhotos';
  static const galleryAlbumRecents = 'galleryAlbumRecents';
  static const galleryExportFailed = 'galleryExportFailed';
  static const galleryManageSelected = 'galleryManageSelected';
  static const galleryMaxSelected = 'galleryMaxSelected';
  static const galleryPermissionAllow = 'galleryPermissionAllow';
  static const galleryPermissionBody = 'galleryPermissionBody';
  static const galleryPermissionOpenSettings = 'galleryPermissionOpenSettings';
  static const galleryPermissionTitle = 'galleryPermissionTitle';
  static const galleryPermissionUseSystemPicker =
      'galleryPermissionUseSystemPicker';
  static const gallerySelectedCount = 'gallerySelectedCount';
  static const galleryTitle = 'galleryTitle';
  static const galleryUpgradeAccess = 'galleryUpgradeAccess';
  static const keywordBlockerFilteringEnabled =
      'keywordBlockerFilteringEnabled';
  static const featureBottomTabs = 'featureBottomTabs';
  static const botMonthlyActiveUsers = 'botMonthlyActiveUsers';
  static const deliverySending = 'deliverySending';
  static const deliverySent = 'deliverySent';
  static const deliveryRead = 'deliveryRead';
  static const deliveryFailed = 'deliveryFailed';
  static const wideShortcutsTitle = 'wideShortcutsTitle';
  static const wideShortcutsHint = 'wideShortcutsHint';
  static const bottomShortcutsTitle = 'bottomShortcutsTitle';
  static const bottomShortcutsSubtitle = 'bottomShortcutsSubtitle';
  static const bottomShortcutsHint = 'bottomShortcutsHint';
  static const bottomShortcutsCurrent = 'bottomShortcutsCurrent';
  static const bottomShortcutsEmpty = 'bottomShortcutsEmpty';
  static const bottomShortcutAdd = 'bottomShortcutAdd';
  static const bottomShortcutReplace = 'bottomShortcutReplace';
  static const bottomShortcutRemove = 'bottomShortcutRemove';
  static const bottomShortcutEditAll = 'bottomShortcutEditAll';
  static const bottomShortcutMoveUp = 'bottomShortcutMoveUp';
  static const bottomShortcutMoveDown = 'bottomShortcutMoveDown';
  static const bottomShortcutsResetDefault = 'bottomShortcutsResetDefault';
  static const bottomShortcutGroupChat = 'bottomShortcutGroupChat';
  static const bottomShortcutGroupTools = 'bottomShortcutGroupTools';
  static const boostTitle = 'boostTitle';
  static const boostGroupTitle = 'boostGroupTitle';
  static const boostLevelBadge = 'boostLevelBadge';
  static const boostCountOfTotal = 'boostCountOfTotal';
  static const boostProgressOf = 'boostProgressOf';
  static const boostToNextLevel = 'boostToNextLevel';
  static const boostMaxLevel = 'boostMaxLevel';
  static const boostYourBoosts = 'boostYourBoosts';
  static const boostSelectHint = 'boostSelectHint';
  static const boostNoSlots = 'boostNoSlots';
  static const boostSlotNumber = 'boostSlotNumber';
  static const boostLevel = 'boostLevel';
  static const boostActive = 'boostActive';
  static const boostLevelTarget = 'boostLevelTarget';
  static const boostFeatures = 'boostFeatures';
  static const boostSupporters = 'boostSupporters';
  static const boostUnclaimed = 'boostUnclaimed';
  static const boostMoreByGift = 'boostMoreByGift';
  static const boostGiftPremium = 'boostGiftPremium';
  static const boostGroupIntro = 'boostGroupIntro';
  static const boostChannelIntro = 'boostChannelIntro';
  static const boostSourceCount = 'boostSourceCount';
  static const boostExpired = 'boostExpired';
  static const boostUnlocked = 'boostUnlocked';
  static const boostNewSlot = 'boostNewSlot';
  static const boostSlotFree = 'boostSlotFree';
  static const boostSlotBoostingThisChat = 'boostSlotBoostingThisChat';
  static const boostSlotBoostingOther = 'boostSlotBoostingOther';
  static const boostSlotExpires = 'boostSlotExpires';
  static const boostSlotCooldown = 'boostSlotCooldown';
  static const boostApply = 'boostApply';
  static const boostApplying = 'boostApplying';
  static const boostNoSelection = 'boostNoSelection';
  static const boostMoveConfirmTitle = 'boostMoveConfirmTitle';
  static const boostMoveConfirmMessage = 'boostMoveConfirmMessage';
  static const boostLinkSection = 'boostLinkSection';
  static const boostLinkHint = 'boostLinkHint';
  static const boostCopyLink = 'boostCopyLink';
  static const boostShareLink = 'boostShareLink';
  static const boostShareSystem = 'boostShareSystem';
  static const boostShareToChat = 'boostShareToChat';
  static const boostLinkSent = 'boostLinkSent';
  static const boostPerksTitle = 'boostPerksTitle';
  static const boostPerkStories = 'boostPerkStories';
  static const boostPerkEmojiReactions = 'boostPerkEmojiReactions';
  static const boostPerkTitleColors = 'boostPerkTitleColors';
  static const boostPerkProfileAccent = 'boostPerkProfileAccent';
  static const boostPerkProfileBackgroundEmoji =
      'boostPerkProfileBackgroundEmoji';
  static const boostPerkAccentColors = 'boostPerkAccentColors';
  static const boostPerkChatBackgroundEmoji = 'boostPerkChatBackgroundEmoji';
  static const boostPerkEmojiStatus = 'boostPerkEmojiStatus';
  static const boostPerkChatThemeBackgrounds = 'boostPerkChatThemeBackgrounds';
  static const boostPerkCustomBackgrounds = 'boostPerkCustomBackgrounds';
  static const boostPerkCustomEmojiStickers = 'boostPerkCustomEmojiStickers';
  static const boostPerkAutoTranslate = 'boostPerkAutoTranslate';
  static const boostPerkVoiceToText = 'boostPerkVoiceToText';
  static const boostPerkNoSponsored = 'boostPerkNoSponsored';
  static const boostAdminTitle = 'boostAdminTitle';
  static const boostPremiumMembers = 'boostPremiumMembers';
  static const boostPremiumPercent = 'boostPremiumPercent';
  static const boostSourcePremium = 'boostSourcePremium';
  static const boostSourceGiftCode = 'boostSourceGiftCode';
  static const boostSourceGiveaway = 'boostSourceGiveaway';
  static const boostExpiresOn = 'boostExpiresOn';
  static const boostPrepaidGiveaways = 'boostPrepaidGiveaways';
  static const boostNoBoostsYet = 'boostNoBoostsYet';
  static const boostMyTitle = 'boostMyTitle';
  static const boostMyEmpty = 'boostMyEmpty';
  static const boostMyBoostCount = 'boostMyBoostCount';
  static const boostMyExpires = 'boostMyExpires';
  static const boostMyManageHint = 'boostMyManageHint';
  static const featureTitle = 'featureTitle';
  static const autoReactionTitle = 'autoReactionTitle';
  static const autoReactionPrivate = 'autoReactionPrivate';
  static const autoReactionGroups = 'autoReactionGroups';
  static const autoReactionChannels = 'autoReactionChannels';
  static const autoReactionRules = 'autoReactionRules';
  static const autoReactionAddExclusion = 'autoReactionAddExclusion';
  static const autoReactionRemoveExclusion = 'autoReactionRemoveExclusion';
  static const autoReactionIdentityHint = 'autoReactionIdentityHint';
  static const autoReactionChooseChat = 'autoReactionChooseChat';
  static const featureRepeatTitle = 'featureRepeatTitle';
  static const featureRepeatHint = 'featureRepeatHint';
  static const fileDetailDownload = 'fileDetailDownload';
  static const fileDetailDownloadFailed = 'fileDetailDownloadFailed';
  static const fileDetailDownloadProgress = 'fileDetailDownloadProgress';
  static const fileDetailInlineProgress = 'fileDetailInlineProgress';
  static const fileDetailNoAppCanOpenFile = 'fileDetailNoAppCanOpenFile';
  static const fileDetailOpen = 'fileDetailOpen';
  static const fileDetailOpenFailed = 'fileDetailOpenFailed';
  static const fileDetailFileMissing = 'fileDetailFileMissing';
  static const fileDetailPermissionDenied = 'fileDetailPermissionDenied';
  static const fileDetailShowInFinder = 'fileDetailShowInFinder';
  static const fileDetailShowInFolder = 'fileDetailShowInFolder';
  static const fileDetailShowInFolderFailed = 'fileDetailShowInFolderFailed';
  static const forumTopicClose = 'forumTopicClose';
  static const forumTopicClosed = 'forumTopicClosed';
  static const forumTopicCopyLink = 'forumTopicCopyLink';
  static const forumTopicCreate = 'forumTopicCreate';
  static const forumTopicCreateFailed = 'forumTopicCreateFailed';
  static const forumTopicCreateTitle = 'forumTopicCreateTitle';
  static const forumTopicDelete = 'forumTopicDelete';
  static const forumTopicDeleteConfirm = 'forumTopicDeleteConfirm';
  static const forumTopicDeleteFailed = 'forumTopicDeleteFailed';
  static const forumTopicDisableTopics = 'forumTopicDisableTopics';
  static const forumTopicDisableTopicsConfirm =
      'forumTopicDisableTopicsConfirm';
  static const forumTopicEdit = 'forumTopicEdit';
  static const forumTopicEditFailed = 'forumTopicEditFailed';
  static const forumTopicEditTitle = 'forumTopicEditTitle';
  static const forumTopicEnableTopics = 'forumTopicEnableTopics';
  static const forumTopicEnableTopicsConfirm = 'forumTopicEnableTopicsConfirm';
  static const forumTopicEmpty = 'forumTopicEmpty';
  static const forumTopicHiddenTopics = 'forumTopicHiddenTopics';
  static const forumTopicHideGeneral = 'forumTopicHideGeneral';
  static const forumTopicIconLabel = 'forumTopicIconLabel';
  static const forumTopicLinkCopied = 'forumTopicLinkCopied';
  static const forumTopicManage = 'forumTopicManage';
  static const forumTopicMarkRead = 'forumTopicMarkRead';
  static const forumTopicMarkUnread = 'forumTopicMarkUnread';
  static const forumTopicMessagesMode = 'forumTopicMessagesMode';
  static const forumTopicModeSwitchFailed = 'forumTopicModeSwitchFailed';
  static const forumTopicMute = 'forumTopicMute';
  static const forumTopicPin = 'forumTopicPin';
  static const forumTopicReopen = 'forumTopicReopen';
  static const forumTopicSave = 'forumTopicSave';
  static const forumTopicShowGeneral = 'forumTopicShowGeneral';
  static const forumTopicUnmute = 'forumTopicUnmute';
  static const forumTopicUnpin = 'forumTopicUnpin';
  static const forumTopicTopicsMode = 'forumTopicTopicsMode';
  static const forumTopicViewAsMessages = 'forumTopicViewAsMessages';
  static const generalCacheSize = 'generalCacheSize';
  static const generalClearCache = 'generalClearCache';
  static const generalClearingCache = 'generalClearingCache';
  static const generalAutoDownloadDisabled = 'generalAutoDownloadDisabled';
  static const generalAutoDownloadFailed = 'generalAutoDownloadFailed';
  static const generalAutoDownloadHighResImages =
      'generalAutoDownloadHighResImages';
  static const generalAutoDownloadMedia = 'generalAutoDownloadMedia';
  static const generalAutoDownloadMobileData = 'generalAutoDownloadMobileData';
  static const generalAutoDownloadNextAudio = 'generalAutoDownloadNextAudio';
  static const generalAutoDownloadWifi = 'generalAutoDownloadWifi';
  static const generalOpenChatAtLatestMessage =
      'generalOpenChatAtLatestMessage';
  static const generalSendMessageWithEnter = 'generalSendMessageWithEnter';
  static const generalStorage = 'generalStorage';
  static const generalTitle = 'generalTitle';
  static const groupManagementAdminApprovalRequired =
      'groupManagementAdminApprovalRequired';
  static const groupManagementAdminApprovalPublicOnly =
      'groupManagementAdminApprovalPublicOnly';
  static const groupManagementBasicSection = 'groupManagementBasicSection';
  static const groupManagementEditable = 'groupManagementEditable';
  static const groupManagementEditFailed = 'groupManagementEditFailed';
  static const groupManagementGroupName = 'groupManagementGroupName';
  static const groupManagementInviteLinkQr = 'groupManagementInviteLinkQr';
  static const groupManagementInviteIntro = 'groupManagementInviteIntro';
  static const groupManagementJoinBeforePosting =
      'groupManagementJoinBeforePosting';
  static const groupManagementJoinSection = 'groupManagementJoinSection';
  static const groupManagementLoadFailed = 'groupManagementLoadFailed';
  static const groupManagementLogAdmin = 'groupManagementLogAdmin';
  static const groupManagementLogApprovedJoinRequest =
      'groupManagementLogApprovedJoinRequest';
  static const groupManagementLogChangedAdmin =
      'groupManagementLogChangedAdmin';
  static const groupManagementLogChangedGroupDescription =
      'groupManagementLogChangedGroupDescription';
  static const groupManagementLogChangedGroupName =
      'groupManagementLogChangedGroupName';
  static const groupManagementLogChangedGroupPhoto =
      'groupManagementLogChangedGroupPhoto';
  static const groupManagementLogChangedLinkedChat =
      'groupManagementLogChangedLinkedChat';
  static const groupManagementLogChangedMemberPermissions =
      'groupManagementLogChangedMemberPermissions';
  static const groupManagementLogChangedPostingPermissions =
      'groupManagementLogChangedPostingPermissions';
  static const groupManagementLogChangedPublicUsername =
      'groupManagementLogChangedPublicUsername';
  static const groupManagementLogChangedSlowMode =
      'groupManagementLogChangedSlowMode';
  static const groupManagementLogCreatedTopic =
      'groupManagementLogCreatedTopic';
  static const groupManagementLogDeletedInviteLink =
      'groupManagementLogDeletedInviteLink';
  static const groupManagementLogDeletedMessage =
      'groupManagementLogDeletedMessage';
  static const groupManagementLogDeletedTopic =
      'groupManagementLogDeletedTopic';
  static const groupManagementLogEditedInviteLink =
      'groupManagementLogEditedInviteLink';
  static const groupManagementLogEditedMessage =
      'groupManagementLogEditedMessage';
  static const groupManagementLogEditedTopic = 'groupManagementLogEditedTopic';
  static const groupManagementLogEmpty = 'groupManagementLogEmpty';
  static const groupManagementLogEndedVideoChat =
      'groupManagementLogEndedVideoChat';
  static const groupManagementLogGenericAdminAction =
      'groupManagementLogGenericAdminAction';
  static const groupManagementLogInvitedMember =
      'groupManagementLogInvitedMember';
  static const groupManagementLogJoinedByInviteLink =
      'groupManagementLogJoinedByInviteLink';
  static const groupManagementLogJoinedGroup = 'groupManagementLogJoinedGroup';
  static const groupManagementLogLeftGroup = 'groupManagementLogLeftGroup';
  static const groupManagementLogNoPermission =
      'groupManagementLogNoPermission';
  static const groupManagementLogPinnedMessage =
      'groupManagementLogPinnedMessage';
  static const groupManagementLogRevokedInviteLink =
      'groupManagementLogRevokedInviteLink';
  static const groupManagementLogStartedVideoChat =
      'groupManagementLogStartedVideoChat';
  static const groupManagementLogTitle = 'groupManagementLogTitle';
  static const groupManagementLogUnpinnedMessage =
      'groupManagementLogUnpinnedMessage';
  static const groupManagementMembers = 'groupManagementMembers';
  static const groupManagementMembersSection = 'groupManagementMembersSection';
  static const groupManagementNoEditInfoPermission =
      'groupManagementNoEditInfoPermission';
  static const groupManagementNotSet = 'groupManagementNotSet';
  static const groupManagementPermissionCreateTopics =
      'groupManagementPermissionCreateTopics';
  static const groupManagementPermissionEditGroupInfo =
      'groupManagementPermissionEditGroupInfo';
  static const groupManagementPermissionLinkPreviews =
      'groupManagementPermissionLinkPreviews';
  static const groupManagementPermissionPinMessages =
      'groupManagementPermissionPinMessages';
  static const groupManagementPermissionSendFiles =
      'groupManagementPermissionSendFiles';
  static const groupManagementPermissionSendMessages =
      'groupManagementPermissionSendMessages';
  static const groupManagementPermissionSendMusic =
      'groupManagementPermissionSendMusic';
  static const groupManagementPermissionSendPhotos =
      'groupManagementPermissionSendPhotos';
  static const groupManagementPermissionSendPolls =
      'groupManagementPermissionSendPolls';
  static const groupManagementPermissionSendStickersAndGifs =
      'groupManagementPermissionSendStickersAndGifs';
  static const groupManagementPermissionSendVideoMessages =
      'groupManagementPermissionSendVideoMessages';
  static const groupManagementPermissionSendVideos =
      'groupManagementPermissionSendVideos';
  static const groupManagementPermissionSendVoice =
      'groupManagementPermissionSendVoice';
  static const groupManagementPermissionSetFailed =
      'groupManagementPermissionSetFailed';
  static const groupManagementPostingPermissions =
      'groupManagementPostingPermissions';
  static const groupManagementPublicUsername = 'groupManagementPublicUsername';
  static const groupManagementReadOnly = 'groupManagementReadOnly';
  static const groupManagementSetFailed = 'groupManagementSetFailed';
  static const groupManagementUsernameUnavailableOrForbidden =
      'groupManagementUsernameUnavailableOrForbidden';
  static const hashtagSearchFoundPosts = 'hashtagSearchFoundPosts';
  static const hashtagSearchHint = 'hashtagSearchHint';
  static const hashtagSearchMyMessages = 'hashtagSearchMyMessages';
  static const hashtagSearchNoPosts = 'hashtagSearchNoPosts';
  static const hashtagSearchPublicPosts = 'hashtagSearchPublicPosts';
  static const hashtagSearchThisChat = 'hashtagSearchThisChat';
  static const hashtagSearchViewRelated = 'hashtagSearchViewRelated';
  static const imageEditAdd = 'imageEditAdd';
  static const imageEditAddText = 'imageEditAddText';
  static const imageEditBrush = 'imageEditBrush';
  static const imageEditCaptionInputPlaceholder =
      'imageEditCaptionInputPlaceholder';
  static const imageEditCrop = 'imageEditCrop';
  static const imageEditCropAvatar = 'imageEditCropAvatar';
  static const imageEditDescriptionPlaceholder =
      'imageEditDescriptionPlaceholder';
  static const imageEditObscure = 'imageEditObscure';
  static const imageEditProcessing = 'imageEditProcessing';
  static const imageEditResetCrop = 'imageEditResetCrop';
  static const imageEditRotate = 'imageEditRotate';
  static const imageEditTextTool = 'imageEditTextTool';
  static const imageEditTitle = 'imageEditTitle';
  static const keywordBlockerDescription = 'keywordBlockerDescription';
  static const keywordBlockerDownload = 'keywordBlockerDownload';
  static const keywordBlockerDownloadFailed = 'keywordBlockerDownloadFailed';
  static const keywordBlockerInputPlaceholder =
      'keywordBlockerInputPlaceholder';
  static const keywordBlockerListUrl = 'keywordBlockerListUrl';
  static const keywordBlockerRegexHint = 'keywordBlockerRegexHint';
  static const keywordBlockerRulesAdded = 'keywordBlockerRulesAdded';
  static const keywordBlockerRulesUpToDate = 'keywordBlockerRulesUpToDate';
  static const keywordBlockerTitle = 'keywordBlockerTitle';
  static const languageTitle = 'languageTitle';
  static const languageNavoLanguage = 'languageNavoLanguage';
  static const languageTelegramFollowNavo = 'languageTelegramFollowNavo';
  static const languageTelegramLanguage = 'languageTelegramLanguage';
  static const languageTelegramLoadFailed = 'languageTelegramLoadFailed';
  static const languageTelegramLoading = 'languageTelegramLoading';
  static const languageTelegramOfficial = 'languageTelegramOfficial';
  static const languageTelegramUsing = 'languageTelegramUsing';
  static const linkHandlerGroupLabel = 'linkHandlerGroupLabel';
  static const linkHandlerJoin = 'linkHandlerJoin';
  static const chatFolderInviteAdd = 'chatFolderInviteAdd';
  static const chatFolderInviteClose = 'chatFolderInviteClose';
  static const chatFolderInvitePrompt = 'chatFolderInvitePrompt';
  static const chatFolderInviteSelected = 'chatFolderInviteSelected';
  static const chatFolderInviteDeselectAll = 'chatFolderInviteDeselectAll';
  static const chatFolderInviteSelectAll = 'chatFolderInviteSelectAll';
  static const chatFolderInviteAlreadyAdded = 'chatFolderInviteAlreadyAdded';
  static const chatFolderInviteChannel = 'chatFolderInviteChannel';
  static const chatFolderInviteGroup = 'chatFolderInviteGroup';
  static const chatFolderInviteChat = 'chatFolderInviteChat';
  static const chatFolderInviteFailed = 'chatFolderInviteFailed';
  static const linkHandlerJoinNamedGroupQuestion =
      'linkHandlerJoinNamedGroupQuestion';
  static const linkHandlerOpenTelegramLinkFailed =
      'linkHandlerOpenTelegramLinkFailed';
  static const oauthAccountUnavailable = 'oauthAccountUnavailable';
  static const oauthAllowMessages = 'oauthAllowMessages';
  static const oauthAllowPhone = 'oauthAllowPhone';
  static const oauthAuthorize = 'oauthAuthorize';
  static const oauthBot = 'oauthBot';
  static const oauthBrowser = 'oauthBrowser';
  static const oauthChooseAccount = 'oauthChooseAccount';
  static const oauthExpired = 'oauthExpired';
  static const oauthExternalOnlyBody = 'oauthExternalOnlyBody';
  static const oauthExternalOnlyTitle = 'oauthExternalOnlyTitle';
  static const oauthFailed = 'oauthFailed';
  static const oauthInvalid = 'oauthInvalid';
  static const oauthIpAddress = 'oauthIpAddress';
  static const oauthLocation = 'oauthLocation';
  static const oauthMatchCodeBody = 'oauthMatchCodeBody';
  static const oauthMatchCodeTitle = 'oauthMatchCodeTitle';
  static const oauthOpenBrowserFailed = 'oauthOpenBrowserFailed';
  static const oauthPlatform = 'oauthPlatform';
  static const oauthSuccess = 'oauthSuccess';
  static const oauthTitle = 'oauthTitle';
  static const oauthWebsite = 'oauthWebsite';
  static const telegramLinksDescription = 'telegramLinksDescription';
  static const telegramLinksDefault = 'telegramLinksDefault';
  static const telegramLinksIosLimitation = 'telegramLinksIosLimitation';
  static const telegramLinksNotDefault = 'telegramLinksNotDefault';
  static const telegramLinksOpenSettings = 'telegramLinksOpenSettings';
  static const telegramLinksSetDefault = 'telegramLinksSetDefault';
  static const telegramLinksSystemManaged = 'telegramLinksSystemManaged';
  static const telegramLinksTitle = 'telegramLinksTitle';
  static const telegramLinksUpdateFailed = 'telegramLinksUpdateFailed';
  static const telegramLinksUpdated = 'telegramLinksUpdated';
  static const linkHandlerUsernameNotFound = 'linkHandlerUsernameNotFound';
  static const linkHandlerQrLoginWarning = 'linkHandlerQrLoginWarning';
  static const linkHandlerUnsupportedTelegramLink =
      'linkHandlerUnsupportedTelegramLink';
  static const listSeparator = 'listSeparator';
  static const locationDetailFetchingLocation =
      'locationDetailFetchingLocation';
  static const locationPickerDragMapToChoose = 'locationPickerDragMapToChoose';
  static const locationOpenSettings = 'locationOpenSettings';
  static const locationPermissionDenied = 'locationPermissionDenied';
  static const locationPermissionSettings = 'locationPermissionSettings';
  static const locationServicesDisabled = 'locationServicesDisabled';
  static const locationUnavailable = 'locationUnavailable';
  static const loginBackToAccount = 'loginBackToAccount';
  static const loginBackToPreviousAccount = 'loginBackToPreviousAccount';
  static const loginCodeSentByEmail = 'loginCodeSentByEmail';
  static const loginEmailAddressTitle = 'loginEmailAddressTitle';
  static const loginEmailAddressHint = 'loginEmailAddressHint';
  static const loginCodeSentToEmailPattern = 'loginCodeSentToEmailPattern';
  static const loginEmailResetToPhone = 'loginEmailResetToPhone';
  static const loginEmailResetPending = 'loginEmailResetPending';
  static const loginCodeSentByFirebase = 'loginCodeSentByFirebase';
  static const loginCodeSentByFlashCall = 'loginCodeSentByFlashCall';
  static const loginCodeSentByFragment = 'loginCodeSentByFragment';
  static const loginCodeSentByMissedCall = 'loginCodeSentByMissedCall';
  static const loginCodeSentByPhoneCall = 'loginCodeSentByPhoneCall';
  static const loginCodeSentBySms = 'loginCodeSentBySms';
  static const loginCodeSentFallback = 'loginCodeSentFallback';
  static const loginCodeSentToTelegramDevices =
      'loginCodeSentToTelegramDevices';
  static const loginCodeWillBeSentToNumber = 'loginCodeWillBeSentToNumber';
  static const loginCompleteRegistration = 'loginCompleteRegistration';
  static const loginConfigureCustomApi = 'loginConfigureCustomApi';
  static const loginFirstName = 'loginFirstName';
  static const loginGetVerificationCode = 'loginGetVerificationCode';
  static const loginLastNameOptional = 'loginLastNameOptional';
  static const loginNewAccountNicknamePrompt = 'loginNewAccountNicknamePrompt';
  static const showPassword = 'showPassword';
  static const hidePassword = 'hidePassword';
  static const loginPasswordHint = 'loginPasswordHint';
  static const loginPhoneNumberWithCountryCode =
      'loginPhoneNumberWithCountryCode';
  static const loginQrCodeSubtitle = 'loginQrCodeSubtitle';
  static const loginQrCodeTitle = 'loginQrCodeTitle';
  static const loginReenterPhoneNumber = 'loginReenterPhoneNumber';
  static const loginRefreshQrCode = 'loginRefreshQrCode';
  static const loginResendVerificationCode = 'loginResendVerificationCode';
  static const loginSubmit = 'loginSubmit';
  static const loginSwitchAccount = 'loginSwitchAccount';
  static const loginTelegramAccountTitle = 'loginTelegramAccountTitle';
  static const loginOfficialApp = 'loginOfficialApp';
  static const loginDeleteAccount = 'loginDeleteAccount';
  static const loginTelegramApiCredentialsMissing =
      'loginTelegramApiCredentialsMissing';
  static const loginTelegramApiPortalInstructions =
      'loginTelegramApiPortalInstructions';
  static const loginTelegramApiSecretsInstructions =
      'loginTelegramApiSecretsInstructions';
  static const loginTermsAccept = 'loginTermsAccept';
  static const loginTermsBody = 'loginTermsBody';
  static const loginTermsButton = 'loginTermsButton';
  static const loginTermsOpenTelegram = 'loginTermsOpenTelegram';
  static const loginTermsTitle = 'loginTermsTitle';
  static const loginTwoStepPassword = 'loginTwoStepPassword';
  static const loginVerificationCode = 'loginVerificationCode';
  static const loginVerify = 'loginVerify';
  static const loginWithQrCode = 'loginWithQrCode';
  static const markdownLabel = 'markdownLabel';
  static const mediaSendAsFile = 'mediaSendAsFile';
  static const mediaSendCompress = 'mediaSendCompress';
  static const mediaSendEdit = 'mediaSendEdit';
  static const mediaSendInvalidGeometry = 'mediaSendInvalidGeometry';
  static const mediaWindowOpenFailed = 'mediaWindowOpenFailed';
  static const desktopWindowRestartRequired = 'desktopWindowRestartRequired';
  static const mediaSendOriginal = 'mediaSendOriginal';
  static const mediaSendRecordVideo = 'mediaSendRecordVideo';
  static const mediaSendSendCount = 'mediaSendSendCount';
  static const mediaSelectConfirmCount = 'mediaSelectConfirmCount';
  static const mediaSendPreviewTitle = 'mediaSendPreviewTitle';
  static const mediaSendSelectedCount = 'mediaSendSelectedCount';
  static const mediaSendTakePhoto = 'mediaSendTakePhoto';
  static const messageActionBlock = 'messageActionBlock';
  static const messageActionCopy = 'messageActionCopy';
  static const messageActionCopyLink = 'messageActionCopyLink';
  static const messageActionCopyLinkFailed = 'messageActionCopyLinkFailed';
  static const messageActionCopySelection = 'messageActionCopySelection';
  static const messageActionEdit = 'messageActionEdit';
  static const messageActionReplaceMedia = 'messageActionReplaceMedia';
  static const replaceMediaPickPhotoVideo = 'replaceMediaPickPhotoVideo';
  static const replaceMediaPickFile = 'replaceMediaPickFile';
  static const replaceMediaFailed = 'replaceMediaFailed';
  static const replaceMediaSuccess = 'replaceMediaSuccess';
  static const composerEditMediaHint = 'composerEditMediaHint';
  static const composerEditMediaReplaceReady = 'composerEditMediaReplaceReady';
  static const messageActionFavorite = 'messageActionFavorite';
  static const messageActionSaveImage = 'messageActionSaveImage';
  static const messageActionForward = 'messageActionForward';
  static const chatImageSaved = 'chatImageSaved';
  static const chatVideoSaved = 'chatVideoSaved';
  static const chatImageSaveFailed = 'chatImageSaveFailed';
  static const mediaSavePermissionDenied = 'mediaSavePermissionDenied';
  static const mediaSaveNotEnoughSpace = 'mediaSaveNotEnoughSpace';
  static const mediaSaveUnsupportedFormat = 'mediaSaveUnsupportedFormat';
  static const mediaSaveDownloadFailed = 'mediaSaveDownloadFailed';
  static const mediaSaveUnexpected = 'mediaSaveUnexpected';
  static const mediaClipboardCopied = 'mediaClipboardCopied';
  static const mediaClipboardCopyFailed = 'mediaClipboardCopyFailed';
  static const mediaClipboardNotReady = 'mediaClipboardNotReady';
  static const savedMessagesTitle = 'savedMessagesTitle';
  static const messageActionMultiSelect = 'messageActionMultiSelect';
  static const messageActionPlayMuted = 'messageActionPlayMuted';
  static const messageActionQuote = 'messageActionQuote';
  static const messageActionReplies = 'messageActionReplies';
  static const messageActionReport = 'messageActionReport';
  static const messageActionSelectText = 'messageActionSelectText';
  static const messageActionSetTodo = 'messageActionSetTodo';
  static const messageActionSticker = 'messageActionSticker';
  static const messageActionTranslate = 'messageActionTranslate';
  static const messageActionUnsetTodo = 'messageActionUnsetTodo';
  static const messageBubbleCallCanceled = 'messageBubbleCallCanceled';
  static const messageBubbleCallDeclined = 'messageBubbleCallDeclined';
  static const messageBubbleCallDeclinedByOther =
      'messageBubbleCallDeclinedByOther';
  static const messageBubbleCallDuration = 'messageBubbleCallDuration';
  static const messageBubbleCallMissed = 'messageBubbleCallMissed';
  static const messageBubbleCallNoAnswer = 'messageBubbleCallNoAnswer';
  static const messageBubbleCollapse = 'messageBubbleCollapse';
  static const messageBubbleExpandQuote = 'messageBubbleExpandQuote';
  static const messageBubbleForwardedFrom = 'messageBubbleForwardedFrom';
  static const messageBubbleTranslating = 'messageBubbleTranslating';
  static const messageRepliesEmpty = 'messageRepliesEmpty';
  static const messageRepliesTitle = 'messageRepliesTitle';
  static const messageRepliesUnavailable = 'messageRepliesUnavailable';
  static const messageReplyQuoteUnavailable = 'messageReplyQuoteUnavailable';
  static const messageLeaveComment = 'messageLeaveComment';
  static const miniAppAllowConfirm = 'miniAppAllowConfirm';
  static const miniAppAllowMessage = 'miniAppAllowMessage';
  static const miniAppAllowTitle = 'miniAppAllowTitle';
  static const miniAppConfirmClose = 'miniAppConfirmClose';
  static const miniAppCardNumber = 'miniAppCardNumber';
  static const miniAppScan = 'miniAppScan';
  static const miniAppPay = 'miniAppPay';
  static const miniAppInvoice = 'miniAppInvoice';
  static const miniAppRecurring = 'miniAppRecurring';
  static const miniAppTest = 'miniAppTest';
  static const miniAppGateway = 'miniAppGateway';
  static const miniAppExternal = 'miniAppExternal';
  static const miniAppFields = 'miniAppFields';
  static const miniAppTerms = 'miniAppTerms';
  static const miniAppInvalid = 'miniAppInvalid';
  static const miniAppSendFailed = 'miniAppSendFailed';
  static const miniAppClose = 'miniAppClose';
  static const miniAppExitFullscreen = 'miniAppExitFullscreen';
  static const miniAppFullscreen = 'miniAppFullscreen';
  static const miniAppMore = 'miniAppMore';
  static const miniAppOpen = 'miniAppOpen';
  static const miniAppOpenApp = 'miniAppOpenApp';
  static const gameOpenFailed = 'gameOpenFailed';
  static const gameRequiresIOS16 = 'gameRequiresIOS16';
  static const miniAppOpenFailed = 'miniAppOpenFailed';
  static const miniAppReload = 'miniAppReload';
  static const miniAppTitle = 'miniAppTitle';
  static const miniAppWriteAccessMessage = 'miniAppWriteAccessMessage';
  static const miniAppWriteAccessTitle = 'miniAppWriteAccessTitle';
  static const momentsCommentCount = 'momentsCommentCount';
  static const momentsCommentPlaceholder = 'momentsCommentPlaceholder';
  static const momentsCreatePostTitle = 'momentsCreatePostTitle';
  static const momentsDetails = 'momentsDetails';
  static const momentsLiked = 'momentsLiked';
  static const momentsLikedByCount = 'momentsLikedByCount';
  static const momentsLikedByListWithOthers = 'momentsLikedByListWithOthers';
  static const momentsLikeFailed = 'momentsLikeFailed';
  static const momentsLoadingPosts = 'momentsLoadingPosts';
  static const momentsMore = 'momentsMore';
  static const momentsNewPostsCount = 'momentsNewPostsCount';
  static const momentsNoChannelContent = 'momentsNoChannelContent';
  static const momentsNoComments = 'momentsNoComments';
  static const momentsNoFriendPosts = 'momentsNoFriendPosts';
  static const momentsNoPostableChannels = 'momentsNoPostableChannels';
  static const momentsNoPostsFound = 'momentsNoPostsFound';
  static const momentsNoSearchableChannels = 'momentsNoSearchableChannels';
  static const momentsNotifySubscribers = 'momentsNotifySubscribers';
  static const momentsOpenOriginalMessage = 'momentsOpenOriginalMessage';
  static const momentsPickPhotoFailed = 'momentsPickPhotoFailed';
  static const momentsPostAction = 'momentsPostAction';
  static const momentsPostedTo = 'momentsPostedTo';
  static const momentsPostFailed = 'momentsPostFailed';
  static const momentsPublishTo = 'momentsPublishTo';
  static const momentsReplied = 'momentsReplied';
  static const momentsReplyFailed = 'momentsReplyFailed';
  static const momentsReplyPrefix = 'momentsReplyPrefix';
  static const momentsReplyToPlaceholder = 'momentsReplyToPlaceholder';
  static const momentsReplyToUser = 'momentsReplyToUser';
  static const momentsReplyToUserPlaceholder = 'momentsReplyToUserPlaceholder';
  static const momentsReplyUnavailable = 'momentsReplyUnavailable';
  static const momentsSearchChannelPosts = 'momentsSearchChannelPosts';
  static const momentsSearching = 'momentsSearching';
  static const momentsSearchJoinedChannelPosts =
      'momentsSearchJoinedChannelPosts';
  static const momentsSelectChannel = 'momentsSelectChannel';
  static const momentsSending = 'momentsSending';
  static const momentsShareSomethingPlaceholder =
      'momentsShareSomethingPlaceholder';
  static const momentsStories = 'momentsStories';
  static const momentsUnknown = 'momentsUnknown';
  static const momentsUserLiked = 'momentsUserLiked';
  static const musicPlayerAdd = 'musicPlayerAdd';
  static const musicPlayerAddedToPlaylist = 'musicPlayerAddedToPlaylist';
  static const musicPlayerAddToPlaylist = 'musicPlayerAddToPlaylist';
  static const musicPlayerAlreadyInPlaylist = 'musicPlayerAlreadyInPlaylist';
  static const musicPlayerClear = 'musicPlayerClear';
  static const musicPlayerClose = 'musicPlayerClose';
  static const musicPlayerDownload = 'musicPlayerDownload';
  static const musicPlayerEmptyPlaylist = 'musicPlayerEmptyPlaylist';
  static const musicPlayerModeRepeatOne = 'musicPlayerModeRepeatOne';
  static const musicPlayerModeSequence = 'musicPlayerModeSequence';
  static const musicPlayerModeShuffle = 'musicPlayerModeShuffle';
  static const musicPlayerNextTrack = 'musicPlayerNextTrack';
  static const musicPlayerPause = 'musicPlayerPause';
  static const musicPlayerPlay = 'musicPlayerPlay';
  static const musicPlayerQueueTitleWithCount =
      'musicPlayerQueueTitleWithCount';
  static const musicPlayerRemovedFromPlaylist =
      'musicPlayerRemovedFromPlaylist';
  static const musicPlayerRemoveFromPlaylist = 'musicPlayerRemoveFromPlaylist';
  static const musicPlayerShowPlaylist = 'musicPlayerShowPlaylist';
  static const myAlbumNoPhotos = 'myAlbumNoPhotos';
  static const netemoMusicLabel = 'netemoMusicLabel';
  static const notificationGroupMessages = 'notificationGroupMessages';
  static const notificationNewMessage = 'notificationNewMessage';
  static const notificationMissedVoiceCall = 'notificationMissedVoiceCall';
  static const notificationMissedVideoCall = 'notificationMissedVideoCall';
  static const notificationPinnedMessage = 'notificationPinnedMessage';
  static const notificationReactedToMessage = 'notificationReactedToMessage';
  static const notificationPermissionBanner = 'notificationPermissionBanner';
  static const notificationPermissionOpenSettings =
      'notificationPermissionOpenSettings';
  static const notificationPreview = 'notificationPreview';
  static const notificationPrivateMessages = 'notificationPrivateMessages';
  static const notificationSound = 'notificationSound';
  static const notificationSystemSettings = 'notificationSystemSettings';
  static const notificationSystemManage = 'notificationSystemManage';
  static const notificationSystemAllowed = 'notificationSystemAllowed';
  static const notificationSystemOff = 'notificationSystemOff';
  static const notificationSystemMessageSound =
      'notificationSystemMessageSound';
  static const notificationSystemBackgroundSound =
      'notificationSystemBackgroundSound';
  static const notificationSystemSoundAllowed =
      'notificationSystemSoundAllowed';
  static const notificationSystemSoundOff = 'notificationSystemSoundOff';
  static const notificationTitle = 'notificationTitle';
  static const onboardingAiBody = 'onboardingAiBody';
  static const onboardingAiTitle = 'onboardingAiTitle';
  static const onboardingNext = 'onboardingNext';
  static const onboardingPrivacyBody = 'onboardingPrivacyBody';
  static const onboardingPrivacyTitle = 'onboardingPrivacyTitle';
  static const onboardingProxyBody = 'onboardingProxyBody';
  static const onboardingProxyTitle = 'onboardingProxyTitle';
  static const onboardingSkip = 'onboardingSkip';
  static const onboardingStart = 'onboardingStart';
  static const pinnedMessagesEmpty = 'pinnedMessagesEmpty';
  static const pinnedMessagesSentBy = 'pinnedMessagesSentBy';
  static const pollComposerAddOption = 'pollComposerAddOption';
  static const pollComposerCreatePollTitle = 'pollComposerCreatePollTitle';
  static const pollComposerOptionLabel = 'pollComposerOptionLabel';
  static const pollComposerQuestionRequired = 'pollComposerQuestionRequired';
  static const pollComposerSendFailed = 'pollComposerSendFailed';
  static const pollComposerSingleChoiceLimitHint =
      'pollComposerSingleChoiceLimitHint';
  static const premiumLabel = 'premiumLabel';
  static const privacyBlockedUsers = 'privacyBlockedUsers';
  static const privacyBlockedUsersEmpty = 'privacyBlockedUsersEmpty';
  static const privacyAddChats = 'privacyAddChats';
  static const privacyAddUsers = 'privacyAddUsers';
  static const privacyAlwaysAllow = 'privacyAlwaysAllow';
  static const privacyBio = 'privacyBio';
  static const privacyBirthday = 'privacyBirthday';
  static const privacyCalls = 'privacyCalls';
  static const privacyCurrentDevice = 'privacyCurrentDevice';
  static const privacyDeleteTelegramAccount = 'privacyDeleteTelegramAccount';
  static const privacyDeleteTelegramAccountConfirm =
      'privacyDeleteTelegramAccountConfirm';
  static const privacyDeletingAccount = 'privacyDeletingAccount';
  static const privacyDeletePassword = 'privacyDeletePassword';
  static const privacyDeletePasswordMessage = 'privacyDeletePasswordMessage';
  static const privacyDeleteReason = 'privacyDeleteReason';
  static const privacyDeleteContinue = 'privacyDeleteContinue';
  static const privacyDeleteNoPasswordDelay = 'privacyDeleteNoPasswordDelay';
  static const privacyDeletePendingTitle = 'privacyDeletePendingTitle';
  static const privacyDeletePendingMessage = 'privacyDeletePendingMessage';
  static const privacyDeleteIncorrectPassword =
      'privacyDeleteIncorrectPassword';
  static const privacyDeleteLocalCleanupFailed =
      'privacyDeleteLocalCleanupFailed';
  static const privacyCancelDeletionTitle = 'privacyCancelDeletionTitle';
  static const privacyCancelDeletionMessage = 'privacyCancelDeletionMessage';
  static const privacyCancelDeletionCode = 'privacyCancelDeletionCode';
  static const privacyCancelDeletionConfirm = 'privacyCancelDeletionConfirm';
  static const privacyCancelDeletionResend = 'privacyCancelDeletionResend';
  static const privacyCancelDeletionResendWait =
      'privacyCancelDeletionResendWait';
  static const privacyCancelDeletionWrongAccount =
      'privacyCancelDeletionWrongAccount';
  static const privacyCancelDeletionSuccessTitle =
      'privacyCancelDeletionSuccessTitle';
  static const privacyCancelDeletionSuccessMessage =
      'privacyCancelDeletionSuccessMessage';
  static const privacyDangerZone = 'privacyDangerZone';
  static const privacyDangerWarning = 'privacyDangerWarning';
  static const privacyIfAway = 'privacyIfAway';
  static const privacyIfAwayDescription = 'privacyIfAwayDescription';
  static const privacyAwayMonth = 'privacyAwayMonth';
  static const privacyAwayMonths = 'privacyAwayMonths';
  static const privacyAwayDays = 'privacyAwayDays';
  static const privacyDeleteTelegramAccountMessage =
      'privacyDeleteTelegramAccountMessage';
  static const privacyDeviceApp = 'privacyDeviceApp';
  static const privacyDisabled = 'privacyDisabled';
  static const privacyEnabled = 'privacyEnabled';
  static const privacyForwardedMessages = 'privacyForwardedMessages';
  static const privacyGifts = 'privacyGifts';
  static const privacyGroupsAndChannels = 'privacyGroupsAndChannels';
  static const privacyLastSeen = 'privacyLastSeen';
  static const privacyLoggedInDevices = 'privacyLoggedInDevices';
  static const privacyMessages = 'privacyMessages';
  static const privacyNeverAllow = 'privacyNeverAllow';
  static const privacyOtherDevices = 'privacyOtherDevices';
  static const privacyPeerToPeer = 'privacyPeerToPeer';
  static const privacyPhoneNumber = 'privacyPhoneNumber';
  static const privacyProfilePhoto = 'privacyProfilePhoto';
  static const privacyLoginQrAcceptFailed = 'privacyLoginQrAcceptFailed';
  static const privacyLoginQrAccepted = 'privacyLoginQrAccepted';
  static const privacyLoginQrCameraPermission =
      'privacyLoginQrCameraPermission';
  static const privacyLoginQrInvalid = 'privacyLoginQrInvalid';
  static const privacyNoOtherDevices = 'privacyNoOtherDevices';
  static const privacySavedMusic = 'privacySavedMusic';
  static const privacyScanLoginQr = 'privacyScanLoginQr';
  static const privacyScanLoginQrSubtitle = 'privacyScanLoginQrSubtitle';
  static const privacySessionApplication = 'privacySessionApplication';
  static const privacySessionDetails = 'privacySessionDetails';
  static const privacySessionDevice = 'privacySessionDevice';
  static const privacySessionIpAddress = 'privacySessionIpAddress';
  static const privacySessionLastActive = 'privacySessionLastActive';
  static const privacySessionLastActiveLabel = 'privacySessionLastActiveLabel';
  static const privacySessionLoggedIn = 'privacySessionLoggedIn';
  static const privacySessionNo = 'privacySessionNo';
  static const privacySessionOfficialApplication =
      'privacySessionOfficialApplication';
  static const privacySessionSecretChats = 'privacySessionSecretChats';
  static const privacySessionStatus = 'privacySessionStatus';
  static const privacySessionSystem = 'privacySessionSystem';
  static const privacySessionYes = 'privacySessionYes';
  static const privacySectionTitle = 'privacySectionTitle';
  static const privacySecuritySectionTitle = 'privacySecuritySectionTitle';
  static const privacySecurityTitle = 'privacySecurityTitle';
  static const privacyTerminateAllOtherSessions =
      'privacyTerminateAllOtherSessions';
  static const privacyTerminateSession = 'privacyTerminateSession';
  static const privacyTerminateSessionMessage =
      'privacyTerminateSessionMessage';
  static const privacyTerminateSessionQuestion =
      'privacyTerminateSessionQuestion';
  static const privacyTwoStepVerification = 'privacyTwoStepVerification';
  static const privacyUnblock = 'privacyUnblock';
  static const privacyVisibilityContacts = 'privacyVisibilityContacts';
  static const privacyVisibilityEveryone = 'privacyVisibilityEveryone';
  static const privacyVisibilityNobody = 'privacyVisibilityNobody';
  static const privacyVoiceMessages = 'privacyVoiceMessages';
  static const privacyWhoCanFindByNumber = 'privacyWhoCanFindByNumber';
  static const peerColorApply = 'peerColorApply';
  static const peerColorBrowseGifts = 'peerColorBrowseGifts';
  static const peerColorCancel = 'peerColorCancel';
  static const peerColorClearLocalGift = 'peerColorClearLocalGift';
  static const peerColorGiftApplyLocal = 'peerColorGiftApplyLocal';
  static const peerColorGiftApplyMessage = 'peerColorGiftApplyMessage';
  static const peerColorGiftApplyNetwork = 'peerColorGiftApplyNetwork';
  static const peerColorGiftApplyTitle = 'peerColorGiftApplyTitle';
  static const peerColorGiftCatalogChip = 'peerColorGiftCatalogChip';
  static const peerColorGiftCatalogEmpty = 'peerColorGiftCatalogEmpty';
  static const peerColorGiftCatalogPreviewHint =
      'peerColorGiftCatalogPreviewHint';
  static const peerColorGiftEmptyName = 'peerColorGiftEmptyName';
  static const peerColorGiftEmptyProfile = 'peerColorGiftEmptyProfile';
  static const giftWallLoadFailed = 'giftWallLoadFailed';
  static const peerColorGiftFooter = 'peerColorGiftFooter';
  static const peerColorGiftLocalApplied = 'peerColorGiftLocalApplied';
  static const peerColorGiftPreviewBadge = 'peerColorGiftPreviewBadge';
  static const peerColorGiftSlugAction = 'peerColorGiftSlugAction';
  static const peerColorGiftSlugHint = 'peerColorGiftSlugHint';
  static const peerColorLocalGiftActive = 'peerColorLocalGiftActive';
  static const peerColorMyGifts = 'peerColorMyGifts';
  static const peerColorNamePreviewBody = 'peerColorNamePreviewBody';
  static const peerColorNotSelected = 'peerColorNotSelected';
  static const peerColorOfficialGiftFooter = 'peerColorOfficialGiftFooter';
  static const peerColorProfileIcon = 'peerColorProfileIcon';
  static const peerColorProfileIconHint = 'peerColorProfileIconHint';
  static const peerColorReplyIcon = 'peerColorReplyIcon';
  static const peerColorReplyIconHint = 'peerColorReplyIconHint';
  static const peerColorTabName = 'peerColorTabName';
  static const peerColorTabProfile = 'peerColorTabProfile';
  static const peerColorTitle = 'peerColorTitle';
  static const peerColorUseGift = 'peerColorUseGift';
  static const localPeerStyleApplied = 'localPeerStyleApplied';
  static const localPeerStyleClear = 'localPeerStyleClear';
  static const localPeerStyleCleared = 'localPeerStyleCleared';
  static const localPeerStyleEntry = 'localPeerStyleEntry';
  static const localPeerStyleEntryHint = 'localPeerStyleEntryHint';
  static const localPeerStyleGiftFooter = 'localPeerStyleGiftFooter';
  static const localPeerStyleSubtitle = 'localPeerStyleSubtitle';
  static const localPeerStyleTitle = 'localPeerStyleTitle';
  static const peerProfileActionBoost = 'peerProfileActionBoost';
  static const peerProfileActionCall = 'peerProfileActionCall';
  static const peerProfileActionDiscuss = 'peerProfileActionDiscuss';
  static const peerProfileActionEditInfo = 'peerProfileActionEditInfo';
  static const peerProfileActionEditUsername = 'peerProfileActionEditUsername';
  static const peerProfileActionGift = 'peerProfileActionGift';
  static const peerProfileActionJoin = 'peerProfileActionJoin';
  static const peerProfileActionLeave = 'peerProfileActionLeave';
  static const peerProfileActionMessage = 'peerProfileActionMessage';
  static const peerProfileActionMore = 'peerProfileActionMore';
  static const peerProfileActionMute = 'peerProfileActionMute';
  static const peerProfileActionQr = 'peerProfileActionQr';
  static const peerProfileBoostApplied = 'peerProfileBoostApplied';
  static const peerProfileBoostFailed = 'peerProfileBoostFailed';
  static const peerProfileBoostLevel = 'peerProfileBoostLevel';
  static const peerProfileBoostNoSlots = 'peerProfileBoostNoSlots';
  static const peerProfileActionReport = 'peerProfileActionReport';
  static const peerProfileActionSetPhoto = 'peerProfileActionSetPhoto';
  static const peerProfileActionSettings = 'peerProfileActionSettings';
  static const peerProfileActionShare = 'peerProfileActionShare';
  static const peerProfileBlockBot = 'peerProfileBlockBot';
  static const peerProfileActionStop = 'peerProfileActionStop';
  static const peerProfileActionBlock = 'peerProfileActionBlock';
  static const peerProfileActionAddToGroup = 'peerProfileActionAddToGroup';
  static const peerProfileActionAddToChannel = 'peerProfileActionAddToChannel';
  static const peerProfileActionOpenApp = 'peerProfileActionOpenApp';
  static const peerProfileActionSimilarChannels =
      'peerProfileActionSimilarChannels';
  static const peerProfileActionUnmute = 'peerProfileActionUnmute';
  static const peerProfileActionVideo = 'peerProfileActionVideo';
  static const peerProfileActionVoiceChat = 'peerProfileActionVoiceChat';
  static const peerProfileBoostUnavailable = 'peerProfileBoostUnavailable';
  static const peerProfileGroupsInCommonEmpty =
      'peerProfileGroupsInCommonEmpty';
  static const peerProfileNotifications = 'peerProfileNotifications';
  static const peerProfileTabFiles = 'peerProfileTabFiles';
  static const peerProfileTabStories = 'peerProfileTabStories';
  static const peerProfileTabBotPreviews = 'peerProfileTabBotPreviews';
  static const peerProfileTabGifts = 'peerProfileTabGifts';
  static const peerProfileTabGroupsInCommon = 'peerProfileTabGroupsInCommon';
  static const peerProfileTabLinks = 'peerProfileTabLinks';
  static const peerProfileTabMedia = 'peerProfileTabMedia';
  static const peerProfileTabMembers = 'peerProfileTabMembers';
  static const peerProfileTabMusic = 'peerProfileTabMusic';
  static const peerProfileTabSavedMessages = 'peerProfileTabSavedMessages';
  static const peerProfileTabPolls = 'peerProfileTabPolls';
  static const peerProfileTabSimilarChannels = 'peerProfileTabSimilarChannels';
  static const peerProfileTabSimilarBots = 'peerProfileTabSimilarBots';
  static const peerProfileTabVoice = 'peerProfileTabVoice';
  static const peerProfileTabGifs = 'peerProfileTabGifs';
  static const profileAddAccount = 'profileAddAccount';
  static const profileDayMode = 'profileDayMode';
  static const profileDetailVerified = 'profileDetailVerified';
  static const profileDetailVerifiedByTelegram =
      'profileDetailVerifiedByTelegram';
  static const profileDetailVerification = 'profileDetailVerification';
  static const profileDetailAddFriend = 'profileDetailAddFriend';
  static const profileDetailAddFriendDone = 'profileDetailAddFriendDone';
  static const profileDetailAddFriendFailed = 'profileDetailAddFriendFailed';
  static const profileDetailAudioVideoCall = 'profileDetailAudioVideoCall';
  static const profileDetailBio = 'profileDetailBio';
  static const profileDetailBotCommands = 'profileDetailBotCommands';
  static const profileDetailBirthday = 'profileDetailBirthday';
  static const profileDetailCardLinkCopied = 'profileDetailCardLinkCopied';
  static const profileDetailFeaturedPhotos = 'profileDetailFeaturedPhotos';
  static const profileDetailLocation = 'profileDetailLocation';
  static const profileDetailMediaFiles = 'profileDetailMediaFiles';
  static const profileDetailMonthDayDate = 'profileDetailMonthDayDate';
  static const profileDetailMusic = 'profileDetailMusic';
  static const profileDetailSendMessage = 'profileDetailSendMessage';
  static const profileDetailYearMonthDate = 'profileDetailYearMonthDate';
  static const profileNightMode = 'profileNightMode';
  static const profileLogOutAccount = 'profileLogOutAccount';
  static const profileAccountSwitchIncomplete =
      'profileAccountSwitchIncomplete';
  static const profileLogOutAccountConfirm = 'profileLogOutAccountConfirm';
  static const profileRemoveAccount = 'profileRemoveAccount';
  static const profileRemoveAccountConfirm = 'profileRemoveAccountConfirm';
  static const profileSettings = 'profileSettings';
  static const proxyAddFailed = 'proxyAddFailed';
  static const proxyAddProxy = 'proxyAddProxy';
  static const proxyAutoSwitch = 'proxyAutoSwitch';
  static const proxyBotPromo = 'proxyBotPromo';
  static const proxyBotPromoBody = 'proxyBotPromoBody';
  static const proxyBotPromoCta = 'proxyBotPromoCta';
  static const proxyBotPromoTitle = 'proxyBotPromoTitle';
  static const sageGuardActionFailed = 'sageGuardActionFailed';
  static const sageGuardBody = 'sageGuardBody';
  static const sageGuardBotBlocked = 'sageGuardBotBlocked';
  static const sageGuardCta = 'sageGuardCta';
  static const sageGuardFeatureChannelManagement =
      'sageGuardFeatureChannelManagement';
  static const sageGuardFeatureManagement = 'sageGuardFeatureManagement';
  static const sageGuardFeatureSpam = 'sageGuardFeatureSpam';
  static const sageGuardFeatureVerification = 'sageGuardFeatureVerification';
  static const sageGuardNetworkFailed = 'sageGuardNetworkFailed';
  static const sageGuardOpenBot = 'sageGuardOpenBot';
  static const sageGuardPermissionBody = 'sageGuardPermissionBody';
  static const sageGuardPermissionTitle = 'sageGuardPermissionTitle';
  static const sageGuardRecommended = 'sageGuardRecommended';
  static const sageGuardResolveFailed = 'sageGuardResolveFailed';
  static const sageGuardTile = 'sageGuardTile';
  static const sageGuardTitle = 'sageGuardTitle';
  static const communityPassportTitle = 'communityPassportTitle';
  static const chatMenuCreateBadge = 'chatMenuCreateBadge';
  static const chatMenuCreateBadgeSubtitle = 'chatMenuCreateBadgeSubtitle';
  static const communityPassportFree = 'communityPassportFree';
  static const communityPassportOwnerPitch = 'communityPassportOwnerPitch';
  static const communityPassportStudioTitle = 'communityPassportStudioTitle';
  static const communityPassportCreateHeadline =
      'communityPassportCreateHeadline';
  static const communityPassportCreateBody = 'communityPassportCreateBody';
  static const communityPassportAiArtwork = 'communityPassportAiArtwork';
  static const communityPassportAiArtworkBody =
      'communityPassportAiArtworkBody';
  static const communityPassportAiHint = 'communityPassportAiHint';
  static const communityPassportAiPromptTitle =
      'communityPassportAiPromptTitle';
  static const communityBadgeArtworkRequired = 'communityBadgeArtworkRequired';
  static const communityBadgeClassicDraftRemoved =
      'communityBadgeClassicDraftRemoved';
  static const communityPassportAiPromptHelp = 'communityPassportAiPromptHelp';
  static const communityPassportAiBriefRequired =
      'communityPassportAiBriefRequired';
  static const communityPassportAiInspiration =
      'communityPassportAiInspiration';
  static const communityPassportAiIdeaGuardian =
      'communityPassportAiIdeaGuardian';
  static const communityPassportAiIdeaGuardianPrompt =
      'communityPassportAiIdeaGuardianPrompt';
  static const communityPassportAiIdeaConnection =
      'communityPassportAiIdeaConnection';
  static const communityPassportAiIdeaConnectionPrompt =
      'communityPassportAiIdeaConnectionPrompt';
  static const communityPassportAiIdeaGrowth = 'communityPassportAiIdeaGrowth';
  static const communityPassportAiIdeaGrowthPrompt =
      'communityPassportAiIdeaGrowthPrompt';
  static const communityPassportAiIdeaKnowledge =
      'communityPassportAiIdeaKnowledge';
  static const communityPassportAiIdeaKnowledgePrompt =
      'communityPassportAiIdeaKnowledgePrompt';
  static const communityPassportAiMoodTitle = 'communityPassportAiMoodTitle';
  static const communityPassportAiAuto = 'communityPassportAiAuto';
  static const communityPassportAiMoodHelp = 'communityPassportAiMoodHelp';
  static const communityPassportAiMaterialTitle =
      'communityPassportAiMaterialTitle';
  static const communityPassportAiMaterialHelp =
      'communityPassportAiMaterialHelp';
  static const communityPassportAiWorldTitle = 'communityPassportAiWorldTitle';
  static const communityPassportAiWorldHelp = 'communityPassportAiWorldHelp';
  static const communityPassportAiSummary = 'communityPassportAiSummary';
  static const communityPassportAiGenerate = 'communityPassportAiGenerate';
  static const communityPassportAiGenerateHelp =
      'communityPassportAiGenerateHelp';
  static const communityPassportAiRegenerate = 'communityPassportAiRegenerate';
  static const communityPassportAiGenerating = 'communityPassportAiGenerating';
  static const communityPassportAiMysterious = 'communityPassportAiMysterious';
  static const communityPassportAiBold = 'communityPassportAiBold';
  static const communityPassportAiFriendly = 'communityPassportAiFriendly';
  static const communityPassportAiCalm = 'communityPassportAiCalm';
  static const communityPassportAiElegant = 'communityPassportAiElegant';
  static const communityPassportAiPlayful = 'communityPassportAiPlayful';
  static const communityPassportAiSolemn = 'communityPassportAiSolemn';
  static const communityPassportAiFuturistic = 'communityPassportAiFuturistic';
  static const communityPassportAiNostalgic = 'communityPassportAiNostalgic';
  static const communityPassportAiEnamel = 'communityPassportAiEnamel';
  static const communityPassportAiMetal = 'communityPassportAiMetal';
  static const communityPassportAiGlass = 'communityPassportAiGlass';
  static const communityPassportAiCeramic = 'communityPassportAiCeramic';
  static const communityPassportAiJade = 'communityPassportAiJade';
  static const communityPassportAiWoodcut = 'communityPassportAiWoodcut';
  static const communityPassportAiPaperCut = 'communityPassportAiPaperCut';
  static const communityPassportAiHolographic =
      'communityPassportAiHolographic';
  static const communityPassportAiPixel = 'communityPassportAiPixel';
  static const communityPassportAiSpace = 'communityPassportAiSpace';
  static const communityPassportAiEasternFantasy =
      'communityPassportAiEasternFantasy';
  static const communityPassportAiNature = 'communityPassportAiNature';
  static const communityPassportAiCyberpunk = 'communityPassportAiCyberpunk';
  static const communityPassportAiRetroWeb = 'communityPassportAiRetroWeb';
  static const communityPassportAiOcean = 'communityPassportAiOcean';
  static const communityPassportAiAncientMyth =
      'communityPassportAiAncientMyth';
  static const communityPassportAiUrbanNight = 'communityPassportAiUrbanNight';
  static const communityPassportAiAcademy = 'communityPassportAiAcademy';
  static const communityPassportAiSteampunk = 'communityPassportAiSteampunk';
  static const communityPassportAiDreamscape = 'communityPassportAiDreamscape';
  static const communityPassportAiArena = 'communityPassportAiArena';
  static const communityPassportAiMore = 'communityPassportAiMore';
  static const communityPassportAiLess = 'communityPassportAiLess';
  static const communityPassportAiCustom = 'communityPassportAiCustom';
  static const communityPassportAiCustomTitle =
      'communityPassportAiCustomTitle';
  static const communityPassportAiCustomHelp = 'communityPassportAiCustomHelp';
  static const communityPassportAiEmblem = 'communityPassportAiEmblem';
  static const communityPassportAiMascot = 'communityPassportAiMascot';
  static const communityPassportAiGlyph = 'communityPassportAiGlyph';
  static const communityPassportAiEmblemDescription =
      'communityPassportAiEmblemDescription';
  static const communityPassportAiMascotDescription =
      'communityPassportAiMascotDescription';
  static const communityPassportAiGlyphDescription =
      'communityPassportAiGlyphDescription';
  static const communityPassportAiLimit = 'communityPassportAiLimit';
  static const communityPassportAiInProgress = 'communityPassportAiInProgress';
  static const communityPassportAiContentBlocked =
      'communityPassportAiContentBlocked';
  static const communityPassportBadgeName = 'communityPassportBadgeName';
  static const communityPassportTagline = 'communityPassportTagline';
  static const communityPassportSupply = 'communityPassportSupply';
  static const communityPassportExpiry = 'communityPassportExpiry';
  static const communityPassportNever = 'communityPassportNever';
  static const communityPassportDays = 'communityPassportDays';
  static const communityPassportStyle = 'communityPassportStyle';
  static const communityPassportStyleHelp = 'communityPassportStyleHelp';
  static const communityPassportStyleAurora = 'communityPassportStyleAurora';
  static const communityPassportStyleMidnight =
      'communityPassportStyleMidnight';
  static const communityPassportStyleSunrise = 'communityPassportStyleSunrise';
  static const communityPassportStyleOcean = 'communityPassportStyleOcean';
  static const communityPassportStyleForest = 'communityPassportStyleForest';
  static const communityPassportStyleCandy = 'communityPassportStyleCandy';
  static const communityPassportStyleMono = 'communityPassportStyleMono';
  static const communityPassportStyleRoyal = 'communityPassportStyleRoyal';
  static const communityPassportDesignStep = 'communityPassportDesignStep';
  static const communityPassportIssueStep = 'communityPassportIssueStep';
  static const communityPassportNextIssue = 'communityPassportNextIssue';
  static const communityPassportIssueConfirm = 'communityPassportIssueConfirm';
  static const communityPassportThemeFromArtwork =
      'communityPassportThemeFromArtwork';
  static const communityPassportThemeCustom = 'communityPassportThemeCustom';
  static const communityPassportThemeSurprise =
      'communityPassportThemeSurprise';
  static const communityPassportThemePattern = 'communityPassportThemePattern';
  static const communityPassportThemeAngle = 'communityPassportThemeAngle';
  static const communityPassportThemeIntensity =
      'communityPassportThemeIntensity';
  static const communityPassportThemeExtractFailed =
      'communityPassportThemeExtractFailed';
  static const communityPassportPatternNone = 'communityPassportPatternNone';
  static const communityPassportPatternGlow = 'communityPassportPatternGlow';
  static const communityPassportPatternStars = 'communityPassportPatternStars';
  static const communityPassportPatternRings = 'communityPassportPatternRings';
  static const communityPassportPatternGrid = 'communityPassportPatternGrid';
  static const communityPassportPatternGrain = 'communityPassportPatternGrain';
  static const communityPassportDraftConflict =
      'communityPassportDraftConflict';
  static const communityPassportDiscardDraft = 'communityPassportDiscardDraft';
  static const communityPassportDiscardDraftBody =
      'communityPassportDiscardDraftBody';
  static const communityPassportReviewTitle = 'communityPassportReviewTitle';
  static const communityPassportReviewBody = 'communityPassportReviewBody';
  static const communityPassportReviewConfirm =
      'communityPassportReviewConfirm';
  static const communityPassportCreating = 'communityPassportCreating';
  static const communityPassportCreate = 'communityPassportCreate';
  static const communityPassportPrivacyNote = 'communityPassportPrivacyNote';
  static const communityPassportIssued = 'communityPassportIssued';
  static const communityPassportClaimTitle = 'communityPassportClaimTitle';
  static const communityPassportUnavailable = 'communityPassportUnavailable';
  static const communityPassportClaiming = 'communityPassportClaiming';
  static const communityPassportClaim = 'communityPassportClaim';
  static const communityPassportMembershipNote =
      'communityPassportMembershipNote';
  static const communityPassportOpenCommunity =
      'communityPassportOpenCommunity';
  static const communityPassportClaimedSuccess =
      'communityPassportClaimedSuccess';
  static const communityPassportShareMine = 'communityPassportShareMine';
  static const communityPassportCelebrateTitle =
      'communityPassportCelebrateTitle';
  static const communityPassportCelebrateBody =
      'communityPassportCelebrateBody';
  static const communityPassportWearAction = 'communityPassportWearAction';
  static const communityPassportWearing = 'communityPassportWearing';
  static const communityPassportWearTitle = 'communityPassportWearTitle';
  static const communityPassportWearBody = 'communityPassportWearBody';
  static const communityPassportWearFeatured = 'communityPassportWearFeatured';
  static const communityPassportWearFeaturedHint =
      'communityPassportWearFeaturedHint';
  static const communityPassportWearFeaturedReplace =
      'communityPassportWearFeaturedReplace';
  static const communityPassportWearConfirm = 'communityPassportWearConfirm';
  static const communityPassportWearDone = 'communityPassportWearDone';
  static const communityPassportWearManageTitle =
      'communityPassportWearManageTitle';
  static const communityPassportWearRemoveChat =
      'communityPassportWearRemoveChat';
  static const communityPassportWearRemoveFeatured =
      'communityPassportWearRemoveFeatured';
  static const communityPassportWearRemoved = 'communityPassportWearRemoved';
  static const communityPassportStoryAction = 'communityPassportStoryAction';
  static const communityPassportStoryTitle = 'communityPassportStoryTitle';
  static const communityPassportStoryDuration =
      'communityPassportStoryDuration';
  static const communityPassportStoryPrivacy = 'communityPassportStoryPrivacy';
  static const communityPassportStoryCaption = 'communityPassportStoryCaption';
  static const communityPassportStoryEveryone =
      'communityPassportStoryEveryone';
  static const communityPassportStoryContacts =
      'communityPassportStoryContacts';
  static const communityPassportStoryCloseFriends =
      'communityPassportStoryCloseFriends';
  static const communityPassportStoryPublish = 'communityPassportStoryPublish';
  static const communityPassportStoryPublishing =
      'communityPassportStoryPublishing';
  static const communityPassportStoryPublished =
      'communityPassportStoryPublished';
  static const communityPassportStoryPending = 'communityPassportStoryPending';
  static const communityPassportStoryPremium = 'communityPassportStoryPremium';
  static const communityPassportStoryLimit = 'communityPassportStoryLimit';
  static const communityPassportLater = 'communityPassportLater';
  static const communityPassportActionFailed = 'communityPassportActionFailed';
  static const communityPassportAccountChanged =
      'communityPassportAccountChanged';
  static const communityPassportManageMine = 'communityPassportManageMine';
  static const communityPassportCardVerify = 'communityPassportCardVerify';
  static const communityPassportVerifiedMember =
      'communityPassportVerifiedMember';
  static const communityPassportClaimedOn = 'communityPassportClaimedOn';
  static const communityPassportCardClaimYours =
      'communityPassportCardClaimYours';
  static const communityPassportCardFrom = 'communityPassportCardFrom';
  static const communityPassportStoryCaptionFull =
      'communityPassportStoryCaptionFull';
  static const communityPassportStoryCaptionCompact =
      'communityPassportStoryCaptionCompact';
  static const communityPassportStoryCaptionShort =
      'communityPassportStoryCaptionShort';
  static const communityPassportLinkCopied = 'communityPassportLinkCopied';
  static const communityPassportShareFailed = 'communityPassportShareFailed';
  static const communityPassportShareTitle = 'communityPassportShareTitle';
  static const communityPassportGeneratingCard =
      'communityPassportGeneratingCard';
  static const communityPassportShareCard = 'communityPassportShareCard';
  static const communityPassportShareLink = 'communityPassportShareLink';
  static const communityPassportShareReady = 'communityPassportShareReady';
  static const communityPassportShareOwnerBody =
      'communityPassportShareOwnerBody';
  static const communityPassportShareMemberBody =
      'communityPassportShareMemberBody';
  static const peerProfileTabBadges = 'peerProfileTabBadges';
  static const communityPassportWearLimit = 'communityPassportWearLimit';
  static const communityPassportMine = 'communityPassportMine';
  static const communityPassportEmpty = 'communityPassportEmpty';
  static const communityPassportCollectionSummary =
      'communityPassportCollectionSummary';
  static const communityPassportFeaturedStatus =
      'communityPassportFeaturedStatus';
  static const communityPassportContextualStatus =
      'communityPassportContextualStatus';
  static const communityPassportViewCard = 'communityPassportViewCard';
  static const communityPassportOwnerRequired =
      'communityPassportOwnerRequired';
  static const communityPassportOwnerCheckFailed =
      'communityPassportOwnerCheckFailed';
  static const communityPassportIdentityRequired =
      'communityPassportIdentityRequired';
  static const communityPassportMembershipRequired =
      'communityPassportMembershipRequired';
  static const communityPassportSoldOut = 'communityPassportSoldOut';
  static const communityPassportExpired = 'communityPassportExpired';
  static const communityPassportPaused = 'communityPassportPaused';
  static const communityPassportCampaignLimit =
      'communityPassportCampaignLimit';
  static const communityPassportNetworkError = 'communityPassportNetworkError';
  static const communityPassportDefaultBadge = 'communityPassportDefaultBadge';
  static const communityPassportDefaultTagline =
      'communityPassportDefaultTagline';
  static const communityPassportCardClaimHint =
      'communityPassportCardClaimHint';
  static const communityPassportCardSerialHint =
      'communityPassportCardSerialHint';
  static const communityPassportCardLimited = 'communityPassportCardLimited';
  static const communityPassportCardSaved = 'communityPassportCardSaved';
  static const communityPassportCardClaimed = 'communityPassportCardClaimed';
  static const communityPassportCardOpen = 'communityPassportCardOpen';
  static const proxyCatalogFailed = 'proxyCatalogFailed';
  static const proxyCatalogLoading = 'proxyCatalogLoading';
  static const proxyCatalogRetry = 'proxyCatalogRetry';
  static const proxyCatalogSection = 'proxyCatalogSection';
  static const proxyConnected = 'proxyConnected';
  static const proxyConnecting = 'proxyConnecting';
  static const proxyDeleteProxy = 'proxyDeleteProxy';
  static const proxyDescription = 'proxyDescription';
  static const proxyDisabled = 'proxyDisabled';
  static const proxyEditFailed = 'proxyEditFailed';
  static const proxyEditProxy = 'proxyEditProxy';
  static const proxyEmptyList = 'proxyEmptyList';
  static const proxyGuideFromLogin = 'proxyGuideFromLogin';
  static const proxyHostOrIp = 'proxyHostOrIp';
  static const proxyLinkPrompt = 'proxyLinkPrompt';
  static const proxyMineSection = 'proxyMineSection';
  static const proxyOptional = 'proxyOptional';
  static const proxyPassword = 'proxyPassword';
  static const proxyPing = 'proxyPing';
  static const proxyPingFailed = 'proxyPingFailed';
  static const proxyPingPending = 'proxyPingPending';
  static const proxyPingTimeout = 'proxyPingTimeout';
  static const proxyNetworkUnavailable = 'proxyNetworkUnavailable';
  static const proxyFastest = 'proxyFastest';
  static const proxyEnableFailed = 'proxyEnableFailed';
  static const proxyPingHint = 'proxyPingHint';
  static const proxyPingMs = 'proxyPingMs';
  static const proxyPinging = 'proxyPinging';
  static const proxyPort = 'proxyPort';
  static const proxyRefreshPing = 'proxyRefreshPing';
  static const proxySecret = 'proxySecret';
  static const proxyServer = 'proxyServer';
  static const proxyTapForPublicProxy = 'proxyTapForPublicProxy';
  static const proxyTitle = 'proxyTitle';
  static const qrCodeGroupTitle = 'qrCodeGroupTitle';
  static const qrCodeMineTitle = 'qrCodeMineTitle';
  static const qrCodeNoGroupQrCode = 'qrCodeNoGroupQrCode';
  static const qrCodeScanToAddFriend = 'qrCodeScanToAddFriend';
  static const qrCodeScanToJoinGroup = 'qrCodeScanToJoinGroup';
  static const readLaterAction = 'readLaterAction';
  static const readLaterAdded = 'readLaterAdded';
  static const readLaterAlreadyAdded = 'readLaterAlreadyAdded';
  static const readLaterEmpty = 'readLaterEmpty';
  static const readLaterNoPreview = 'readLaterNoPreview';
  static const readLaterRemove = 'readLaterRemove';
  static const readLaterRemoved = 'readLaterRemoved';
  static const readLaterTitle = 'readLaterTitle';
  static const repeatMessageFailed = 'repeatMessageFailed';
  static const messageActionRepeat = 'messageActionRepeat';
  static const readLaterUnavailableBody = 'readLaterUnavailableBody';
  static const readLaterUnavailableTitle = 'readLaterUnavailableTitle';
  static const readLaterUnknownChat = 'readLaterUnknownChat';
  static const rateAppNotNow = 'rateAppNotNow';
  static const rateAppPromptMessage = 'rateAppPromptMessage';
  static const rateAppPromptTitle = 'rateAppPromptTitle';
  static const rateAppTitle = 'rateAppTitle';
  static const rateAppYes = 'rateAppYes';
  static const richTextComposerAddColumn = 'richTextComposerAddColumn';
  static const richTextComposerAddRow = 'richTextComposerAddRow';
  static const richTextComposerContentPlaceholder =
      'richTextComposerContentPlaceholder';
  static const richTextComposerFormatBold = 'richTextComposerFormatBold';
  static const richTextComposerFormatBoldMark =
      'richTextComposerFormatBoldMark';
  static const richTextComposerFormatCode = 'richTextComposerFormatCode';
  static const richTextComposerFormatItalic = 'richTextComposerFormatItalic';
  static const richTextComposerFormatItalicMark =
      'richTextComposerFormatItalicMark';
  static const richTextComposerFormatSpoiler = 'richTextComposerFormatSpoiler';
  static const richTextComposerFormatStrikethrough =
      'richTextComposerFormatStrikethrough';
  static const richTextComposerFormatStrikethroughMark =
      'richTextComposerFormatStrikethroughMark';
  static const richTextComposerFormatUnderline =
      'richTextComposerFormatUnderline';
  static const richTextComposerFormatUnderlineMark =
      'richTextComposerFormatUnderlineMark';
  static const richTextComposerInsertTable = 'richTextComposerInsertTable';
  static const richTextComposerPhotoVideo = 'richTextComposerPhotoVideo';
  static const richTextComposerRemoveColumn = 'richTextComposerRemoveColumn';
  static const richTextComposerRemoveRow = 'richTextComposerRemoveRow';
  static const richTextComposerRemoveTable = 'richTextComposerRemoveTable';
  static const summaryCopied = 'summaryCopied';
  static const summaryCopy = 'summaryCopy';
  static const summaryGenerating = 'summaryGenerating';
  static const summaryRange24h = 'summaryRange24h';
  static const summaryRange7d = 'summaryRange7d';
  static const summaryRangeRecent = 'summaryRangeRecent';
  static const summarySetupHint = 'summarySetupHint';
  static const summaryShareFooter = 'summaryShareFooter';
  static const summaryShareImage = 'summaryShareImage';
  static const summaryShareImageFailed = 'summaryShareImageFailed';
  static const summaryShareImageSaved = 'summaryShareImageSaved';
  static const summaryShareImageShared = 'summaryShareImageShared';
  static const summarySourceCoverage = 'summarySourceCoverage';
  static const summaryContextLimited = 'summaryContextLimited';
  static const summaryReadingHistory = 'summaryReadingHistory';
  static const summaryCancelled = 'summaryCancelled';
  static const summarySparseRange = 'summarySparseRange';
  static const summaryTodoLabel = 'summaryTodoLabel';
  static const summaryEmpty = 'summaryEmpty';
  static const summaryFailed = 'summaryFailed';
  static const summaryNeedSetup = 'summaryNeedSetup';
  static const summaryOpenSettings = 'summaryOpenSettings';
  static const chatInitialPositionRetry = 'chatInitialPositionRetry';
  static const chatInitialRequestRetry = 'chatInitialRequestRetry';
  static const chatInitialConnectionRetry = 'chatInitialConnectionRetry';
  static const summaryRetry = 'summaryRetry';
  static const startupSlow = 'startupSlow';
  static const startupRetrying = 'startupRetrying';
  static const startupRetry = 'startupRetry';
  static const startupDiagnostics = 'startupDiagnostics';
  static const startupIncomplete = 'startupIncomplete';
  static const summarySettingsApiKey = 'summarySettingsApiKey';
  static const summarySettingsBaseUrl = 'summarySettingsBaseUrl';
  static const summarySettingsBuiltinKey = 'summarySettingsBuiltinKey';
  static const summarySettingsCustomHint = 'summarySettingsCustomHint';
  static const summarySettingsEnable = 'summarySettingsEnable';
  static const summarySettingsHint = 'summarySettingsHint';
  static const summarySettingsBuiltinHint = 'summarySettingsBuiltinHint';
  static const aiUseNvidia = 'aiUseNvidia';
  static const summarySettingsModel = 'summarySettingsModel';
  static const summarySettingsRestoreDefaults =
      'summarySettingsRestoreDefaults';
  static const summarySettingsTitle = 'aiAssistantTitle';
  static const summarySettingsUseCustom = 'summarySettingsUseCustom';
  static const summarySheetTitle = 'summarySheetTitle';
  static const summaryTimeout = 'summaryTimeout';
  static const briefingBanner = 'briefingBanner';
  static const briefingCopied = 'briefingCopied';
  static const briefingEmpty = 'briefingEmpty';
  static const briefingFailed = 'briefingFailed';
  static const briefingForYou = 'briefingForYou';
  static const briefingFyi = 'briefingFyi';
  static const briefingGenerating = 'briefingGenerating';
  static const briefingMissedCount = 'briefingMissedCount';
  static const briefingOpen = 'briefingOpen';
  static const briefingSheetTitle = 'briefingSheetTitle';
  static const briefingSkip = 'briefingSkip';
  static const draftsConcise = 'draftsConcise';
  static const draftsEmpty = 'draftsEmpty';
  static const draftsFailed = 'draftsFailed';
  static const draftsFormal = 'draftsFormal';
  static const draftsFriendly = 'draftsFriendly';
  static const draftsGenerating = 'draftsGenerating';
  static const draftsHint = 'draftsHint';
  static const draftsSheetTitle = 'draftsSheetTitle';
  static const draftsUse = 'draftsUse';
  static const messageActionAiDraft = 'messageActionAiDraft';
  static const memoryCardTitle = 'memoryCardTitle';
  static const memoryEditTitle = 'memoryEditTitle';
  static const memoryHint = 'memoryHint';
  static const memoryIndexChat = 'memoryIndexChat';
  static const semanticSearchEmpty = 'semanticSearchEmpty';
  static const semanticSearchHint = 'semanticSearchHint';
  static const semanticSearchIdle = 'semanticSearchIdle';
  static const semanticSearchScope = 'semanticSearchScope';
  static const semanticSearchTitle = 'semanticSearchTitle';
  static const twoStepCancelEmailVerification =
      'twoStepCancelEmailVerification';
  static const twoStepCancelPasswordReset = 'twoStepCancelPasswordReset';
  static const twoStepChangeEmail = 'twoStepChangeEmail';
  static const twoStepChangePassword = 'twoStepChangePassword';
  static const twoStepCreatePasswordTitle = 'twoStepCreatePasswordTitle';
  static const twoStepCurrentPassword = 'twoStepCurrentPassword';
  static const twoStepDisablePassword = 'twoStepDisablePassword';
  static const twoStepDisablePasswordConfirm = 'twoStepDisablePasswordConfirm';
  static const twoStepDisabledHelp = 'twoStepDisabledHelp';
  static const twoStepDone = 'twoStepDone';
  static const twoStepEmailCodeHelp = 'twoStepEmailCodeHelp';
  static const twoStepEmailCodeTitle = 'twoStepEmailCodeTitle';
  static const twoStepEmailOnFile = 'twoStepEmailOnFile';
  static const twoStepEmailPending = 'twoStepEmailPending';
  static const twoStepEnabledHelp = 'twoStepEnabledHelp';
  static const twoStepEnterPassword = 'twoStepEnterPassword';
  static const twoStepForgotPassword = 'twoStepForgotPassword';
  static const twoStepHint = 'twoStepHint';
  static const twoStepNewPassword = 'twoStepNewPassword';
  static const twoStepNext = 'twoStepNext';
  static const twoStepPasswordChanged = 'twoStepPasswordChanged';
  static const twoStepPasswordDisabled = 'twoStepPasswordDisabled';
  static const twoStepPasswordHintHelp = 'twoStepPasswordHintHelp';
  static const twoStepPasswordHintPlaceholder =
      'twoStepPasswordHintPlaceholder';
  static const twoStepPasswordHintTitle = 'twoStepPasswordHintTitle';
  static const twoStepPasswordSet = 'twoStepPasswordSet';
  static const twoStepPasswordsDoNotMatch = 'twoStepPasswordsDoNotMatch';
  static const twoStepRecoveryCodeHelp = 'twoStepRecoveryCodeHelp';
  static const twoStepRecoveryCodeTitle = 'twoStepRecoveryCodeTitle';
  static const twoStepRecoveryEmailHelp = 'twoStepRecoveryEmailHelp';
  static const twoStepRecoveryEmailPlaceholder =
      'twoStepRecoveryEmailPlaceholder';
  static const twoStepRecoveryEmailTitle = 'twoStepRecoveryEmailTitle';
  static const twoStepRecoveryNewPassword = 'twoStepRecoveryNewPassword';
  static const twoStepReEnterPassword = 'twoStepReEnterPassword';
  static const twoStepResendCode = 'twoStepResendCode';
  static const twoStepResetPassword = 'twoStepResetPassword';
  static const twoStepResetPasswordPending = 'twoStepResetPasswordPending';
  static const twoStepSetPassword = 'twoStepSetPassword';
  static const twoStepSkipEmail = 'twoStepSkipEmail';
  static const twoStepSkipEmailWarning = 'twoStepSkipEmailWarning';
  static const twoStepSkipEmailWarningTitle = 'twoStepSkipEmailWarningTitle';
  static const workMemoryEmptyGuide = 'workMemoryEmptyGuide';
  static const workMemorySourceSummary = 'workMemorySourceSummary';
  static const workMemorySourceBriefing = 'workMemorySourceBriefing';
  static const workMemorySourceMemory = 'workMemorySourceMemory';
  static const workMemorySourceReadLater = 'workMemorySourceReadLater';
  static const searchTabSmart = 'searchTabSmart';
  static const aiAssistantPrivacy = 'aiAssistantPrivacy';
  static const aiGeneratedLabel = 'aiGeneratedLabel';
  static const aiGenerating = 'aiGenerating';
  static const aiTestConnection = 'aiTestConnection';
  static const aiTestRunning = 'aiTestRunning';
  static const aiTestSuccess = 'aiTestSuccess';
  static const aiUsageTitle = 'aiUsageTitle';
  static const aiUsageRequests = 'aiUsageRequests';
  static const aiUsageChars = 'aiUsageChars';
  static const aiErrorNetwork = 'aiErrorNetwork';
  static const aiErrorAuth = 'aiErrorAuth';
  static const aiErrorQuota = 'aiErrorQuota';
  static const aiErrorModel = 'aiErrorModel';
  static const aiErrorRateLimited = 'aiErrorRateLimited';
  static const aiErrorServer = 'aiErrorServer';
  static const aiHistoryTruncated = 'aiHistoryTruncated';
  static const briefingChunkProgress = 'briefingChunkProgress';
  static const aiAssistantQueryHint = 'aiAssistantQueryHint';
  static const aiAssistantQuickTitle = 'aiAssistantQuickTitle';
  static const aiAssistantQuickSearch = 'aiAssistantQuickSearch';
  static const aiAssistantQuickSmartReply = 'aiAssistantQuickSmartReply';
  static const aiAssistantQuickSettings = 'aiAssistantQuickSettings';
  static const smartReplySuggestionLabel = 'smartReplySuggestionLabel';
  static const smartReplySuggestMode = 'smartReplySuggestMode';
  static const smartReplyModeHint = 'smartReplyModeHint';
  static const aiAssistantTitle = 'aiAssistantTitle';
  static const smartReplyTitle = 'smartReplyTitle';
  static const smartReplyEnable = 'smartReplyEnable';
  static const smartReplyHint = 'smartReplyHint';
  static const smartReplyTone = 'smartReplyTone';
  static const smartReplyToneHint = 'smartReplyToneHint';
  static const smartReplyKbUpload = 'smartReplyKbUpload';
  static const smartReplyKbHint = 'smartReplyKbHint';
  static const smartReplyKbDelete = 'smartReplyKbDelete';
  static const smartReplyKbImporting = 'smartReplyKbImporting';
  static const smartReplyKbImported = 'smartReplyKbImported';
  static const smartReplyKbImportFailed = 'smartReplyKbImportFailed';
  static const smartReplyKbTooLarge = 'smartReplyKbTooLarge';
  static const smartReplyKbTotalLimit = 'smartReplyKbTotalLimit';
  static const smartReplyKbUnsupported = 'smartReplyKbUnsupported';
  static const smartReplyKbEmpty = 'smartReplyKbEmpty';
  static const smartReplyPromptTitle = 'smartReplyPromptTitle';
  static const smartReplyPromptMessage = 'smartReplyPromptMessage';
  static const smartReplyPromptEnable = 'smartReplyPromptEnable';
  static const smartReplyPromptDisable = 'smartReplyPromptDisable';
  static const smartReplyChatToggle = 'smartReplyChatToggle';
  static const spamFilterTitle = 'spamFilterTitle';
  static const spamFilterSectionContentTypes = 'spamFilterSectionContentTypes';
  static const spamFilterContentTypeLink = 'spamFilterContentTypeLink';
  static const spamFilterContentTypeForward = 'spamFilterContentTypeForward';
  static const spamFilterContentTypeMedia = 'spamFilterContentTypeMedia';
  static const spamFilterContentTypeSticker = 'spamFilterContentTypeSticker';
  static const spamFilterContentTypeVoice = 'spamFilterContentTypeVoice';
  static const spamFilterContentTypeOther = 'spamFilterContentTypeOther';
  static const spamFilterSectionBehavior = 'spamFilterSectionBehavior';
  static const spamFilterRepeat = 'spamFilterRepeat';
  static const spamFilterRepeatCount = 'spamFilterRepeatCount';
  static const spamFilterFlood = 'spamFilterFlood';
  static const spamFilterFloodCount = 'spamFilterFloodCount';
  static const spamFilterFloodWindow = 'spamFilterFloodWindow';
  static const spamFilterAllCaps = 'spamFilterAllCaps';
  static const spamFilterAllCapsRatio = 'spamFilterAllCapsRatio';
  static const spamFilterEmoji = 'spamFilterEmoji';
  static const spamFilterEmojiCount = 'spamFilterEmojiCount';
  static const spamFilterSuspiciousDomain = 'spamFilterSuspiciousDomain';
  static const spamFilterCustomDomains = 'spamFilterCustomDomains';
  static const spamFilterSectionWhitelist = 'spamFilterSectionWhitelist';
  static const spamFilterAdminBypass = 'spamFilterAdminBypass';
  static const spamFilterTrustedSenders = 'spamFilterTrustedSenders';
  static const spamFilterWhitelistWords = 'spamFilterWhitelistWords';
  static const spamFilterWhitelistDomains = 'spamFilterWhitelistDomains';
  static const spamFilterWordBoundary = 'spamFilterWordBoundary';
  static const secretChatClosed = 'secretChatClosed';
  static const secretChatDelete = 'secretChatDelete';
  static const secretChatDeleteConfirm = 'secretChatDeleteConfirm';
  static const secretChatFailed = 'secretChatFailed';
  static const secretChatPending = 'secretChatPending';
  static const secretChatScreenshot = 'secretChatScreenshot';
  static const secretChatStart = 'secretChatStart';
  static const secretChatTitle = 'secretChatTitle';
  static const searchTabDownloads = 'searchTabDownloads';
  static const settingsAboutNavo = 'settingsAboutNavo';
  static const settingsLogOut = 'settingsLogOut';
  static const settingsLogOutConfirm = 'settingsLogOutConfirm';
  static const settingsLoggingOut = 'settingsLoggingOut';
  static const settingsLogOutFailed = 'settingsLogOutFailed';
  static const settingsRemoveFromDevice = 'settingsRemoveFromDevice';
  static const settingsRemoveFromDeviceConfirm =
      'settingsRemoveFromDeviceConfirm';
  static const settingsRemoveWithoutBackupTitle =
      'settingsRemoveWithoutBackupTitle';
  static const settingsRemoveWithoutBackupMessage =
      'settingsRemoveWithoutBackupMessage';
  static const settingsRemoveWithoutBackupAction =
      'settingsRemoveWithoutBackupAction';
  static const settingsSelectItem = 'settingsSelectItem';
  static const channelAdSponsored = 'channelAdSponsored';
  static const adDismiss = 'adDismiss';
  static const sharedMediaCacheDeleted = 'sharedMediaCacheDeleted';
  static const sharedMediaCacheDeleteFailed = 'sharedMediaCacheDeleteFailed';
  static const sharedMediaChatFiles = 'sharedMediaChatFiles';
  static const sharedMediaDeleteLocalCache = 'sharedMediaDeleteLocalCache';
  static const sharedMediaDownloadedSize = 'sharedMediaDownloadedSize';
  static const sharedMediaDownloadProgress = 'sharedMediaDownloadProgress';
  static const sharedMediaEmpty = 'sharedMediaEmpty';
  static const sharedMediaFilterAll = 'sharedMediaFilterAll';
  static const sharedMediaFilterDownloaded = 'sharedMediaFilterDownloaded';
  static const sharedMediaFilterNotDownloaded =
      'sharedMediaFilterNotDownloaded';
  static const sharedMediaFromSource = 'sharedMediaFromSource';
  static const sharedMediaLinks = 'sharedMediaLinks';
  static const sharedMediaNoMatches = 'sharedMediaNoMatches';
  static const sharedMediaNotDownloadedSize = 'sharedMediaNotDownloadedSize';
  static const sharedMediaPhotosAndVideos = 'sharedMediaPhotosAndVideos';
  static const sharedMediaPhotos = 'sharedMediaPhotos';
  static const sharedMediaSearchFilesHint = 'sharedMediaSearchFilesHint';
  static const sharedMediaSearchPhotosHint = 'sharedMediaSearchPhotosHint';
  static const sharedMediaSearchVideosHint = 'sharedMediaSearchVideosHint';
  static const sharedMediaVideos = 'sharedMediaVideos';
  static const sharedMediaVideoTitleWithDate = 'sharedMediaVideoTitleWithDate';
  static const sharedMediaVoice = 'sharedMediaVoice';
  static const sharedMediaVoiceMessages = 'sharedMediaVoiceMessages';
  static const startButton = 'startButton';
  static const stickerSetDetailActionFailed = 'stickerSetDetailActionFailed';
  static const stickerSetDetailAddEmoji = 'stickerSetDetailAddEmoji';
  static const stickerSetDetailAddPack = 'stickerSetDetailAddPack';
  static const stickerSetDetailAddSuccess = 'stickerSetDetailAddSuccess';
  static const stickerSetDetailRemoved = 'stickerSetDetailRemoved';
  static const stickerSetDetailStickerCount = 'stickerSetDetailStickerCount';
  static const stickerSetDetailTitle = 'stickerSetDetailTitle';
  static const stickerStoreRecent = 'stickerStoreRecent';
  static const stickerViewerInCollection = 'stickerViewerInCollection';
  static const stickerViewerView = 'stickerViewerView';
  static const storyLoadFailed = 'storyLoadFailed';
  static const storyUnsupported = 'storyUnsupported';
  static const tabChannels = 'tabChannels';
  static const tabContacts = 'tabContacts';
  static const tabFriendMoments = 'tabFriendMoments';
  static const tabMessages = 'tabMessages';
  static const tabMoments = 'tabMoments';
  static const tabSelectChannelContent = 'tabSelectChannelContent';
  static const tabSelectChat = 'tabSelectChat';
  static const tabSelectContact = 'tabSelectContact';
  static const tdMessageAutoDeleteTimerChanged =
      'tdMessageAutoDeleteTimerChanged';
  static const tdMessageAutoDeleteTimerDisabled =
      'tdMessageAutoDeleteTimerDisabled';
  static const tdMessageBoostedGroup = 'tdMessageBoostedGroup';
  static const tdMessageChecklist = 'tdMessageChecklist';
  static const tdMessageContactCard = 'tdMessageContactCard';
  static const tdMessageDaysDuration = 'tdMessageDaysDuration';
  static const tdMessageDice = 'tdMessageDice';
  static const tdMessageExpiredPhoto = 'tdMessageExpiredPhoto';
  static const tdMessageExpiredVideo = 'tdMessageExpiredVideo';
  static const tdMessageFileWithName = 'tdMessageFileWithName';
  static const tdMessageForwardedStory = 'tdMessageForwardedStory';
  static const tdMessageGame = 'tdMessageGame';
  static const tdMessageGift = 'tdMessageGift';
  static const tdMessageGiveaway = 'tdMessageGiveaway';
  static const tdMessageGroupCreated = 'tdMessageGroupCreated';
  static const tdMessageGroupNameChanged = 'tdMessageGroupNameChanged';
  static const tdMessageGroupPhotoDeleted = 'tdMessageGroupPhotoDeleted';
  static const tdMessageGroupPhotoUpdated = 'tdMessageGroupPhotoUpdated';
  static const tdMessageGroupVideoChatEnded = 'tdMessageGroupVideoChatEnded';
  static const tdMessageGroupVideoChatStarted =
      'tdMessageGroupVideoChatStarted';
  static const tdMessageHoursDuration = 'tdMessageHoursDuration';
  static const tdMessageJoinedGroupByLink = 'tdMessageJoinedGroupByLink';
  static const tdMessageLastSeenMonthDay = 'tdMessageLastSeenMonthDay';
  static const tdMessageLastSeenTodayTime = 'tdMessageLastSeenTodayTime';
  static const tdMessageLastSeenUnknown = 'tdMessageLastSeenUnknown';
  static const tdMessageLastSeenYearMonthDay = 'tdMessageLastSeenYearMonthDay';
  static const tdMessageLastSeenYesterdayTime =
      'tdMessageLastSeenYesterdayTime';
  static const tdMessageMemberLeftGroup = 'tdMessageMemberLeftGroup';
  static const tdMessageMessagePinned = 'tdMessageMessagePinned';
  static const tdMessageMinutesDuration = 'tdMessageMinutesDuration';
  static const tdMessageMusic = 'tdMessageMusic';
  static const tdMessageNewMemberJoinedGroup = 'tdMessageNewMemberJoinedGroup';
  static const tdMessageNoAudio = 'tdMessageNoAudio';
  static const tdMessageNoFiles = 'tdMessageNoFiles';
  static const tdMessageNoLinks = 'tdMessageNoLinks';
  static const tdMessageNoMembers = 'tdMessageNoMembers';
  static const tdMessageNoPhotoVideo = 'tdMessageNoPhotoVideo';
  static const tdMessageNoStickers = 'tdMessageNoStickers';
  static const tdMessageNoVoice = 'tdMessageNoVoice';
  static const tdMessagePaidContent = 'tdMessagePaidContent';
  static const tdMessagePaidMessagePriceChanged =
      'tdMessagePaidMessagePriceChanged';
  static const tdMessagePaidMessagesDisabled = 'tdMessagePaidMessagesDisabled';
  static const tdMessagePaidMessageSettingsChanged =
      'tdMessagePaidMessageSettingsChanged';
  static const tdMessagePhotoVideo = 'tdMessagePhotoVideo';
  static const tdMessagePoll = 'tdMessagePoll';
  static const pollOneVote = 'pollOneVote';
  static const pollVoteCount = 'pollVoteCount';
  static const tdMessageProduct = 'tdMessageProduct';
  static const tdMessageSecondsDuration = 'tdMessageSecondsDuration';
  static const tdMessageSticker = 'tdMessageSticker';
  static const tdMessageStickerPreview = 'tdMessageStickerPreview';
  static const tdMessageStickerWithEmoji = 'tdMessageStickerWithEmoji';
  static const tdMessageSubmission = 'tdMessageSubmission';
  static const tdMessageSystemMessage = 'tdMessageSystemMessage';
  static const tdMessageUnsupportedCurrentVersion =
      'tdMessageUnsupportedCurrentVersion';
  static const tdMessageUserJoinedTelegram = 'tdMessageUserJoinedTelegram';
  static const tdMessageVideoCall = 'tdMessageVideoCall';
  static const tdMessageVideoMessage = 'tdMessageVideoMessage';
  static const tdMessageVoiceCall = 'tdMessageVoiceCall';
  static const themeApplePingFangFamily = 'themeApplePingFangFamily';
  static const themeModeDark = 'themeModeDark';
  static const themeModeLight = 'themeModeLight';
  static const themePingFangHongKong = 'themePingFangHongKong';
  static const themePingFangSimplifiedChinese =
      'themePingFangSimplifiedChinese';
  static const themePingFangTraditionalChinese =
      'themePingFangTraditionalChinese';
  static const themeSystemMonospace = 'themeSystemMonospace';
  static const themeUnreadChatCount = 'themeUnreadChatCount';
  static const themeUnreadCountCapAt99 = 'themeUnreadCountCapAt99';
  static const themeUnreadCountShowActual = 'themeUnreadCountShowActual';
  static const themeUnreadMessageCount = 'themeUnreadMessageCount';
  static const topicChatAllFilter = 'topicChatAllFilter';
  static const topicRailTop = 'topicRailTop';
  static const topicRailSide = 'topicRailSide';
  static const topicChatAllTopics = 'topicChatAllTopics';
  static const topicChatAwaitingYourPost = 'topicChatAwaitingYourPost';
  static const topicChatBeKindPrompt = 'topicChatBeKindPrompt';
  static const topicChatBrowseCount = 'topicChatBrowseCount';
  static const topicChatChannelMembers = 'topicChatChannelMembers';
  static const topicChatChannelMessages = 'topicChatChannelMessages';
  static const topicChatChannelNumber = 'topicChatChannelNumber';
  static const topicChatChannelSettings = 'topicChatChannelSettings';
  static const topicChatCommentCount = 'topicChatCommentCount';
  static const topicChatComposerPlaceholder = 'topicChatComposerPlaceholder';
  static const topicChatExpand = 'topicChatExpand';
  static const topicChatGroupChatTitle = 'topicChatGroupChatTitle';
  static const topicChatInvite = 'topicChatInvite';
  static const topicChatLeave = 'topicChatLeave';
  static const topicChatLeaveChannel = 'topicChatLeaveChannel';
  static const topicChatLeaveChannelConfirm = 'topicChatLeaveChannelConfirm';
  static const topicChatLeaveChannelFailed = 'topicChatLeaveChannelFailed';
  static const topicChatLikeCommentSummary = 'topicChatLikeCommentSummary';
  static const topicChatLoading = 'topicChatLoading';
  static const topicChatMemberCount = 'topicChatMemberCount';
  static const topicChatMostRelevant = 'topicChatMostRelevant';
  static const topicChatMuteFailed = 'topicChatMuteFailed';
  static const topicChatMuteMessagesToggle = 'topicChatMuteMessagesToggle';
  static const topicChatMyProfile = 'topicChatMyProfile';
  static const topicChatNoMoreContent = 'topicChatNoMoreContent';
  static const topicChatPinnedPrefix = 'topicChatPinnedPrefix';
  static const topicChatPinToggle = 'topicChatPinToggle';
  static const topicChatPublish = 'topicChatPublish';
  static const topicChatReplyCount = 'topicChatReplyCount';
  static const topicChatSearch = 'topicChatSearch';
  static const topicChatSelectSection = 'topicChatSelectSection';
  static const topicChatSelectTime = 'topicChatSelectTime';
  static const topicChatSetPinnedFailed = 'topicChatSetPinnedFailed';
  static const topicChatShare = 'topicChatShare';
  static const topicChatTopicCount = 'topicChatTopicCount';
  static const topicChatTopicTitle = 'topicChatTopicTitle';
  static const topicChatUsers = 'topicChatUsers';
  static const topicPostContentActionFailed = 'topicPostContentActionFailed';
  static const topicPostContentCopied = 'topicPostContentCopied';
  static const topicPostContentCopiedQuery = 'topicPostContentCopiedQuery';
  static const topicPostContentFile = 'topicPostContentFile';
  static const translationInternalNoExternalApi =
      'translationInternalNoExternalApi';
  static const translationLibreTranslateNoResult =
      'translationLibreTranslateNoResult';
  static const translationLibreTranslateUrlRequired =
      'translationLibreTranslateUrlRequired';
  static const translationLingvaNoResult = 'translationLingvaNoResult';
  static const translationMlKitLocal = 'translationMlKitLocal';
  static const translationMyMemoryNoResult = 'translationMyMemoryNoResult';
  static const translationNativeCancelledOrTimedOut =
      'translationNativeCancelledOrTimedOut';
  static const translationNativeNoExternalApi =
      'translationNativeNoExternalApi';
  static const translationNativeNoResult = 'translationNativeNoResult';
  static const translationServiceInvalidResponse =
      'translationServiceInvalidResponse';
  static const translationServiceReturnedStatus =
      'translationServiceReturnedStatus';
  static const translationServiceUrlInvalid = 'translationServiceUrlInvalid';
  static const translationSettingsService = 'translationSettingsService';
  static const translationSettingsTargetLanguage =
      'translationSettingsTargetLanguage';
  static const translationSettingsTitle = 'translationSettingsTitle';
  static const translationSystem = 'translationSystem';
  static const translationAutoTranslate = 'translationAutoTranslate';
  static const translationAutoTranslateHint = 'translationAutoTranslateHint';
  static const translationAutoTranslateGlobalOff =
      'translationAutoTranslateGlobalOff';
  static const translationDontTranslate = 'translationDontTranslate';
  static const translationShowOriginal = 'translationShowOriginal';
  static const translationShowTranslation = 'translationShowTranslation';
  static const translationChatAutoTranslate = 'translationChatAutoTranslate';
  static const translationTelegram = 'translationTelegram';
  static const updateViaStore = 'updateViaStore';
  static const updateBetaMethod = 'updateBetaMethod';
  static const updateChannel = 'updateChannel';
  static const updateMethod = 'updateMethod';
  static const updateDirect = 'updateDirect';
  static const updateInApp = 'updateInApp';
  static const updateOtherStore = 'updateOtherStore';
  static const updateOriginalStore = 'updateOriginalStore';
  static const updatePlayCopy = 'updatePlayCopy';
  static const updateSigned = 'updateSigned';
  static const updateManual = 'updateManual';
  static const updateUnknown = 'updateUnknown';
  static const updateOpenBeta = 'updateOpenBeta';
  static const updateBetaHint = 'updateBetaHint';
  static const updateSignedHint = 'updateSignedHint';
  static const updatePackageHint = 'updatePackageHint';
  static const updateOtherHint = 'updateOtherHint';
  static const updatePlayHint = 'updatePlayHint';
  static const updateLicenseHint = 'updateLicenseHint';
  static const updateUnknownHint = 'updateUnknownHint';
  static const updateDetect = 'updateDetect';
  static const updateSparkle = 'updateSparkle';
  static const updateSoftware = 'updateSoftware';
  static const updateCheck = 'updateCheck';
  static const updateChecking = 'updateChecking';
  static const updateLatest = 'updateLatest';
  static const updateImportant = 'updateImportant';
  static const updateRequired = 'updateRequired';
  static const updateSkip = 'updateSkip';
  static const updateWifi = 'updateWifi';
  static const updateDownload = 'updateDownload';
  static const updateQuitInstall = 'updateQuitInstall';
  static const updateInstall = 'updateInstall';
  static const updateFailed = 'updateFailed';
  static const updateStore = 'updateStore';
  static const updateReleases = 'updateReleases';
  static const updateLastCheck = 'updateLastCheck';
  static const updateReady = 'updateReady';
  static const updateInstalled = 'updateInstalled';
  static const updateAction = 'updateAction';
  static const updateLater = 'updateLater';
  static const updateNewVersionFound = 'updateNewVersionFound';
  static const updateVersionPrompt = 'updateVersionPrompt';
  static const videoPlayerCachedLocally = 'videoPlayerCachedLocally';
  static const videoPlayerCannotPlay = 'videoPlayerCannotPlay';
  static const videoPlayerForwardUnsupported = 'videoPlayerForwardUnsupported';
  static const videoPlayerFullscreen = 'videoPlayerFullscreen';
  static const videoPlayerLocalFileMissing = 'videoPlayerLocalFileMissing';
  static const videoPlayerLoadFailed = 'videoPlayerLoadFailed';
  static const videoPlayerRetry = 'videoPlayerRetry';
  static const videoPlayerLoading = 'videoPlayerLoading';
  static const videoPlayerPictureInPicture = 'videoPlayerPictureInPicture';
  static const videoPlayerPlaybackSpeed = 'videoPlayerPlaybackSpeed';
  static const videoPlayerSpeedChangeFailed = 'videoPlayerSpeedChangeFailed';
  static const videoPlayerSplitScreen = 'videoPlayerSplitScreen';
  static const videoPlayerStreamingWhileDownloading =
      'videoPlayerStreamingWhileDownloading';
  static const videoPlayerToggleDisplayMode = 'videoPlayerToggleDisplayMode';
  static const videoPlayerWaitingForFile = 'videoPlayerWaitingForFile';
  static const themePackApplyConfirm = 'themePackApplyConfirm';
  static const themePackApplyMessage = 'themePackApplyMessage';
  static const themePackApplyTitle = 'themePackApplyTitle';
  static const themePackApplied = 'themePackApplied';
  static const themePackCopied = 'themePackCopied';
  static const themePackExport = 'themePackExport';
  static const themePackExportHint = 'themePackExportHint';
  static const themePackImport = 'themePackImport';
  static const themePackImportHint = 'themePackImportHint';
  static const themePackInvalid = 'themePackInvalid';
  static const themePackShareFailed = 'themePackShareFailed';
  static const themePackShared = 'themePackShared';
  static const themePackTitle = 'themePackTitle';
  static const trayOpenNavo = 'trayOpenNavo';
  static const trayQuit = 'trayQuit';
  static const vipBadgeLabel = 'vipBadgeLabel';
}

abstract final class AppStrings {
  // t() runs for every localized string render; re-parsing the Intl tag each
  // call is measurable in list scrolling, so the resolved locale key is cached
  // until the tag changes.
  static String? _cachedTag;
  static String _cachedLocaleKey = 'en';

  static String t(String key, [Map<String, Object?> placeholders = const {}]) {
    currentLocaleKey; // 刷新缓存
    return tForLocale(_cachedLocaleKey, key, placeholders);
  }

  /// 当前界面语言对应的消息表键（'zhHans' / 'en' / …）。
  static String get currentLocaleKey {
    final tag = Intl.getCurrentLocale();
    if (tag != _cachedTag) {
      final locale =
          AppLocalizations.localeFromTag(tag) ??
          AppLocalizations.fallbackLocale;
      _cachedLocaleKey = AppLocalizations.localeKeyFor(
        AppLocalizations.resolve(locale),
      );
      _cachedTag = tag;
    }
    return _cachedLocaleKey;
  }

  static String tForLocale(
    String localeKey,
    String key, [
    Map<String, Object?> placeholders = const {},
  ]) {
    // Message keys and country keys are disjoint (the checker forbids
    // country* message keys), so the common message-table hit short-circuits
    // before the country lookup.
    final localeMessages = _messages[localeKey] ?? _messages['en'];
    final value =
        localeMessages?[key] ??
        countryNameForLocale(localeKey, key) ??
        _messages['en']?[key] ??
        key;
    if (placeholders.isEmpty) return value;
    var result = value;
    placeholders.forEach((placeholder, replacement) {
      result = result.replaceAll('{$placeholder}', '$replacement');
    });
    return result;
  }
}

const _messages = <String, Map<String, String>>{
  'zhHans': zhHansMessages,
  'zhHant': zhHantMessages,
  'ja': jaMessages,
  'ko': koMessages,
  'en': enMessages,
  'fr': frMessages,
  'es': esMessages,
  'de': deMessages,
};

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.isSupportedLocale(locale);

  @override
  Future<AppLocalizations> load(Locale locale) {
    final resolved = AppLocalizations.resolve(locale);
    Intl.defaultLocale = resolved.toLanguageTag();
    return SynchronousFuture(AppLocalizations(resolved));
  }

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppLocalizations> old) =>
      false;
}
