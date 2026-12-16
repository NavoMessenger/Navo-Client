import 'package:flutter/widgets.dart';
import '../components/auto_pagination_trigger.dart';
import 'chat_list_view_model.dart';

/// Filtered lists may receive no visible rows from a successful chat page.
class ChatListPageFooter extends StatefulWidget {
  const ChatListPageFooter({
    super.key,
    required this.model,
    this.archiveOnly = false,
  });
  final ChatListViewModel model;
  final bool archiveOnly;
  @override
  State<ChatListPageFooter> createState() => _ChatListPageFooterState();
}

class _ChatListPageFooterState extends State<ChatListPageFooter> {
  bool loading = false, failed = false;
  int page = 0;
  Future<void> load() async {
    if (loading || !mounted) return;
    setState(() {
      loading = true;
      failed = false;
    });
    try {
      await widget.model.loadPickerPage(archiveOnly: widget.archiveOnly);
      page++;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AutoPaginationTrigger(
    hasMore: widget.archiveOnly
        ? widget.model.archiveHasMore
        : widget.model.pickerHasMore,
    loading: loading,
    failed: failed,
    pageKey: page,
    scopeKey: widget.model,
    onLoadMore: load,
    onRetry: load,
  );
}
