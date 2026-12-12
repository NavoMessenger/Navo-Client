import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/components/desktop.dart';

void main() {
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets(
      'fullscreen media covers shell margins and retains safe insets: $size',
      (tester) async {
        tester.view.physicalSize = size;
        final insets = size.width > size.height
            ? const EdgeInsets.symmetric(horizontal: 44)
            : EdgeInsets.zero;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final inner = GlobalKey<NavigatorState>();
        final root = GlobalKey<NavigatorState>();
        const surface = ValueKey('media-surface');
        late EdgeInsets playerInsets;
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: root,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(padding: insets, viewPadding: insets),
              child: ColoredBox(color: Colors.pink, child: child!),
            ),
            home: AppSafeContentViewport(
              child: Navigator(
                key: inner,
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (context) => Scaffold(
                    body: Center(
                      child: TextButton(
                        onPressed: () => showFullscreenMediaPage<void>(
                          context: context,
                          builder: (context) {
                            playerInsets = MediaQuery.paddingOf(context);
                            return const Scaffold(
                              key: surface,
                              backgroundColor: Colors.black,
                              body: Center(child: Text('Media')),
                            );
                          },
                        ),
                        child: const Text('Open media'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open media'));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.byKey(surface)),
          Rect.fromLTWH(0, 0, size.width, size.height),
        );
        expect(playerInsets.left, insets.left);
        expect(playerInsets.right, insets.right);
        expect(root.currentState!.canPop(), isTrue);
        expect(inner.currentState!.canPop(), isFalse);
        root.currentState!.pop();
        await tester.pumpAndSettle();
        expect(find.text('Open media'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
