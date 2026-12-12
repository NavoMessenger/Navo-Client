import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/components/overlay_frame.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  testWidgets('compact media preview constrains its outer glass frame', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdaptiveMediaRoute<void>(
                context: context,
                compactDialog: true,
                maxWidth: 360,
                maxHeightFraction: .58,
                builder: (_) => const SizedBox(height: 300),
              ),
              child: const Text('Open preview'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open preview'));
    await tester.pumpAndSettle();
    final frame = tester.getSize(find.byType(OverlayFrame));
    expect(frame.width, lessThanOrEqualTo(360));
    expect(frame.height, lessThanOrEqualTo(800 * .58));
  });
}
