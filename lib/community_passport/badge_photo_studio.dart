part of 'community_passport_views.dart';

Future<PhotoEdit> _readBadgePhoto(String url) async {
  final uri = Uri.parse(badgeCover(url));
  if (uri.scheme != 'https') throw const FormatException('invalid_artwork');
  final response = await http.get(uri).timeout(const Duration(seconds: 15));
  if (response.statusCode != 200 ||
      response.bodyBytes.length > 16 * 1024 * 1024)
    throw const FormatException('invalid_artwork');
  return identifyPhoto(response.bodyBytes);
}

BadgeArtworkSelection _photoSelection(
  String id,
  CommunityBadgeReference? product,
) => BadgeArtworkSelection.fromJob(
  CommunityBadgeArtworkJob(
    id: id,
    status: 'completed',
    drafts: [
      CommunityBadgeArtworkDraft(
        id: 'emblem',
        url:
            product?.dataUrl.replaceFirst('image/png;', 'image/png;fit=2;') ??
            '',
      ),
    ],
  ),
  product?.digest ?? id,
)!;

extension _PhotoStudio on _CommunityBadgeStudioViewState {
  void _dropLocalPhotos() {
    final owner = _ownerId;
    if (owner != null) unawaited(removePhotoCache(owner, _draftId));
    _photos.clear();
    _photoQueue.clear();
    _localProducts.clear();
  }

  Future<void> _restorePhotos(
    int owner,
    CommunityBadgeStudioDraft draft,
    int operation,
  ) async {
    final pending = draft.payload['local_photos'];
    if (pending is! List || pending.isEmpty || _seriesSource != null) return;
    if (_styles.art.isEmpty && pending.contains(0)) {
      _styles.add(
        _photoSelection('${draft.payload['artwork_job_id']}', null),
        _supply,
      );
      _styles.restoreMotion(draft.payload);
    }
    final draftId = _draftId;
    for (final index in pending.whereType<int>()) {
      if (index < 0 || index >= _styles.art.length) continue;
      final id = _styles.art[index].job.id;
      _photoQueue.add(id);
      final saved = await recallPhoto(owner, draftId, id);
      if (!_current(operation) || draftId != _draftId) return;
      if (saved == null) continue;
      CommunityBadgeReference product;
      try {
        product = await photoProduct(saved);
      } on Exception {
        continue;
      }
      if (!_current(operation) ||
          _styles.art.elementAtOrNull(index)?.job.id != id)
        return;
      _refreshPhoto(() {
        _photos[id] = saved;
        _localProducts[id] = product;
        _styles.art[index] = _photoSelection(id, product);
      });
    }
  }

  Future<void> _applyPhoto(
    PhotoEdit edit,
    bool adding, {
    required bool localOnly,
  }) async {
    final op = _operation;
    final owner = _ownerId!;
    final draftId = _draftId;
    final product = await photoProduct(edit);
    if (!_current(op)) return;
    if (!localOnly) {
      _appendPending = adding;
      await _upload(product, batch: true, photo: edit);
      return;
    }
    final id = _newUuid();
    final selected = _photoSelection(id, product);
    await rememberPhoto(owner, draftId, id, edit);
    if (!_current(op) || _draftId != draftId) return;
    _refreshPhoto(() {
      _photoDraft = true;
      _photos[id] = edit;
      _localProducts[id] = product;
      _photoQueue.add(id);
      if (adding || _styles.art.isEmpty) {
        _styles.add(selected, _supply);
      } else {
        _styles.art[_styles.active] = selected;
      }
      _pendingArt = null;
      _pendingPhoto = null;
      _uploadError = null;
      _videoSource = null;
      _showPoster = false;
      _appendPending = false;
      _uploadId = null;
    });
    _scheduleDraftSave();
  }

