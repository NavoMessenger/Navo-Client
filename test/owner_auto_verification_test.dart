import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/resource/owner_auto_verification.dart';

class BindingFixture {
  final verification = OwnerAutoVerification();
  final calls = <String>[];
  bool current = true, bot = true, blocked = false, refreshFails = false;
  String? token;
  String link = 'https://t.me/test_bot?start=navo_1234567890abcdef';
  int starts = 0, polls = 0, saves = 0, telegramId = 42;
  int activeUserId = 42;
  bool missingToken = false, expiredSession = false;
  final results = <String>[];
  Completer<void>? pollGate;

  Future<bool> run({
    Future<bool> Function(Uri)? manualStart,
    Duration timeout = const Duration(seconds: 2),
  }) => verification.ensure(
    key: 12,
    manualStart: manualStart,
    isCurrent: () => current,
    expectedUserId: 42,
    timeout: timeout,
    query: (request) async {
      final type = request['@type'] as String;
      calls.add(type);
      return switch (type) {
        'getMe' => {'id': activeUserId},
        'searchPublicChat' => {
          'id': 91,
          'type': {'@type': 'chatTypePrivate', 'user_id': 91},
        },
        'getUser' => {
          'type': {'@type': bot ? 'userTypeBot' : 'userTypeRegular'},
        },
        'sendBotStartMessage' => {'@type': blocked ? 'error' : 'message'},
        _ => throw StateError('Unexpected request'),
      };
    },
    readToken: (_) async {
      if (refreshFails) throw StateError('Expired credential');
      return token;
    },
    begin: (fresh, valid) async {
      starts++;
      if (starts > 1) expect(fresh, isTrue);
      return (code: '1234567890abcdef', url: link);
    },
    poll: (_) async {
      polls++;
      await pollGate?.future;
      final status = results.isEmpty ? 'confirmed' : results.removeAt(0);
      return (
        status: status,
        token: missingToken ? '' : 'access-token',
        refreshToken: 'refresh-token',
        expiresAt: expiredSession ? 1 : 4102444800,
        tgUserId: telegramId,
        username: 'test',
      );
    },
    save: (result, valid) async {
      expect(valid(), isTrue);
      saves++;
      token = result.token;
      return true;
    },
    pause: () async {},
  );
}

void main() {
  test(
    'manual proof validates the selected user without foreground bot actions',
    () async {
      final f = BindingFixture();
      expect(
        await f.run(manualStart: (link) async => link.toString() == f.link),
        isTrue,
      );
      expect(f.calls, ['getMe', 'getMe']);
      final wrong = BindingFixture()..telegramId = 987;
      expect(await wrong.run(manualStart: (_) async => true), isFalse);
      expect(wrong.saves, 0);
      final cancelled = BindingFixture();
      expect(await cancelled.run(manualStart: (_) async => false), isFalse);
      expect(cancelled.polls, 0);
      final malformed = BindingFixture()..link = 'https://example.org';
      expect(
        await malformed.run(manualStart: (_) async => fail('invalid link')),
        isFalse,
      );
    },
  );
  test('coalesces proof requests and reuses the verified credential', () async {
    final f = BindingFixture()..pollGate = Completer<void>();
    final first = f.run();
    final duplicate = f.run();
    expect(identical(first, duplicate), isTrue);
    f.pollGate!.complete();
    expect(await first, isTrue);
    expect(f.starts, 1);
    expect(f.saves, 1);
    expect(f.calls, [
      'getMe',
      'searchPublicChat',
      'getUser',
      'sendBotStartMessage',
      'getMe',
    ]);
    expect(await f.run(), isTrue);
    expect(f.starts, 1);
  });

  test('failed refresh falls back to a fresh bot proof', () async {
    final f = BindingFixture()..refreshFails = true;
    expect(await f.run(), isTrue);
    expect(f.saves, 1);
  });

  for (final status in ['expired', 'unknown']) {
    test('$status challenge is replaced once', () async {
      final f = BindingFixture()..results.add(status);
      expect(await f.run(), isTrue);
      expect(f.starts, 2);
      expect(f.saves, 1);
    });
  }

  test('another Telegram identity cannot be saved', () async {
    final f = BindingFixture()..telegramId = 43;
    expect(await f.run(), isFalse);
    expect(f.saves, 0);
  });

  test(
    'reauthorization on the same TDLib client cannot save the old identity',
    () async {
      final f = BindingFixture()..pollGate = Completer<void>();
      final operation = f.run();
      while (f.polls == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      f.activeUserId = 43;
      f.pollGate!.complete();
      expect(await operation, isFalse);
      expect(f.saves, 0);
    },
  );

  test('incomplete or expired sessions are never accepted', () async {
    for (final f in [
      BindingFixture()..missingToken = true,
      BindingFixture()..expiredSession = true,
    ]) {
      expect(await f.run(), isFalse);
      expect(f.saves, 0);
    }
  });

  for (final scenario in ['blocked bot', 'not a bot', 'invalid link']) {
    test('$scenario fails without committing a credential', () async {
      final f = BindingFixture();
      if (scenario == 'blocked bot') f.blocked = true;
      if (scenario == 'not a bot') f.bot = false;
      if (scenario == 'invalid link') f.link = 'https://example.com/bot';
      expect(await f.run(), isFalse);
      expect(f.polls, 0);
      expect(f.saves, 0);
    });
  }

  for (final scenario in ['account switch', 'cancel', 'timeout']) {
    test('$scenario discards a late server confirmation', () async {
      final f = BindingFixture()..pollGate = Completer<void>();
      final operation = f.run(timeout: const Duration(milliseconds: 30));
      while (f.polls == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      if (scenario == 'account switch') f.current = false;
      if (scenario == 'cancel') f.verification.cancel();
      if (scenario == 'timeout') expect(await operation, isFalse);
      f.pollGate!.complete();
      expect(await operation, isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(f.saves, 0);
    });
  }
}
