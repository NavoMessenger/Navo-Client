//
//  mini_app_launcher.dart
//
//  Opens Telegram Mini Apps via TDLib + in-app WebView.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/independent_window_coordinator.dart';
import '../app/navo_router.dart';
import '../app/split_layout.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/toast.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'mini_app_page.dart';
import 'mini_app_theme.dart';
import 'mini_app_webview.dart';

String _allowedBotKey(int userId, int botUserId) =>
    'miniapp_allowed_bot_${userId}_$botUserId';

/// TDLib may return a plain string URL or a nested `webAppUrl { url, ... }`.
@visibleForTesting
String extractMiniAppUrl(Map<String, dynamic> object) {
  final nested = object.obj('url');
  if (nested != null) {
    final nestedUrl = nested.str('url');
    if (nestedUrl != null && nestedUrl.isNotEmpty) return nestedUrl;
  }
  return object.str('url') ?? '';
}

/// Open a Mini App from an inline keyboard WebApp button or bot menu button.
Future<void> openMiniAppFromButton(
  BuildContext context, {
  required int chatId,
  required int botUserId,
  required String url,
  String title = '',
  int messageThreadId = 0,
}) async {
  final target = ('button', chatId, botUserId, url, messageThreadId);
  await _openWithGuard(context, target, () async {
    if (!await _confirmBotDataAccess(context, botUserId)) return;
    if (!context.mounted) return;
    final info = await _queryOpenWebApp(
      context: context,
      chatId: chatId,
      botUserId: botUserId,
      url: url,
      messageThreadId: messageThreadId,
    );
    final launchUrl = extractMiniAppUrl(info);
    final launchId = info.int64('launch_id') ?? info.integer('launch_id');
    if (launchUrl.isEmpty ||
        !context.mounted ||
        !TdClient.shared.isRequestClientActive) {
      unawaited(_closeUnpresentedSession(launchId));
      if (launchUrl.isEmpty) throw StateError('empty webAppInfo.url');
      return;
    }
    await _present(
      context,
      MiniAppLaunchArgs(
        url: launchUrl,
        botUserId: botUserId,
        kind: MiniAppLaunchKind.session,
        launchId: launchId,
        title: title,
      ),
    );
  });
}

Future<Map<String, dynamic>> _queryOpenWebApp({
  required BuildContext context,
  required int chatId,
  required int botUserId,
  required String url,
  int messageThreadId = 0,
}) async {
  final request = <String, dynamic>{
    '@type': 'openWebApp',
    'chat_id': chatId,
    'bot_user_id': botUserId,
    'url': url,
    'parameters': miniAppOpenParameters(context),
  };
  if (messageThreadId > 0) {
    request['topic_id'] = {
      '@type': 'messageTopicForum',
      'forum_topic_id': messageThreadId,
    };
  }
  try {
    return await TdClient.shared.query(request);
  } catch (e) {
    // Retry once without theme if TDLib rejects themeParameters shape.
    if (kDebugMode) debugPrint('openWebApp retry without theme: $e');
    if (!context.mounted) rethrow;
    request['parameters'] = {
      '@type': 'webAppOpenParameters',
      'application_name': 'navo',
      'mode': {'@type': 'webAppOpenModeFullSize'},
    };
    return TdClient.shared.query(request);
  }
}

/// Open a Mini App from a reply-keyboard WebApp button (`getWebAppUrl`).
Future<void> openMiniAppFromReplyKeyboard(
  BuildContext context, {
  required int botUserId,
  required String url,
  required String buttonText,
  String title = '',
}) async {
  final target = ('keyboard', botUserId, url, buttonText);
  await _openWithGuard(context, target, () async {
    if (!await _confirmBotDataAccess(context, botUserId)) return;
    if (!context.mounted) return;
    final parameters = miniAppOpenParameters(context);
    final result = await TdClient.shared.query({
      '@type': 'getWebAppUrl',
      'bot_user_id': botUserId,
      'url': url,
      'parameters': parameters,
    });
    final launchUrl = extractMiniAppUrl(result);
    if (launchUrl.isEmpty) throw StateError('empty WebAppUrl.url');
    if (!context.mounted || !TdClient.shared.isRequestClientActive) return;
    await _present(
      context,
      MiniAppLaunchArgs(
        url: launchUrl,
        botUserId: botUserId,
        kind: MiniAppLaunchKind.urlOnly,
        buttonText: buttonText,
        title: title.isEmpty ? buttonText : title,
      ),
    );
  });
}