  Future<void> _adjustPhoto() async {
    if (_busy || !_current(_operation)) return;
    final pending = _pendingPhoto;
    final op = _operation;
    _refreshPhoto(() => _pickingCommunityImage = true);
    try {
      final PhotoEdit edit;
      if (pending != null) {
        edit = pending;
      } else {
        final item = _styles.art[_styles.active];
        edit =
            _photos[item.job.id] ??
            await recallPhoto(_ownerId!, _draftId, item.job.id) ??
            await _readBadgePhoto(item.selected.url);
      }
      if (!_current(op) || !mounted) return;
      final result = await editBadgePhoto(context, edit);
      if (result != null && _current(op)) {
        await _applyPhoto(
          result,
          pending != null && _appendPending,
          localOnly: result.keep,
        );
      }
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    } finally {
      if (mounted) _refreshPhoto(() => _pickingCommunityImage = false);
    }
  }

  Future<bool> _publishPhotos(int owner) async {
    final pending = _styles.art
        .where((a) => _photoQueue.contains(a.job.id))
        .toList();
    if (pending.isEmpty) return true;
    final op = _operation;
    final withBackground = pending
        .where((a) => _photos[a.job.id]?.keep == true)
        .length;
    if (pending.any((a) => !_localProducts.containsKey(a.job.id))) return false;
    _refreshPhoto(() => _flushing = true);
    try {
      if (withBackground > 0 &&
          !await confirmDialog(
            context,
            title: tgText('发行带背景的徽章？', 'Issue with background?'),
            message: tgText(
              '有 $withBackground 款会展示照片背景。仅上传预览中的成品，原文件和编辑记录保留在本机直至发行完成。',
              '$withBackground designs include the photo background. Only the finished artwork will be uploaded.',
            ),
          ))
        return false;
      for (final id in pending.map((a) => a.job.id).toSet()) {
        if (!_current(op)) return false;
        final product = _localProducts[id]!;
        await _verifyCurrentOwner(owner);
        if (!_current(op)) return false;
        final job = await widget.services.upload(0, owner, id, product);
        if (!_current(op)) return false;
        final selected = BadgeArtworkSelection.fromJob(job, product.digest);
        if (selected == null)
          throw const CommunityPassportException('artwork_unavailable');
        _refreshPhoto(() {
          for (var i = 0; i < _styles.art.length; i++) {
            if (_styles.art[i].job.id == id) _styles.art[i] = selected;
          }
          _photoQueue.remove(id);
        });
      }
      _scheduleDraftSave();
      return true;
    } catch (error) {
      if (mounted) showToast(context, _friendlyError(error));
      return false;
    } finally {
      if (mounted) _refreshPhoto(() => _flushing = false);
    }
  }
}

Future<bool> _manageBadgePhoto(
  BuildContext context,
  BadgeAccount account,
  CommunityBadgeCampaign badge,
) async {
  final urls = [
    if (badge.styles.isEmpty)
      badge.artworkUrl
    else
      for (final s in badge.styles) s.url,
  ];
  final index = urls.length == 1
      ? 0
      : await showNavoGlassActionSheet<int>(
          context: context,
          title: tgText('选择款式', 'Select a design'),
          actions: [
            for (int i = 0; i < urls.length; i++)
              NavoGlassAction(
                label: tgText('款式 ${i + 1}', 'Design ${i + 1}'),
                value: i,
              ),
          ],
        );
  if (!context.mounted || !account.valid || index == null) return false;
  String? job;
  final restore = badge.updatedPhotos.contains(index)
      ? await showNavoGlassActionSheet<bool>(
          context: context,
          title: tgText('展示照片', 'Display photo'),
          actions: [
            NavoGlassAction(
              label: tgText('继续调整', 'Adjust photo'),
              value: false,
            ),
            NavoGlassAction(
              label: tgText('恢复发行时照片', 'Restore issued photo'),
              value: true,
            ),
          ],
        )
      : false;
  if (restore == null || !account.valid) return false;
  if (!restore) {
    final photo = await _readBadgePhoto(urls[index]);
    if (!context.mounted || !account.valid) return false;
    final result = await editBadgePhoto(context, photo, historical: true);
    if (result == null || !account.valid) return false;
    final product = await photoProduct(result);
    account.check();
    job = (await const BadgeStudioServices().upload(
      0,
      account.userId,
      _newUuid(),
      product,
    )).id;
  }
  account.check();
  await CommunityPassportApi.editPhoto(account.userId, badge, index, job);
  return true;
}
