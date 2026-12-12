//
//  l10n.dart
//
//  Central string access for the resource plaza module. Keys live in
//  AppStringKeys + per-locale tables; this wrapper keeps module code short.
//

import '../l10n/app_localizations.dart';
import 'resource_catalog.dart';

abstract final class ResourceL10n {
  static String _t(String key) => AppStrings.t(key);

  static String get bindingTitle => _t(AppStringKeys.resourceBindingTitle);
  static String get bindingSubtitle =>
      _t(AppStringKeys.resourceBindingSubtitle);
  static String get bindingBoundAs => _t(AppStringKeys.resourceBindingBoundAs);
  static String get bindingDone => _t(AppStringKeys.resourceBindingDone);
  static String get bindingUnbind => _t(AppStringKeys.resourceBindingUnbind);
  static String get bindingUnbindConfirm =>
      _t(AppStringKeys.resourceBindingUnbindConfirm);
  static String get bindingCancel => _t(AppStringKeys.resourceBindingCancel);
  static String get bindingSuccess => _t(AppStringKeys.resourceBindingSuccess);
  static String get bindingExpired => _t(AppStringKeys.resourceBindingExpired);
  static String get bindingExpiredHint =>
      _t(AppStringKeys.resourceBindingExpiredHint);
  static String get bindingRetry => _t(AppStringKeys.resourceBindingRetry);
  static String get bindingWaiting => _t(AppStringKeys.resourceBindingWaiting);
  static String get bindingWaitingHint =>
      _t(AppStringKeys.resourceBindingWaitingHint);
  static String get bindingSteps => _t(AppStringKeys.resourceBindingSteps);
  static String get bindingOpen => _t(AppStringKeys.resourceBindingOpen);
  static String get bindingCopyLink =>
      _t(AppStringKeys.resourceBindingCopyLink);
  static String get bindingCopied => _t(AppStringKeys.resourceBindingCopied);
  static String get bindingStep1 => _t(AppStringKeys.resourceBindingStep1);
  static String get bindingStep2 => _t(AppStringKeys.resourceBindingStep2);
  static String get bindingStep3 => _t(AppStringKeys.resourceBindingStep3);
  static String get bindingStart => _t(AppStringKeys.resourceBindingStart);
  static String get bindingReverify => _t('resourceBindingReverify');
  static String get bindingFailed => _t(AppStringKeys.resourceBindingFailed);
  static String get bindingOpenFailed =>
      _t(AppStringKeys.resourceBindingOpenFailed);
  static String get bindingMismatch =>
      _t(AppStringKeys.resourceBindingMismatch);
  static String get bindingMismatchHint =>
      _t(AppStringKeys.resourceBindingMismatchHint);

  static String get promoBindHint => _t(AppStringKeys.resourcePromoBindHint);
  static String get promoBindNow => _t(AppStringKeys.resourcePromoBindNow);
  static String get promoBoundNote => _t(AppStringKeys.resourcePromoBoundNote);

  static String get refreshStatus => _t(AppStringKeys.resourceRefreshStatus);
  static String get catalogLoading => _t(AppStringKeys.resourceCatalogLoading);
  static String get catalogRetry => _t(AppStringKeys.resourceCatalogRetry);
  static String get promoted => _t(AppStringKeys.resourcePromoted);
  static String promoDaysLeft(int days) =>
      AppStrings.t(AppStringKeys.resourcePromoDaysLeft, {'value1': '$days'});
  static String get promoEnded => _t(AppStringKeys.resourcePromoEnded);
  static String get detail => _t(AppStringKeys.resourceSubmissionDetail);
  static String get reviewNote =>
      _t(AppStringKeys.resourceSubmissionReviewNote);
  static String get categoryLabel =>
      _t(AppStringKeys.resourceSubmissionCategory);
  static String get submittedAt => _t(AppStringKeys.resourceSubmissionTime);
  static String get referralCopy => _t(AppStringKeys.resourceReferralCopy);
  static String get referralCopied => _t(AppStringKeys.resourceReferralCopied);
  static String get referralFailed =>
      _t(AppStringKeys.resourceReferralCreateFailed);
  static String get metricsTitle => _t(AppStringKeys.resourceMetricsTitle);
  static String get metricsOpen => _t(AppStringKeys.resourceMetricsOpens);
  static String get metricsViews => _t(AppStringKeys.resourceMetricsViews);
  static String get metricsJoins => _t(AppStringKeys.resourceMetricsJoins);
  static String get metricsInstalls =>
      _t(AppStringKeys.resourceMetricsInstalls);
  static String get metricsScore => _t(AppStringKeys.resourceMetricsScore);
  static String get metricsRefresh => _t(AppStringKeys.resourceMetricsRefresh);
  static String get metricsEmpty => _t(AppStringKeys.resourceMetricsEmpty);

