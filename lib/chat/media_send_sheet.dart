//
//  media_send_sheet.dart
//
//  Unified Telegram-style media send preview: multi-select thumbnails, caption,
//  compress / original, send-as-file, and optional photo edit.
//

import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../app/performance_watchdog.dart';
import '../app/resource_recovery_coordinator.dart';
import '../app/transition_idle_work.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/first_frame_image.dart';
import '../components/glass_popup_menu.dart';
import '../components/navo_control_style.dart';
import '../components/navo_drag_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../media/media_session_coordinator.dart';
import '../platform/navo_clipboard.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'composer_enter_handling.dart';
import 'composer_format_menu.dart';
import 'composer_local_media.dart';
import 'composer_media_picker.dart';
import 'composer_text_layout.dart';
import 'emoji_text_controller.dart';
import 'gallery/live_photo_files.dart';
import 'local_video_thumbnail.dart';
import 'media_preview_policy.dart';
import 'image_edit_view.dart';
import 'media_send_prepare.dart';
import 'schedule_composer_sheet.dart';
import 'schedule_models.dart';
import 'selected_video_preview.dart';

int mediaPreviewDecodeWidth(double logicalWidth, double pixelRatio) =>
    (((logicalWidth.clamp(1, 720) * pixelRatio) / 256).ceil() * 256).clamp(
      256,
      2048,
    );

/// Active [MediaSendSheet] so paste / pick / drop can append instead of
/// opening another send window.
class MediaSendSheetHost {
  MediaSendSheetHost._();

  static _MediaSendSheetState? _active;
  static bool _opening = false;
  static List<MediaSendItem>? _openingItems;
  static int _generation = 0;
  static int get generation => _generation;
  static bool acceptsScope(MediaSendPermissions scope) =>
      (_active?._permissions ?? _openingItems?.firstOrNull?.permissions)
          ?.sameScope(scope) ==
      true;
  static bool _sameInputScope(
    _MediaSendSheetState host,
    List<MediaSendItem> items,
  ) => items.every(
    (item) =>
        item.permissions == null ||
        host._permissions?.sameScope(item.permissions!) == true,
  );

  static bool get isOpen => _opening || _active != null;

  static bool tryAppendItems(List<MediaSendItem> items) {
    if (items.isEmpty) return false;
    final host = _active;
    if (host != null &&
        host.mounted &&
        !host._confirmed &&
        _sameInputScope(host, items)) {
      host.appendItems(items);
      return true;
    }
    final opening = _openingItems;
    if (_opening &&
        opening != null &&
        items.every(
          (item) =>
              item.permissions == null ||
              opening.firstOrNull?.permissions?.sameScope(item.permissions!) ==
                  true,
        )) {
      final seen = opening.map((item) => item.path).toSet();
      opening.addAll(items.where((item) => seen.add(item.path)));
      return true;
    }
    return false;
  }
}

Future<MediaSendResult?> openMediaSendSheet(
  BuildContext context,
  List<MediaSendItem> items, {
  String initialCaption = '',
  bool allowWhenOnline = false,
}) {
  if (items.isEmpty ||
      !context.mounted ||
      !(ModalRoute.of(context)?.isCurrent ?? true))
    return Future.value();
  if (MediaSendSheetHost.tryAppendItems(items)) {
    return Future.value();
  }
  if (MediaSendSheetHost._opening) {
    showToast(context, 'mediaSelectionBusy');
    return Future.value();
  }
  MediaSendSheetHost._opening = true;
  final openingItems = List<MediaSendItem>.of(items);
  MediaSendSheetHost._openingItems = openingItems;
  MediaSendSheetHost._generation++;
  return showAdaptiveMediaRoute<MediaSendResult>(
    context: context,
    barrierDismissible: false,
    maxWidth: 720,
    maxWidthFraction: 0.72,
    maxHeightFraction: 0.86,
    builder: (_) => MediaSendSheet(
      items: openingItems,
      initialCaption: initialCaption,
      allowWhenOnline: allowWhenOnline,
    ),
  ).whenComplete(() {
    MediaSendSheetHost._opening = false;
    MediaSendSheetHost._openingItems = null;
  });
}

class MediaSendSheet extends StatefulWidget {
  const MediaSendSheet({
    super.key,
    required this.items,
    this.initialCaption = '',
    this.allowWhenOnline = false,
  });

  final List<MediaSendItem> items;
  final String initialCaption;
  final bool allowWhenOnline;

  @override
  State<MediaSendSheet> createState() => _MediaSendSheetState();
}

