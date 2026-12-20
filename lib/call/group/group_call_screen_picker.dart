import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../../components/navo_glass_components.dart';
import '../../app/visual_activity.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/glass_surface_style.dart';
import '../../theme/app_theme.dart';

/// A source is selected here; capture starts only after explicit confirmation.
class GroupCallScreenPicker extends StatefulWidget {
  const GroupCallScreenPicker({
    super.key,
    required this.sources,
    required this.preview,
    this.replacesCamera = false,
  });
  final bool replacesCamera;
  final List<Map<String, dynamic>> sources;
  final Future<Uint8List?> Function(String sourceId, int width) preview;

  @override
  State<GroupCallScreenPicker> createState() => _GroupCallScreenPickerState();
}

class _GroupCallScreenPickerState extends State<GroupCallScreenPicker>
    with WidgetsBindingObserver {
  Color get accent => context.colors.linkBlue;
  final thumbnails = <String, Uint8List>{};
  String? selected;
  Uint8List? image;
  bool previewFailed = false, refreshing = false;
  int revision = 0;
  Timer? timer;
  bool _visible = false;
  bool _tickerEnabled = true;
  bool _loadingThumbnails = false;

  String text(String key) => AppLocalizations.of(context).t('groupCall$key');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.sources.isNotEmpty) {
      selected = widget.sources.first['id'] as String;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.of(context);
    _syncActivity();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _syncActivity(state);

  void _syncActivity([AppLifecycleState? state]) {
    final visible =
        _tickerEnabled &&
        isVisualForegroundLifecycle(
          state ?? WidgetsBinding.instance.lifecycleState,
        );
    if (visible == _visible) return;
    _visible = visible;
    revision++;
    timer?.cancel();
    timer = null;
    if (!visible || selected == null) return;
    unawaited(refresh());
    unawaited(loadThumbnails());
    timer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(refresh()),
    );
  }

  Future<void> loadThumbnails() async {
    if (_loadingThumbnails || !_visible) return;
    _loadingThumbnails = true;
    final epoch = revision;
    try {
      // Sequential requests bound native screenshot work and stop on dismissal.
      for (final source in widget.sources) {
        if (!mounted || !_visible) return;
        final id = source['id'] as String;
        if (thumbnails.containsKey(id)) continue;
        try {
          final bytes = await widget.preview(id, 280);
          if (!mounted || !_visible || epoch != revision) return;
          if (bytes != null) setState(() => thumbnails[id] = bytes);
        } catch (_) {
          // A closed window must not prevent choosing another source.
        }
      }
    } finally {
      _loadingThumbnails = false;
      if (mounted && _visible && epoch != revision) unawaited(loadThumbnails());
    }
  }

  Future<void> refresh() async {
    if (!_visible || refreshing || selected == null) return;
    refreshing = true;
    final id = selected!, epoch = revision;
    try {
      final bytes = await widget.preview(id, 1120);
      if (!mounted || epoch != revision) return;
      final previous = image;
      setState(() {
        image = bytes;
        previewFailed = bytes == null;
      });
      if (previous != null && !identical(previous, bytes)) {
        unawaited(MemoryImage(previous).evict());
      }
    } catch (_) {
      if (mounted && epoch == revision) setState(() => previewFailed = true);
    } finally {
      refreshing = false;
      if (mounted && epoch != revision) unawaited(refresh());
    }
  }

  void select(String id) {
    if (selected == id) return;
    final previous = image;
    if (previous != null) unawaited(MemoryImage(previous).evict());
    setState(() {
      selected = id;
      image = null;
      previewFailed = false;
      revision++;
    });
    unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    if (image != null) unawaited(MemoryImage(image!).evict());
    for (final bytes in thumbnails.values) {
      unawaited(MemoryImage(bytes).evict());
    }
    super.dispose();
  }

  Widget snapshot(Uint8List? bytes, {bool display = true}) => bytes == null
      ? Icon(display ? Icons.desktop_mac : Icons.window, color: Colors.white54)
      : Image.memory(
          bytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) =>
              const Icon(Icons.desktop_mac, color: Colors.white54),
        );

  @override
  Widget build(BuildContext context) => Material(
    color: opaqueSurfaceColor(context),
    borderRadius: BorderRadius.circular(AppRadius.sheet),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1160, maxHeight: 850),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text('VideoSource'),
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: AppTextSize.sectionTitle,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (widget.replacesCamera)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  text('ScreenReplacesCamera'),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 24),
            Flexible(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Container(
                  width: double.infinity,
                  color: Colors.black,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (image != null)
                          Positioned.fill(child: snapshot(image)),
                        if (widget.sources.isEmpty)
                          Text(
                            text('NoScreenSources'),
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          )
                        else if (image == null && previewFailed)
                          Text(
                            text('PreviewUnavailable'),
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          )
                        else if (image == null)
                          CircularProgressIndicator(color: accent),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            if (widget.sources.isNotEmpty)
              SizedBox(
                height: 114,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.sources.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 16),
                  itemBuilder: (context, index) {
                    final source = widget.sources[index],
                        id = source['id'] as String;
                    final name = source['name'] as String;
                    return Semantics(
                      button: true,
                      selected: id == selected,
                      label: name,
                      child: InkWell(
                        key: ValueKey('screen-source-$id'),
                        onTap: () => select(id),
                        borderRadius: BorderRadius.circular(AppRadius.control),
                        child: Container(
                          width: 186,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: const Color(0xff293039),
                            borderRadius: BorderRadius.circular(
                              AppRadius.control,
                            ),
                            border: Border.all(
                              color: id == selected
                                  ? accent
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: Column(
                            children: [
                              Expanded(
                                child: snapshot(
                                  thumbnails[id],
                                  display: source['isDisplay'] == true,
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: AppTextSize.callout,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                NavoGlassButton(
                  prominent: true,
                  tint: context.colors.searchFill,
                  foregroundColor: context.colors.textPrimary,
                  width: 140,
                  borderRadius: 22,
                  onPressed: () => Navigator.pop(context),
                  child: Text(text('Cancel')),
                ),
                const SizedBox(width: 16),
                NavoGlassButton(
                  prominent: true,
                  foregroundColor: Colors.white,
                  width: 140,
                  borderRadius: 22,
                  onPressed: selected == null
                      ? null
                      : () => Navigator.pop(context, selected),
                  child: Text(text('Share')),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
