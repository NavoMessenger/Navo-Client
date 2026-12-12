import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/compact_dock_icon.dart';
import 'package:navo/components/ui_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final scale in [1.0, 1.4]) {
    for (final count in [0, 1, 99, 999, 99999]) {
      testWidgets('compact badge stays inside circular mask: $count / $scale', (tester) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Center(child: SizedBox.square(
                dimension: 50,
                child: ClipOval(child: Center(child: CompactDockIcon(
                  icon: Icons.chat, unread: count))),
              )),
            ),
          ),
        ));
        expect(tester.takeException(), isNull);
        if (count == 0) {
          expect(find.byType(UnreadBadge), findsNothing);
        } else {
          final circle = tester.getRect(find.byType(ClipOval));
          final badge = tester.getRect(find.byType(UnreadBadge));
          for (final corner in [badge.topLeft, badge.topRight, badge.bottomLeft, badge.bottomRight]) {
            expect((corner - circle.center).distance, lessThanOrEqualTo(25));
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
        theme.dispose();
      });
    }
  }
}
