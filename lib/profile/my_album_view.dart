//
//  my_album_view.dart
//
//  我的相册: a grid of the current user's profile photos (getUserProfilePhotos),
//  mapped from the reference app's personal album. Tap a photo to view it
//  full-screen; animated profile photos play via VideoPlayerView.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/glass_surface_style.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../chat/full_image_viewer.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/desktop.dart';
import '../components/modern_ui.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/chat_wallpaper.dart';

class MyAlbumView extends StatefulWidget {
  const MyAlbumView({
    super.key,
    required this.userId,
    this.showBackButton = true,
  });
  final int userId;
  final bool showBackButton;

  @override
  State<MyAlbumView> createState() => _MyAlbumViewState();
}

class _MyAlbumViewState extends State<MyAlbumView> {
  final TdClient _client = TdClient.shared;
  List<ProfilePhotoItem> _photos = [];
  bool _loading = true;
  bool _loadingMore = false;
  int _offset = 0;
  bool _hasMore = true;
  bool _loadMoreFailed = false;
  static const _pageSize = 50;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool reset = true}) async {
    if (_loadingMore || (!reset && !_hasMore)) return;
    if (reset) {
      _loading = true;
      _photos = [];
      _hasMore = true;
    } else {
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }
    try {
      final res = await _client.query({
        '@type': 'getUserProfilePhotos',
        'user_id': widget.userId,
        'offset': reset ? 0 : _offset,
        'limit': _pageSize,
      });
      final page = TDParse.profilePhotoItems(res);
      final total = res['total_count'];
      if (!mounted) return;
      setState(() {
        final known = {for (final photo in _photos) photo.image.id};
        _photos = reset
            ? page
            : [
                ..._photos,
                for (final photo in page)
                  if (known.add(photo.image.id)) photo,
              ];
        final count = (res['photos'] as List?)?.length ?? 0;
        _offset = (reset ? 0 : _offset) + count;
        _hasMore =
            count > 0 &&
            (total is num && total > 0 ? _offset < total : count == _pageSize);
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (reset)
          _hasMore = false;
        else
          _loadMoreFailed = true;
      });
    }
  }

  void _openPhoto(int index) {
    showAdaptiveMediaRoute<void>(
      context: context,
      maxWidthFraction: 0.86,
      maxHeightFraction: 0.9,
      builder: (_) =>
          FullImageViewer.profilePhotos(photos: _photos, startIndex: index),
    );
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
    return NavHeader(
      title: AppStringKeys.chatInfoAlbum,
      automaticallyImplyBack: widget.showBackButton,
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(strokeWidth: 2),
        ),
      );
    }
    if (_photos.isEmpty && !_hasMore) {
      return Center(
        child: EmptyState(
          title: AppStrings.t(AppStringKeys.myAlbumNoPhotos),
          icon: HeroAppIcons.images,
          compact: true,
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.all(2),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 138,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount:
          _photos.length +
          ((_hasMore || _loadingMore || _loadMoreFailed) ? 1 : 0),
      itemBuilder: (context, i) => i >= _photos.length
          ? AutoPaginationTrigger(
              hasMore: _hasMore,
              loading: _loadingMore,
              failed: _loadMoreFailed,
              pageKey: _offset,
              onLoadMore: () => _load(reset: false),
              onRetry: () => unawaited(_load(reset: false)),
            )
          : DesktopClickable(
              key: ValueKey(_photos[i].image.id),
              onTap: () => _openPhoto(i),
              child: TDImage(photo: _photos[i].image),
            ),
    );
  }
}
