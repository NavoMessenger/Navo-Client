import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_apply_previews.dart';
import '../theme/background_store.dart';
import '../theme/conversation_appearance.dart';
import '../theme/td_background_preview.dart';

typedef ConversationAppearanceQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

Future<void> showConversationAppearancePicker(
  BuildContext context, {
  required int chatId,
  required ConversationWallpaperPermissions permissions,
  required List<Map<String, dynamic>> themes,
  required ConversationAppearance current,
  required ConversationAppearanceQuery query,
  required Future<void> Function() onApplied,
  required bool canShareWallpaper,
  required bool hasLegacyWallpaper,
  required bool useThemeColors,
  required Future<void> Function(bool) onThemeColorsChanged,
}) => showAdaptiveSheet<void>(
  context: context,
  desktopMaxWidth: 680,
  builder: (_) => _ConversationAppearancePicker(
    chatId: chatId,
    permissions: permissions,
    themes: themes,
    current: current,
    query: query,
    onApplied: onApplied,
    canShareWallpaper: canShareWallpaper,
    hasLegacyWallpaper: hasLegacyWallpaper,
    useThemeColors: useThemeColors,
    onThemeColorsChanged: onThemeColorsChanged,
  ),
);

class _ConversationAppearancePicker extends StatefulWidget {
  const _ConversationAppearancePicker({
    required this.chatId,
    required this.permissions,
    required this.themes,
    required this.current,
    required this.query,
    required this.onApplied,
    required this.canShareWallpaper,
    required this.hasLegacyWallpaper,
    required this.useThemeColors,
    required this.onThemeColorsChanged,
  });

  final int chatId;
  final ConversationWallpaperPermissions permissions;
  final List<Map<String, dynamic>> themes;
  final ConversationAppearance current;
  final ConversationAppearanceQuery query;
  final Future<void> Function() onApplied;
  final bool canShareWallpaper;
  final bool hasLegacyWallpaper;
  final bool useThemeColors;
  final Future<void> Function(bool) onThemeColorsChanged;

  @override
  State<_ConversationAppearancePicker> createState() =>
      _ConversationAppearancePickerState();
}

