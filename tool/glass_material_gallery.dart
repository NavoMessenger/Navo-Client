// Native GPU validation scene. Uses isolated in-memory preferences and no account.
// flutter run -d macos -t tool/glass_material_gallery.dart --dart-define=GLASS_QA_AUTOMATE=true
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:navo/chat/media_send_sheet.dart';
import 'package:navo/chat/composer_local_media.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/glass_popup_menu.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/navo_glass_dialog.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/chat/chat_scroll_overlays.dart';
import 'package:navo/profile/peer_profile/profile_actions_bar.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';
import 'package:navo/profile/peer_profile/peer_profile_mode.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/settings/glass_appearance_control.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_theme_bridge.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

Directory? _mediaFixture;
String? _mediaFixturePath;
Directory? _nativeTools;
String? _windowIdHelper;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Do not load or modify the user's real theme/account preferences.
  // Intentionally isolated validation entry point, never the production main.
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({'glassTint.v1': 50});
  final theme = ThemeController(await SharedPreferences.getInstance());
  await glass.LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    await windowManager.ensureInitialized();
    await windowManager.setSize(const Size(1100, 800));
    await windowManager.setTitle('Navo • Glass material validation');
    await windowManager.show(inactive: true);
  }
  if (Platform.isMacOS &&
      const bool.fromEnvironment('GLASS_QA_NATIVE_CAPTURE')) {
    _nativeTools = await Directory.systemTemp.createTemp('navo-glass-qa-');
    _windowIdHelper = '${_nativeTools!.path}/window-id';
    final result = await Process.run('/usr/bin/xcrun', [
      'swiftc',
      File('tool/glass_window_id.swift').absolute.path,
      '-o',
      _windowIdHelper!,
    ]);
    if (result.exitCode != 0)
      throw StateError('Window helper: ${result.stderr}');
  }
  _mediaFixture = await Directory.systemTemp.createTemp('navo-media-qa-');
  final picture = await rootBundle.load(
    'assets/appearance/glass_landscape.png',
  );
  _mediaFixturePath = '${_mediaFixture!.path}/preview.png';
  await File(_mediaFixturePath!).writeAsBytes(picture.buffer.asUint8List());
  runApp(_Gallery(theme: theme));
}

