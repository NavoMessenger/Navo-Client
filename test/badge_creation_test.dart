import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/badge_photo.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badge_reference.dart';
import 'package:navo/community_passport/community_passport_api.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Accounts extends ChangeNotifier implements AccountStore {
  @override
  int activeSlot = 2;
  @override
  AccountSummary get activeSummary =>
      AccountSummary(slot: 2, userId: 22, name: 'Badge owner', phone: '');
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Account extends BadgeAccount {
  _Account()
    : super(
        AccountSummary(slot: 2, userId: 22, name: 'Badge owner', phone: ''),
      );
  @override
  bool valid = true;
  @override
  int get client => 12;
  @override
  Future<void> verify() async {
    check();
  }

  @override
  Future<bool> authorize({
    bool fresh = false,
    Future<bool> Function(Uri)? manualStart,
  }) async => true;
}

class _Services extends BadgeStudioServices {
  BadgeImageSource? chosen;
  bool video = false;
  int designs = 1;
  @override
  Future<List<Future<CommunityBadgeReference> Function()>> choose(
    BuildContext context,
    BadgeImageSource source,
    bool Function() current,
    int limit,
  ) async {
    expect(current(), isTrue);
    chosen = source;
    final thumbnail = CommunityBadgeReference.restore(
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    )!;
    return [
      () async => video
          ? thumbnail.withMedia('mp4', Uint8List.fromList([1, 2, 3]))
          : thumbnail,
      for (int i = 1; i < designs; i++)
        () async => thumbnail.withMedia("gif", Uint8List.fromList([i])),
    ];
  }

  bool conflict = false;
  int? savedSlot;
  bool failOnce = false;
  final uploads = <CommunityBadgeReference>[];
  final keys = <String>[];
  Map<String, dynamic>? saved;
  @override
  Future<CommunityBadgeStudioDraft?> load(int chat, int owner) async =>
      saved == null
      ? null
      : CommunityBadgeStudioDraft.fromJson({'revision': 2, 'payload': saved});
  @override
  Future<CommunityBadgeStudioDraft> save(
    int chat,
    int owner,
    int revision,
    int step,
    Map<String, dynamic> payload,
  ) async {
    expect(owner, 22);
    if (conflict && revision > 0)
      throw const CommunityPassportException('draft_conflict');
    savedSlot = chat;
    saved = payload;
    return CommunityBadgeStudioDraft.fromJson({
      'revision': revision + 1,
      'payload': payload,
    });
  }

  @override
  Future<CommunityBadgeArtworkJob> upload(
    int chat,
    int owner,
    String key,
    CommunityBadgeReference artwork,
  ) async {
    keys.add(key);
    uploads.add(artwork);
    if (failOnce && keys.length == 1) throw StateError('offline');
    return CommunityBadgeArtworkJob(
      id: keys.toSet().length == 1 ? 'art' : 'art${keys.length}',
      status: 'completed',
      drafts: [
        CommunityBadgeArtworkDraft(
          id: 'emblem',
          url: 'https://example.invalid/drafts/abc/emblem.png?token=poster',
          mediaUrl: video
              ? 'https://example.invalid/drafts/abc/motion.mp4?token=clip'
              : null,
        ),
      ],
    );
  }
}

Future<void> _open(
  WidgetTester t,
  _Services svc, {
  double width = 390,
  bool largeTextDark = false,
  TargetPlatform platform = TargetPlatform.iOS,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final accounts = _Accounts();
  addTearDown(accounts.dispose);
  addTearDown(theme.dispose);
  final account = _Account();
  await OwnerSessionStore.save(22, 'mock', '', 4102444800);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 820);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider<AccountStore>.value(value: accounts),
      ],
      child: MaterialApp(
        theme: ThemeData(
          platform: platform,
          brightness: largeTextDark ? Brightness.dark : Brightness.light,
        ),
        builder: largeTextDark
            ? (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.35)),
                child: child!,
              )
            : null,
        home: CommunityBadgeStudioView(services: svc, account: account),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

final _nftSwitch = find.byKey(const ValueKey('badge-nft-at-issue'));
final _plazaSwitch = find.byKey(const ValueKey('badge-list-on-plaza'));