/// Open from `internalLinkTypeWebApp`.
Future<void> openMiniAppFromWebAppLink(
  BuildContext context, {
  required String botUsername,
  required String webAppShortName,
  String startParameter = '',
  int chatId = 0,
}) async {
  final target = ('link', botUsername, webAppShortName, startParameter, chatId);
  await _openWithGuard(context, target, () async {
    if (botUsername.isEmpty || webAppShortName.isEmpty) {
      throw StateError('missing web app link fields');
    }
    final botUserId = await _resolveBotUserId(botUsername);
    if (botUserId == null) throw StateError('not a bot');

    final found = await TdClient.shared.query({
      '@type': 'searchWebApp',
      'bot_user_id': botUserId,
      'web_app_short_name': webAppShortName,
    });
    final requestWrite = found.boolean('request_write_access') ?? false;
    var allowWrite = false;
    if (requestWrite) {
      if (!context.mounted) return;
      allowWrite = await confirmDialog(
        context,
        title: AppStringKeys.miniAppWriteAccessTitle,
        message: AppStringKeys.miniAppWriteAccessMessage,
        confirmText: AppStringKeys.miniAppAllowConfirm,
      );
      if (!allowWrite) return;
    } else {
      if (!context.mounted) return;
      if (!await _confirmBotDataAccess(context, botUserId)) return;
    }

    if (!context.mounted) return;
    final result = await TdClient.shared.query({
      '@type': 'getWebAppLinkUrl',
      'chat_id': chatId,
      'bot_user_id': botUserId,
      'web_app_short_name': webAppShortName,
      'start_parameter': startParameter,
      'allow_write_access': allowWrite,
      'parameters': miniAppOpenParameters(context),
    });
    final launchUrl = extractMiniAppUrl(result);
    if (launchUrl.isEmpty) throw StateError('empty WebAppUrl.url');
    final title =
        found.obj('web_app')?.str('title') ??
        found.str('title') ??
        webAppShortName;
    if (!context.mounted || !TdClient.shared.isRequestClientActive) return;
    await _present(
      context,
      MiniAppLaunchArgs(
        url: launchUrl,
        botUserId: botUserId,
        kind: MiniAppLaunchKind.urlOnly,
        title: title,
      ),
    );
  });
}

/// Open a bot's Main Mini App by user id (`getMainWebApp`).
Future<void> openMiniAppMainWebApp(
  BuildContext context, {
  required int botUserId,
  int chatId = 0,
  String startParameter = '',
  String title = '',
}) async {
  final target = ('main', botUserId, chatId, startParameter);
  await _openWithGuard(context, target, () async {
    if (botUserId <= 0) throw StateError('missing bot user id');
    if (!await _confirmBotDataAccess(context, botUserId)) return;
    if (!context.mounted) return;

    final result = await TdClient.shared.query({
      '@type': 'getMainWebApp',
      'chat_id': chatId,
      'bot_user_id': botUserId,
      'start_parameter': startParameter,
      'parameters': miniAppOpenParameters(context),
    });
    final launchUrl = extractMiniAppUrl(result);
    if (launchUrl.isEmpty) throw StateError('empty MainWebApp.url');
    if (!context.mounted || !TdClient.shared.isRequestClientActive) return;
    await _present(
      context,
      MiniAppLaunchArgs(
        url: launchUrl,
        botUserId: botUserId,
        kind: MiniAppLaunchKind.urlOnly,
        title: title,
      ),
    );
  });
}

