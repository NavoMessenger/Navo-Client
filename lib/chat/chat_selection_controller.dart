//
//  chat_selection_controller.dart
//
//  Shared multi-select / text-select state for a chat transcript. Extracted
//  from ChatView's State so selection toggles only rebuild the widgets that
//  actually depend on the selection (header, action bar, row checkboxes)
//  instead of the whole transcript.
//

import 'package:flutter/foundation.dart';

class ChatSelectionController extends ChangeNotifier {
  final Set<int> _selectedIds = {};
  int? _anchorId;
  bool _scrollingUp = false;
  int? _textSelectingMessageId;
  String _textSelection = '';
  List<String> _textLinkTargets = const [];
  final Map<int, ValueNotifier<bool>> _textModeByMessage = {};
  final ValueNotifier<int> _textModeRevision = ValueNotifier<int>(0);
  final ValueNotifier<int> _textSelectionRevision = ValueNotifier<int>(0);

  bool get isSelecting => _anchorId != null;
  int? get anchorId => _anchorId;
  bool get scrollingUp => _scrollingUp;
  int? get textSelectingMessageId => _textSelectingMessageId;
  String get textSelection => _textSelection;
  List<String> get textLinkTargets => _textLinkTargets;
  Listenable get textModeListenable => _textModeRevision;
  Listenable get textSelectionListenable => _textSelectionRevision;
  ValueNotifier<bool> _textModeNotifier(int messageId) =>
      _textModeByMessage.putIfAbsent(messageId, () => ValueNotifier(false));
  ValueListenable<bool> textModeForMessage(int messageId) =>
      _textModeNotifier(messageId);
  int get count => _selectedIds.length;
  bool get isEmpty => _selectedIds.isEmpty;

  Set<int> get selectedIds => _selectedIds;

  bool isSelected(int id) => _selectedIds.contains(id);

  void enter(int messageId) {
    _anchorId = messageId;
    _scrollingUp = false;
    _selectedIds
      ..clear()
      ..add(messageId);
    notifyListeners();
  }

  void exit() {
    _anchorId = null;
    _scrollingUp = false;
    _selectedIds.clear();
    notifyListeners();
  }

  void toggleAll(Iterable<int> ids) {
    final list = ids.toList();
    if (list.isEmpty) return;
    final allSelected = list.every(_selectedIds.contains);
    if (allSelected) {
      _selectedIds.removeAll(list);
    } else {
      _selectedIds.addAll(list);
    }
    if (_selectedIds.isEmpty) _anchorId = null;
    notifyListeners();
  }

  void addIds(Iterable<int> ids) {
    final list = ids.where((id) => !_selectedIds.contains(id)).toList();
    if (list.isEmpty) return;
    _selectedIds.addAll(list);
    notifyListeners();
  }

  void setScrollingUp(bool value) {
    if (_scrollingUp == value) return;
    _scrollingUp = value;
    notifyListeners();
  }

  void setTextSelecting(int? messageId) {
    if (_textSelectingMessageId == messageId) return;
    final previousId = _textSelectingMessageId;
    _textSelectingMessageId = messageId;
    _textSelection = '';
    _textLinkTargets = const [];
    if (previousId != null) {
      _textModeByMessage[previousId]?.value = false;
    }
    if (messageId != null) {
      _textModeNotifier(messageId).value = true;
    }
    _textModeRevision.value++;
    _notifyTextSelection();
  }

  void setTextSelection(String text) {
    if (_textSelection == text) return;
    _textSelection = text;
    _notifyTextSelection();
  }

  void setTextLinkTargets(List<String> targets) {
    if (listEquals(_textLinkTargets, targets)) return;
    _textLinkTargets = List<String>.unmodifiable(targets);
    _notifyTextSelection();
  }

  void _notifyTextSelection() {
    _textSelectionRevision.value++;
  }

  @override
  void dispose() {
    for (final mode in _textModeByMessage.values) {
      mode.dispose();
    }
    _textModeByMessage.clear();
    _textModeRevision.dispose();
    _textSelectionRevision.dispose();
    super.dispose();
  }
}
