//
//  download_manager_view.dart
//
//  Settings entry for downloads — same list as SearchView downloads tab.
//

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';

import '../chats/search_view.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/chat_wallpaper.dart';
import 'download_list_tiles.dart';
import 'download_manager_controller.dart';
import 'package:navo/app/navo_router.dart';

/// Prefer opening the global search downloads tab when possible.
void openDownloadsManager(
  BuildContext context, {
  void Function(Widget page)? openDetail,
}) {
  const page = SearchView(initialTab: SearchViewTab.downloads);
  if (openDetail != null) {
    openDetail(page);
    return;
  }
  NavoRouter.pushPage<void>(context, page);
}

class DownloadManagerView extends StatefulWidget {
  const DownloadManagerView({super.key});

  @override
  State<DownloadManagerView> createState() => _DownloadManagerViewState();
}

class _DownloadManagerViewState extends State<DownloadManagerView> {
  final _controller = DownloadManagerController.shared;

  @override
  void initState() {
    super.initState();
    _controller.initialize();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.downloadManagerTitle),
            ),
            Expanded(
              child: DownloadListBody(controller: _controller),
            ),
          ],
        ),
      ),
    );
  }
}
