import 'package:flutter/foundation.dart';

/// A recording interrupted by a call stays attached to its original composer.
typedef VoicePreviewScope = ({int slot, int clientId, int chatId, int topicId});

class PendingVoicePreview {
  const PendingVoicePreview(
    this.path,
    this.duration, {
    this.waveform = '',
    this.once = false,
  });
  final String path;
  final int duration;
  final String waveform;
  final bool once;
}

class PendingVoicePreviews extends ChangeNotifier {
  static final shared = PendingVoicePreviews();
  final Map<VoicePreviewScope, List<PendingVoicePreview>> _items = {};
  List<PendingVoicePreview> forScope(VoicePreviewScope scope) =>
      List.unmodifiable(_items[scope] ?? const []);
  void save(VoicePreviewScope scope, PendingVoicePreview recording) {
    (_items[scope] ??= []).add(recording);
    notifyListeners();
  }

  void remove(VoicePreviewScope scope, PendingVoicePreview recording) {
    _items[scope]?.remove(recording);
    if (_items[scope]?.isEmpty ?? false) _items.remove(scope);
    notifyListeners();
  }
}
