//
//  semantic_search_view.dart
//
//  Work-memory search UI over auto-indexed summaries / briefings / notes.
//

import 'package:navo/components/app_icons.dart';
import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';

import '../../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../components/navo_feedback.dart';
import '../../components/ui_components.dart';
import '../../components/search_field.dart';
import '../../components/desktop.dart';
import '../../read_later/read_later_inbox_view.dart';
import '../../summary/summary_controller.dart';
import '../../tdlib/td_client.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/chat_wallpaper.dart';
import '../briefing/briefing_controller.dart';
import '../memory/memory_store.dart';
import 'semantic_search.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/components/navo_glass_components.dart';

class SemanticSearchView extends StatefulWidget {
  const SemanticSearchView({
    super.key,
    this.showBackButton = true,
    this.onBack,
    this.onOpenDetail,
    this.initialQuery,
  });

  final bool showBackButton;
  final VoidCallback? onBack;
  final ValueChanged<Widget>? onOpenDetail;
  final String? initialQuery;

  @override
  State<SemanticSearchView> createState() => _SemanticSearchViewState();
}

class _SemanticSearchViewState extends State<SemanticSearchView> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) _controller.text = initial;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (initial.isNotEmpty) {
        unawaited(_run());
        return;
      }
      final semantic = context.read<SemanticSearchController>();
      semantic.refreshCorpusSize(
        summary: context.read<SummaryController>(),
        briefing: context.read<BriefingController>(),
        memory: context.read<ChatMemoryStore>(),
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final semantic = context.read<SemanticSearchController>();
    final summary = context.read<SummaryController>();
    final memory = context.read<ChatMemoryStore>();
    final briefing = context.read<BriefingController>();
    semantic.refreshCorpusSize(
      summary: summary,
      briefing: briefing,
      memory: memory,
    );
    await semantic.search(
      summary: summary,
      memory: memory,
      briefing: briefing,
      query: _controller.text,
    );
  }

  void _openHit(SemanticHit hit) {
    unawaited(() async {
      ChatMessage? seed;
      try {
        final chat = await TdClient.shared.query({
          '@type': 'getChat',
          'chat_id': hit.chatId,
        });
        seed = TDParse.chat(chat)?.lastChatMessage;
      } catch (_) {}
      if (!mounted) return;
      NavoRouter.openChatById(
        context,
        chatId: hit.chatId,
        title: hit.title,
        messageId: hit.messageId > 0 ? hit.messageId : null,
        seedMessage: seed,
      );
    }());
  }

  String _sourceLabel(WorkMemorySource source) => switch (source) {
    WorkMemorySource.summary => AppStrings.t(
      AppStringKeys.workMemorySourceSummary,
    ),
    WorkMemorySource.briefing => AppStrings.t(
      AppStringKeys.workMemorySourceBriefing,
    ),
    WorkMemorySource.memory => AppStrings.t(
      AppStringKeys.workMemorySourceMemory,
    ),
    WorkMemorySource.readLater => AppStrings.t(
      AppStringKeys.workMemorySourceReadLater,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final semantic = context.watch<SemanticSearchController>();
    final summary = context.watch<SummaryController>();
    final briefing = context.watch<BriefingController>();
    final memory = context.watch<ChatMemoryStore>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      semantic.refreshCorpusSize(
        summary: summary,
        briefing: briefing,
        memory: memory,
      );
    });

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NavHeader(
                title: AppStrings.t(AppStringKeys.semanticSearchTitle),
                onBack: widget.showBackButton
                    ? (widget.onBack ?? () => Navigator.of(context).maybePop())
                    : null,
                automaticallyImplyBack: widget.showBackButton,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: NavoSearchField(
                        controller: _controller,
                        onSubmitted: (_) => _run(),
                        placeholder: AppStrings.t(
                          AppStringKeys.semanticSearchHint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    NavoGlassIconButton(
                      onPressed: semantic.isRunning ? null : _run,
                      icon: semantic.isRunning
                          ? const NavoBusyIndicator(size: 20)
                          : Icon(
                              NavoGlyph.magnifyingGlass,
                              color: context.colors.action,
                            ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  AppStrings.t(AppStringKeys.semanticSearchScope, {
                    'value1': '${semantic.corpusSize}',
                  }),
                  style: AppTextStyle.caption(c.textTertiary),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
          body: NavoPageContent(
            child: semantic.corpusSize == 0 && semantic.lastQuery.isEmpty
                ? _emptyGuide(c)
                : semantic.lastHits.isEmpty
                ? Center(
                    child: Text(
                      AppStrings.t(
                        semantic.lastQuery.isEmpty
                            ? AppStringKeys.semanticSearchIdle
                            : AppStringKeys.semanticSearchEmpty,
                      ),
                      textAlign: TextAlign.center,
                      style: AppTextStyle.callout(c.textSecondary),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: semantic.lastHits.length,
                    separatorBuilder: (_, _) =>
                        const InsetDivider(leadingInset: 16),
                    itemBuilder: (context, index) {
                      final hit = semantic.lastHits[index];
                      return ListTile(
                        shape: DesktopRowStyle.shape,
                        title: Text(
                          hit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_sourceLabel(hit.source)} · ${hit.preview}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => _openHit(hit),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }

  Widget _emptyGuide(AppColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.workMemoryEmptyGuide),
              textAlign: TextAlign.center,
              style: AppTextStyle.callout(
                c.textSecondary,
              ).copyWith(height: 1.45),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () {
                final open = widget.onOpenDetail;
                final page = const ReadLaterInboxView();
                if (open != null) {
                  open(page);
                  return;
                }
                NavoRouter.pushPage<void>(context, page);
              },
              child: Text(AppStrings.t(AppStringKeys.readLaterTitle)),
            ),
          ],
        ),
      ),
    );
  }
}
