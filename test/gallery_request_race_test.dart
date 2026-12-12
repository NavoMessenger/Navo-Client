import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/gallery/gallery_permission.dart';
import 'package:navo/chat/gallery/gallery_preview_page.dart';
import 'package:navo/chat/gallery/in_app_gallery_page.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const channel = MethodChannel('com.fluttercandies/photo_manager');
  late ThemeController theme;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    theme = ThemeController(await SharedPreferences.getInstance());
  });
  tearDown(() {
    theme.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Widget host(Widget child) => ChangeNotifierProvider<ThemeController>.value(
    value: theme,
    child: MaterialApp(
      theme: ThemeData(extensions: [AppColors.light]),
      home: child,
    ),
  );
  Map<String, Object> asset(String id) => {
    'id': id,
    'type': 2,
    'width': 100,
    'height': 100,
    'duration': 1,
  };

  testWidgets('the gallery play button opens the selected video preview', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    final video = AssetEntity(id: 'video', typeInt: 2, width: 100, height: 100);
    final selected = <AssetEntity>[video];
    final selectedIds = <String>{video.id};
    await tester.pumpWidget(
      host(
        GalleryPreviewPage(
          assets: [video],
          initialIndex: 0,
          selectedIds: selectedIds,
          selected: selected,
          editedPaths: const {},
          maxSelect: 10,
          onToggleSelect: (_) => fail('Playing must not mutate selection'),
          onEdited: (_, _) => fail('Playing must not edit the selection'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(AppStrings.t('musicPlayerPlay')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(AppStrings.t(AppStringKeys.videoPlayerLoadFailed)),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip(AppStrings.t('musicPlayerPlay')), findsOneWidget);
    expect(selectedIds, {video.id});
  });

  testWidgets(
    'send gallery uses newest additions first on Android and retains iOS library order across pages',
    (tester) async {
      final queries = <Map<dynamic, dynamic>>[];
      Object? albumOption;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAssetPathList') {
              albumOption = (call.arguments as Map)['option'];
              return {
                'data': [
                  {
                    'id': 'all',
                    'name': 'Recents',
                    'isAll': true,
                    'assetCount': 82,
                  },
                ],
              };
            }
            if (call.method == 'getAssetListPaged') {
              final args = Map<dynamic, dynamic>.from(call.arguments as Map);
              queries.add(args);
              return {
                'data': args['page'] == 0
                    ? List.generate(80, (i) => asset('recent-${82 - i}'))
                    : [asset('recent-2'), asset('recent-1')],
              };
            }
            return null;
          });
      await tester.pumpWidget(
        host(
          const InAppGalleryPage(
            access: GalleryAccess.authorized,
            showCameraCell: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('recent-82')), findsOneWidget);
      await tester.drag(find.byType(GridView), const Offset(0, -9000));
      await tester.pumpAndSettle();
      expect(queries.map((q) => q['page']), [0, 1]);
      if (defaultTargetPlatform == TargetPlatform.android) {
        expect(albumOption, isA<Map>());
        final option = albumOption as Map;
        expect(option['child']['where'], '');
        expect(option['child']['orderBy'], [
          {'column': 'date_added', 'isAsc': false},
          {'column': '_id', 'isAsc': false},
        ]);
      } else {
        expect(albumOption, isNull);
      }
      for (final query in queries) {
        expect(query['option'], albumOption);
        expect(query['type'], RequestType.common.value);
      }
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'late old-album results cannot replace the newly selected album',
    (tester) async {
      final old = Completer<Object?>();
      final requests = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAssetPathList') {
              return {
                'data': [
                  {
                    'id': 'A',
                    'name': 'Album A',
                    'isAll': false,
                    'assetCount': 1,
                  },
                  {
                    'id': 'B',
                    'name': 'Album B',
                    'isAll': false,
                    'assetCount': 1,
                  },
                ],
              };
            }
            if (call.method == 'getAssetListPaged') {
              final args = call.arguments as Map;
              requests.add('${args['id']}:${args['page']}');
              if (args['id'] == 'A') return old.future;
              return {
                'data': [asset('B-video')],
              };
            }
            return null;
          });
      await tester.pumpWidget(
        host(
          const InAppGalleryPage(
            access: GalleryAccess.authorized,
            showCameraCell: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Album A'), findsOneWidget);
      await tester.tap(find.text('Album A'));
      await tester.pump();
      await tester.tap(find.text('Album B'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('B-video')), findsOneWidget);
      old.complete({
        'data': [asset('A-video')],
      });
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('B-video')), findsOneWidget);
      expect(find.byKey(const ValueKey('A-video')), findsNothing);
      expect(requests, ['A:0', 'B:0']);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'an open preview keeps stable assets when the parent library list is cleared',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);
      final assets = [
        AssetEntity(id: 'video', typeInt: 2, width: 100, height: 100),
      ];
      late StateSetter rebuild;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return GalleryPreviewPage(
                assets: assets,
                initialIndex: 0,
                selectedIds: {},
                selected: [],
                editedPaths: {},
                maxSelect: 100,
                onToggleSelect: (_) {},
                onEdited: (_, _) {},
              );
            },
          ),
        ),
      );
      await tester.pump();
      assets.clear();
      rebuild(() {});
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('1 / 1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