Finder _audienceChoice(String text) => find.widgetWithText(ChoiceChip, text);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final old = Intl.defaultLocale;
    Intl.defaultLocale = 'zh_CN';
    addTearDown(() => Intl.defaultLocale = old);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  testWidgets(
    '3 designs, quantity and 1/1 mode with free choice on a small phone',
    (t) async {
      final svc = _Services()..designs = 3;
      await _open(t, svc, width: 360, largeTextDark: true);
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.keys.length, 3);
      expect(svc.saved?['supply'], 500);
      expect(svc.saved?['style_mode'], 'random');
      await _tap(t, find.byKey(const ValueKey('badge-style-0')));
      await _tap(t, find.byKey(const ValueKey('badge-style-quantity')));
      await t.enterText(find.byType(TextFormField).last, '7');
      await _tap(t, find.text('OK'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['styles'][0]['qty'], 7);
      await _tap(t, find.textContaining('1/1'));
      await _tap(t, find.text('自由选择'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['style_mode'], 'choice');
      expect(svc.saved?['supply'], 3);
      expect(svc.saved?['styles'], [
        {'job': 'art', 'qty': 1},
        {'job': 'art2', 'qty': 1},
        {'job': 'art3', 'qty': 1},
      ]);
      expect(svc.saved.toString(), isNot(contains('token=')));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'adjusted photo reuses the finished PNG on retry and keeps its motion',
    (t) async {
      const id = '00000000-0000-4000-8000-000000000123';
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final dir = Directory.systemTemp.createTempSync('navo-photo-retry-');
      messenger.setMockMethodCallHandler(channel, (call) async => dir.path);
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        dir.deleteSync(recursive: true);
      });
      final pixels = img.Image(width: 64, height: 64, numChannels: 4);
      pixels.clear(img.ColorRgba8(10, 80, 240, 255));
      final source = img.encodePng(pixels);
      for (int y = 0; y < 64; y++) {
        for (int x = 0; x < 12; x++) {
          pixels.setPixelRgba(x, y, 0, 0, 0, 0);
        }
      }
      final edit = PhotoEdit(source)
        ..keep = false
        ..mask = img.encodePng(pixels);
      await t.runAsync(() => rememberPhoto(22, 0, id, edit));
      final svc = _Services()
        ..failOnce = true
        ..saved = {
          'badge_title': '抠图测试',
          'distribution': 'public',
          'photo_version': 2,
          'artwork_job_id': id,
          'selected_artwork_id': 'emblem',
          'artwork_drafts': [
            {'id': 'emblem', 'url': 'https://example.invalid/a.png'},
          ],
          'motion': {
            'v': 1,
            'mode': 'one',
            'looks': [
              ['original'],
            ],
          },
        };
      await _open(t, svc, width: 375);
      Future<void> waitFor(Finder finder) async {
        for (var n = 0; n < 40 && finder.evaluate().isEmpty; n++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await t.pump(const Duration(milliseconds: 50));
        }
        expect(finder, findsOneWidget);
        await t.pump(const Duration(milliseconds: 400));
      }

      await t.runAsync(() async {
        await t.tap(find.byKey(const ValueKey('badge-photo-adjust')));
        await t.pump();
      });
      final done = find.text('Done');
      await waitFor(done);
      final doneButton = find.widgetWithText(TextButton, 'Done');
      for (
        var i = 0;
        i < 40 && t.widget<TextButton>(doneButton).onPressed == null;
        i++
      ) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(t.widget<TextButton>(doneButton).onPressed, isNotNull);
      await t.runAsync(() async {
        await t.tap(done);
        await t.pump();
      });
      final retry = find.byKey(const ValueKey('badge-upload-retry'));
      await waitFor(retry);
      expect(find.text('已同步'), findsNothing);
      expect(find.text('调整照片'), findsOneWidget);
      expect(svc.uploads.single.photoFit, isTrue);
      expect(svc.uploads.single.mediaBytes, isNot(orderedEquals(source)));
      await _tap(t, retry);
      await t.pump(const Duration(seconds: 2));
      expect(svc.keys, hasLength(2));
      expect(svc.keys.last, svc.keys.first);
      expect(svc.uploads.last, same(svc.uploads.first));
      expect(svc.saved?['artwork_job_id'], 'art');
      expect(svc.saved?['motion']['looks'], [
        ['original'],
      ]);
      expect(find.byKey(const ValueKey('badge-photo-adjust')), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'photo tools share one row on a small dark iPhone and keep the assistant in the source sheet',
    (t) async {
      final svc = _Services();
      await _open(t, svc, width: 320, largeTextDark: true);
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 1));
      final adjust = find.byKey(const ValueKey('badge-photo-adjust'));
      final replace = find.byKey(const ValueKey('badge-art-replace'));
      final add = find.byKey(const ValueKey('badge-style-add'));
      for (final control in [adjust, replace, add]) {
        expect(t.getSize(control).height, greaterThanOrEqualTo(44));
        expect(t.getSize(control).width, greaterThanOrEqualTo(44));
        expect(t.getCenter(control).dy, closeTo(t.getCenter(adjust).dy, 1));
      }
      expect(t.getCenter(adjust).dx, lessThan(t.getCenter(replace).dx));
      expect(t.getCenter(replace).dx, lessThan(t.getCenter(add).dx));
      expect(
        t.getBottomLeft(add).dy,
        lessThan(t.getTopLeft(find.byKey(const ValueKey('badge-motion'))).dy),
      );
      expect(find.text('去 AI 助手制作'), findsNothing);
      await _tap(t, replace);
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('去 AI 助手制作'), findsOneWidget);
      expect(find.text('从相册选择'), findsOneWidget);
      expect(svc.keys, hasLength(1));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'small iPhone with a keyboard can edit and clear promotion in dark mode',
    (t) async {
      final svc = _Services();
      await _open(t, svc, width: 360, largeTextDark: true);
      await _tap(t, find.byKey(const ValueKey('badge-promotion')));
      final link = find.byKey(const ValueKey('badge-promo-url'));
      await t.enterText(link, '@example');
      t.view.viewInsets = FakeViewPadding(bottom: 320);
      await t.pump(const Duration(milliseconds: 400));
      await t.ensureVisible(link);
      await t.pump(const Duration(milliseconds: 400));
      expect(t.getCenter(link).dy, lessThan(500));
      expect(find.text('https://t.me/example'), findsOneWidget);
      await t.enterText(link, '');
      await t.pump(const Duration(seconds: 2));
      expect(find.text('https://t.me/example'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      'standalone studio is API-independent of a Telegram chat on $platform',
      (t) async {
        final svc = _Services();
        await _open(t, svc, width: 360, platform: platform);
        expect(find.byKey(const ValueKey('badge-binding')), findsNothing);
        expect(find.text('不绑定'), findsNothing);
        await _tap(t, find.byKey(const ValueKey('badge-promotion')));
        final field = find.byKey(const ValueKey('badge-promo-url'));
        await t.enterText(field, 'javascript:alert(1)');
        await t.pump();
        expect(find.textContaining('有效的 HTTPS'), findsOneWidget);
        await t.enterText(field, '@example');
        await t.pump(const Duration(seconds: 2));
        expect(find.text('https://t.me/example'), findsOneWidget);
        expect(svc.saved?['promotion_url'], '@example');
        expect(svc.saved, isNot(contains('binding_id')));
        await _tap(t, find.byKey(const ValueKey('badge-promotion')));
        expect(
          find.byKey(const ValueKey('badge-setting-distribution')),
          findsNothing,
        );
        await _tap(t, find.text('更多设置'));
        expect(
          find.byKey(const ValueKey('badge-setting-distribution')),
          findsOneWidget,
        );
        expect(find.text('允许通过徽章加入社群'), findsNothing);
        expect(t.takeException(), isNull);
      },
    );
    testWidgets(
      'direct upload creates preview on $platform and retry reuses the upload',
      (t) async {
        final svc = _Services()..failOnce = true;
        await _open(
          t,
          svc,
          width:
              [TargetPlatform.macOS, TargetPlatform.windows].contains(platform)
              ? 1024
              : 375,
          platform: platform,
        );

        expect(find.text('AI 生成徽章'), findsNothing);
        expect(find.text('去 AI 助手制作'), findsOneWidget);
        expect(
          _nftSwitch,
          badgeTestnetOrigin == null ? findsNothing : findsOneWidget,
        );
        if (badgeTestnetOrigin != null) {
          expect(t.widget<SwitchListTile>(_nftSwitch).value, isFalse);
          expect(
            t.getTopLeft(_nftSwitch).dy,
            lessThan(t.getTopLeft(find.text('更多设置')).dy),
          );
          expect(find.textContaining('0.15'), findsNothing);
        }
        expect(find.byType(TextField), findsOneWidget);
        await t.enterText(find.byType(TextField).first, '摄影周年章');
        await t.pump();
        await _tap(t, find.byKey(const ValueKey('badge-upload')));
        if (find.text('从文件选择').evaluate().isNotEmpty) {
          expect(find.text('贴纸和表情'), findsOneWidget);
          if (platform == TargetPlatform.iOS ||
              platform == TargetPlatform.android)
            expect(find.text('从相册选择'), findsOneWidget);
          expect(find.text('AI 助手素材库'), findsNothing);
          await _tap(t, find.text('从文件选择'));
          await t.pump(const Duration(milliseconds: 500));
        }
        expect(svc.chosen, BadgeImageSource.file);
        await _tap(t, find.text('重试上传'));
        expect(svc.keys, hasLength(2));
        expect(svc.keys.toSet(), hasLength(1));
        expect(find.text('更换作品'), findsOneWidget);
        await _tap(t, find.text("更多设置"));
        await _tap(t, find.byKey(const ValueKey('badge-setting-supply')));
        await _tap(t, find.text('1000'));
        await t.pump(const Duration(seconds: 2));
        expect(svc.saved?['badge_title'], '摄影周年章');
        expect(svc.saved?['supply'], 1000);
        expect(svc.saved?['tagline'], '');
        expect(svc.saved?['artwork_job_id'], 'art');
        expect(svc.saved?['selected_artwork_id'], 'emblem');
        expect(svc.saved, isNot(contains('design_prompt')));
        expect(svc.saved, isNot(contains('brief')));
        await _tap(t, find.text('更多设置'));
        expect(find.byType(TextField), findsOneWidget);
        expect(find.text('AI 生成徽章'), findsNothing);
        await _tap(t, find.text('添加宣传语和链接'));
        expect(find.byType(TextField), findsNWidgets(3));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'unlisting hides a badge from Discover without restricting who can claim',
    (t) async {
      final svc = _Services();
      await _open(t, svc, width: 340, largeTextDark: true);
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 2));
      expect(find.text('将上架广场'), findsOneWidget);
      expect(svc.saved?['listed'], true);
      await _tap(t, _plazaSwitch);
      await t.pump(const Duration(seconds: 2));
      expect(find.textContaining('链接可转发'), findsOneWidget);
      expect(find.text('不上架广场'), findsOneWidget);
      expect(find.text('仅链接'), findsNothing);
      expect(svc.saved?['listed'], false);
      expect(svc.saved?['distribution'], 'public');
      await _tap(t, find.text('更多设置'));
      expect(find.text('领取对象'), findsOneWidget);
      expect(find.text('所有人'), findsOneWidget);
      expect(find.text('领取方式'), findsNothing);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'selecting recipients clears listing and widening requires confirmation and a separate opt in',
    (t) async {
      final svc = _Services();
      await _open(t, svc, width: 375);
      await _tap(t, find.text('更多设置'));
      await _tap(t, find.text('领取对象'));
      await _tap(t, _audienceChoice('所有人'));
      expect(t.widget<SwitchListTile>(_plazaSwitch).value, isTrue);
      await _tap(t, find.text('领取对象'));
      await _tap(t, _audienceChoice('指定用户'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['listed'], false);
      expect(svc.saved?['distribution'], 'targeted');
      expect(_plazaSwitch, findsNothing);
      await _tap(t, find.text('更多设置'));
      expect(find.text('指定用户'), findsOneWidget);
      await _tap(t, find.text('领取对象'));
      await _tap(t, _audienceChoice('所有人'));
      expect(find.textContaining('不会自动上架'), findsOneWidget);
      await _tap(t, find.text('Cancel'));
      await t.pump(const Duration(seconds: 1));
      expect(_plazaSwitch, findsNothing);
      expect(svc.saved?['distribution'], 'targeted');
      await _tap(t, _audienceChoice('所有人'));
      await _tap(t, find.text('允许所有人领取'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['distribution'], 'public');
      expect(svc.saved?['listed'], false);
      expect(t.widget<SwitchListTile>(_plazaSwitch).value, isFalse);
      await _tap(t, _plazaSwitch);
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['listed'], true);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'draft awaiting audience review cannot silently opt into Discover',
    (t) async {
      final svc = _Services()
        ..saved = {
          'badge_title': '旧草稿',
          'distribution': 'public',
          'review_audience': true,
          'listed': true,
        };
      await _open(t, svc, width: 320);
      expect(_plazaSwitch, findsNothing);
      expect(find.text('请选择'), findsOneWidget);
      expect(t.widget<ChoiceChip>(_audienceChoice('所有人')).selected, false);
      await _tap(t, _audienceChoice('指定用户'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved, isNot(contains('review_audience')));
      expect(svc.saved?['distribution'], 'targeted');
      expect(svc.saved?['listed'], false);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'small phone video controls switch cover without repeating upload or serializing signed links',
    (t) async {
      final svc = _Services()..video = true;
      await _open(t, svc, width: 340);
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('更换封面'), findsOneWidget);
      await _tap(t, find.byTooltip('查看封面'));
      expect(find.byTooltip('播放视频'), findsOneWidget);
      await _tap(t, find.byTooltip('播放视频'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.keys, hasLength(1));
      expect(svc.saved?['artwork_job_id'], 'art');
      expect(svc.saved.toString(), isNot(contains('token=')));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'issuer can enable NFT before choosing a video and return to regular publication without a second upload',
    (t) async {
      final svc = _Services()..video = true;
      await _open(t, svc, width: 340);
      await t.enterText(find.byType(TextField).first, '动态作品');
      expect(find.text('普通徽章'), findsOneWidget);
      expect(find.text('NFT 收藏品'), findsOneWidget);
      expect(find.text('展示在徽章广场'), findsOneWidget);
      await _tap(t, find.text('允许持有人升级为 NFT'));
      expect(t.widget<SwitchListTile>(_nftSwitch).value, isTrue);
      expect(find.textContaining('0.15 测试 TON'), findsOneWidget);
      expect(find.text('展示在徽章广场'), findsNothing);
      expect(find.text('设置升级价'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['ton_testnet'], true);
      expect(svc.saved?['listed'], false);
      expect(svc.saved, isNot(contains('direct_nft')));
      await _tap(t, find.text('NFT 收藏品'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['direct_nft'], true);
      expect(_nftSwitch, findsNothing);
      expect(find.text('设置领取价'), findsOneWidget);
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['ton_testnet'], true);
      expect(svc.saved?['selected_artwork_id'], 'emblem');
      expect(find.text('设置领取价'), findsOneWidget);
      expect(find.text('TON 测试网'), findsOneWidget);
      expect(find.text('钱包领取'), findsOneWidget);
      expect(find.text('仅链接'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await _tap(t, find.text('普通徽章'));
      expect(t.widget<SwitchListTile>(_nftSwitch).value, isTrue);
      expect(find.text('TON 测试网'), findsOneWidget);
      expect(find.text('免费领取 · 可升级 NFT'), findsOneWidget);
      expect(find.text('仅链接'), findsNothing);
      await _tap(t, find.text('允许持有人升级为 NFT'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved, isNot(contains('ton_testnet')));
      expect(svc.saved, isNot(contains('direct_nft')));
      expect(svc.saved?['selected_artwork_id'], 'emblem');
      expect(svc.keys, hasLength(1));
      expect(svc.saved?['listed'], true);
      expect(find.text('展示在徽章广场'), findsOneWidget);
      expect(find.textContaining('0.15 测试 TON'), findsNothing);
      expect(find.text('发布徽章'), findsWidgets);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
    skip: badgeTestnetOrigin == null,
  );
  for (final direct in [false, true]) {
    testWidgets(
      'return from ${direct ? "mint" : "upgrade"} pricing keeps the editable draft and price',
      (t) async {
        final svc = _Services();
        await _open(t, svc, width: 360);
        await t.enterText(find.byType(TextField).first, '旧标题');
        await _tap(t, find.byKey(const ValueKey('badge-upload')));
        await _tap(t, find.text('从文件选择'));
        await _tap(t, find.text(direct ? 'NFT 收藏品' : '允许持有人升级为 NFT'));
        final openPrice = find.text(direct ? '设置领取价' : '设置升级价');
        final sheet = find.byType(BadgePriceSheet);
        final amount = find.descendant(
          of: sheet,
          matching: find.byType(TextField),
        );
        await _tap(t, openPrice);
        await t.pump(const Duration(seconds: 1));
        expect(sheet, findsOneWidget);
        await t.enterText(amount, '0.75');
        await t.pump();
        await _tap(t, find.byKey(const ValueKey('badge-price-back')));
        await t.pump(const Duration(seconds: 1));
        expect(sheet, findsNothing);
        expect(
          t.widget<TextField>(find.byType(TextField).first).controller!.text,
          '旧标题',
        );
        await t.enterText(find.byType(TextField).first, '修改后的标题');
        await t.pump(const Duration(seconds: 2));
        expect(svc.saved?['badge_title'], '修改后的标题');
        expect(svc.saved?['artwork_job_id'], 'art');
        expect(svc.saved?['ton_testnet'], isTrue);
        await _tap(t, openPrice);
        await t.pump(const Duration(seconds: 1));
        expect(t.widget<TextField>(amount).controller!.text, '0.75');
        expect(
          find.descendant(of: sheet, matching: find.text('修改后的标题')),
          findsOneWidget,
        );
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(sheet, findsNothing);
        expect(openPrice, findsOneWidget);
        expect(svc.keys, hasLength(1));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
      skip: badgeTestnetOrigin == null,
    );
  }
  testWidgets(
    'per-design pricing survives back but is not applied in a different order',
    (t) async {
      final svc = _Services()..designs = 2;
      await _open(t, svc, width: 360);
      await t.enterText(find.byType(TextField).first, '两款');
      await _tap(t, find.text('NFT 收藏品'));
      await _tap(t, find.byKey(const ValueKey('badge-upload')));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 2));
      final sheet = find.byType(BadgePriceSheet);
      Finder within(Finder target) =>
          find.descendant(of: sheet, matching: target);
      final amount = within(find.byType(TextField));
      final toggle = within(find.byType(SwitchListTile));
      Future<void> pricing() async {
        await _tap(t, find.text('设置领取价'));
        await t.pump(const Duration(seconds: 1));
      }

      Future<void> back() async {
        await _tap(t, within(find.text('返回修改')));
        await t.pump(const Duration(seconds: 1));
        expect(sheet, findsNothing);
      }

      await pricing();
      await _tap(t, toggle);
      await t.enterText(amount, '1.25');
      await _tap(t, within(find.byKey(const ValueKey('badge-style-1'))));
      await t.enterText(amount, '0.3');
      await back();
      await pricing();
      expect(t.widget<SwitchListTile>(toggle).value, isTrue);
      expect(t.widget<TextField>(amount).controller!.text, '0.3');
      await _tap(t, within(find.byKey(const ValueKey('badge-style-0'))));
      expect(t.widget<TextField>(amount).controller!.text, '1.25');
      await back();
      await _tap(t, find.byTooltip('移到上一位'));
      await pricing();
      expect(t.widget<SwitchListTile>(toggle).value, isFalse);
      expect(t.widget<TextField>(amount).controller!.text, '0');
      await back();
      expect(svc.keys, hasLength(2));
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
    skip: badgeTestnetOrigin == null,
  );
  testWidgets(
    'price confirmation returns the reviewed design amounts exactly once',
    (t) async {
      await _open(t, _Services(), width: 360);
      final selection = reviewBadgeIssuePrice(
        t.element(find.byType(CommunityBadgeStudioView)),
        title: '两款独立价格',
        direct: true,
        styleUrls: const ['', ''],
        draft: BadgePriceDraft(),
      );
      await t.pumpAndSettle();
      final sheet = find.byType(BadgePriceSheet);
      Finder within(Finder target) =>
          find.descendant(of: sheet, matching: target);
      await _tap(t, within(find.byType(SwitchListTile)));
      await t.enterText(within(find.byType(TextField)), '0.1');
      await _tap(t, within(find.byKey(const ValueKey('badge-style-1'))));
      await t.enterText(within(find.byType(TextField)), '0.25');
      await t.pump();
      await _tap(t, within(find.text('确认定价并前往钱包')));
      await t.pumpAndSettle();
      expect(sheet, findsNothing);
      final result = await selection;
      expect(result?.amount, 100000000);
      expect(result?.prices, [100000000, 250000000]);
      expect(result?.direct, isTrue);
      expect(result?.styleCount, 2);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
    skip: badgeTestnetOrigin == null,
  );
  testWidgets(
    'direct NFT draft retains issuance mode across edits on a small phone',
    (t) async {
      final svc = _Services()
        ..saved = {
          'badge_title': 'Web collectible',
          'distribution': 'public',
          'ton_testnet': true,
          'direct_nft': true,
          'supply': 50,
        };
      await _open(t, svc, width: 320, largeTextDark: true);
      expect(_nftSwitch, findsNothing);
      expect(find.text('展示在徽章广场'), findsNothing);
      await t.enterText(find.byType(TextField).first, '新标题');
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['ton_testnet'], true);
      expect(svc.saved?['direct_nft'], true);
      if (badgeTestnetOrigin == null) {
        expect(find.textContaining('此版本未启用测试网'), findsOneWidget);
        await _tap(t, find.textContaining('此版本未启用测试网'));
      } else {
        expect(find.text('设置领取价'), findsOneWidget);
        await _tap(t, find.text('普通徽章'));
        expect(t.widget<SwitchListTile>(_nftSwitch).value, isFalse);
      }
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved, isNot(contains('ton_testnet')));
      expect(svc.saved, isNot(contains('direct_nft')));
      expect(svc.saved?['listed'], false);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'restore 100 designs and repair a missing draft without losing the other designs',
    (t) async {
      final svc = _Services()
        ..saved = {
          'badge_title': 'Set',
          'style_mode': 'choice',
          'distribution': 'targeted',
          'supply': 100,
          'artwork_job_id': 'asset-0',
          'styles': [
            for (int i = 0; i < 100; i++) {'job': 'asset-$i', 'qty': 1},
          ],
          'style_drafts': [
            for (int i = 0; i < 100; i++)
              i == 99
                  ? null
                  : {
                      'id': 'emblem',
                      'url': 'https://example.invalid/$i/emblem.png?private=1',
                    },
          ],
        };
      await _open(t, svc, width: 360);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('需补传'), findsOneWidget);
      expect(find.textContaining('100 款'), findsOneWidget);
      await _tap(t, find.text('更换作品'));
      await _tap(t, find.text('从文件选择'));
      await t.pump(const Duration(seconds: 2));
      expect(find.text('需补传'), findsNothing);
      expect(svc.saved?['style_mode'], 'choice');
      expect(svc.saved?['distribution'], 'targeted');
      expect(svc.saved?['styles'].length, 100);
      expect(svc.saved?['styles'][99]['job'], 'art');
      expect(svc.saved?['styles'][0]['job'], 'asset-0');
      expect(svc.saved.toString(), isNot(contains('private=1')));
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'fixed deadline and edited local copy survive a remote conflict',
    (t) async {
      final svc = _Services()
        ..conflict = true
        ..saved = {
          'badge_title': 'Web draft',
          'expires_at': '2032-01-02T05:30:00.000Z',
          'distribution': 'targeted',
          'supply': 99,
        };
      await _open(t, svc);
      await t.enterText(find.byType(TextField).first, 'Local draft');
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(svc.saved?['badge_title'], 'Web draft');
      await _tap(t, find.text('另存为副本'));
      expect(svc.savedSlot, inInclusiveRange(1000000000, 9007199254740991));
      expect(svc.saved?['badge_title'], 'Local draft');
      expect(svc.saved?['expires_at'], '2032-01-02T05:30:00.000Z');
      expect(svc.saved?['distribution'], 'targeted');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
    },
  );
  testWidgets('old drafts keep selected artwork, audience and NFT settings', (
    t,
  ) async {
    final svc = _Services()
      ..saved = {
        'badge_title': 'Original',
        'distribution': 'targeted',
        'ton_testnet': true,
        'supply': 300,
        'design_prompt': 'legacy',
        'artwork_job_id': 'asset-job',
        'selected_artwork_id': 'emblem',
        'artwork_drafts': [
          {'id': 'emblem', 'url': 'https://example.invalid/a.png'},
        ],
      };
    await _open(t, svc);
    expect(find.text('Original'), findsWidgets);
    if (badgeTestnetOrigin == null) {
      expect(find.textContaining('此版本未启用测试网'), findsOneWidget);
    } else {
      expect(t.widget<SwitchListTile>(_nftSwitch).value, isTrue);
      expect(find.text('设置升级价'), findsOneWidget);
    }
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('更换作品'), findsOneWidget);
    await _tap(t, find.text("更多设置"));
    expect(find.text('300 枚'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, 'Changed');
    await t.pump(const Duration(seconds: 2));
    expect(svc.saved?['distribution'], 'targeted');
    expect(svc.saved?['ton_testnet'], true);
    expect(svc.saved?['selected_artwork_id'], 'emblem');
    expect(svc.saved, isNot(contains('design_prompt')));
    expect(svc.keys, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
