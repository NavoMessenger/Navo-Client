import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/desktop_aux/desktop_media_layout.dart';

void main() {
  testWidgets(
    'media stays above thumbnails across paging and window resizing',
    (tester) async {
      final pages = PageController();
      addTearDown(pages.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const strip = Key('strip');
      const controls = Key('controls');
      await tester.binding.setSurfaceSize(const Size(1040, 728));
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: DesktopMediaLayout(
            thumbnails: ListView.builder(
              key: strip,
              scrollDirection: Axis.horizontal,
              itemCount: 8,
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => pages.jumpToPage(i),
                child: SizedBox(width: 58, child: Text('item $i')),
              ),
            ),
            children: [
              PageView.builder(
                controller: pages,
                itemCount: 8,
                itemBuilder: (_, i) => FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(key: ValueKey(i), width: 600, height: 1200),
                ),
              ),
              const Positioned(
                bottom: 20,
                left: 20,
                child: SizedBox.square(key: controls, dimension: 40),
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text('item 7'));
      await tester.pumpAndSettle();
      for (final size in [
        const Size(1040, 728),
        const Size(520, 300),
        const Size(1920, 1080),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(pages.page, 7);
        final top = tester.getTopLeft(find.byKey(strip)).dy;
        expect(tester.getBottomLeft(find.byType(PageView)).dy, top - 8);
        expect(
          tester.getBottomLeft(find.byKey(const ValueKey(7))).dy,
          lessThanOrEqualTo(top - 8),
        );
        expect(tester.getBottomLeft(find.byKey(controls)).dy, top - 28);
        expect(tester.getBottomLeft(find.byKey(strip)).dy, size.height - 12);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('single media retains the entire window', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: DesktopMediaLayout(
          children: [SizedBox.expand(key: Key('media'))],
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const Key('media'))),
      tester.getSize(find.byType(DesktopMediaLayout)),
    );
  });
}