/// Open from `internalLinkTypeMainWebApp`.
Future<void> openMiniAppFromMainWebAppLink(
  BuildContext context, {
  required String botUsername,
  String startParameter = '',
  int chatId = 0,
}) async {
  if (botUsername.isEmpty) {
    if (context.mounted) {
      showToast(context, AppStringKeys.miniAppOpenFailed);
    }
    return;
  }
  await _openWithGuard(
    context,
    ('mainLink', botUsername, startParameter, chatId),
    () async {
      final botUserId = await _resolveBotUserId(botUsername);
      if (!TdClient.shared.isRequestClientActive) return;
      if (botUserId == null) {
        if (context.mounted) {
          showToast(context, AppStringKeys.miniAppOpenFailed);
        }
        return;
      }
      if (!context.mounted) return;
      await openMiniAppMainWebApp(
        context,
        botUserId: botUserId,
        chatId: chatId,
        startParameter: startParameter,
        title: botUsername,
      );
    },
  );
}

// Coalesce before requesting a signed URL: two requests for the same target
// can return distinct launch IDs and bypass desktop window deduplication.
final _openingTargets = <(int, Record)>{};

Future<void> _openWithGuard(
  BuildContext context,
  Record target,
  Future<void> Function() action,
) async {
  final client = TdClient.shared;
  final clientId = client.requestClientId;
  final key = (client.activeSlot, target);
  if (!_openingTargets.add(key)) return;
  try {
    await client.runWithClient(clientId, action);
  } catch (e) {
    if (!client.isClientActiveForSlot(key.$1, clientId)) return;
    if (kDebugMode) {
      debugPrint('MiniApp open failed: ${e.runtimeType}');
    }
    if (!context.mounted) return;
    showToast(context, AppStringKeys.miniAppOpenFailed);
  } finally {
    _openingTargets.remove(key);
  }
}

Future<bool> _confirmBotDataAccess(BuildContext context, int botUserId) async {
  final prefs = await SharedPreferences.getInstance();
  final me = await TdClient.shared.query({'@type': 'getMe'});
  final userId = me.int64('id');
  if (userId == null || !TdClient.shared.isRequestClientActive) return false;
  final key = _allowedBotKey(userId, botUserId);
  if (prefs.getBool(key) ?? false) return true;
  if (!context.mounted) return false;
  final ok = await confirmDialog(
    context,
    title: AppStringKeys.miniAppAllowTitle,
    message: AppStringKeys.miniAppAllowMessage,
    confirmText: AppStringKeys.miniAppAllowConfirm,
  );
  if (!TdClient.shared.isRequestClientActive) return false;
  if (ok) await prefs.setBool(key, true);
  return ok;
}

int? _botUserIdFromChat(Map<String, dynamic> chat) {
  final type = chat.obj('type');
  if (type?.type != 'chatTypePrivate') return null;
  return type?.int64('user_id');
}

Future<int?> _resolveBotUserId(String botUsername) async {
  final cached = TdClient.shared.cachedChatIdForUsername(botUsername);
  Map<String, dynamic> chat;
  if (cached != null) {
    chat = await TdClient.shared.query({'@type': 'getChat', 'chat_id': cached});
  } else {
    chat = await TdClient.shared.query({
      '@type': 'searchPublicChat',
      'username': botUsername,
    });
    final cid = chat.int64('id');
    if (cid != null) TdClient.shared.cacheChatIdForUsername(botUsername, cid);
  }
  final botUserId = _botUserIdFromChat(chat);
  if (botUserId == null) return null;
  final user = await TdClient.shared.query({
    '@type': 'getUser',
    'user_id': botUserId,
  });
  final userType = user.obj('type')?.type ?? '';
  if (userType != 'userTypeBot') return null;
  return botUserId;
}

/// Tablet / large phone landscape: prefer a centered panel over a full push.
@visibleForTesting
bool shouldPresentMiniAppAsTabletPanel(BuildContext context) {
  if (isDesktopPlatform) return false;
  if (usesSplitLayout(context)) return true;
  final size = MediaQuery.sizeOf(context);
  final minSide = math.min(size.width, size.height);
  return minSide >= AppMetric.desktopSplitMinShortSide;
}

