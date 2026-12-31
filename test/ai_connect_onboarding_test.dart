import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/ai/client/connect_model.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/search_field.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/navo_component_theme.dart';

class _Settings extends Fake implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  bool get hasOnlyNvidiaPlaceholder => true;
  @override
  bool get hasCustomNvidia => false;
  @override
  Future<void> saveInitialModel(ProviderConfig config) async {
    fail('No model should be saved before the user submits valid credentials');
  }
}

void main() {
  for (final locale in ['zh_CN', 'en', 'fr', 'de', 'ja', 'ko', 'es', 'zh_TW']) {
    testWidgets('API precedes sign-in on a small screen, $locale', (t) async {
      final initial = Intl.defaultLocale;
      Intl.defaultLocale = locale;
      addTearDown(() => Intl.defaultLocale = initial);
      t.view.physicalSize = const Size(320, 620);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final settings = _Settings();
      final palette = AppColors.dark;
      await t.pumpWidget(
        MaterialApp(
          theme: navoComponentTheme(
            ThemeData(
              brightness: Brightness.dark,
              colorScheme: navoColorScheme(palette, Brightness.dark),
              extensions: [palette],
              scaffoldBackgroundColor: palette.background,
            ),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.45)),
            child: child!,
          ),
          home: Scaffold(
            body: ConnectModel(
              settings: settings,
              openProviders: () {},
              openBudget: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Finder byId(String id) => find.byKey(ValueKey(id));
      Future<void> tap(Finder finder) async {
        await t.ensureVisible(finder);
        await t.pumpAndSettle();
        await t.tap(finder);
        await t.pumpAndSettle();
      }

      final key = byId('ai-key');
      final submit = byId('ai-connect-start');
      final login = byId('ai-connect-account');
      await t.ensureVisible(submit);
      await t.pumpAndSettle();
      expect(t.getTopLeft(submit).dy, lessThan(t.getTopLeft(login).dy));
      expect(find.text(AppStrings.t('aiClientAccountLimits')), findsOneWidget);
      expect(
        AppStrings.t('aiClientAccountLimits'),
        isNot('aiClientAccountLimits'),
      );
      expect(t.widget<TextField>(key).obscureText, isTrue);
      await tap(submit);
      expect(t.widget<TextField>(key).focusNode!.hasFocus, isTrue);
      expect(find.text(AppStrings.t('aiClientMissingKey')), findsOneWidget);
      await t.enterText(key, 'local-fixture');
      await t.testTextInput.receiveAction(TextInputAction.next);
      await t.pumpAndSettle();
      final model = byId('ai-model');
      expect(t.widget<TextField>(model).focusNode!.hasFocus, isTrue);
      await t.enterText(model, '');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(t.widget<TextField>(model).focusNode!.hasFocus, isTrue);
      expect(find.text(AppStrings.t('aiClientMissingModel')), findsOneWidget);
      await t.enterText(model, 'my-model');
      await t.pumpAndSettle();
      expect(find.text(AppStrings.t('aiClientMissingModel')), findsNothing);
      await tap(find.byIcon(HeroAppIcons.eye.data));
      expect(t.widget<TextField>(key).obscureText, isFalse);
      await tap(byId('ai-provider'));
      await t.enterText(
        find.descendant(
          of: find.byType(NavoSearchField),
          matching: find.byType(TextField),
        ),
        'nViDiA',
      );
      t.view.viewInsets = const FakeViewPadding(bottom: 260);
      await t.pumpAndSettle();
      expect(byId('ai-option-NVIDIA'), findsOneWidget);
      expect(byId('ai-option-OpenAI'), findsNothing);
      t.view.resetViewInsets();
      Navigator.of(t.element(byId('ai-option-NVIDIA'))).pop();
      await t.pumpAndSettle();
      expect(t.widget<TextField>(key).obscureText, isTrue);
      expect(t.widget<TextField>(key).controller!.text, 'local-fixture');
      await tap(byId('ai-provider'));
      await tap(byId('ai-option-NVIDIA'));
      expect(t.widget<TextField>(key).controller!.text, isEmpty);
      expect(
        t.widget<TextField>(byId('ai-model')).controller!.text,
        ProviderConfig.nvidiaModel,
      );
      expect(t.takeException(), isNull);
    });
  }
}