  static String categoryName(String? id) {
    final key = switch (id) {
      ResourceCategories.tech => AppStringKeys.resourceCatTech,
      ResourceCategories.tools => AppStringKeys.resourceCatTools,
      ResourceCategories.news => AppStringKeys.resourceCatNews,
      ResourceCategories.learning => AppStringKeys.resourceCatLearning,
      ResourceCategories.life => AppStringKeys.resourceCatLife,
      ResourceCategories.community => AppStringKeys.resourceCatCommunity,
      ResourceCategories.bots => AppStringKeys.resourceCatBots,
      ResourceCategories.entertainment =>
        AppStringKeys.resourceCatEntertainment,
      ResourceCategories.gaming => AppStringKeys.resourceCatGaming,
      ResourceCategories.anime => AppStringKeys.resourceCatAnime,
      ResourceCategories.music => AppStringKeys.resourceCatMusic,
      ResourceCategories.movies => AppStringKeys.resourceCatMovies,
      ResourceCategories.crypto => AppStringKeys.resourceCatCrypto,
      ResourceCategories.programming => AppStringKeys.resourceCatProgramming,
      ResourceCategories.design => AppStringKeys.resourceCatDesign,
      ResourceCategories.food => AppStringKeys.resourceCatFood,
      ResourceCategories.travel => AppStringKeys.resourceCatTravel,
      ResourceCategories.sports => AppStringKeys.resourceCatSports,
      _ => AppStringKeys.resourceCatAll,
    };
    return AppStrings.t(key);
  }

  /// 优先用服务端分类的多语言标签，未知分类回退到本地文案。
  static String categoryNameFor(String slug, [Map<String, String>? labels]) {
    if (labels != null && labels.isNotEmpty) {
      final key = AppStrings.currentLocaleKey;
      final label = labels[key] ?? labels['en'];
      if (label != null && label.isNotEmpty) return label;
    }
    return categoryName(slug);
  }

  static String get captchaTitle => _t(AppStringKeys.resourceCaptchaTitle);
  static String get captchaHint => _t(AppStringKeys.resourceCaptchaHint);
  static String get captchaAnswer => _t(AppStringKeys.resourceCaptchaAnswer);
  static String get captchaConfirm => _t(AppStringKeys.resourceCaptchaConfirm);
  static String get captchaCancel => _t(AppStringKeys.resourceCaptchaCancel);
  static String get captchaFailed => _t(AppStringKeys.resourceCaptchaFailed);
  static String get submitCancelled =>
      _t(AppStringKeys.resourceSubmitCancelled);
  static String get applyFailed => _t(AppStringKeys.resourceApplyFailed);
  static String get installLink => _t(AppStringKeys.resourceInstallLink);
  static String get installLinkCopied =>
      _t(AppStringKeys.resourceInstallLinkCopied);
  static String get motivationPending =>
      _t(AppStringKeys.resourceMotivationPending);
  static String get motivationListed =>
      _t(AppStringKeys.resourceMotivationListed);
}