class _Gallery extends StatefulWidget {
  const _Gallery({required this.theme});
  final ThemeController theme;
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery>
    with SingleTickerProviderStateMixin {
  final _capture = GlobalKey();
  final _press = GlobalKey();
  final _menu = GlobalKey();
  final _scene = GlobalKey();
  final _scroll = ScrollController();
  final _pan = ScrollController();
  final _dock = glass.GlassTabBarMinimizeController();
  int _dockIndex = 0;
  late final TabController _tabs = TabController(length: 3, vsync: this);
  Brightness _brightness = Brightness.light;
  bool _toolbarProbe = false;
  bool _accentProbe = false;
  bool _probe = false;
  bool _profile = false;
  bool _switch = true;
  double _value = 50;
  int _actions = 0;
  final _errors = <String>[];
  final _timings = <ui.FrameTiming>[];
  final _renderPaths = <String, Map<String, int>>{};
  late final void Function(FlutterErrorDetails) _previousError =
      FlutterError.onError!;

  @override
  void initState() {
    super.initState();
    FlutterError.onError = (details) {
      _errors.add(details.exceptionAsString());
      _previousError(details);
    };
    WidgetsBinding.instance.addTimingsCallback(_timings.addAll);
    if (const bool.fromEnvironment('GLASS_QA_AUTOMATE')) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_automate()),
      );
    }
  }

  Future<void> _snapshot(String name) async {
    await Future<void>.delayed(const Duration(milliseconds: 450));
    final paths = <String, int>{};
    void inspect(Element element) {
      if (element is RenderObjectElement) {
        final name = element.renderObject.runtimeType.toString();
        if (name.contains('LiquidGlass') || name.contains('Lightweight')) {
          paths[name] = (paths[name] ?? 0) + 1;
        }
      }
      element.visitChildElements(inspect);
    }

    inspect(_capture.currentContext! as Element);
    _renderPaths[name] = paths;
    final boundary =
        _capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory(
      const String.fromEnvironment(
        'GLASS_QA_OUTPUT',
        defaultValue: '/tmp/navo-glass-gpu',
      ),
    );
    await dir.create(recursive: true);
    await File(
      '${dir.path}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
    if (Platform.isMacOS &&
        const bool.fromEnvironment('GLASS_QA_NATIVE_CAPTURE') &&
        (name.endsWith('-0') ||
            name.endsWith('-50') ||
            name.endsWith('-100') ||
            name.startsWith('background-') ||
            name.startsWith('accent-'))) {
      final result = await Process.run(_windowIdHelper!, ['$pid']);
      final windowId = result.stdout.toString().trim();
      if (windowId.isEmpty)
        throw StateError('Cannot find the QA process window');
      final capture = await Process.run('/usr/sbin/screencapture', [
        '-x',
        '-o',
        '-l',
        windowId,
        '${dir.path}/$name-window.png',
      ]);
      if (capture.exitCode != 0)
        throw StateError('Window capture failed: ${capture.stderr}');
    }
  }

  Offset _center(GlobalKey key) {
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(box.size.center(Offset.zero));
  }

  Future<void> _tap(GlobalKey key, {bool hold = false}) async {
    final center = _center(key);
    GestureBinding.instance.handlePointerEvent(
      PointerAddedEvent(pointer: 77, position: center),
    );
    GestureBinding.instance.handlePointerEvent(
      PointerDownEvent(pointer: 77, position: center),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    if (hold) await _snapshot('pressed');
    GestureBinding.instance.handlePointerEvent(
      PointerUpEvent(pointer: 77, position: center),
    );
    GestureBinding.instance.handlePointerEvent(
      PointerRemovedEvent(pointer: 77, position: center),
    );
  }

  Future<void> _automate() async {
    try {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (Platform.isMacOS) await windowManager.show(inactive: true);
      for (final brightness in Brightness.values.reversed) {
        setState(() => _brightness = brightness);
        for (final tint in [0, 25, 50, 75, 100]) {
          widget.theme.glassTint = tint;
          await _snapshot('${brightness.name}-$tint');
        }
      }
      setState(() => _brightness = Brightness.light);
      widget.theme.glassTint = 0;
      if (_pan.position.maxScrollExtent > 0) {
        _pan.jumpTo(
          MediaQuery.sizeOf(_scene.currentContext!).width.clamp(0, 420),
        );
      }
      await _snapshot('background-before');
      await _scroll.animateTo(
        180,
        duration: const Duration(milliseconds: 500),
        curve: Curves.linear,
      );
      await _snapshot('background-after');
      await _tap(_press, hold: true);
      await _snapshot('released');
      if (_pan.position.maxScrollExtent > 0)
        _pan.jumpTo(_pan.position.maxScrollExtent);
      await _tap(_menu);
      await _snapshot('menu-open');
      final nav = Navigator.of(_scene.currentContext!);
      if (nav.canPop()) nav.pop();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (Platform.isMacOS || Platform.isWindows || Platform.isLinux)
        await windowManager.setSize(const Size(1000, 740));
      await _snapshot('resized');
      setState(() => _profile = true);
      for (final brightness in Brightness.values.reversed) {
        setState(() => _brightness = brightness);
        for (final tint in [0, 50, 100]) {
          widget.theme.glassTint = tint;
          await _snapshot('profile-${brightness.name}-$tint');
        }
      }
      await Future<void>.delayed(const Duration(seconds: 1));
      setState(() {
        _profile = false;
        _toolbarProbe = true;
        _brightness = Brightness.light;
      });
      widget.theme.glassTint = 50;
      await _snapshot('media-toolbar-light-50');
      setState(() => _toolbarProbe = false);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final media = openMediaSendSheet(_scene.currentContext!, [
        MediaSendItem(
          path: _mediaFixturePath!,
          kind: ComposerLocalMediaKind.photo,
        ),
      ]);
      await _snapshot('media-send-light-50');
      Navigator.of(_scene.currentContext!).pop();
      await media;
      setState(() {
        _profile = false;
        _probe = true;
        _brightness = Brightness.light;
      });
      widget.theme.glassTint = 50;
      await _snapshot('probe-light-50');
      setState(() {
        _probe = false;
        _accentProbe = true;
      });
      for (final brightness in Brightness.values.reversed) {
        setState(() => _brightness = brightness);
        for (final accent in {
          'purple': const Color(0xFF9248D6),
          'gold': const Color(0xFFFFD400),
        }.entries) {
          widget.theme.brandColor = accent.value;
          await _snapshot('accent-${brightness.name}-${accent.key}');
        }
      }
      widget.theme.brandColor = const Color(0xFF007AFF);
      await Future<void>.delayed(const Duration(seconds: 1));
      final fullLensActive =
          (_renderPaths['light-50']?['RenderLiquidGlass'] ?? 0) > 0;
      if (ui.ImageFilter.isShaderFilterSupported && !fullLensActive) {
        _errors.add('Expected full lens render objects, found only fallback');
      }
      final report = {
        'fullLensActive': fullLensActive,
        'windowVisible': Platform.isMacOS
            ? await windowManager.isVisible()
            : null,
        'nativeWindowCapture': const bool.fromEnvironment(
          'GLASS_QA_NATIVE_CAPTURE',
        ),
        'errors': _errors,
        'shaderFilterSupported': ui.ImageFilter.isShaderFilterSupported,
        'renderPaths': _renderPaths,
        'idleScheduledFrame': SchedulerBinding.instance.hasScheduledFrame,
        'pressCallbacks': _actions,
        'frames': _timings.length,
        'maxRasterMs': _timings.isEmpty
            ? 0
            : _timings
                  .map((e) => e.rasterDuration.inMicroseconds / 1000)
                  .reduce((a, b) => a > b ? a : b),
        'note':
            'Native GPU scene; frame timings include first shader compilation and captures.',
      };
      final dir = const String.fromEnvironment(
        'GLASS_QA_OUTPUT',
        defaultValue: '/tmp/navo-glass-gpu',
      );
      await File(
        '$dir/report.json',
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
      print('GLASS_QA_RESULT ${jsonEncode(report)}');
      await _nativeTools?.delete(recursive: true);
      await _mediaFixture?.delete(recursive: true);
      exit(
        _errors.isEmpty &&
                _actions == 1 &&
                !SchedulerBinding.instance.hasScheduledFrame
            ? 0
            : 1,
      );
    } catch (error, stack) {
      print('GLASS_QA_FAILED $error\n$stack');
      exit(1);
    }
  }

  @override
  Widget build(BuildContext context) => ChangeNotifierProvider.value(
    value: widget.theme,
    child: AnimatedBuilder(
      animation: widget.theme,
      builder: (context, _) => RepaintBoundary(
        key: _capture,
        child: glass.LiquidGlassWidgets.wrap(
          theme: buildGlassThemeData(widget.theme.glassStyle),
          brightnessResolver: Theme.maybeBrightnessOf,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: _brightness,
              extensions: [
                (_brightness == Brightness.light
                        ? AppColors.light
                        : AppColors.dark)
                    .withAccent(AppTheme.brand),
              ],
            ),
            home: Builder(
              builder: (context) => Scaffold(
                key: _scene,
                appBar: AppBar(
                  title: Text(
                    'Liquid Glass • ${_brightness.name} • ${widget.theme.glassTint}',
                  ),
                  actions: [
                    IconButton(
                      onPressed: () => setState(
                        () => _brightness = _brightness == Brightness.light
                            ? Brightness.dark
                            : Brightness.light,
                      ),
                      icon: const Icon(Icons.brightness_6),
                    ),
                  ],
                ),
                body: _accentProbe
                    ? const _AccentProbe()
                    : _toolbarProbe
                    ? const _ReadabilityProbe()
                    : _probe
                    ? const _RefractionProbe()
                    : _profile
                    ? PeerProfileShell(
                        title: 'Profile header',
                        subtitle: 'Production profile shell',
                        photo: null,
                        actions: const [],
                        onAction: (_) {},
                        infoRows: const [],
                        tabs: const [],
                        tabBuilder: (_, _) => const SizedBox.shrink(),
                        backdropSolidColor: const Color(0xFF1D1D1D),
                        onBack: () {},
                        onAppBarAction: () {},
                        appBarActionIcon: HeroAppIcons.gear,
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) => SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          controller: _pan,
                          child: SizedBox(
                            width: 1100,
                            height: constraints.maxHeight,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: MediaQuery.sizeOf(
                                    context,
                                  ).width.clamp(300, 420),
                                  child: SingleChildScrollView(
                                    child: Column(
                                      children: [
                                        GlassAppearanceControl(
                                          theme: widget.theme,
                                        ),
                                        SettingsCard(
                                          children: [
                                            SettingsSwitchRow(
                                              title: 'Production settings row',
                                              value: _switch,
                                              onChanged: (value) => setState(
                                                () => _switch = value,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceEvenly,
                                          children: [
                                            ChatJumpToBottomButton(
                                              onTap: () {},
                                            ),
                                            ChatJumpToMentionButton(
                                              onTap: () {},
                                            ),
                                          ],
                                        ),
                                        ProfileActionsBar(
                                          actions: const [
                                            ProfileActionSpec(
                                              kind: ProfileActionKind.message,
                                              labelKey: 'Message',
                                              icon: HeroAppIcons.comment,
                                            ),
                                            ProfileActionSpec(
                                              kind: ProfileActionKind.call,
                                              labelKey: 'Call',
                                              icon: HeroAppIcons.phone,
                                            ),
                                          ],
                                          onAction: (_) {},
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Stack(
                                    children: [
                                      Positioned.fill(
                                        child: SingleChildScrollView(
                                          controller: _scroll,
                                          child: Image.asset(
                                            'assets/appearance/glass_landscape.png',
                                            height: 1100,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              children: [
                                                NavoGlassControlGroup(
                                                  children: [
                                                    NavoGlassIconButton(
                                                      icon: const Icon(
                                                        Icons.ios_share,
                                                      ),
                                                      onPressed: () {},
                                                    ),
                                                    NavoGlassIconButton(
                                                      icon: const Icon(
                                                        Icons.more_horiz,
                                                      ),
                                                      onPressed: () {},
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: NavoGlassSearchBar(
                                                    placeholder: 'Search',
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                GlassPopupMenu<int>(
                                                  key: _menu,
                                                  trigger: const Icon(
                                                    Icons.more_vert,
                                                  ),
                                                  items: const [
                                                    NavoMenuItem(
                                                      title: 'Share',
                                                      value: 1,
                                                      icon: Icon(
                                                        Icons.ios_share,
                                                      ),
                                                    ),
                                                    NavoMenuItem(
                                                      title: 'Copy link',
                                                      value: 2,
                                                      icon: Icon(Icons.link),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 24),
                                            NavoGlassTextField(
                                              placeholder: 'Message or search',
                                            ),
                                            const SizedBox(height: 16),
                                            NavoGlassTabBar(
                                              controller: _tabs,
                                              tabs: const [
                                                NavoGlassTab(label: 'Chats'),
                                                NavoGlassTab(label: 'Media'),
                                                NavoGlassTab(label: 'Files'),
                                              ],
                                            ),
                                            const SizedBox(height: 16),
                                            Row(
                                              children: [
                                                NavoGlassButton(
                                                  key: _press,
                                                  label: 'Action',
                                                  onPressed: () => setState(
                                                    () => _actions++,
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                NavoGlassButton(
                                                  label: 'Continue',
                                                  prominent: true,
                                                  onPressed: () =>
                                                      showNavoGlassDialog<void>(
                                                        context: context,
                                                        builder: (context) =>
                                                            NavoGlassDialog(
                                                              title: const Text(
                                                                'Shared dialog',
                                                              ),
                                                              content: const Text(
                                                                'One shell, shared material.',
                                                              ),
                                                              actions: [
                                                                NavoGlassButton(
                                                                  label:
                                                                      'Close',
                                                                  onPressed: () =>
                                                                      Navigator.pop(
                                                                        context,
                                                                      ),
                                                                ),
                                                              ],
                                                            ),
                                                      ),
                                                ),
                                                const SizedBox(width: 12),
                                                NavoGlassSwitch(
                                                  value: _switch,
                                                  onChanged: (value) =>
                                                      setState(
                                                        () => _switch = value,
                                                      ),
                                                ),
                                              ],
                                            ),
                                            NavoGlassSlider(
                                              value: _value,
                                              max: 100,
                                              onChanged: (value) => setState(
                                                () => _value = value,
                                              ),
                                            ),
                                            glassPanel(
                                              context,
                                              semantic: GlassSemantic.overlay,
                                              padding: const EdgeInsets.all(12),
                                              child: const Text(
                                                'Production composer suggestion panel',
                                              ),
                                            ),
                                            const Spacer(),
                                            NavoGlassBottomBar(
                                              tabs: const [
                                                glass.GlassTab(
                                                  icon: Icon(
                                                    Icons.chat_bubble_outline,
                                                  ),
                                                  label: 'Chats',
                                                ),
                                                glass.GlassTab(
                                                  icon: Icon(
                                                    Icons.people_outline,
                                                  ),
                                                  label: 'Contacts',
                                                ),
                                                glass.GlassTab(
                                                  icon: Icon(Icons.sync),
                                                  label: 'Updates',
                                                ),
                                              ],
                                              selectedIndex: _dockIndex,
                                              onSelected: (i) => setState(
                                                () => _dockIndex = i,
                                              ),
                                              minimizeController: _dock,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    FlutterError.onError = _previousError;
    WidgetsBinding.instance.removeTimingsCallback(_timings.addAll);
    _scroll.dispose();
    _pan.dispose();
    _tabs.dispose();
    widget.theme.dispose();
    super.dispose();
  }
}

// Optical A/B: identical backdrop, frost, tint, blur and content. Only the
// right-hand control's lens geometry/rim is disabled. Capture the OS window.
class _RefractionProbe extends StatelessWidget {
  const _RefractionProbe();
  @override
  Widget build(BuildContext context) {
    final settings = glassSettingsFor(
      context,
      blur: GlassBlur.regular,
      factor: 1,
      enableBlur: true,
      semantic: GlassSemantic.control,
    );
    return Row(
      children: [
        for (final lens in [true, false])
          Expanded(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    lens
                        ? 'Production Navo lens'
                        : 'Same frost and blur, lens disabled',
                  ),
                ),
                Expanded(
                  child: CustomPaint(
                    painter: const _ProbeGrid(),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: lens
                            ? const NavoGlassSearchBar(placeholder: 'Search')
                            : glass.GlassSearchBar(
                                placeholder: 'Search',
                                useOwnLayer: true,
                                quality: glass.GlassQuality.premium,
                                settings: settings.copyWith(
                                  refractiveIndex: 1,
                                  lensModel: glass.GlassLensModel.paraxial,
                                  rimShade: 0,
                                  rimLight: 0,
                                  edgeAbsorption: 0,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _ProbeGrid extends CustomPainter {
  const _ProbeGrid();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFF5F3ED),
    );
    final p = Paint();
    for (double x = 0; x < size.width; x += 20) {
      p.color = const Color(0xFF416D91);
      canvas.drawRect(Rect.fromLTWH(x, 0, 8, size.height), p);
    }
    p.color = const Color(0xFFCE8D4B);
    for (double y = 0; y < size.height; y += 40) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 4), p);
    }
  }

  @override
  bool shouldRepaint(_ProbeGrid oldDelegate) => false;
}

class _ReadabilityProbe extends StatelessWidget {
  const _ReadabilityProbe();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final background in [Colors.black, Colors.white])
        Expanded(
          child: ColoredBox(
            color: background,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Align(
                alignment: Alignment.topRight,
                child: NavoMediaToolbar(
                  children: [
                    for (final icon in [
                      Icons.download_outlined,
                      Icons.copy,
                      Icons.forward_outlined,
                      Icons.push_pin_outlined,
                      Icons.fullscreen,
                      Icons.close,
                    ])
                      NavoGlassIconButton.media(
                        icon: IconTheme(
                          data: const IconThemeData(
                            color: Colors.black,
                            size: 28,
                          ),
                          child: Icon(icon, color: Colors.black),
                        ),
                        tooltip: 'Media action',
                        onPressed: () {},
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class _AccentProbe extends StatelessWidget {
  const _AccentProbe();
  @override
  Widget build(BuildContext context) => Center(
    child: SizedBox(
      width: 500,
      child: SettingsCard(
        children: [
          SettingsSwitchRow(
            title: 'Theme switch',
            value: true,
            onChanged: (_) {},
          ),
          const ListTile(
            title: Text('Disabled / off'),
            trailing: NavoGlassSwitch(value: false, onChanged: null),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  'Link / selected text',
                  style: TextStyle(color: context.colors.linkBlue),
                ),
                NavoGlassSlider(value: .6, onChanged: (_) {}),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    NavoChoiceChip(
                      label: 'Selected',
                      selected: true,
                      onSelected: (_) {},
                    ),
                    NavoGlassButton(
                      prominent: true,
                      onPressed: () {},
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
