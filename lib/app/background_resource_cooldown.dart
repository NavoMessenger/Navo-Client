import 'dart:async';

/// Two one-shot, cancellable stages for a genuinely hidden app. No polling,
/// page teardown or quality change is needed for a quick trip to another app.
class BackgroundResourceCooldown {
  BackgroundResourceCooldown({
    required this.releaseIdleResources,
    required this.trimColdCaches,
    required this.onError,
    this.decoderGrace = const Duration(seconds: 45),
    this.cacheGrace = const Duration(minutes: 5),
  });

  final Future<void> Function() releaseIdleResources;
  final void Function() trimColdCaches;
  final void Function(Object error, StackTrace stack) onError;
  final Duration decoderGrace;
  final Duration cacheGrace;
  Timer? _decoderTimer;
  Timer? _cacheTimer;
  bool _hidden = false;

  void hide() {
    if (_hidden) return;
    _hidden = true;
    _decoderTimer = Timer(decoderGrace, () {
      _decoderTimer = null;
      if (!_hidden) return;
      unawaited(Future<void>.sync(releaseIdleResources).catchError(onError));
    });
    _cacheTimer = Timer(cacheGrace, () {
      _cacheTimer = null;
      if (!_hidden) return;
      try {
        trimColdCaches();
      } catch (error, stack) {
        onError(error, stack);
      }
    });
  }

  void cancel() {
    _hidden = false;
    _decoderTimer?.cancel();
    _cacheTimer?.cancel();
    _decoderTimer = null;
    _cacheTimer = null;
  }
}
