import 'package:flutter/foundation.dart';

enum ComposerPanel { none, function, mediaPicker, voice }

/// UI-only state for the chat composer. Text/selection state stays in the
/// [TextEditingController]; this controller owns panel visibility, recording,
/// suggestions, and preview flags that used to rebuild the composer through
/// [State.setState].
class ChatComposerController extends ChangeNotifier {
  bool _hasText = false;
  ComposerPanel _panel = ComposerPanel.none;
  bool _mediaPickerPointerInside = false;
  bool _desktopRecorderReady = false;
  bool _recording = false;
  bool _recordCancelled = false;
  double _elapsed = 0;
  int _mentionHighlight = 0;
  int _mentionSearchSeq = 0;
  int _commandHighlight = 0;
  String _inlineQueryText = '';
  int _inlineHighlight = 0;
  int _inlineSearchSeq = 0;
  bool _inlineLoading = false;
  String _inlineNextOffset = '';
  bool _wantSoftKeyboard = false;
  bool _previewDisabled = false;
  bool _previewLoading = false;

  bool get hasText => _hasText;
  ComposerPanel get panel => _panel;
  bool get mediaPickerPointerInside => _mediaPickerPointerInside;
  bool get desktopRecorderReady => _desktopRecorderReady;
  bool get recording => _recording;
  bool get recordCancelled => _recordCancelled;
  double get elapsed => _elapsed;
  int get mentionHighlight => _mentionHighlight;
  int get mentionSearchSeq => _mentionSearchSeq;
  int get commandHighlight => _commandHighlight;
  String get inlineQueryText => _inlineQueryText;
  int get inlineHighlight => _inlineHighlight;
  int get inlineSearchSeq => _inlineSearchSeq;
  bool get inlineLoading => _inlineLoading;
  String get inlineNextOffset => _inlineNextOffset;
  bool get wantSoftKeyboard => _wantSoftKeyboard;
  bool get previewDisabled => _previewDisabled;
  bool get previewLoading => _previewLoading;

  void setHasText(bool value) {
    if (_hasText == value) return;
    _hasText = value;
    notifyListeners();
  }

  void setPanel(ComposerPanel value) {
    if (_panel == value) return;
    _panel = value;
    notifyListeners();
  }

  void setMediaPickerPointerInside(bool value) {
    if (_mediaPickerPointerInside == value) return;
    _mediaPickerPointerInside = value;
    notifyListeners();
  }

  void setDesktopRecorderReady(bool value) {
    if (_desktopRecorderReady == value) return;
    _desktopRecorderReady = value;
    notifyListeners();
  }

  void setRecording(bool value) {
    if (_recording == value) return;
    _recording = value;
    notifyListeners();
  }

  void setRecordCancelled(bool value) {
    if (_recordCancelled == value) return;
    _recordCancelled = value;
    notifyListeners();
  }

  void setElapsed(double value) {
    if (_elapsed == value) return;
    _elapsed = value;
    notifyListeners();
  }

  void setMentionHighlight(int value) {
    if (_mentionHighlight == value) return;
    _mentionHighlight = value;
    notifyListeners();
  }

  void setMentionSearchSeq(int value) {
    if (_mentionSearchSeq == value) return;
    _mentionSearchSeq = value;
    notifyListeners();
  }

  void setCommandHighlight(int value) {
    if (_commandHighlight == value) return;
    _commandHighlight = value;
    notifyListeners();
  }

  void setInlineQueryText(String value) {
    if (_inlineQueryText == value) return;
    _inlineQueryText = value;
    notifyListeners();
  }

  void setInlineHighlight(int value) {
    if (_inlineHighlight == value) return;
    _inlineHighlight = value;
    notifyListeners();
  }

  void setInlineSearchSeq(int value) {
    if (_inlineSearchSeq == value) return;
    _inlineSearchSeq = value;
    notifyListeners();
  }

  void setInlineLoading(bool value) {
    if (_inlineLoading == value) return;
    _inlineLoading = value;
    notifyListeners();
  }

  void setInlineNextOffset(String value) {
    if (_inlineNextOffset == value) return;
    _inlineNextOffset = value;
    notifyListeners();
  }

  void setWantSoftKeyboard(bool value) {
    if (_wantSoftKeyboard == value) return;
    _wantSoftKeyboard = value;
    notifyListeners();
  }

  void setPreviewDisabled(bool value) {
    if (_previewDisabled == value) return;
    _previewDisabled = value;
    notifyListeners();
  }

  void setPreviewLoading(bool value) {
    if (_previewLoading == value) return;
    _previewLoading = value;
    notifyListeners();
  }
}
