import 'dart:async';
import 'dart:io';

/// Opt-in, short-lived iPhone diagnostic. Only fixed stage names can be
/// recorded. No identifiers, timestamps, errors, clipboard or chat data.
enum AiStep {
  started,
  invalidated,
  configuredGroup,
  disabled,
  outgoing,
  stale,
  other,
  candidate,
  noSender,
  protectedChat,
  self,
  nonUser,
  notGroup,
  noMatch,
  mention,
  reply,
  differentThread,
  busy,
  checking,
  excluded,
  generating,
  ready,
  displayed,
  hiddenTopic,
  failed,
  account,
  missingModel,
  modelTimeout,
  network,
  limited,
  server,
  emptyReply,
  modelStarted,
  modelConnected,
  modelText,
  modelFinished,
  rejected,
  statusVisible,
  settingsOpened,
  pasteMenu,
  pasteTap,
  restoring,
  reading,
  staleTarget,
  changed,
  text,
  empty,
  inserted,
  retained,
  lost,
  fallback,
  error,
  timeout,
}

const _until = int.fromEnvironment('NAVO_AI_CHECK_UNTIL');
final _steps = <AiStep>[];
Future<void> _pending = Future.value();

void aiStep(AiStep step) {
  if (_until == 0 ||
      !Platform.isIOS ||
      DateTime.now().millisecondsSinceEpoch >= _until * 1000)
    return;
  if (_steps.lastOrNull == step) return;
  _steps.add(step);
  if (_steps.length > 64) _steps.removeAt(0);
  _pending = _pending.then((_) async {
    try {
      await File(
        '${Directory.systemTemp.path}/navo-ai-check-v1.txt',
      ).writeAsString(_steps.map((s) => s.name).join(' '));
    } on FileSystemException {
      // Diagnostics must never interfere with input or reply delivery.
    }
  });
}
