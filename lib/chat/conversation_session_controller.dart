import 'dart:async';

import 'package:flutter/foundation.dart';

enum ConversationKind { chat, forum, comments, direct, posts }

enum ConversationIntent { latest, unread, restore, message, outgoing }

enum ConversationPhase {
  waitingData,
  positioning,
  readable,
  failed,
  cancelled,
  disposed,
}

enum ConversationFailure { network, unavailable, layout }

enum ConversationLoadResult { ready, unavailable, transientFailure, cancelled }

class ConversationSessionDataSource {
  const ConversationSessionDataSource({
    required this.rowForMessage,
    required this.loadMessage,
    required this.loadLatest,
    required this.needsLatestWindow,
    required this.latestCommitted,
  });
  final Object? Function(int messageId) rowForMessage;
  final Future<ConversationLoadResult> Function(
    int messageId,
    bool Function() current,
  )
  loadMessage;
  final Future<ConversationLoadResult> Function(bool Function() current)
  loadLatest;
  final bool Function() needsLatestWindow;
  final VoidCallback latestCommitted;
}

@immutable
class ConversationScope {
  const ConversationScope({
    required this.accountId,
    required this.clientId,
    required this.chatId,
    this.kind = ConversationKind.chat,
    this.topicId = 0,
  });
  final String accountId;
  final int clientId, chatId, topicId;
  final ConversationKind kind;
  @override
  bool operator ==(Object other) =>
      other is ConversationScope &&
      accountId == other.accountId &&
      clientId == other.clientId &&
      chatId == other.chatId &&
      kind == other.kind &&
      topicId == other.topicId;
  @override
  int get hashCode => Object.hash(accountId, clientId, chatId, kind, topicId);
}

@immutable
class ConversationAnchor {
  const ConversationAnchor(this.rowId, this.offset);
  final Object rowId;
  final double offset;
}

@immutable
class ConversationCommand {
  const ConversationCommand(
    this.version,
    this.intent, {
    this.rowId,
    this.offset = 0,
    this.animate = false,
    this.messageId,
    this.dataReady = true,
  });
  final int version;
  final ConversationIntent intent;
  final Object? rowId;
  final double offset;
  final bool animate;
  final int? messageId;
  final bool dataReady;
  bool get followsLatest =>
      intent == ConversationIntent.latest ||
      intent == ConversationIntent.outgoing;
}

@immutable
class ViewportExposure {
  const ViewportExposure({
    required this.version,
    required this.rows,
    required this.messageIds,
    required this.atLatest,
    required this.atOldest,
  });
  final int version;
  final List<ConversationAnchor> rows;
  final List<int> messageIds;
  final bool atLatest, atOldest;
}

/// The only owner of conversation viewport intent. It has no pixel APIs and
/// does not infer a user's gesture from a programmatic ScrollPosition update.
class ConversationSessionController extends ChangeNotifier {
  ConversationSessionDataSource? dataSource;
  bool _previousFollowingLatest = true;
  ConversationScope? _scope;
  ConversationScope? get scope => _scope;
  ConversationPhase phase = ConversationPhase.waitingData;
  ConversationFailure? failure;
  ConversationCommand? command;
  ConversationCommand? failedCommand;
  ViewportExposure? exposure;
  int version = 0;
  bool hasReadableContent = false;
  bool followingLatest = true;
  bool get disposed => phase == ConversationPhase.disposed;
  Completer<bool>? _completion;
  Timer? _layoutDeadline;
  final ValueNotifier<ViewportExposure?> visible = ValueNotifier(null);

  void changeScope(ConversationScope scope) {
    if (_scope == scope || disposed) return;
    _cancel();
    _scope = scope;
    phase = ConversationPhase.waitingData;
    hasReadableContent = false;
    followingLatest = true;
    failure = null;
    command = null;
    failedCommand = null;
    exposure = null;
    visible.value = null;
    notifyListeners();
  }

  void retry() {
    if (disposed) return;
    _cancel();
    command = null;
    failure = null;
    phase = ConversationPhase.waitingData;
    notifyListeners();
  }

  Future<bool> dispatch(
    ConversationIntent intent, {
    Object? rowId,
    double offset = 0,
    bool animate = false,
    int? messageId,
    bool awaitingData = false,
  }) {
    if (disposed) return Future.value(false);
    _previousFollowingLatest = followingLatest;
    _cancel();
    final completion = _completion = Completer<bool>();
    command = ConversationCommand(
      version,
      intent,
      rowId: rowId,
      offset: offset,
      animate: animate && hasReadableContent,
      messageId: messageId,
      dataReady: !awaitingData,
    );
    followingLatest = command!.followsLatest;
    phase = awaitingData
        ? ConversationPhase.waitingData
        : ConversationPhase.positioning;
    failedCommand = null;
    failure = null;
    notifyListeners();
    return completion.future;
  }