class _ConversationAppearancePickerState
    extends State<_ConversationAppearancePicker> {
  bool _busy = false;
  bool _share = false;
  bool _showWallpapers = false;
  late bool _useThemeColors = widget.useThemeColors;
  Future<List<TdBackground>>? _wallpapers;

  Future<void> _repoAction(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!await action()) return;
      await widget.onApplied();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) showToast(context, AppStringKeys.wallpaperImportFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _setTheme(String? name) async {
    if (widget.permissions.peer) {
      await widget.query({
        '@type': 'setChatTheme',
        'chat_id': widget.chatId,
        'theme': name == null
            ? null
            : {'@type': 'inputChatThemeEmoji', 'name': name},
      });
    } else if (name != null) {
      await _setBackground(
        background: null,
        type: {'@type': 'backgroundTypeChatTheme', 'theme_name': name},
      );
    } else {
      return _resetWallpaper();
    }
    return true;
  }

  Future<bool> _resetWallpaper() async {
    if (widget.current.background != null) {
      await widget.query({
        '@type': 'deleteChatBackground',
        'chat_id': widget.chatId,
        'restore_previous': false,
      });
    }
    return true;
  }

  Future<void> _setBackground({
    required Map<String, dynamic>? background,
    required Map<String, dynamic>? type,
  }) async {
    await widget.query({
      '@type': 'setChatBackground',
      'chat_id': widget.chatId,
      'background': background,
      'type': type,
      'dark_theme_dimming': 0,
      'only_for_self': widget.permissions.peer && !_share,
    });
  }

  Future<List<TdBackground>> _loadWallpapers() async {
    final fallback = <TdBackground>[
      TdBackground(
        id: 0,
        name: '',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypeFill',
        fills: const [0xFFFFFF],
      ),
      TdBackground(
        id: 0,
        name: '',
        isDark: false,
        isDefault: false,
        type: 'backgroundTypeFill',
        fills: const [0x2679B9],
      ),
    ];
    final dark = Theme.of(context).brightness == Brightness.dark;
    final result = await widget.query({
      '@type': 'getInstalledBackgrounds',
      'for_dark_theme': dark,
    });
    return [
      ...fallback,
      for (final raw in result.objects('backgrounds') ?? const [])
        if (TdBackground.fromJson(raw) case final TdBackground bg)
          if (bg.hasFill || bg.hasImage) bg,
    ];
  }

  Future<bool> _applyWallpaper(TdBackground wallpaper) async {
    final image = await BackgroundStore.resolveThumbnailPath(wallpaper);
    if (!mounted) return false;
    final decision = await showWallpaperApplyPreview(
      context,
      background: wallpaper,
      imagePath: image,
    );
    if (decision == null || !mounted) return false;
    await _setBackground(
      background: !wallpaper.hasImage
          ? null
          : {
              '@type': 'inputBackgroundRemote',
              'background_id': wallpaper.id.toString(),
            },
      type: BackgroundStore.inputTypeFor(
        wallpaper,
        blur: decision.blur,
        intensity: decision.intensity?.abs(),
        isInverted: decision.isInverted,
        isMoving: decision.isMoving,
      ),
    );
    return true;
  }

  Future<bool> _pickImage() async {
    final String? path;
    if (isDesktopPlatform) {
      final selected = await FilePicker.platform.pickFiles(
        type: FileType.image,
      );
      path = selected?.files.single.path;
    } else {
      final selected = await ImagePicker().pickImage(
        source: ImageSource.gallery,
      );
      path = selected?.path;
    }
    if (path == null || !mounted) return false;
    final decision = await showWallpaperApplyPreview(context, imagePath: path);
    if (decision == null || !mounted) return false;
    // Hold a sandbox-owned copy through TDLib's upload. The file picker may
    // supply a security-scoped or temporary location, especially on Apple OSes.
    final temp = await Directory.systemTemp.createTemp(
      'navo-wallpaper-upload-',
    );
    try {
      final file = File(path);
      final copy = await file.copy(
        '${temp.path}/${file.uri.pathSegments.last}',
      );
      if (!mounted) return false;
      await _setBackground(
        background: {
          '@type': 'inputBackgroundLocal',
          'background': {'@type': 'inputFileLocal', 'path': copy.path},
        },
        type: {
          '@type': 'backgroundTypeWallpaper',
          'is_blurred': decision.blur,
          'is_moving': decision.isMoving ?? false,
        },
      );
    } finally {
      try {
        await temp.delete(recursive: true);
      } on FileSystemException catch (error) {
        debugPrint(
          'Could not clean up the uploaded wallpaper: ${error.osError?.message}',
        );
      }
    }
    return true;
  }

  Widget _themeCard(Map<String, dynamic>? raw) {
    final brightness = Theme.of(context).brightness;
    final name = raw?.str('name');
    final settings = ConversationAppearance.settingsFor(raw, brightness);
    final background = TdBackground.fromJson(settings?.obj('background'));
    final colors = _useThemeColors
        ? ConversationAppearance.outgoingColors(settings)
        : const <Color>[];
    final scheme = Theme.of(context).colorScheme;
    final selectedName = widget.permissions.peer
        ? widget.current.emojiName
        : widget.current.background
              ?.obj('background')
              ?.obj('type')
              ?.str('theme_name');
    final selected =
        name == selectedName && (name != null || widget.current.theme == null);
    return SizedBox(
      width: 94,
      child: Card(
        clipBehavior: Clip.antiAlias,
        margin: const EdgeInsets.all(4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.control),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: InkWell(
          onTap: _busy ? null : () => _repoAction(() => _setTheme(name)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (background != null)
                TdBackgroundPreview(background: background, compact: true),
              Center(
                child: name == null
                    ? Text(
                        AppStrings.t(AppStringKeys.chatAppearanceNoTheme),
                        textAlign: TextAlign.center,
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 38,
                            height: 10,
                            margin: const EdgeInsets.only(right: 12),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(
                                AppRadius.small,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            width: 38,
                            height: 10,
                            margin: const EdgeInsets.only(left: 12),
                            decoration: BoxDecoration(
                              color: colors.isEmpty
                                  ? scheme.primaryContainer
                                  : colors.first,
                              gradient: colors.length > 1
                                  ? LinearGradient(colors: colors)
                                  : null,
                              borderRadius: BorderRadius.circular(
                                AppRadius.small,
                              ),
                            ),
                          ),
                          const SizedBox(height: 9),
                          Text(
                            name,
                            style: const TextStyle(fontSize: AppTextSize.title),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _gallery() => FutureBuilder<List<TdBackground>>(
    future: _wallpapers,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: NavoBusyIndicator());
      }
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => setState(() => _wallpapers = _loadWallpapers()),
            child: Text(AppStrings.t(AppStringKeys.wallpaperImportFailed)),
          ),
        );
      }
      final backgrounds = snapshot.data ?? const [];
      return GridView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 120,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          childAspectRatio: .82,
        ),
        itemCount: backgrounds.length,
        itemBuilder: (context, index) => Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _busy
                ? null
                : () => _repoAction(() => _applyWallpaper(backgrounds[index])),
            child: TdBackgroundPreview(
              background: backgrounds[index],
              compact: true,
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final canPickFile =
        widget.permissions.peer || widget.permissions.customGroupBackground;
    final themes = widget.permissions.peer
        ? widget.themes
        : widget.themes.take(widget.permissions.themeBackgroundCount);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .70,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                AppStrings.t(
                  _showWallpapers
                      ? AppStringKeys.wallpaperOfficialTitle
                      : AppStringKeys.chatAppearanceSelectTheme,
                ),
              ),
              subtitle: !_showWallpapers && widget.permissions.peer
                  ? Text(AppStrings.t(AppStringKeys.chatAppearanceSharedTheme))
                  : null,
              leading: _showWallpapers
                  ? BackButton(
                      onPressed: () => setState(() => _showWallpapers = false),
                    )
                  : null,
              trailing: NavoGlassIconButton(
                icon: const Icon(NavoGlyph.xmark),
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_showWallpapers)
              Flexible(child: _gallery())
            else
              SizedBox(
                height: 122,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  scrollDirection: Axis.horizontal,
                  children: [
                    _themeCard(null),
                    for (final theme in themes) _themeCard(theme),
                  ],
                ),
              ),
            if (!_showWallpapers && widget.permissions.peer)
              NavoGlassSwitchTile(
                title: Text(AppStrings.t(AppStringKeys.chatAppearanceColorful)),
                value: _useThemeColors,
                onChanged: _busy
                    ? null
                    : (value) async {
                        setState(() => _useThemeColors = value);
                        await widget.onThemeColorsChanged(value);
                      },
              ),
            if (widget.canShareWallpaper)
              NavoGlassSwitchTile(
                title: Text(
                  AppStrings.t(AppStringKeys.chatAppearanceShareWallpaper),
                ),
                value: _share,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _share = value),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: [
                  if (!_showWallpapers && widget.permissions.peer)
                    NavoGlassButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _showWallpapers = true;
                              _wallpapers ??= _loadWallpapers();
                            }),
                      child: Text(
                        AppStrings.t(AppStringKeys.chatMenuWallpaper),
                      ),
                    ),
                  if (canPickFile &&
                      (_showWallpapers || !widget.permissions.peer))
                    NavoGlassButton(
                      onPressed: _busy ? null : () => _repoAction(_pickImage),
                      child: Text(
                        AppStrings.t(AppStringKeys.wallpaperPickFromPhotos),
                      ),
                    ),
                  if (widget.current.background != null ||
                      widget.hasLegacyWallpaper)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _repoAction(_resetWallpaper),
                      child: Text(AppStrings.t(AppStringKeys.wallpaperDefault)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
