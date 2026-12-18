import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/sage_guard_entry.dart';
import 'package:navo/components/icon_grid.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  testWidgets('compact SageGuard badge overlaps the icon corner', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 54,
              child: IconGridAction.compact(
                icon: Icons.shield_outlined,
                label: 'SageGuard',
                panelColor: Colors.white,
                badge: '推荐',
                onTap: () => taps++,
              ),
            ),
          ),
        ),
      ),
    );

    final badge = tester.getRect(find.text('推荐'));
    final icon = tester.getRect(find.byIcon(Icons.shield_outlined));
    expect(badge.center.dx, greaterThan(icon.center.dx));
    expect(badge.bottom, lessThanOrEqualTo(icon.top));
    await tester.tap(find.byIcon(Icons.shield_outlined));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  group('SageGuard entry policy', () {
    test('is visible only to group or channel staff', () {
      expect(
        shouldShowSageGuardEntry(isGroup: true, isChatStaff: true),
        isTrue,
      );
      expect(
        shouldShowSageGuardEntry(isGroup: true, isChatStaff: false),
        isFalse,
      );
      expect(
        shouldShowSageGuardEntry(isGroup: false, isChatStaff: true),
        isFalse,
      );
    });

    test('uses the minimal SageGuard rights for groups and channels', () {
      expect(sageGuardRequiredRights(isChannel: false), {
        'can_delete_messages',
        'can_restrict_members',
        'can_invite_users',
      });
      expect(sageGuardRequiredRights(isChannel: true), {
        'can_post_messages',
        'can_edit_messages',
        'can_delete_messages',
      });
    });

    test('distinguishes absent, incomplete and ready Bot membership', () {
      expect(isSageGuardReady(null, isChannel: false), isFalse);
      expect(
        isSageGuardReady({'@type': 'chatMemberStatusMember'}, isChannel: false),
        isFalse,
      );
      expect(
        isSageGuardReady({
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_delete_messages': true,
            'can_restrict_members': true,
            'can_invite_users': false,
          },
        }, isChannel: false),
        isFalse,
      );
      expect(
        isSageGuardReady({
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_post_messages': true,
            'can_edit_messages': true,
            'can_delete_messages': true,
          },
        }, isChannel: true),
        isTrue,
      );
    });

    test('requires creator or explicit promote permission', () {
      expect(canPromoteSageGuard({'@type': 'chatMemberStatusCreator'}), isTrue);
      expect(
        canPromoteSageGuard({
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_promote_members': true,
          },
        }),
        isTrue,
      );
      expect(
        canPromoteSageGuard({
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_promote_members': false,
          },
        }),
        isFalse,
      );
    });

    test('keeps a negative Telegram chat id in the settings deep link', () {
      expect(
        sageGuardSettingsUrl(-1001234567890),
        'https://navo.social/SageGuardBot?start=settings_-1001234567890',
      );
    });

    test('maps resolve, blocked, and network errors without raw details', () {
      expect(
        sageGuardErrorMessage(
          TdError({
            '@type': 'error',
            'code': 400,
            'message': 'USERNAME_NOT_OCCUPIED',
          }),
        ),
        'sageGuardResolveFailed',
      );
      expect(
        sageGuardErrorMessage(
          TdError({
            '@type': 'error',
            'code': 400,
            'message': 'USER_BANNED_IN_CHANNEL',
          }),
        ),
        'sageGuardBotBlocked',
      );
      expect(
        sageGuardErrorMessage(
          TdError({'@type': 'error', 'code': 500, 'message': 'NETWORK_ERROR'}),
        ),
        'sageGuardNetworkFailed',
      );
      expect(
        sageGuardErrorMessage(StateError('secret')),
        'sageGuardActionFailed',
      );
    });
  });

  group('SageGuard integration surfaces', () {
    testWidgets('promotion card renders the Bot and primary action', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 420,
                child: SageGuardPromotionCard(
                  chatId: -1001234567890,
                  title: 'Community',
                  isChannel: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('navo.social/SageGuardBot'), findsOneWidget);
      expect(find.byType(NavoGlassButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('composer and both management pages use the shared entry', () {
      final composer = File('lib/chat/chat_input_bar.dart').readAsStringSync();
      final group = File(
        'lib/chat/group_management_view.dart',
      ).readAsStringSync();
      final channel = File(
        'lib/chat/channel_management_view.dart',
      ).readAsStringSync();

      expect(composer, contains('shouldShowSageGuardEntry('));
      expect(composer, contains('SageGuardEntrySource.composer'));
      expect(group, contains('SageGuardPromotionCard('));
      expect(channel, contains('SageGuardPromotionCard('));
      expect(group, contains('if (_isStaff) ...['));
      expect(channel, contains('if (_isStaff) ...['));
    });

    test('coordinator binds account client recovery and chat identity', () {
      final source = File('lib/chat/sage_guard_entry.dart').readAsStringSync();

      expect(source, contains('recoveryGeneration'));
      expect(source, contains('TdClient.shared.activeSlot == slot'));
      expect(source, contains('TdClient.shared.clientId(slot) == clientId'));
      expect(source, contains('generation == _sageGuardGeneration'));
      expect(source, contains('required this.chatId'));
      expect(source, contains('showBotPermissionSheet('));
      expect(source, contains('clientId: clientId'));
      expect(source, contains('isCurrent: () => transaction.isCurrent'));
      expect(source, isNot(contains('ChatPickerView(')));
    });

    test('all existing locales contain the SageGuard copy', () {
      const files = [
        'en.dart',
        'zh_hans.dart',
        'zh_hant.dart',
        'ja.dart',
        'ko.dart',
        'fr.dart',
        'es.dart',
        'de.dart',
      ];
      const keys = [
        'sageGuardActionFailed',
        'sageGuardBody',
        'sageGuardBotBlocked',
        'sageGuardCta',
        'sageGuardFeatureChannelManagement',
        'sageGuardFeatureManagement',
        'sageGuardFeatureSpam',
        'sageGuardFeatureVerification',
        'sageGuardNetworkFailed',
        'sageGuardOpenBot',
        'sageGuardPermissionBody',
        'sageGuardPermissionTitle',
        'sageGuardRecommended',
        'sageGuardResolveFailed',
        'sageGuardTile',
        'sageGuardTitle',
      ];
      for (final file in files) {
        final source = File('lib/l10n/messages/$file').readAsStringSync();
        for (final key in keys) {
          expect(source, contains("'$key'"), reason: '$file misses $key');
        }
      }
    });
  });
}