// Called inside the original account's runWithClient scope, before a page
// or desktop host has taken responsibility for closing the TDLib session.
Future<void> _closeUnpresentedSession(int? launchId) async {
  if (launchId == null) return;
  final client = TdClient.shared;
  try {
    await client.queryTo(
      {'@type': 'closeWebApp', 'web_app_launch_id': launchId.toString()},
      client.requestClientId,
      timeout: const Duration(seconds: 5),
    );
  } catch (_) {
    // The account may already have signed out.
  }
}

Future<void> _present(BuildContext context, MiniAppLaunchArgs args) async {
  final available = supportsMiniAppWebView && await canHostMiniAppWebView();
  if (!TdClient.shared.isRequestClientActive || !context.mounted) {
    unawaited(_closeUnpresentedSession(args.launchId));
    return;
  }
  if (!available) {
    unawaited(_closeUnpresentedSession(args.launchId));
    if (context.mounted) {
      showToast(context, AppStringKeys.miniAppOpenFailed);
    }
    await _externalFallback(args.url);
    return;
  }
  bool? opened;
  final windows = IndependentWindowCoordinator.instance;
  if (isDesktopPlatform && windows.isDesktopBackend) {
    opened = await windows.openMiniApp(
      context,
      MiniAppSurfaceRequest(
        accountSlot: TdClient.shared.activeSlot,
        launch: args,
      ),
    );
    // A helper failure must never recreate the WebView in the main process:
    // doing so reintroduces the allocator/IOSurface high-water leak this
    // process boundary exists to eliminate.
    if (opened == false) return;
  } else if (isDesktopPlatform) {
    // Linux / unsupported desktop WebView host: external browser.
    unawaited(_closeUnpresentedSession(args.launchId));
    opened = false;
  } else if (shouldPresentMiniAppAsTabletPanel(context)) {
    opened = await _presentTabletPanel(context, args);
  } else {
    opened = await _presentPhoneRoute(context, args);
  }

  if (opened == false && TdClient.shared.isRequestClientActive) {
    if (context.mounted) {
      showToast(context, AppStringKeys.miniAppOpenFailed);
    }
    await _externalFallback(args.url);
  }
}

Future<bool?> _presentTabletPanel(
  BuildContext context,
  MiniAppLaunchArgs args,
) => _presentAccountScopedMobileSurface(
  // A fixed-size overlay would clip the WebView in immersive mode.
  (key) => showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .32),
    pageBuilder: (ctx, animation, secondary) => Center(
      child: Material(
        type: MaterialType.transparency,
        child: MiniAppPage(
          key: key,
          args: args,
          presentation: MiniAppPresentation.embedded,
        ),
      ),
    ),
  ),
);

Future<bool?> _presentPhoneRoute(
  BuildContext context,
  MiniAppLaunchArgs args,
) => _presentAccountScopedMobileSurface(
  (key) => NavoRouter.pushPage<bool>(
    context,
    MiniAppPage(key: key, args: args),
    fullscreenDialog: true,
  ),
);

Future<bool?> _presentAccountScopedMobileSurface(
  Future<bool?> Function(GlobalKey key) present,
) async {
  final key = GlobalKey();
  var closing = false;
  void closeForAccountChange() {
    if (closing) return;
    closing = true;
    if (key.currentState == null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => MiniAppPage.dismissForAccountChange(key),
      );
    } else {
      MiniAppPage.dismissForAccountChange(key);
    }
  }

  final windows = IndependentWindowCoordinator.instance;
  windows.attachMobileSurfaceCloser(closeForAccountChange);
  try {
    final result = await present(key);
    // An account change is a dismissal, never a browser fallback.
    return closing ? null : result;
  } finally {
    windows.detachMobileSurfaceCloser(closeForAccountChange);
  }
}

Future<void> _externalFallback(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return;
  for (final mode in const [
    LaunchMode.externalApplication,
    LaunchMode.platformDefault,
  ]) {
    try {
      if (await launchUrl(uri, mode: mode)) return;
    } catch (_) {}
  }
}
