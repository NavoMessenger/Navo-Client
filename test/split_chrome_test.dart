import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/chats/chat_list_view.dart';
import 'package:navo/components/desktop.dart';

void main() {
  test('window class and split follow usable width', () {
    for (final width in [320.0, 390.0]) {
      final layout = AppChromeLayout(width);
      expect(layout.windowClass, WindowClass.compact);
      expect(layout.split, isFalse);
    }
    for (final width in [600.0, 839.0]) {
      final layout = AppChromeLayout(width);
      expect(layout.windowClass, WindowClass.medium);
      expect(layout.split, isFalse);
    }
    for (final width in [840.0, 1024.0, 1280.0]) {
      final layout = AppChromeLayout(width);
      expect(layout.windowClass, WindowClass.expanded);
      expect(layout.split, isTrue);
    }
    expect(
      const AppChromeLayout(
        840,
        safeInsets: EdgeInsets.only(left: 24, right: 24),
      ).split,
      isFalse,
    );
    expect(const AppChromeLayout(840, textScale: 2).split, isFalse);
    expect(
      const AppChromeLayout(
        900,
        safeInsets: EdgeInsets.only(left: 48, right: 8),
      ).split,
      isTrue,
    );
  });

  test('vertical hinge requires enough room on each side', () {
    const hinge = DisplayFeature(
      bounds: Rect.fromLTWH(320, 0, 20, 900),
      type: DisplayFeatureType.hinge,
      state: DisplayFeatureState.unknown,
    );
    const layout = AppChromeLayout(900, displayFeatures: [hinge]);
    expect(layout.split, isTrue);
    expect(layout.leftPaneWidth, 320);
    expect(layout.rightPaneWidth, 560);
    const narrowRight = AppChromeLayout(800, displayFeatures: [hinge]);
    expect(narrowRight.split, isFalse);
    const horizontal = DisplayFeature(
      bounds: Rect.fromLTWH(0, 430, 900, 20),
      type: DisplayFeatureType.hinge,
      state: DisplayFeatureState.unknown,
    );
    expect(
      const AppChromeLayout(900, displayFeatures: [horizontal]).split,
      isFalse,
    );
  });

  test('list position and folder remain scoped to the account', () {
    final controller = ChatListController();
    addTearDown(controller.dispose);
    controller.rememberListPosition(0, 7, 614);
    controller.rememberListPosition(1, null, 32);
    expect(controller.folderFor(0), 7);
    expect(controller.scrollFor(0, 7), 614);
    expect(controller.folderFor(1), isNull);
    expect(controller.scrollFor(1, null), 32);
    expect(controller.scrollFor(0, null), 0);
  });

  testWidgets('host chrome follows window width', (tester) async {
    for (final size in [
      const Size(430, 932),
      const Size(932, 430),
      const Size(700, 900),
      const Size(1366, 1024),
    ]) {
      late bool split;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size),
          child: Builder(
            builder: (context) {
              split = isSplitChrome(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(split, size.width >= 840);
    }
  });

  testWidgets('a nested surface uses its own available width', (tester) async {
    late bool outerSplit;
    late bool innerSplit;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(1024, 800)),
        child: Builder(
          builder: (context) {
            outerSplit = isSplitChrome(context);
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(size: const Size(600, 800)),
              child: Builder(
                builder: (context) {
                  innerSplit = isSplitChrome(context);
                  return const SizedBox.shrink();
                },
              ),
            );
          },
        ),
      ),
    );
    expect(outerSplit, isTrue);
    expect(innerSplit, isFalse);
  });

  testWidgets('pane metrics stay local while navigation stays split', (
    tester,
  ) async {
    late bool split;
    late double localWidth;
    await tester.pumpWidget(
      AppChromeLayoutScope(
        split: true,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(480, 720)),
          child: Builder(
            builder: (context) {
              split = isSplitChrome(context);
              localWidth = MediaQuery.sizeOf(context).width;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(split, isTrue);
    expect(localWidth, 480);
  });

  testWidgets('routed content uses the horizontal safe viewport', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const safe = EdgeInsets.only(left: 24, right: 96);
    const hinge = DisplayFeature(
      bounds: Rect.fromLTWH(420, 0, 20, 800),
      type: DisplayFeatureType.hinge,
      state: DisplayFeatureState.unknown,
    );
    late MediaQueryData inner;
    late Size rendered;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(900, 800),
            padding: safe,
            viewPadding: safe,
            displayFeatures: [hinge],
          ),
          child: AppSafeContentViewport(
            child: Builder(
              builder: (context) {
                inner = MediaQuery.of(context);
                return LayoutBuilder(
                  builder: (context, constraints) {
                    rendered = constraints.biggest;
                    return const SizedBox.expand();
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(rendered.width, 780);
    expect(inner.size.width, 780);
    expect(inner.padding.left, 0);
    expect(inner.padding.right, 0);
    expect(inner.viewPadding.right, 0);
    expect(inner.displayFeatures.single.bounds.left, 396);
  });

  testWidgets('safe inset changes keep the routed detail mounted', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey<NavigatorState>();
    var created = 0;
    var disposed = 0;
    Widget app(double rightInset) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(900, 800),
          padding: EdgeInsets.only(right: rightInset),
        ),
        child: AppSafeContentViewport(
          child: Navigator(
            key: key,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => const Text('root'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(96));
    final navigator = key.currentState!;
    unawaited(
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => _LifecycleProbe(
            onCreate: () => created++,
            onDispose: () => disposed++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(0));
    await tester.pumpWidget(app(96));
    expect(key.currentState, same(navigator));
    expect(find.text('video'), findsOneWidget);
    expect(created, 1);
    expect(disposed, 0);
  });

  for (final initialWidth in [430.0, 900.0]) {
    testWidgets('resize keeps navigation state (initialWidth=$initialWidth)', (
      tester,
    ) async {
      final key = GlobalKey<NavigatorState>();
      var created = 0;
      var disposed = 0;
      Widget host(Size size) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size),
          child: Builder(
            builder: (context) {
              final split = AppChromeLayout(
                MediaQuery.sizeOf(context).width,
              ).split;
              final navigator = Navigator(
                key: key,
                onGenerateRoute: (_) =>
                    MaterialPageRoute<void>(builder: (_) => const Text('chat')),
              );
              return split
                  ? Row(
                      children: [
                        const SizedBox(width: 100),
                        Expanded(child: navigator),
                      ],
                    )
                  : navigator;
            },
          ),
        ),
      );
      await tester.pumpWidget(host(Size(initialWidth, 932)));
      unawaited(
        key.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => _LifecycleProbe(
              onCreate: () => created++,
              onDispose: () => disposed++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = key.currentState;
      await tester.pumpWidget(host(const Size(932, 430)));
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(const Size(430, 932)));
      await tester.pumpAndSettle();
      expect(key.currentState, same(state));
      expect(find.text('video'), findsOneWidget);
      expect(created, 1);
      expect(disposed, 0);
      key.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('chat'), findsOneWidget);
    });
  }

  testWidgets('a shell route retains its detail while resizing', (
    tester,
  ) async {
    var created = 0;
    var disposed = 0;
    final router = GoRouter(
      routes: [
        ShellRoute(
          builder: (context, state, child) {
            final split = AppChromeLayout.fromMediaQuery(
              MediaQuery.of(context),
            ).split;
            if (!split) return child;
            return Row(
              children: [
                const SizedBox(width: 280, child: Text('Chats')),
                Expanded(child: child),
              ],
            );
          },
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => TextButton(
                onPressed: () => context.go('/chat'),
                child: const Text('Open chat'),
              ),
              routes: [
                GoRoute(
                  path: 'chat',
                  builder: (_, _) => _LifecycleProbe(
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    Widget app(Size size) => MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(size: size),
        child: child!,
      ),
    );
    await tester.pumpWidget(app(const Size(390, 800)));
    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    expect(find.text('video'), findsOneWidget);
    await tester.showKeyboard(find.byKey(const ValueKey('draft')));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'hello',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      ),
    );
    await tester.pump();
    final editor = tester.state<EditableTextState>(find.byType(EditableText));
    await tester.pumpWidget(app(const Size(1024, 800)));
    await tester.pumpAndSettle();
    expect(find.text('Chats'), findsOneWidget);
    expect(find.text('video'), findsOneWidget);
    expect(
      tester.state<EditableTextState>(find.byType(EditableText)),
      same(editor),
    );
    expect(
      editor.widget.controller.value.composing,
      const TextRange(start: 0, end: 5),
    );
    await tester.pumpWidget(app(const Size(390, 800)));
    await tester.pumpAndSettle();
    expect(find.text('video'), findsOneWidget);
    expect(editor.widget.controller.text, 'hello');
    expect(created, 1);
    expect(disposed, 0);
    expect(router.canPop(), isTrue);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Open chat'), findsOneWidget);
  });
}

class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({required this.onCreate, required this.onDispose});
  final VoidCallback onCreate;
  final VoidCallback onDispose;
  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  final _draft = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  void dispose() {
    widget.onDispose();
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    child: Column(
      children: [
        const Text('video'),
        TextField(key: const ValueKey('draft'), controller: _draft),
      ],
    ),
  );
}
