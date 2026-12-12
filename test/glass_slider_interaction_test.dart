import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/settings/glass_appearance_control.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget sliderHost(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
}) => MaterialApp(
  theme: ThemeData(extensions: [AppColors.light]),
  home: Directionality(
    textDirection: direction,
    child: Scaffold(
      body: Center(child: SizedBox(width: 330, child: child)),
    ),
  ),
);

void main() {
  testWidgets('upstream slider drag reports start, change and end', (
    tester,
  ) async {
    var value = .2;
    final events = <String>[];
    double? ended;
    await tester.pumpWidget(
      sliderHost(
        StatefulBuilder(
          builder: (context, setState) => NavoGlassSlider(
            value: value,
            onChangeStart: (_) => events.add('start'),
            onChanged: (next) {
              events.add('change');
              setState(() => value = next);
            },
            onChangeEnd: (next) {
              events.add('end');
              ended = next;
            },
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(glass.GlassSlider)),
    );
    await gesture.moveBy(const Offset(70, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(events.first, 'start');
    expect(events, contains('change'));
    expect(events.last, 'end');
    expect(value, greaterThan(.5));
    expect(ended, value);
    expect(tester.takeException(), isNull);
  });

  testWidgets('upstream RTL drag and disabled adapter preserve input rules', (
    tester,
  ) async {
    double? value;
    await tester.pumpWidget(
      sliderHost(
        NavoGlassSlider(value: .5, onChanged: (next) => value = next),
        direction: TextDirection.rtl,
      ),
    );
    await tester.drag(find.byType(glass.GlassSlider), const Offset(-140, 0));
    await tester.pumpAndSettle();
    expect(value, greaterThan(.5));
    final saved = value;
    var cancelled = false;
    await tester.pumpWidget(
      sliderHost(
        NavoGlassSlider(
          value: .5,
          onChanged: null,
          onChangeCancel: () => cancelled = true,
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(glass.GlassSlider)),
    );
    await gesture.moveBy(const Offset(100, 0));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(value, saved);
    expect(cancelled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'appearance drag previews locally, commits once, cancellation restores saved value',
    (tester) async {
      SharedPreferences.setMockInitialValues({'glassTint.v1': 50});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      var notifications = 0;
      theme.addListener(() => notifications++);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: sliderHost(GlassAppearanceControl(theme: theme)),
        ),
      );
      await tester.pumpAndSettle();
      final slider = find.byType(NavoGlassSlider);
      Color previewFill() {
        final box = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: find.byType(NavoSearchSurface),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        return (box.decoration as BoxDecoration).color!;
      }

      final initialFill = previewFill();
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(70, 0));
      await tester.pump();
      expect(theme.glassTint, 50);
      expect(notifications, 0);
      expect(tester.widget<NavoGlassSlider>(slider).value, greaterThan(50));
      expect(previewFill(), isNot(initialFill));
      final committedFill = previewFill();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(notifications, 1);
      expect(prefs.getInt('glassTint.v1'), theme.glassTint);
      expect(previewFill(), committedFill);
      final saved = theme.glassTint;
      final cancel = await tester.startGesture(tester.getCenter(slider));
      await cancel.moveBy(const Offset(-70, 0));
      await tester.pump();
      expect(previewFill(), isNot(committedFill));
      await cancel.cancel();
      await tester.pumpAndSettle();
      expect(theme.glassTint, saved);
      expect(tester.widget<NavoGlassSlider>(slider).value, saved.toDouble());
      expect(notifications, 1);
      expect(previewFill(), committedFill);
      await tester.pumpWidget(const SizedBox.shrink());
      theme.dispose();
    },
  );
}
