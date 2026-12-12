import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/profile/profile_load_coordinator.dart';

void main() {
  test(
    'user renders without waiting for full info, photos, chat or gifts',
    () async {
      final full = Completer<Map<String, dynamic>?>();
      final gifts = Completer<Map<String, dynamic>?>();
      final idle = <void Function()>[];
      final received = <ProfileLoadPart>[];
      final loader = ProfileLoadCoordinator(
        isCurrent: () => true,
        schedule: (_, work) => idle.add(work),
      );
      var completed = false;
      final loading = loader.load(
        primary: {
          ProfileLoadPart.user: () async => {'id': 1},
          ProfileLoadPart.full: () => full.future,
        },
        supplementary: {ProfileLoadPart.gifts: () => gifts.future},
        onResult: (part, _) => received.add(part),
        onPrimaryComplete: () => completed = true,
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, [ProfileLoadPart.user]);
      expect(idle, hasLength(1));
      full.complete({'bio': 'test'});
      await loading;
      expect(completed, isTrue);
      expect(gifts.isCompleted, isFalse);
      idle.single();
      gifts.complete({'gifts': []});
      await Future<void>.delayed(Duration.zero);
      expect(received.last, ProfileLoadPart.gifts);
      loader.dispose();
    },
  );
  test(
    'account A/B/A and replaced requests cannot commit old results',
    () async {
      var current = true;
      final late = Completer<Map<String, dynamic>?>();
      final received = <int>[];
      final loader = ProfileLoadCoordinator(
        isCurrent: () => current,
        schedule: (_, work) => work(),
      );
      Future<void> load(ProfilePartRequest request) => loader.load(
        primary: {ProfileLoadPart.user: request},
        supplementary: {},
        onResult: (_, value) => received.add(value!['id'] as int),
        onPrimaryComplete: () {},
      );
      final first = load(() => late.future);
      await load(() async => {'id': 2});
      late.complete({'id': 1});
      await first;
      expect(received, [2]);
      current = false;
      await load(() async => {'id': 3});
      expect(received, [2]);
      loader.dispose();
    },
  );
  test('dispose cancels queued requests and pending results', () async {
    final late = Completer<Map<String, dynamic>?>();
    final idle = <void Function()>[];
    var calls = 0;
    final loader = ProfileLoadCoordinator(
      isCurrent: () => true,
      schedule: (_, work) => idle.add(work),
    );
    final loading = loader.load(
      primary: {ProfileLoadPart.user: () => late.future},
      supplementary: {
        ProfileLoadPart.photos: () async {
          calls++;
          return {};
        },
      },
      onResult: (_, _) => calls++,
      onPrimaryComplete: () => calls++,
    );
    loader.dispose();
    idle.single();
    late.complete({});
    await loading;
    expect(calls, 0);
  });
}
