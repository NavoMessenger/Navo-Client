import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/media/media_models.dart';
import 'package:Kelivo/core/services/model_spec/model_availability.dart';
import 'package:Kelivo/features/model/widgets/model_select_sheet.dart';
import 'package:Kelivo/features/provider/pages/providers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Settings extends ChangeNotifier implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  ({String providerKey, String modelId})? creationModel(
    CreationModelSlot slot,
  ) => (providerKey: 'openai', modelId: 'gpt-image-2');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Routes extends NavigatorObserver {
  late Route<dynamic> last;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    last = route;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final chat = ProviderConfig(
    id: 'openai',
    name: 'OpenAI',
    enabled: true,
    baseUrl: 'https://api.openai.com/v1',
    apiKey: 'fixture',
    models: const ['gpt-4o-mini'],
  );
  test('only configured enabled models of the requested kind count', () {
    final s = _Settings();
    addTearDown(s.dispose);
    s.providerConfigs[chat.id] = chat.copyWith(apiKey: '');
    expect(hasSelectableModel(s), isFalse);
    s.providerConfigs[chat.id] = chat;
    expect(hasSelectableModel(s), isTrue);
    expect(canUseChatModel(s, chat.id, 'removed'), isFalse);
    expect(canUseChatModel(s, chat.id, 'gpt-4o-mini'), isTrue);
    expect(hasSelectableModel(s, slot: CreationModelSlot.image), isFalse);
    s.providerConfigs[chat.id] = chat.copyWith(
      disabledModels: const {'gpt-4o-mini'},
    );
    expect(canUseChatModel(s, chat.id, 'gpt-4o-mini'), isFalse);
    expect(hasSelectableModel(s), isFalse);
    final image = chat.copyWith(models: const ['gpt-image-2']);
    s.providerConfigs[chat.id] = image;
    expect(hasSelectableModel(s, slot: CreationModelSlot.image), isTrue);
    expect(resolveDefaultImageModel(s), isNotNull);
    s.providerConfigs[chat.id] = image.copyWith(apiKey: '');
    expect(resolveDefaultImageModel(s), isNull);
    expect(hasSelectableModel(s, slot: CreationModelSlot.image), isFalse);
  });
  for (final slot in [null, CreationModelSlot.image]) {
    testWidgets(
      'missing $slot opens provider configuration directly and allows cancellation',
      (t) async {
        final settings = _Settings();
        addTearDown(settings.dispose);
        settings.providerConfigs[chat.id] = slot == null
            ? chat.copyWith(apiKey: '')
            : chat;
        final observer = _Routes();
        var cancelled = false;
        await t.pumpWidget(
          ChangeNotifierProvider<SettingsProvider>.value(
            value: settings,
            child: MaterialApp(
              navigatorObservers: [observer],
              home: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    final result = await showModelSelector(
                      context,
                      creationSlot: slot,
                    );
                    cancelled = result == null;
                  },
                  child: const Text('pick'),
                ),
              ),
            ),
          ),
        );
        await t.tap(find.text('pick'));
        final route = observer.last as MaterialPageRoute;
        expect(
          route.builder(t.element(find.text('pick'))),
          isA<ProvidersPage>(),
        );
        route.navigator!.pop();
        await t.pumpAndSettle();
        expect(cancelled, isTrue);
        expect(find.text('pick'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }
}
