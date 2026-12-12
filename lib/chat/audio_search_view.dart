//
//  audio_search_view.dart
//
//  Telegram audio search for the composer 音频 action. Uses TDLib's global
//  searchMessages + searchMessagesFilterAudio, then copies the selected audio
//  message into the current chat.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/navo_glass_components.dart';
import '../components/search_field.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';

class AudioSearchView extends StatefulWidget {
  const AudioSearchView({
    super.key,
    this.onSend,
    this.onPickLocal,
    this.initialQuery = '',
    this.selectOnly = false,
  });

  final Future<void> Function(int sourceChatId, ChatMessage message)? onSend;
  final Future<void> Function()? onPickLocal;
  final String initialQuery;
  final bool selectOnly;

  @override
  State<AudioSearchView> createState() => _AudioSearchViewState();
}

class _AudioResult {
  _AudioResult({required this.sourceChatId, required this.message});
  final int sourceChatId;
  final ChatMessage message;
}

class _SourceInfo {
  const _SourceInfo(this.title, this.photo);
  final String title;
  final TdFileRef? photo;
}

class _AudioSearchViewState extends State<AudioSearchView> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final TdClient _client = TdClient.shared;
  final Map<int, _SourceInfo> _sources = {};
  Timer? _debounce;
  String _query = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  String _nextOffset = '';
  int? _sendingMessageId;
  List<_AudioResult> _results = [];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery.trim();
    if (initial.isNotEmpty) {
      _controller.text = initial;
      _query = initial;
      unawaited(_search(initial));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.selectOnly && initial.isNotEmpty) return;
      _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() => _query = value);
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _loading = false;
        _results = [];
        _nextOffset = '';
        _loadMoreFailed = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q, {bool loadMore = false}) async {
    if (loadMore && (_loadingMore || _nextOffset.isEmpty)) return;
    setState(() {
      if (loadMore) {
        _loadingMore = true;
      } else {
        _loading = true;
        _nextOffset = '';
        _results = [];
      }
      _loadMoreFailed = false;
    });
    try {
      List<Map<String, dynamic>> raw;
      var nextOffset = '';
      try {
        final res = await _client.query({
          '@type': 'searchMessages',
          'query': q,
          'offset': loadMore ? _nextOffset : '',
          'limit': 50,
          'filter': {'@type': 'searchMessagesFilterAudio'},
          'min_date': 0,
          'max_date': 0,
        });
        raw = res.objects('messages') ?? const <Map<String, dynamic>>[];
        nextOffset = res.str('next_offset') ?? '';
      } catch (_) {
        // Retry the first page with an explicit chat list.
        if (loadMore) rethrow;
        final res = await _client.query({
          '@type': 'searchMessages',
          'chat_list': {'@type': 'chatListMain'},
          'query': q,
          'offset': '',
          'limit': 50,
          'filter': {'@type': 'searchMessagesFilterAudio'},
          'min_date': 0,
          'max_date': 0,
        });
        raw = res.objects('messages') ?? const <Map<String, dynamic>>[];
        nextOffset = res.str('next_offset') ?? '';
      }
      final results = <_AudioResult>[];
      for (final object in raw) {
        final sourceChatId = object.int64('chat_id');
        final message = TDParse.message(object);
        if (sourceChatId == null || message == null || message.music == null) {
          continue;
        }
        results.add(_AudioResult(sourceChatId: sourceChatId, message: message));
      }
      for (final r in results.take(12)) {
        unawaited(_resolveSource(r.sourceChatId));
      }
      if (!mounted || q != _query.trim()) return;
      setState(() {
        final seen = {
          for (final result in _results)
            '${result.sourceChatId}:${result.message.id}',
        };
        final unique = [
          for (final result in results)
            if (seen.add('${result.sourceChatId}:${result.message.id}')) result,
        ];
        _results = loadMore ? [..._results, ...unique] : results;
        _nextOffset = loadMore && unique.isEmpty ? '' : nextOffset;
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted || q != _query.trim()) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (loadMore) _loadMoreFailed = true;
      });
      showToast(context, AppStrings.t(AppStringKeys.audioSearchFailed));
    }
  }

  Future<void> _resolveSource(int chatId) async {
    if (_sources.containsKey(chatId)) return;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final info = _SourceInfo(
        chat.str('title') ?? AppStrings.t(AppStringKeys.audioSearchChatTab),
        TDParse.smallPhoto(chat.obj('photo')),
      );
      if (!mounted) return;
      setState(() => _sources[chatId] = info);
    } catch (_) {}
  }

  Future<void> _send(_AudioResult result) async {
    if (widget.selectOnly) {
      Navigator.of(context).pop((result.sourceChatId, result.message));
      return;
    }
    final send = widget.onSend;
    if (send == null) return;
    if (_sendingMessageId != null) return;
    setState(() => _sendingMessageId = result.message.id);
    try {
      await send(result.sourceChatId, result.message);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingMessageId = null);
      showToast(
        context,
        AppStrings.t(AppStringKeys.audioSearchSendAudioFailed),
      );
    }
  }

  Future<void> _pickLocal() async {
    final action = widget.onPickLocal;
    if (action == null) return;
    Navigator.of(context).pop();
    await action();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return SearchToolbar(
      includeTopInset: false,
      onBack: () => Navigator.of(context).pop(),
      field: _searchField(),
      trailing: widget.onPickLocal == null
          ? null
          : NavoGlassIconButton(
              onPressed: _pickLocal,
              icon: AppIcon(HeroAppIcons.solidFolder, color: AppTheme.brand),
            ),
    );
  }

  Widget _searchField() {
    return NavoSearchField(
      controller: _controller,
      focusNode: _focus,
      placeholder: AppStrings.t(AppStringKeys.audioSearchTelegramAudioTitle),
      onChanged: _onChanged,
      onSubmitted: (value) => _search(value.trim()),
      onClear: () {
        _controller.clear();
        _onChanged('');
      },
    );
  }

  Widget _body() {
    if (_loading && _results.isEmpty) {
      return const Center(
        child: SizedBox(
          width: AppMetric.splashSpinnerSize,
          height: AppMetric.splashSpinnerSize,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      );
    }
    if (_query.trim().isEmpty) {
      return Center(
        child: EmptyState(
          title: AppStrings.t(AppStringKeys.audioSearchPlaceholder),
          icon: HeroAppIcons.music,
          compact: true,
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: EmptyState(
          title: AppStrings.t(AppStringKeys.audioSearchNoResults),
          icon: HeroAppIcons.music,
          compact: true,
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount:
          _results.length +
          ((_nextOffset.isNotEmpty || _loadingMore || _loadMoreFailed) ? 1 : 0),
      itemBuilder: (context, index) => index < _results.length
          ? _row(_results[index])
          : AutoPaginationTrigger(
              hasMore: _nextOffset.isNotEmpty,
              loading: _loadingMore,
              failed: _loadMoreFailed,
              pageKey: _nextOffset,
              scopeKey: _query.trim(),
              onLoadMore: () => _search(_query.trim(), loadMore: true),
              onRetry: () => unawaited(_search(_query.trim(), loadMore: true)),
            ),
    );
  }

  Widget _row(_AudioResult result) {
    final c = context.colors;
    final music = result.message.music!;
    final source = _sources[result.sourceChatId];
    final sending = _sendingMessageId == result.message.id;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: sending ? null : () => _send(result),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: c.background,
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            _cover(music.cover),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    music.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    (music.performer ?? '').trim().isEmpty
                        ? DateText.listLabel(result.message.date)
                        : music.performer!.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      PhotoAvatar(
                        title:
                            source?.title ??
                            AppStrings.t(AppStringKeys.audioSearchChatTab),
                        photo: source?.photo,
                        size: 16,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          source?.title ??
                              AppStrings.t(
                                AppStringKeys.audioSearchFetchingSource,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(c.textTertiary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                  )
                : AppIcon(
                    HeroAppIcons.solidPaperPlane,
                    size: 19,
                    color: AppTheme.brand,
                  ),
          ],
        ),
      ),
    );
  }

  Widget _cover(TdFileRef? cover) {
    final c = context.colors;
    if (cover != null) {
      return SizedBox(width: 48, height: 48, child: TDImage(photo: cover));
    }
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppTheme.brand.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: AppIcon(
        HeroAppIcons.compactDisc,
        size: 25,
        color: c.textSecondary,
      ),
    );
  }
}
