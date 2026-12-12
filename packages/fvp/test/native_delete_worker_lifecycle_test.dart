import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/src/player.dart';

void main() {
  tearDown(NativePlayerDeleteWorker.shutdown);

  test('native delete worker exits idempotently and restarts lazily', () async {
    await NativePlayerDeleteWorker.startForTesting();
    expect(NativePlayerDeleteWorker.isRunning, isTrue);

    final first = NativePlayerDeleteWorker.shutdown();
    final second = NativePlayerDeleteWorker.shutdown();
    expect(identical(first, second), isTrue);
    await Future.wait([first, second]);
    expect(NativePlayerDeleteWorker.isRunning, isFalse);
    expect(NativePlayerDeleteWorker.pendingCount, 0);

    await NativePlayerDeleteWorker.startForTesting();
    expect(NativePlayerDeleteWorker.isRunning, isTrue);
    await NativePlayerDeleteWorker.shutdown();
    expect(NativePlayerDeleteWorker.isRunning, isFalse);
  });
}
