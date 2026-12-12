import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cold-start gates are owned by the router redirect', () {
    final main = File('lib/main.dart').readAsStringSync();
    final router = File('lib/app/navo_router.dart').readAsStringSync();

    expect(main, contains('MaterialApp.router('));
    expect(main, contains('Selector2<'));
    expect(main, contains('startupSelectionResolved'));
    expect(main, contains('StartupSplashReleaseGate(child: app)'));
    expect(router, contains('refreshListenable: auth'));
    expect(router, contains('redirect: (context, state)'));
    expect(router, contains('step is! AuthReady'));
    expect(
      main,
      isNot(
        contains(
          'Consumer3<ThemeController, AccountStore, AppLocaleController>',
        ),
      ),
    );
  });

  test(
    'chat first frame avoids eager skeleton and duplicate settle rebuilds',
    () {
      final source = File('lib/chat/chat_view.dart').readAsStringSync();
      final stateStart = source.indexOf('class _ChatViewState');
      final initStart = source.indexOf('void initState()', stateStart);
      final initEnd = source.indexOf(
        'void _retainTabBarSuppression()',
        initStart,
      );
      expect(initStart, greaterThanOrEqualTo(0));
      expect(initEnd, greaterThan(initStart));
      final init = source.substring(initStart, initEnd);
      expect(source, isNot(contains('_scheduleChromeSettle')));
      expect(init, contains('Duration(milliseconds: 240)'));
      expect(init, isNot(contains('\n    _skeletonVisible = true;')));
      expect(source, contains('_skeletonDelayTimer?.cancel()'));

      final model = File('lib/chat/chat_view_model.dart').readAsStringSync();
      final snapshotFastPath = model.indexOf(
        'if (_hasInitialReadSnapshot && !isThreadMode)',
      );
      final serializedHeaderWait = model.indexOf(
        'await headerFuture;',
        snapshotFastPath,
      );
      expect(snapshotFastPath, greaterThanOrEqualTo(0));
      expect(serializedHeaderWait, greaterThan(snapshotFastPath));
      expect(model, contains('_primeCachedHeaderForFirstFrame()'));
      expect(model, contains("'only_local': true"));
      expect(
        model,
        contains('_refreshInitialLatestPageFromNetwork(lifecycle)'),
      );
      final completionStart = model.indexOf(
        'Future<void> _completeInitialHistory(',
      );
      final completionEnd = model.indexOf(
        'Future<void>? _targetContextTask;',
        completionStart,
      );
      final completion = model.substring(completionStart, completionEnd);
      expect(completion, contains('await loadOlder()'));
      expect(
        completion.indexOf('await _refreshInitialLatestPageFromNetwork'),
        lessThan(completion.indexOf('await loadOlder()')),
      );
      expect(model, contains('_startHeaderEnrichment(_initialChatSnapshot!)'));

      final chatList = File('lib/chats/chat_list_view.dart').readAsStringSync();
      expect(chatList, contains('initialChat: chat'));
    },
  );
}
