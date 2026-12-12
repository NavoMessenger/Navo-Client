import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String modelSource;
  late String viewSource;

  setUpAll(() {
    modelSource = File('lib/chat/chat_view_model.dart').readAsStringSync();
    viewSource = File('lib/chat/chat_view.dart').readAsStringSync();
  });

  test('mention and reaction jumps use one viewport owner', () {
    final jumpMethod = viewSource.substring(
      viewSource.indexOf('Future<bool> _locateMessage('),
      viewSource.indexOf('void _flashJumpHighlight('),
    );

    expect(jumpMethod, contains('_session.requestMessage('));
    expect(jumpMethod, isNot(contains('scrollToTarget: true')));
    expect(modelSource, isNot(contains('_revealMessageForJump')));
  });

  test('attention jumps share a guarded handler and commit after landing', () {
    final handler = viewSource.substring(
      viewSource.indexOf('void _jumpToAttention('),
      viewSource.indexOf('bool get _shouldShowNewMessagesBanner'),
    );
    expect(handler, contains('_attentionJumpPending'));
    expect(handler, contains('scope != _session.scope'));
    expect(
      handler.indexOf('completeUnreadMentionJump'),
      greaterThan(handler.indexOf('if (ok)')),
    );
    expect(
      handler.indexOf('completeUnreadReactionJump'),
      greaterThan(handler.indexOf('if (ok)')),
    );
  });

  test('business view delegates geometry to the anchored viewport', () {
    expect(viewSource, contains('AnchoredTranscriptViewport('));
    expect(viewSource, isNot(contains('_scroll.jumpTo(')));
    expect(viewSource, isNot(contains('_scroll.animateTo(')));
    expect(viewSource, isNot(contains('Scrollable.ensureVisible(')));
  });
}
