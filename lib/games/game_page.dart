import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../miniapp/mini_app_bridge.dart';
import '../miniapp/mini_app_webview.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

bool isGameUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

Map<String, dynamic> gameShareContent(int chatId, int messageId) => {
  '@type': 'inputMessageForwarded',
  'from_chat_id': chatId,
  'message_id': messageId,
  'in_game_share': true,
};

/// Only the originating account can share this game's message. No Mini App
/// session, bot token, or sendWebAppData capability is exposed to the game.
class GamePage extends StatefulWidget {
  const GamePage({
    super.key,
    required this.url,
    required this.title,
    required this.chatId,
    required this.messageId,
    required this.clientId,
    required this.isCurrent,
  });
  final String url;
  final String title;
  final int chatId;
  final int messageId;
  final int clientId;
  final bool Function() isCurrent;

  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> {
  bool _loading = true;
  bool _failed = false;
  bool _sharing = false;
  int _attempt = 0;

  Future<void> _share() async {
    if (_sharing || !widget.isCurrent()) return;
    setState(() => _sharing = true);
    try {
      final chat = await NavoRouter.pushPage<ChatSummary>(
        context,
        const ChatPickerView(title: AppStringKeys.chatForwardToTitle),
      );
      if (chat == null || !mounted || !widget.isCurrent()) return;
      final result = await TdClient.shared.queryTo({
        '@type': 'sendMessage',
        'chat_id': chat.id,
        'input_message_content': gameShareContent(
          widget.chatId,
          widget.messageId,
        ),
      }, widget.clientId);
      if (result.type == 'error') throw StateError('Game share failed');
    } catch (_) {
      if (mounted && widget.isCurrent()) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  void _bridge(String raw) {
    final event = parseMiniAppBridgeMessage(raw);
    if (event?.eventType == 'share_score' || event?.eventType == 'share_game') {
      unawaited(_share());
    }
  }

  void _retry() => setState(() {
    _attempt++;
    _loading = true;
    _failed = false;
  });

  void _status(int attempt, {bool? loading, bool? failed}) {
    scheduleMicrotask(() {
      if (!mounted || attempt != _attempt) return;
      setState(() {
        if (loading != null) _loading = loading;
        if (failed != null) _failed = failed;
      });
    });
  }

  Widget _webView(int attempt) => MiniAppWebView(
    key: ValueKey(attempt),
    url: widget.url,
    onBridgeMessage: (raw) {
      if (attempt == _attempt) _bridge(raw);
    },
    onPageStarted: (_) => _status(attempt, loading: true),
    onPageFinished: (_) => _status(attempt, loading: false),
    onLoadError: (_) => _status(attempt, failed: true),
    onInitFailed: (_) => _status(attempt, failed: true),
  );

  @override
  Widget build(BuildContext context) => NavoGlassScaffold(
    appBar: NavoGlassAppBar(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        NavoGlassIconButton(
          tooltip: AppStrings.t(AppStringKeys.miniAppReload),
          onPressed: _retry,
          icon: const Icon(NavoGlyph.arrowsRotate),
        ),
        NavoGlassIconButton(
          tooltip: AppStrings.t(AppStringKeys.topicChatShare),
          onPressed: _sharing ? null : _share,
          icon: const Icon(Icons.ios_share),
        ),
      ],
    ),
    body: SafeArea(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _webView(_attempt),
          if (_loading && !_failed)
            const Align(
              alignment: Alignment.topCenter,
              child: LinearProgressIndicator(),
            ),
          if (_failed)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(AppStrings.t(AppStringKeys.gameOpenFailed)),
                      const SizedBox(height: 12),
                      NavoGlassButton(
                        onPressed: _retry,
                        child: Text(
                          AppStrings.t(AppStringKeys.videoPlayerRetry),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
