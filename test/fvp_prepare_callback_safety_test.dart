import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prepare callback never re-enters MDK mediaInfo conversion', () {
    final source = File(
      'packages/fvp/lib/src/callbacks.cpp',
    ).readAsStringSync();
    final prepareStart = source.indexOf('static bool prepareImpl(');
    final seekStart = source.indexOf('FVP_EXPORT bool MdkSeek(', prepareStart);

    expect(prepareStart, greaterThanOrEqualTo(0));
    expect(seekStart, greaterThan(prepareStart));
    final prepareBody = source.substring(prepareStart, seekStart);
    expect(prepareBody, isNot(contains('->mediaInfo()')));
    expect(
      prepareBody,
      contains('Dart refreshes the live flag from mediaInfo'),
    );
  });

  test('all four native targets share the protected callback bridge', () {
    for (final path in <String>[
      'packages/fvp/android/CMakeLists.txt',
      'packages/fvp/windows/CMakeLists.txt',
    ]) {
      expect(
        File(path).readAsStringSync(),
        contains('../lib/src/callbacks.cpp'),
        reason: path,
      );
    }

    final callbackIncludes = {
      'darwin/Classes/callbacks.cpp': '../../lib/src/callbacks.cpp',
      'darwin/fvp/Sources/fvp/callbacks.cpp':
          '../../../../lib/src/callbacks.cpp',
    };
    for (final entry in callbackIncludes.entries) {
      final source = File('packages/fvp/${entry.key}');
      expect(source.readAsStringSync(), contains('#include "${entry.value}"'));
      expect(
        File('${source.parent.path}/${entry.value}').lengthSync(),
        greaterThan(0),
      );
    }
    expect(
      File('packages/fvp/darwin/Classes/FvpPlugin.mm').readAsStringSync(),
      contains('&MdkPrepareWithBoost'),
    );
    expect(
      File(
        'packages/fvp/darwin/fvp/Sources/fvp/FvpPlugin.mm',
      ).readAsStringSync(),
      contains('#import "../../../Classes/FvpPlugin.mm"'),
    );
  });

  test('live status is refreshed only after MediaStatus.loaded', () {
    final source = File(
      'packages/fvp/lib/src/video_player_mdk.dart',
    ).readAsStringSync();
    final loadedTransition = source.indexOf(
      'newValue.test(mdk.MediaStatus.loaded)',
      source.indexOf('MdkVideoPlayer()'),
    );
    final liveRefresh = source.indexOf(
      'updateLiveStatus(loadedMediaInfo);',
      loadedTransition,
    );

    expect(loadedTransition, greaterThanOrEqualTo(0));
    expect(liveRefresh, greaterThan(loadedTransition));
  });
}
