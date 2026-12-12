import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/auth/country_picker.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('shared +7 Kazakhstan prefixes resolve to Kazakhstan while typing', () {
    expect(Country.match('77')?.iso, 'KZ');
    expect(Country.match('7701')?.iso, 'KZ');
    expect(Country.match('76')?.iso, 'KZ');
  });

  test('shared +7 Russian prefixes remain Russia', () {
    expect(Country.match('7912')?.iso, 'RU');
    expect(Country.match('7495')?.iso, 'RU');
  });

  testWidgets('selecting a country closes only the picker and returns it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(home: _CountryPickerHost()),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-country-picker')));
    await tester.pumpAndSettle();
    expect(find.byType(CountryPickerView), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('country-AF')));
    await tester.pumpAndSettle();

    expect(find.byType(CountryPickerView), findsNothing);
    expect(find.byKey(const ValueKey('country-result')), findsOneWidget);
    expect(find.text('AF +93'), findsOneWidget);
  });

  testWidgets('country picker uses a centered header without cancel', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues(const {});
    final theme = ThemeController(await SharedPreferences.getInstance());

    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeController>.value(
        value: theme,
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(900, 700),
              padding: EdgeInsets.only(top: 28),
            ),
            child: _CountryPickerHost(),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-country-picker')));
    await tester.pumpAndSettle();

    final header = find.byKey(const ValueKey('country-picker-header'));
    final cancel = find.byKey(const ValueKey('country-picker-cancel'));
    final title = find.byKey(const ValueKey('country-picker-title'));
    expect(header, findsOneWidget);
    expect(cancel, findsNothing);
    expect(title, findsOneWidget);
    expect(
      tester.getCenter(title).dx,
      closeTo(tester.getCenter(header).dx, 0.5),
    );
    expect(tester.takeException(), isNull);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(CountryPickerView), findsNothing);
  });
}

class _CountryPickerHost extends StatefulWidget {
  @override
  State<_CountryPickerHost> createState() => _CountryPickerHostState();
}

class _CountryPickerHostState extends State<_CountryPickerHost> {
  Country? _selected;

  Future<void> _openPicker() async {
    final selected = await Navigator.of(context).push<Country>(
      MaterialPageRoute<Country>(builder: (_) => const CountryPickerView()),
    );
    if (!mounted || selected == null) return;
    setState(() => _selected = selected);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          TextButton(
            key: const ValueKey('open-country-picker'),
            onPressed: _openPicker,
            child: const Text('Open'),
          ),
          if (_selected case final selected?)
            Text(
              '${selected.iso} +${selected.dial}',
              key: const ValueKey('country-result'),
            ),
        ],
      ),
    );
  }
}
