import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_picker_view.dart';
import 'package:navo/community_passport/badge_link.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/moments/story_viewer_view.dart';
import 'package:navo/profile/peer_profile/profile_info_rows.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const id = '00000000-0000-4000-8000-000000000001';
  const short = 'www.navo.im/pass.html?claim=$id';
  const personal = 'https://$short';
  const issue = 'https://www.navo.im/pass.html?token=$id';
  test('old pass page can return to the same numbered proof in Navo', () {
    const other = '00000000-0000-4000-8000-000000000002';
    const url = 'navo://passport?token=$id&claim=$other';
    expect(BadgeLink.appProof(Uri.parse(url)), other);
    for (final invalid in [
      '$url#ticket',
      '$url&transfer=$id',
      '$url&claim=$id',
      'navo://passport?token=$id',
      'navo://passport?token=$id&claim=bad',
    ]) {
      expect(BadgeLink.appProof(Uri.parse(invalid)), isNull);
    }
  });
  test('website continuations preserve public destinations only', () {
    const origin = 'https://badge.navo.im';
    expect(BadgeLink.miniStart('$origin/'), '');
    for (final kind in ['b', 'c', 'p', 'creator', 'cabinet', 'series']) {
      expect(BadgeLink.miniStart('$origin/$kind/$id'), '${kind}_$id');
    }
    for (final path in [
      '$origin/c/$id?code=X',
      '$origin/auth/callback',
      '$origin/mini?start=login_$id',
      '$origin/login/$id',
      '$origin/c/$id#ton=test',
      '$origin.evil.test/c/$id',
      'https://badge.navo.im@other.test/b/$id',
      issue,
    ]) {
      expect(BadgeLink.miniStart(path), isNull);
    }
  });
  test('only canonical public links enter native badge navigation', () {
    expect(BadgeLink.parse(short)?.url, personal);
    expect(BadgeLink.parse(personal)?.personal, isTrue);
    expect(BadgeLink.parse(issue)?.personal, isFalse);
    for (final invalid in [
      'https:///$short',
      'https:///pass.html?claim=$id',
      'http://$short',
      'https://other.invalid/$short',
      'https://user@$short',
      'https://www.navo.im.other.invalid/pass.html?claim=$id',
      '$personal&token=$id',
      '$personal#ton=abc',
      '$issue&token=$id',
      '${personal}a',
      'https://www.navo.im/pass.html?transfer=$id',
    ]) {
      expect(BadgeLink.parse(invalid), isNull, reason: invalid);
    }
  });
  test(
    'short proof links preserve UTF-16 offsets and other profile entities',
    () {
      const text = '🥾 @hike · $short';
      final entities = profileBioEntities(text, const [
        MessageTextEntity(type: 'textEntityTypeMention', offset: 3, length: 5),
      ]);
      expect(entities, hasLength(2));
      expect(text.substring(entities.last.offset, entities.last.end), short);
      expect(profileBioEntities(text, entities), hasLength(2));
      expect(profileBioEntities(personal, []), hasLength(1));
    },
  );
  test('story areas and plain captions both open the personal card', () {
    expect(
      BadgeLink.fromStory({
        'caption': {'text': 'Hike\n$personal'},
      })?.url,
      personal,
    );
    expect(
      BadgeLink.fromStory({
        'areas': [
          {
            'type': {'@type': 'storyAreaTypeLink', 'url': personal},
          },
        ],
        'caption': {'text': issue},
      })?.url,
      personal,
    );
    expect(
      BadgeLink.fromStory({
        'caption': {'text': 'https://other.invalid/$short'},
      }),
      isNull,
    );
  });
  testWidgets('badge action wins over the media tap region', (t) async {
    int links = 0, media = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => media++,
                ),
              ),
              Positioned(
                bottom: 0,
                left: 0,
                width: 300,
                height: 96,
                child: BadgeStoryAction(
                  link: BadgeLink.parse(personal)!,
                  caption: '周末徒步\n$personal',
                  compact: false,
                  onOpen: () => links++,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('周末徒步'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('badge-story-open')));
    expect(links, 1);
    expect(media, 0);
  });
  testWidgets(
    'NFT search selects a non-contact private chat and excludes self, groups, bots and deleted accounts',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      final calls = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 77},
        query: (r, c) async {
          calls.add(r['@type'] as String);
          switch (r['@type']) {
            case 'loadChats':
              throw TdError({'code': 404});
            case 'searchChatsOnServer':
              return {
                'chat_ids': [42, 91, -9, 93, 94],
              };
            case 'getChat':
              final id = r['chat_id'] as int;
              return {
                'id': id,
                'title': 'match $id',
                'type': id < 0
                    ? {'@type': 'chatTypeBasicGroup', 'basic_group_id': 9}
                    : {'@type': 'chatTypePrivate', 'user_id': id},
              };
            case 'getUser':
              final id = r['user_id'] as int;
              return {
                'id': id,
                'type': {
                  '@type': switch (id) {
                    93 => 'userTypeBot',
                    94 => 'userTypeDeleted',
                    _ => 'userTypeRegular',
                  },
                },
                'is_contact': false,
                'first_name': 'match $id',
              };
            default:
              return {};
          }
        },
      );
      ChatSummary? chosen;
      await t.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  chosen = await Navigator.push<ChatSummary>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => ChatPickerView(
                        client: client,
                        chatFilter: (row) => badgeTransferChatAllowed(row, 42),
                      ),
                    ),
                  );
                },
                child: const Text('start'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('start'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '@match');
      await t.pump(const Duration(milliseconds: 350));
      await t.pumpAndSettle();
      for (final id in [42, -9, 93, 94]) {
        expect(find.text('match $id'), findsNothing);
      }
      await t.tap(find.text('match 91'));
      await t.pumpAndSettle();
      expect(chosen?.id, 91);
      expect(
        calls,
        containsAll(['searchChats', 'searchPublicChat', 'searchChatsOnServer']),
      );
      expect(calls, isNot(contains('sendMessage')));
    },
  );
}
