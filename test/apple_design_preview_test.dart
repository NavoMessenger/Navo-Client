import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_drag_feedback.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Opt-in software-rendered baselines. Supply a pinned Roboto-Regular.ttf path;
/// these verify geometry/readability, not real GPU refraction or frame times.
const fontPath = String.fromEnvironment('NAVO_VISUAL_FONT');
void main() {
  setUpAll(() async {
    if (fontPath.isEmpty) return;
    final loader = FontLoader('DesignPreview');
    loader.addFont(
      Future.value(ByteData.sublistView(await File(fontPath).readAsBytes())),
    );
    await loader.load();
    final icons = FontLoader('MaterialIcons');
    icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
    // NavoDropFeedback uses NavoGlyph.download from the outline icon font.
    // Flutter's test renderer doesn't load packaged fonts automatically.
    final outline = FontLoader('packages/heroicons_flutter/Heroicons Outline');
    outline.addFont(
      rootBundle.load(
        'packages/heroicons_flutter/assets/fonts/heroicons-outline.ttf',
      ),
    );
    await outline.load();
  });
  for (final brightness in Brightness.values) {
    for (final mode in GlassPerformanceMode.values) {
      testWidgets('${brightness.name} ${mode.name} visual fixture', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(920, 560));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        SharedPreferences.setMockInitialValues({
          'glassPerformanceMode.v1': mode.name,
          'glassTint.v1': 50,
        });
        final theme = ThemeController(await SharedPreferences.getInstance());
        addTearDown(theme.dispose);
        final colors = brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(
                brightness: brightness,
                fontFamily: 'DesignPreview',
                extensions: [colors],
                colorScheme: ColorScheme.fromSeed(
                  seedColor: AppTheme.brand,
                  brightness: brightness,
                ),
              ),
              home: RepaintBoundary(
                key: const ValueKey('preview'),
                child: Scaffold(
                  backgroundColor: colors.background,
                  body: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Navo  /  ${mode.name}',
                          style: TextStyle(
                            fontSize: 28,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Shared controls - software rendering, not a GPU performance capture',
                          style: TextStyle(color: colors.textSecondary),
                        ),
                        const SizedBox(height: 24),
                        NavoGlassToolbar(
                          child: Row(
                            children: [
                              NavoGlassIconButton(
                                icon: const Icon(Icons.arrow_back),
                                onPressed: () {},
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Messages',
                                  style: TextStyle(
                                    fontSize: 20,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                              NavoGlassIconButton(
                                icon: const Icon(Icons.search),
                                onPressed: () {},
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Column(
                                  children: [
                                    NavoGlassSection(
                                      title: 'Appearance',
                                      children: [
                                        ListTile(
                                          title: const Text('Readable content'),
                                          subtitle: const Text(
                                            'Stable surfaces and semantic colors',
                                          ),
                                          trailing: NavoGlassSwitch(
                                            value: true,
                                            onChanged: (_) {},
                                          ),
                                        ),
                                        const ListTile(
                                          title: Text(
                                            'Original actions preserved',
                                          ),
                                          subtitle: Text(
                                            'Keyboard, pointer and touch',
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: NavoGlassButton(
                                            label: 'Cancel',
                                            onPressed: () {},
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: NavoGlassButton(
                                            label: 'Continue',
                                            prominent: true,
                                            onPressed: () {},
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 24),
                              const Expanded(
                                child: NavoDropFeedback(
                                  active: true,
                                  label: 'Drop files here',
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
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (brightness == Brightness.dark &&
            mode != GlassPerformanceMode.powerSave) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('preview')),
          );
          final rim = await tester.runAsync(() async {
            final image = await boundary.toImage();
            final rgba = (await image.toByteData())!.buffer.asUint8List();
            final offset = (120 * image.width + 450) * 4;
            image.dispose();
            return rgba[offset];
          });
          expect(rim, lessThan(48), reason: 'toolbar rim must not be white');
        }
        await expectLater(
          find.byKey(const ValueKey('preview')),
          matchesGoldenFile(
            '../docs/design/previews/${brightness.name}-${mode.name}.png',
          ),
        );
      }, skip: fontPath.isEmpty);
    }
  }
}