class _MediaSendSheetState extends State<MediaSendSheet>
    with WidgetsBindingObserver {
  late final List<MediaSendItem> _items;
  bool _ingesting = false;
  bool _accountChanged = false;
  bool _windowVisible = true;
  StreamSubscription<bool>? _windowSubscription;
  bool _confirmed = false,
      _validating = false,
      _foreground = true,
      _routeVisible = true;
  MediaSendPermissions? get _permissions => _items.firstOrNull?.permissions;
  bool _allowed(MediaSendItem item) =>
      (_permissions ?? item.permissions)?.allows(
        item.kind,
        asFile: _sendAsFile,
      ) ??
      true;
  bool get _canSend =>
      !_accountChanged &&
      !_confirmed &&
      !_validating &&
      !_pricing &&
      (_unlockStars == 0 || _canPrice) &&
      _items.every(_allowed);
  late final EmojiTextEditingController _caption;
  late final FocusNode _captionFocusNode;
  int _index = 0;
  bool _sendAsFile = false;
  int _unlockStars = 0;
  bool _pricing = false;
  bool get _canPrice =>
      _permissions?.canSellMedia == true &&
      _items.every(_allowed) &&
      supportsPaidMedia(_items, asFile: _sendAsFile);

  Future<void> _editPrice() async {
    if (_pricing || !_canPrice || _accountChanged || _validating) return;
    setState(() => _pricing = true);
    try {
      final scope = _permissions!;
      final max = await scope.loadUnlockLimit!(scope.clientId);
      if (max < 1) throw const FormatException();
      if (!mounted || _accountChanged || !_canPrice || _confirmed) return;
      final price = await showGlassDialog<int>(
        context: context,
        title: AppStringKeys.paidMediaLabel,
        dismissible: true,
        content: PaidMediaPriceEditor(initial: _unlockStars, maximum: max),
      );
      if (mounted && !_accountChanged && price != null && _canPrice) {
        setState(() => _unlockStars = price);
      }
    } catch (_) {
      if (mounted) showToast(context, 'mediaTaskFailed');
    } finally {
      if (mounted) setState(() => _pricing = false);
    }
  }

  MediaSendQuality _quality = MediaSendQuality.compressed;
  VideoPlayerController? _video;
  int _previewGen = 0;
  Timer? _captionMetricsTimer;
  bool _captionVisibilityScheduled = false;
  StreamSubscription<int>? _accountSubscription;
  late final int _previewClient;
  late final int _previewSlot;
  final GlobalKey _captionFieldKey = GlobalKey();
  bool _dragging = false;
  bool _emojiPickerOpen = false;
  final Map<String, String> _sizeLabels = {};

  /// Android fvp/MDK segfaults in updateNativeSurface / Surface_getSurface
  /// Keep send-sheet video preview static there to avoid native crashes.
  static bool get _liveVideoPreview => supportsLocalVideoTexturePreview;

  MediaSendItem get _current => _items[_index];

  bool get _showsQuality =>
      _items.any((i) => i.kind == ComposerLocalMediaKind.photo);

  bool get _canEditCurrent =>
      !_sendAsFile && _current.kind == ComposerLocalMediaKind.photo;

  bool get _acceptsDesktopDrops =>
      mounted &&
      isDesktopPlatform &&
      TickerMode.of(context) &&
      (ModalRoute.of(context)?.isCurrent ?? true);

  void _appendDroppedPaths(
    List<String> paths, {
    Map<String, String?>? mimeByPath,
    bool treatUnknownAsPhoto = false,
  }) {
    if (paths.isEmpty) return;
    final existing = _items.map((i) => i.path).toSet();
    final added = <MediaSendItem>[];
    for (final path in paths) {
      if (path.trim().isEmpty || existing.contains(path)) continue;
      added.add(
        MediaSendItem(
          path: path,
          permissions: _permissions,
          kind: classifyLocalMedia(
            path,
            mimeType: mimeByPath?[path],
            treatUnknownAsPhoto: treatUnknownAsPhoto,
          ),
        ),
      );
    }
    if (added.isEmpty) return;
    appendItems(added);
  }

  void appendItems(List<MediaSendItem> items) {
    if (!mounted || items.isEmpty) return;
    final existing = {
      for (final i in _items) i.path,
      for (final i in _items)
        if (i.editedPath != null) i.editedPath!,
    };
    final added = <MediaSendItem>[];
    for (final item in items) {
      if (existing.contains(item.path)) continue;
      if (item.editedPath != null && existing.contains(item.editedPath)) {
        continue;
      }
      added.add(
        MediaSendItem(
          path: item.path,
          kind: item.kind,
          mimeType: item.mimeType,
          permissions: _permissions ?? item.permissions,
          editedPath: item.editedPath,
        ),
      );
      existing.add(item.path);
    }
    if (added.isEmpty) return;
    if (_unlockStars > 0 &&
        (_validating ||
            _pricing ||
            !supportsPaidMedia([..._items, ...added], asFile: false))) {
      for (final item in added) {
        unawaited(LivePhotoFiles.release(item.path));
        if (item.editedPath != null) {
          unawaited(LivePhotoFiles.release(item.editedPath!));
        }
      }
      showToast(context, 'paidMediaSelection');
      return;
    }
    setState(() {
      _items.addAll(added);
      _index = _items.length - 1;
      _dragging = false;
    });
    unawaited(_loadSizeLabels(added));
    unawaited(_loadPreview());
  }

  Future<bool> _pasteClipboardMedia() async {
    if (_ingesting) return true;
    setState(() => _ingesting = true);
    try {
      final content = await readClipboardPasteContent();
      if (!mounted) {
        for (final entry in content.entries) {
          await LivePhotoFiles.release(entry.path);
        }
        return true;
      }
      final entries = content.entries;
      if (entries.isNotEmpty) {
        _appendDroppedPaths(
          [for (final e in entries) e.path],
          mimeByPath: {for (final e in entries) e.path: e.mimeType},
        );
        return true;
      }
      return false;
    } catch (_) {
      if (mounted)
        showToast(context, AppStringKeys.composerPastedImageReadFailed);
      return true;
    } finally {
      if (mounted) setState(() => _ingesting = false);
    }
  }

  Future<void> _handlePasteShortcut() async {
    final didMedia = await _pasteClipboardMedia();
    if (didMedia || !mounted) return;
    final requestedValue = _caption.value;
    final data = await NavoClipboard.readText();
    final text = data?.text;
    if (!mounted ||
        _caption.value != requestedValue ||
        text == null ||
        text.isEmpty)
      return;
    final value = _caption.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : value.text.length;
    final newText = value.text.replaceRange(start, end, text);
    final cursor = start + text.length;
    _caption.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }

  @override
  void initState() {
    super.initState();
    PerformanceWatchdog.shared.markComposerInteraction(
      ComposerInteraction.mediaPreview,
    );
    MediaSendSheetHost._active = this;
    MediaSendSheetHost._openingItems = null;
    DesktopComposerPasteBridge.register(_pasteFromBridge);
    _items = widget.items
        .map(
          (i) => MediaSendItem(
            path: i.path,
            kind: i.kind,
            mimeType: i.mimeType,
            permissions: i.permissions,
            editedPath: i.editedPath,
          ),
        )
        .toList();
    _sendAsFile = _items.every(
      (item) => item.kind == ComposerLocalMediaKind.document,
    );
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _caption = EmojiTextEditingController()
      ..text = widget.initialCaption
      ..selection = TextSelection.collapsed(
        offset: widget.initialCaption.length,
      );
    _captionFocusNode = FocusNode(debugLabel: 'media-send-caption')
      ..addListener(_syncNativeImagePaste);
    WidgetsBinding.instance.addObserver(this);
    _windowVisible = ResourceRecoveryCoordinator.shared.isMainWindowVisible;
    _windowSubscription = ResourceRecoveryCoordinator
        .shared
        .onPreviewVisibilityChanged
        .listen((visible) {
          _windowVisible = visible;
          ++_previewGen;
          if (visible && _foreground && _routeVisible && !_confirmed) {
            unawaited(_loadPreview());
          } else {
            unawaited(_detachAndDisposeVideo());
          }
        });
    _previewSlot = TdClient.shared.activeSlot;
    _previewClient = TdClient.shared.requestClientId;
    _accountSubscription = TdClient.shared.onActiveClientChanged.listen((_) {
      if (mounted) setState(() => _accountChanged = true);
      ++_previewGen;
      unawaited(_detachAndDisposeVideo());
    });
    unawaited(_loadSizeLabels(_items));
    unawaited(_loadPreview());
  }

  Future<void> _loadSizeLabels(Iterable<MediaSendItem> items) async {
    final paths = items.map((item) => item.effectivePath).toSet();
    final resolved = <String, String>{};
    for (final path in paths) {
      try {
        resolved[path] = formatByteSize(await File(path).length());
      } catch (_) {}
    }
    if (!mounted || resolved.isEmpty) return;
    var changed = false;
    for (final entry in resolved.entries) {
      if (_sizeLabels[entry.key] == entry.value) continue;
      _sizeLabels[entry.key] = entry.value;
      changed = true;
    }
    if (changed) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (_routeVisible == visible) return;
    _routeVisible = visible;
    ++_previewGen;
    if (visible && _foreground && !_confirmed) {
      unawaited(_loadPreview());
    } else {
      unawaited(_detachAndDisposeVideo());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    ++_previewGen;
    if (_foreground && _windowVisible && _routeVisible && !_confirmed) {
      unawaited(_loadPreview());
    } else {
      unawaited(_detachAndDisposeVideo());
    }
  }

  @override
  void didChangeMetrics() {
    if (!_captionFocusNode.hasFocus) return;
    PerformanceWatchdog.shared.markComposerInteraction(
      ComposerInteraction.keyboard,
    );
    // Keyboard metrics arrive on every animation frame. Wait for the final
    // geometry instead of restarting a competing scroll animation each time.
    _captionMetricsTimer?.cancel();
    _captionMetricsTimer = Timer(
      const Duration(milliseconds: 80),
      _ensureCaptionVisible,
    );
  }

  void _ensureCaptionVisible() {
    if (_captionVisibilityScheduled || !mounted) return;
    _captionVisibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _captionVisibilityScheduled = false;
      if (!mounted || !_captionFocusNode.hasFocus) return;
      final target = _captionFieldKey.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.78,
        duration: Duration.zero,
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<bool> _pasteFromBridge() => _pasteClipboardMedia();

  void _syncNativeImagePaste() {
    if (mounted && _captionFocusNode.hasFocus) {
      MobileComposerPasteBridge.activate(
        this,
        _pasteClipboardMedia,
        textHandler: () async {
          if (!mounted || !_captionFocusNode.hasFocus) return false;
          await _handlePasteShortcut();
          return true;
        },
      );
    } else {
      MobileComposerPasteBridge.deactivate(this);
    }
  }

  void _handleInsertedContent(KeyboardInsertedContent content) {
    unawaited(() async {
      try {
        final entry = await readKeyboardInsertedImage(content);
        if (!mounted) return;
        if (entry == null) throw StateError('keyboard image is unavailable');
        _appendDroppedPaths(
          [entry.path],
          mimeByPath: {entry.path: entry.mimeType},
        );
      } catch (_) {
        if (mounted)
          showToast(
            context,
            AppStrings.t(AppStringKeys.composerPastedImageReadFailed),
          );
      }
    }());
  }

  @override
  void dispose() {
    if (!_confirmed) {
      for (final item in _items) {
        unawaited(LivePhotoFiles.release(item.path));
        if (item.editedPath != null)
          unawaited(LivePhotoFiles.release(item.editedPath!));
      }
    }
    MobileComposerPasteBridge.deactivate(this);
    WidgetsBinding.instance.removeObserver(this);
    DesktopComposerPasteBridge.unregister(_pasteFromBridge);
    if (identical(MediaSendSheetHost._active, this)) {
      MediaSendSheetHost._active = null;
    }
    _previewGen++;
    _captionMetricsTimer?.cancel();
    _accountSubscription?.cancel();
    _windowSubscription?.cancel();
    _caption.dispose();
    _captionFocusNode.dispose();
    final v = _video;
    _video = null;
    if (v != null) {
      unawaited(MediaSessionCoordinator.shared.disposeController(v));
    }
    super.dispose();
  }

  Future<void> _safeDisposeController(VideoPlayerController? controller) async {
    if (controller == null) return;
    await MediaSessionCoordinator.shared.disposeController(controller);
  }

  Future<void> _detachAndDisposeVideo() async {
    final v = _video;
    if (v == null) return;
    _video = null;
    if (mounted) setState(() {});
    await Future<void>.delayed(Duration.zero);
    await _safeDisposeController(v);
  }

  Future<void> _loadPreview() async {
    final gen = ++_previewGen;
    await _detachAndDisposeVideo();
    if (!mounted ||
        gen != _previewGen ||
        !_foreground ||
        !_windowVisible ||
        !_routeVisible ||
        _confirmed)
      return;

    final item = _current;
    final wantsVideo =
        item.kind == ComposerLocalMediaKind.video ||
        item.kind == ComposerLocalMediaKind.animation;
    if (!wantsVideo || !_liveVideoPreview) {
      if (mounted) setState(() {});
      return;
    }

    final ready = Completer<void>();
    TransitionIdleWork.shared.enqueue(
      () => ready.complete(),
      isCurrent: () {
        final current =
            mounted &&
            gen == _previewGen &&
            _foreground &&
            _windowVisible &&
            _routeVisible &&
            !_confirmed &&
            TdClient.shared.isClientActiveForSlot(_previewSlot, _previewClient);
        if (!current && !ready.isCompleted) ready.complete();
        return current;
      },
    );
    await ready.future;
    if (!mounted ||
        gen != _previewGen ||
        !TdClient.shared.isClientActiveForSlot(_previewSlot, _previewClient))
      return;
    final controller = MediaSessionCoordinator.shared.createFileController(
      item.effectivePath,
    );
    try {
      await controller.initialize();
      if (!mounted ||
          gen != _previewGen ||
          !_foreground ||
          !_routeVisible ||
          _confirmed) {
        await _safeDisposeController(controller);
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(0);
      await controller.play();
      if (!mounted ||
          gen != _previewGen ||
          !_foreground ||
          !_routeVisible ||
          _confirmed) {
        await _safeDisposeController(controller);
        return;
      }
      setState(() => _video = controller);
    } catch (_) {
      await _safeDisposeController(controller);
      if (mounted && gen == _previewGen) setState(() {});
    }
  }

  void _select(int index) {
    if (index < 0 || index >= _items.length || index == _index) return;
    setState(() => _index = index);
    unawaited(_loadPreview());
  }

  void _removeAt(int index) {
    if (_items.length <= 1) {
      Navigator.of(context).pop();
      return;
    }
    unawaited(LivePhotoFiles.release(_items[index].path));
    if (_items[index].editedPath != null)
      unawaited(LivePhotoFiles.release(_items[index].editedPath!));
    setState(() {
      _items.removeAt(index);
      if (index < _index) _index--;
      if (_index >= _items.length) _index = _items.length - 1;
    });
    unawaited(_loadPreview());
  }

  Future<void> _editCurrent() async {
    if (!_canEditCurrent) return;
    final editingItem = _current;
    final result = await openImageEditorRoute(
      context,
      editingItem.effectivePath,
      includeCaption: false,
    );
    if (result == null || !mounted || !_items.contains(editingItem)) return;
    final old = editingItem.editedPath;
    if (old != null) unawaited(LivePhotoFiles.release(old));
    setState(() => editingItem.editedPath = result.path);
    unawaited(_loadSizeLabels([_current]));
    await _loadPreview();
  }

  Future<void> _send({SchedulePlan? schedule}) async {
    if (!_canSend || _items.isEmpty || hasActiveComposition(_caption)) return;
    setState(() => _validating = true);
    try {
      for (final item in _items) {
        if (!await File(item.effectivePath).exists()) {
          if (mounted) showToast(context, 'mediaInputUnavailable');
          return;
        }
      }
      if (!mounted || _confirmed || _accountChanged) return;
      final stars = (_permissions?.paidStars ?? 0) * _items.length;
      if (stars > 0) {
        final confirmed = await confirmDialog(
          context,
          title: AppStringKeys.composerSendPaidMessageQuestion,
          message: AppStrings.t(AppStringKeys.composerPaidMessageCost, {
            'value1': stars,
          }),
          confirmText: AppStringKeys.composerSend,
        );
        if (!mounted || !confirmed || _accountChanged) return;
      }
    } catch (_) {
      if (mounted) showToast(context, 'mediaInputUnavailable');
      return;
    } finally {
      if (mounted) setState(() => _validating = false);
    }
    if (!mounted || !_canSend) return;
    final (raw, entities) = _caption.toFormatted();
    final caption = raw.trim();
    _confirmed = true;
    for (final item in _items) {
      if (item.editedPath != null && item.editedPath != item.path)
        unawaited(LivePhotoFiles.release(item.path));
    }
    ++_previewGen;
    unawaited(_detachAndDisposeVideo());
    Navigator.of(context).pop(
      MediaSendResult(
        items: List<MediaSendItem>.from(_items),
        caption: caption,
        captionEntities: captionEntitiesForTrimmedText(raw, caption, entities),
        sendAsFile: _sendAsFile,
        unlockStars: _unlockStars,
        quality: _quality,
        schedule: schedule,
      ),
    );
  }

  Future<void> _schedule() async {
    final plan = await showScheduleComposerSheet(
      context,
      allowWhenOnline: widget.allowWhenOnline,
    );
    if (plan == null || !mounted) return;
    _send(schedule: plan);
  }

  @override
  Widget build(BuildContext context) {
    final enterToSend = context.select<ThemeController, bool>(
      (theme) => theme.enterToSend,
    );
    Widget body = Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      // Let the page scaffold be the single owner of keyboard avoidance. The
      // adaptive media route does not resize its GlassPage, so keeping this
      // enabled prevents the caption from being pushed below the IME.
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            // A fixed media picker (280px), caption, thumbnail strip and send
            // bar can exceed a short window or the keyboard-reduced viewport.
            // Let the preview and editing controls scroll on short viewports.
            final compact = NavoControlMetrics.mediaNeedsScroll(
              Size(constraints.maxWidth, constraints.maxHeight),
              picker: _emojiPickerOpen,
              thumbnails: _items.length > 1,
              keyboard: MediaQuery.viewInsetsOf(context).bottom > 0,
              textScaler: MediaQuery.textScalerOf(context),
            );
            final bodyColumn = compact
                ? Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              _topBar(),
                              if (_ingesting || _validating)
                                const LinearProgressIndicator(),
                              if (!_items.every(_allowed)) ...[
                                _permissionNotice(),
                                _toolbar(),
                              ],
                              SizedBox(
                                height: (constraints.maxHeight * 0.38).clamp(
                                  160.0,
                                  300.0,
                                ),
                                child: _preview(),
                              ),
                              if (_items.length > 1) _thumbStrip(),
                              if (_items.every(_allowed)) _toolbar(),
                              _captionField(enterToSend),
                            ],
                          ),
                        ),
                      ),
                      _sendBar(),
                    ],
                  )
                : Column(
                    children: [
                      _topBar(),
                      if (_ingesting || _validating)
                        const LinearProgressIndicator(),
                      if (!_items.every(_allowed)) _permissionNotice(),
                      Expanded(child: _preview()),
                      if (_items.length > 1) _thumbStrip(),
                      _toolbar(),
                      _captionField(enterToSend),
                      _sendBar(),
                    ],
                  );
            return Stack(
              children: [
                bodyColumn,
                Positioned.fill(
                  child: NavoDropFeedback(
                    active: _dragging && _acceptsDesktopDrops,
                    label: AppStringKeys.composerDropToSend.l10n(context),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );

    // The route itself is intentionally transparent so the shared glass
    // sheet can provide the backdrop. Give the content an opaque semantic
    // surface as well; otherwise light wallpapers show through every gap.
    // The adaptive route owns the glass shell.
    body = ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sheet),
      child: body,
    );

    if (_acceptsDesktopDrops) {
      body = DropTarget(
        onDragEntered: (_) {
          if (_acceptsDesktopDrops) setState(() => _dragging = true);
        },
        onDragExited: (_) {
          if (mounted) setState(() => _dragging = false);
        },
        onDragDone: (detail) {
          if (mounted) setState(() => _dragging = false);
          if (!_acceptsDesktopDrops) return;
          final paths = detail.files
              .map((f) => f.path)
              .where((p) => p.isNotEmpty)
              .toList();
          _appendDroppedPaths(paths);
        },
        child: body,
      );
    }

    return EscDismissible(
      onEscape: () => Navigator.of(context).pop(),
      child: Shortcuts(
        shortcuts: {
          if (isDesktopPlatform) ...{
            if (Platform.isMacOS)
              const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
                  const _PasteMediaIntent(),
            if (Platform.isWindows || Platform.isLinux)
              const SingleActivator(LogicalKeyboardKey.keyV, control: true):
                  const _PasteMediaIntent(),
          },
        },
        child: Actions(
          actions: {
            _PasteMediaIntent: CallbackAction<_PasteMediaIntent>(
              onInvoke: (_) {
                unawaited(_handlePasteShortcut());
                return null;
              },
            ),
          },
          child: body,
        ),
      ),
    );
  }

  Widget _topBar() {
    final c = context.colors;
    return NavoControlBar(
      child: SizedBox(
        height: 50,
        child: Row(
          children: [
            NavoGlassIconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: AppIcon(HeroAppIcons.xmark, color: c.textPrimary),
            ),
            Expanded(
              child: Text(
                _items.length == 1
                    ? AppStrings.t(AppStringKeys.mediaSendPreviewTitle)
                    : AppStrings.t(AppStringKeys.mediaSendSelectedCount, {
                        'value1': '${_items.length}',
                      }),
                textAlign: TextAlign.center,
                style: AppTextStyle.title(
                  c.textPrimary,
                  weight: AppTextWeight.semibold,
                ).copyWith(fontSize: AppTextSize.title),
              ),
            ),
            const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }

  Widget _permissionNotice() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(
      AppStrings.t('mediaPermissionSelection'),
      style: TextStyle(color: context.colors.textSecondary),
    ),
  );

  Widget _preview() {
    final item = _current;
    switch (item.kind) {
      case ComposerLocalMediaKind.photo:
        return Center(
          child: SizedBox.expand(
            child: FirstFrameImage(
              key: ValueKey(item.effectivePath),
              placeholder: _thumb(item),
              // Fit both bounds without changing aspect ratio. Screen-based
              // buckets stay unchanged throughout the keyboard animation.
              image: ResizeImage(
                FileImage(File(item.effectivePath)),
                width: mediaPreviewDecodeWidth(
                  MediaQuery.sizeOf(context).width,
                  MediaQuery.devicePixelRatioOf(context),
                ),
                height: 2048,
                policy: ResizeImagePolicy.fit,
              ),
              fit: BoxFit.contain,
            ),
          ),
        );
      case ComposerLocalMediaKind.video:
      case ComposerLocalMediaKind.animation:
        return ColoredBox(
          color: Colors.black,
          child: Builder(
            builder: (context) {
              final v = _video;
              if (_liveVideoPreview && v != null && v.value.isInitialized) {
                return Center(
                  child: AspectRatio(
                    aspectRatio: v.value.aspectRatio == 0
                        ? 16 / 9
                        : v.value.aspectRatio,
                    child: VideoPlayer(v),
                  ),
                );
              }
              final poster = LocalVideoThumbnail(
                path: item.effectivePath,
                fit: BoxFit.contain,
                fallback: _videoPlaceholder(item),
              );
              if (item.kind != ComposerLocalMediaKind.video) return poster;
              return Stack(
                fit: StackFit.expand,
                children: [
                  poster,
                  Center(
                    child: NavoGlassIconButton.media(
                      tooltip: AppStrings.t('musicPlayerPlay'),
                      onPressed: () => unawaited(
                        openSelectedVideoPreview(
                          context,
                          () async => File(item.effectivePath),
                        ),
                      ),
                      icon: const Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      case ComposerLocalMediaKind.document:
        return _documentPreview(item);
    }
  }

  Widget _videoPlaceholder(MediaSendItem item) {
    final c = context.colors;
    final name = fileNameOf(item.effectivePath);
    final sizeLabel = _sizeLabels[item.effectivePath] ?? '';
    return _scrollablePreviewPlaceholder(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: surfaceFill(context),
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: AppIcon(
                HeroAppIcons.video,
                color: c.textPrimary,
                size: 40,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              name,
              textAlign: TextAlign.center,
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ).copyWith(fontSize: AppTextSize.title),
            ),
            if (sizeLabel.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                sizeLabel,
                style: AppTextStyle.body(
                  c.textSecondary,
                ).copyWith(fontSize: AppTextSize.callout),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _documentPreview(MediaSendItem item) {
    final c = context.colors;
    final name = fileNameOf(item.effectivePath);
    final sizeLabel = _sizeLabels[item.effectivePath] ?? '';
    return _scrollablePreviewPlaceholder(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: surfaceFill(context),
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: AppIcon(HeroAppIcons.file, color: c.textPrimary, size: 40),
            ),
            const SizedBox(height: 20),
            Text(
              name,
              textAlign: TextAlign.center,
              style: AppTextStyle.title(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ).copyWith(fontSize: AppTextSize.title),
            ),
            if (sizeLabel.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                sizeLabel,
                style: AppTextStyle.body(
                  c.textSecondary,
                ).copyWith(fontSize: AppTextSize.callout),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// A long filename plus its icon needs more vertical room than an
  /// keyboard-reduced preview sometimes has. Keep the centered presentation
  /// at normal sizes and make only this preview region scroll when it shrinks.
  Widget _scrollablePreviewPlaceholder({required Widget child}) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(child: child),
        ),
      ),
    );
  }

  Widget _thumbStrip() {
    return NavoControlBar(
      child: SizedBox(
        height: 78,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          itemCount: _items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final item = _items[i];
            final selected = i == _index;
            return GestureDetector(
              onTap: () => _select(i),
              onSecondaryTapUp: isDesktopPlatform
                  ? (details) async {
                      final overlay =
                          Overlay.of(
                                context,
                                rootOverlay: true,
                              ).context.findRenderObject()
                              as RenderBox;
                      final position = overlay.globalToLocal(
                        details.globalPosition,
                      );
                      final remove = await showGlassPopupMenu<bool>(
                        context: context,
                        position: RelativeRect.fromSize(
                          position & Size.zero,
                          overlay.size,
                        ),
                        items: [
                          NavoMenuItem(
                            value: true,
                            title: AppStrings.t(AppStringKeys.chatInfoRemove),
                          ),
                        ],
                      );
                      if (!mounted || remove != true) return;
                      final index = _items.indexOf(item);
                      if (index >= 0) _removeAt(index);
                    }
                  : null,
              child: Container(
                width: 62,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  border: Border.all(
                    color: selected
                        ? context.colors.action
                        : surfaceBorder(context),
                    width: selected ? 2 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _thumb(item),
                    if (item.kind == ComposerLocalMediaKind.video ||
                        item.kind == ComposerLocalMediaKind.animation)
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: AppIcon(
                            HeroAppIcons.video,
                            color: context.colors.textPrimary,
                            size: 14,
                          ),
                        ),
                      ),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: SizedBox.square(
                        dimension: 36,
                        child: NavoGlassIconButton(
                          semantic: GlassSemantic.mediaControl,
                          visualSize: 20,
                          iconSize: 12,
                          tooltip: AppStrings.t(AppStringKeys.chatInfoRemove),
                          onPressed: () => _removeAt(i),
                          icon: const AppIcon(HeroAppIcons.xmark),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _thumb(MediaSendItem item) {
    // 缩略条每格仅 62 逻辑像素：按 DPR 缩码解码，避免整图解码造成
    // 滑动卡顿与内存峰值。
    final cacheWidth = (62 * MediaQuery.devicePixelRatioOf(context)).round();
    final c = context.colors;
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: c.groupedBackground,
        border: Border.all(color: surfaceBorder(context)),
      ),
    );
    switch (item.kind) {
      case ComposerLocalMediaKind.photo:
        return FirstFrameImage(
          key: ValueKey(item.effectivePath),
          image: ResizeImage.resizeIfNeeded(
            cacheWidth,
            null,
            FileImage(File(item.effectivePath)),
          ),
          fit: BoxFit.cover,
          placeholder: placeholder,
        );
      case ComposerLocalMediaKind.video:
      case ComposerLocalMediaKind.animation:
        return Stack(
          fit: StackFit.expand,
          children: [
            placeholder,
            LocalVideoThumbnail(
              path: item.effectivePath,
              fallback: Center(
                child: AppIcon(HeroAppIcons.video, color: c.textSecondary),
              ),
            ),
          ],
        );
      case ComposerLocalMediaKind.document:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: c.groupedBackground,
            border: Border.all(color: surfaceBorder(context)),
          ),
          child: Center(
            child: AppIcon(HeroAppIcons.file, color: c.textPrimary),
          ),
        );
    }
  }

  void _selectCompressed() {
    setState(() {
      _sendAsFile = false;
      _quality = MediaSendQuality.compressed;
    });
  }

  void _selectOriginal() {
    setState(() {
      _sendAsFile = false;
      _quality = MediaSendQuality.original;
    });
  }

  void _selectSendAsFile() {
    setState(() => _sendAsFile = true);
  }

  Widget _toolbar() {
    final c = context.colors;
    return NavoControlBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final controls = <Widget>[
              if (_showsQuality) ...[
                _chip(
                  label: AppStrings.t('mediaImagesCompress'),
                  selected:
                      !_sendAsFile && _quality == MediaSendQuality.compressed,
                  onTap: _selectCompressed,
                ),
                const SizedBox(width: 8),
                _chip(
                  label: AppStrings.t('mediaPhotosOriginal'),
                  selected:
                      !_sendAsFile && _quality == MediaSendQuality.original,
                  onTap: _selectOriginal,
                ),
                const SizedBox(width: 8),
              ],
              if (!_showsQuality &&
                  _items.any(
                    (item) => item.kind != ComposerLocalMediaKind.document,
                  ))
                _chip(
                  label: AppStrings.t('mediaSendAsMedia'),
                  selected: !_sendAsFile,
                  onTap: _selectOriginal,
                ),
              _chip(
                label: AppStrings.t(AppStringKeys.mediaSendAsFile),
                selected: _sendAsFile,
                onTap: _unlockStars > 0 || _permissions?.documents == false
                    ? null
                    : _selectSendAsFile,
              ),
              if (_canPrice)
                _chip(
                  label: _unlockStars == 0
                      ? AppStrings.t(AppStringKeys.paidMediaLabel)
                      : '⭐ $_unlockStars',
                  selected: _unlockStars > 0,
                  onTap: _pricing || _validating ? null : _editPrice,
                ),
              const Spacer(),
              if (_canEditCurrent)
                TextButton.icon(
                  onPressed: _editCurrent,
                  icon: AppIcon(
                    HeroAppIcons.pen,
                    color: c.textPrimary,
                    size: 16,
                  ),
                  label: Text(
                    AppStrings.t(AppStringKeys.mediaSendEdit),
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                ),
            ];
            if (_canPrice || constraints.maxWidth < 600) {
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: controls
                    .where(
                      (control) => control is! Spacer && control is! SizedBox,
                    )
                    .toList(),
              );
            }
            return Row(children: controls);
          },
        ),
      ),
    );
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback? onTap,
  }) {
    return NavoChoiceChip(
      label: label,
      selected: selected,
      onSelected: onTap == null ? null : (_) => onTap(),
    );
  }

  /// Stable tear-off — see ChatInputBar._composerContextMenuBuilder.
  Widget _captionContextMenuBuilder(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    if (!isDesktopPlatform) {
      return mobileComposerContextMenu(
        editableTextState,
        onPaste: () => unawaited(_handlePasteShortcut()),
      );
    }
    final items = editableTextState.contextMenuButtonItems.map((item) {
      return composerPasteItem(
        item,
        desktop: true,
        onDesktopPaste: () => unawaited(_handlePasteShortcut()),
      );
    }).toList();
    return buildComposerFormatToolbar(
      context: context,
      editableTextState: editableTextState,
      controller: _caption,
      baseItems: items,
    );
  }

  Widget _captionField(bool enterToSend) {
    final desktop = isDesktopPlatform;
    final c = context.colors;
    final field = DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          c.searchFill,
          c.background,
        ).withValues(alpha: 1),
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: surfaceBorder(context),
          width: AppMetric.divider,
        ),
      ),
      child: Shortcuts(
        shortcuts: {
          if (desktop) ...{
            if (Platform.isMacOS) ...{
              const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
                  const _PasteMediaIntent(),
            },
            if (Platform.isWindows || Platform.isLinux) ...{
              const SingleActivator(LogicalKeyboardKey.keyV, control: true):
                  const _PasteMediaIntent(),
            },
          },
          ...composerEnterShortcuts(enterToSend),
          ...composerFormatShortcuts(),
        },
        child: Actions(
          actions: {
            ...composerEnterActions(controller: _caption, onSend: _send),
            _PasteMediaIntent: CallbackAction<_PasteMediaIntent>(
              onInvoke: (_) {
                unawaited(_handlePasteShortcut());
                return null;
              },
            ),
            ...composerFormatActions(context: context, controller: _caption),
          },
          child: TextField(
            key: _captionFieldKey,
            controller: _caption,
            focusNode: _captionFocusNode,
            autofocus: isDesktopPlatform,
            minLines: 1,
            maxLines: 4,
            textAlignVertical: TextAlignVertical.center,
            keyboardType: TextInputType.multiline,
            textInputAction: composerTextInputAction(enterToSend),
            onEditingComplete: composerOnEditingComplete(enterToSend, _send),
            scrollPadding: const EdgeInsets.fromLTRB(16, 24, 16, 160),
            onTap: () {
              if (!_captionFocusNode.hasFocus) _captionFocusNode.requestFocus();
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _ensureCaptionVisible();
              });
            },
            style: AppTextStyle.body(
              c.textPrimary,
            ).copyWith(fontSize: AppTextSize.body, height: 1.25),
            strutStyle: ComposerTextLayout.strut(
              AppTextStyle.body(
                c.textPrimary,
              ).copyWith(fontSize: AppTextSize.body, height: 1.25),
            ),
            contentInsertionConfiguration: ContentInsertionConfiguration(
              allowedMimeTypes: const ['image/*'],
              onContentInserted: _handleInsertedContent,
            ),
            contextMenuBuilder: _captionContextMenuBuilder,
            decoration: InputDecoration(
              hintText: AppStrings.t(
                AppStringKeys.imageEditDescriptionPlaceholder,
              ),
              hintMaxLines: 1,
              hintStyle: AppTextStyle.body(
                readableForeground(
                  Color.alphaBlend(c.searchFill, c.background),
                  preferred: c.textTertiary,
                ),
              ).copyWith(fontSize: AppTextSize.body, height: 1.25),
              border: InputBorder.none,
              isDense: true,
              isCollapsed: false,
              contentPadding: ComposerTextLayout.captionPadding,
            ),
          ),
        ),
      ),
    );

    return NavoControlBar(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(child: field),
              const SizedBox(width: 8),
              NavoGlassIconButton(
                onPressed: () {
                  if (_emojiPickerOpen) {
                    setState(() => _emojiPickerOpen = false);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _captionFocusNode.requestFocus();
                    });
                  } else {
                    _captionFocusNode.unfocus();
                    FocusManager.instance.primaryFocus?.unfocus();
                    setState(() => _emojiPickerOpen = true);
                  }
                },
                icon: Icon(
                  _emojiPickerOpen
                      ? Icons.keyboard_hide
                      : Icons.emoji_emotions_outlined,
                  color: c.textPrimary,
                ),
                tooltip: Localizations.localeOf(context).languageCode == 'zh'
                    ? (_emojiPickerOpen ? '键盘' : '表情')
                    : (_emojiPickerOpen ? 'Keyboard' : 'Emoji'),
              ),
            ],
          ),
          if (_emojiPickerOpen)
            SizedBox(
              height: 280,
              child: ComposerMediaPicker(
                chatId: 0,
                initialTab: ComposerMediaPickerTab.emoji,
                height: 280,
                showBottomTabs: false,
                onInsertEmoji: (emoji) => _caption.insertText(emoji),
                onInsertCustomEmoji: (id, emoji) =>
                    _caption.insertCustomEmoji(id, emoji),
                onSendSticker: (_) {},
                onSendGif: (_) {},
              ),
            ),
        ],
      ),
    );
  }

  Widget _sendBar() {
    return NavoControlBar(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(
          children: [
            SizedBox(
              width: NavoControlMetrics.target,
              height: NavoControlMetrics.target,
              child: NavoGlassIconButton(
                onPressed: () => unawaited(_schedule()),
                icon: const Icon(NavoGlyph.clock, size: 22),
                semanticLabel: AppStrings.t(AppStringKeys.composerScheduleSend),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: NavoControlMetrics.target,
                child: NavoGlassButton(
                  prominent: true,
                  onPressed: _canSend ? _send : null,
                  child: Text(
                    _unlockStars > 0
                        ? '${AppStrings.t(AppStringKeys.composerSend)} · ⭐ $_unlockStars'
                        : _items.length == 1
                        ? AppStrings.t(AppStringKeys.composerSend)
                        : AppStrings.t(AppStringKeys.mediaSendSendCount, {
                            'value1': '${_items.length}',
                          }),
                    style: const TextStyle(
                      fontSize: AppTextSize.bodyLarge,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PasteMediaIntent extends Intent {
  const _PasteMediaIntent();
}

class PaidMediaPriceEditor extends StatefulWidget {
  const PaidMediaPriceEditor({
    super.key,
    required this.initial,
    required this.maximum,
  });
  final int initial, maximum;
  @override
  State<PaidMediaPriceEditor> createState() => _PaidMediaPriceEditorState();
}

class _PaidMediaPriceEditorState extends State<PaidMediaPriceEditor> {
  late final _price = TextEditingController(
    text: widget.initial > 0 ? '${widget.initial}' : '',
  );
  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = int.tryParse(_price.text) ?? 0;
    final valid = value > 0 && value <= widget.maximum;
    void save() {
      if (valid) Navigator.of(context).pop(value);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(AppStrings.t('paidMediaHint', {'value1': widget.maximum})),
        const SizedBox(height: 12),
        NavoGlassTextField(
          controller: _price,
          autofocus: true,
          placeholder: '1–${widget.maximum}',
          prefixIcon: const Icon(Icons.star_rounded, color: Colors.amber),
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => save(),
        ),
        const SizedBox(height: 16),
        NavoGlassButton(
          prominent: true,
          onPressed: valid ? save : null,
          child: Text(AppStrings.t('broadcastSave')),
        ),
        if (widget.initial > 0)
          TextButton(
            onPressed: () => Navigator.of(context).pop(0),
            child: Text(AppStrings.t('paidMediaRemove')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
      ],
    );
  }
}