  Future<bool> requestMessage(
    int messageId, {
    bool animate = false,
    double? restoreOffset,
  }) async {
    final source = dataSource!;
    var row = source.rowForMessage(messageId);
    final completion = dispatch(
      restoreOffset == null
          ? ConversationIntent.message
          : ConversationIntent.restore,
      rowId: row,
      messageId: messageId,
      offset: restoreOffset ?? 0,
      awaitingData: row == null,
      animate: animate,
    );
    final token = version;
    if (row == null) {
      final result = await _load(
        () => source.loadMessage(messageId, () => owns(token)),
      );
      if (!owns(token)) return false;
      if (result == ConversationLoadResult.cancelled) {
        _cancel();
        command = null;
        phase = hasReadableContent
            ? ConversationPhase.readable
            : ConversationPhase.cancelled;
        followingLatest = _previousFollowingLatest;
        notifyListeners();
        return false;
      }
      if (result != ConversationLoadResult.ready) {
        fail(
          token,
          result == ConversationLoadResult.unavailable
              ? ConversationFailure.unavailable
              : ConversationFailure.network,
        );
        return false;
      }
      row = source.rowForMessage(messageId);
    }
    if (row == null) {
      fail(token, ConversationFailure.unavailable);
      return false;
    }
    resolveTarget(token, row);
    return completion;
  }

  Future<bool> requestLatest({bool outgoing = false}) async {
    final source = dataSource!;
    final waiting = source.needsLatestWindow();
    final completion = dispatch(
      outgoing ? ConversationIntent.outgoing : ConversationIntent.latest,
      awaitingData: waiting,
    );
    final token = version;
    if (waiting) {
      final result = await _load(() => source.loadLatest(() => owns(token)));
      if (!owns(token)) return false;
      if (result == ConversationLoadResult.cancelled) {
        _cancel();
        command = null;
        phase = hasReadableContent
            ? ConversationPhase.readable
            : ConversationPhase.cancelled;
        followingLatest = _previousFollowingLatest;
        notifyListeners();
        return false;
      }
      if (result != ConversationLoadResult.ready) {
        fail(
          token,
          result == ConversationLoadResult.unavailable
              ? ConversationFailure.unavailable
              : ConversationFailure.network,
        );
        return false;
      }
    }
    if (!owns(token)) return false;
    source.latestCommitted();
    if (waiting) resolveTarget(token, null);
    return completion;
  }

  Future<ConversationLoadResult> _load(
    Future<ConversationLoadResult> Function() query,
  ) async {
    try {
      return await query();
    } catch (_) {
      return ConversationLoadResult.transientFailure;
    }
  }

  void resolveTarget(int token, Object? rowId) {
    if (!owns(token) || command == null) return;
    final previous = command!;
    command = ConversationCommand(
      token,
      previous.intent,
      rowId: rowId,
      offset: previous.offset,
      animate: previous.animate,
      messageId: previous.messageId,
    );
    phase = ConversationPhase.positioning;
    notifyListeners();
  }

  bool owns(int token) => !disposed && token == version;

  /// Started by the viewport only once data for this command is available.
  void layoutStarted(int token) {
    if (!owns(token) ||
        phase != ConversationPhase.positioning ||
        _layoutDeadline != null)
      return;
    _layoutDeadline = Timer(
      const Duration(seconds: 2),
      () => fail(token, ConversationFailure.layout),
    );
  }

  void fail(int token, ConversationFailure reason) {
    if (!owns(token)) return;
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    failure = reason;
    followingLatest = _previousFollowingLatest;
    failedCommand = command;
    phase = hasReadableContent
        ? ConversationPhase.readable
        : ConversationPhase.failed;
    if (_completion?.isCompleted == false) _completion!.complete(false);
    _completion = null;
    command = null;
    notifyListeners();
  }

  void commitLayout(ViewportExposure value, {required bool landed}) {
    if (!owns(value.version)) return;
    exposure = value;
    visible.value = value;
    if (!landed || phase != ConversationPhase.positioning) return;
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    hasReadableContent = true;
    phase = ConversationPhase.readable;
    failure = null;
    if (_completion?.isCompleted == false) _completion!.complete(true);
    _completion = null;
    notifyListeners();
  }

  void userScrollStarted() {
    if (disposed) return;
    _cancel();
    command = null;
    followingLatest = false;
    // A user takes over an already laid-out viewport, never a blank spinner.
    if (exposure != null) hasReadableContent = true;
    phase = hasReadableContent
        ? ConversationPhase.readable
        : ConversationPhase.waitingData;
    failure = null;
    notifyListeners();
  }

  void userScrollEnded({required bool atLatest}) {
    if (disposed) return;
    followingLatest = atLatest;
  }

  void _cancel() {
    version++;
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    if (_completion?.isCompleted == false) _completion!.complete(false);
    _completion = null;
  }

  @override
  void dispose() {
    if (disposed) return;
    _cancel();
    phase = ConversationPhase.disposed;
    dataSource = null;
    visible.dispose();
    super.dispose();
  }
}
