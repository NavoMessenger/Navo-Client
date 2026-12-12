import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_selection_controller.dart';

void main() {
  test('enter/exit toggles selection state and notifies', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    var notifications = 0;
    c.addListener(() => notifications++);

    expect(c.isSelecting, isFalse);
    c.enter(10);
    expect(c.isSelecting, isTrue);
    expect(c.anchorId, 10);
    expect(c.count, 1);
    expect(c.isSelected(10), isTrue);
    expect(notifications, 1);

    c.exit();
    expect(c.isSelecting, isFalse);
    expect(c.count, 0);
    expect(notifications, 2);
  });

  test('toggleAll adds/removes and clears anchor when empty', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    c.enter(1);
    c.toggleAll([1, 2, 3]);
    expect(c.isSelected(1), isTrue);
    expect(c.isSelected(2), isTrue);
    expect(c.isSelected(3), isTrue);
    expect(c.anchorId, isNotNull);

    c.toggleAll([1, 2, 3]);
    expect(c.count, 0);
    expect(c.isSelecting, isFalse, reason: 'anchor clears when empty');
  });

  test('text selection state updates with change detection', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    var structuralNotifications = 0;
    var modeNotifications = 0;
    var textNotifications = 0;
    c.addListener(() => structuralNotifications++);
    c.textModeListenable.addListener(() => modeNotifications++);
    c.textSelectionListenable.addListener(() => textNotifications++);

    c.setTextSelecting(5);
    expect(c.textSelectingMessageId, 5);
    c.setTextSelection('hello');
    expect(c.textSelection, 'hello');
    c.setTextSelection('hello'); // no change -> no notify
    expect(structuralNotifications, 0);
    expect(modeNotifications, 1);
    expect(textNotifications, 2);

    c.setTextSelecting(null);
    expect(c.textSelectingMessageId, isNull);
    expect(c.textSelection, isEmpty);
    expect(structuralNotifications, 0);
    expect(modeNotifications, 2);
    expect(textNotifications, 3);
  });

  test('dragging text never notifies structural chat listeners', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    var structuralNotifications = 0;
    var textNotifications = 0;
    c.addListener(() => structuralNotifications++);
    c.textSelectionListenable.addListener(() => textNotifications++);

    for (var i = 1; i <= 50; i++) {
      c.setTextSelection('selected text'.substring(0, i.clamp(1, 13)));
    }

    expect(structuralNotifications, 0);
    expect(textNotifications, 13);
  });

  test('link targets only notify their local region when content changes', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    var structuralNotifications = 0;
    var textNotifications = 0;
    c.addListener(() => structuralNotifications++);
    c.textSelectionListenable.addListener(() => textNotifications++);

    c.setTextLinkTargets(const ['https://example.com']);
    c.setTextLinkTargets(const ['https://example.com']);

    expect(c.textLinkTargets, const ['https://example.com']);
    expect(structuralNotifications, 0);
    expect(textNotifications, 1);
  });

  test('text mode only notifies the previous and current message rows', () {
    final c = ChatSelectionController();
    var first = 0;
    var second = 0;
    var unrelated = 0;
    c.textModeForMessage(1).addListener(() => first++);
    c.textModeForMessage(2).addListener(() => second++);
    c.textModeForMessage(3).addListener(() => unrelated++);

    c.setTextSelecting(1);
    expect((c.textModeForMessage(1)).value, isTrue);
    expect((c.textModeForMessage(2)).value, isFalse);
    expect([first, second, unrelated], [1, 0, 0]);

    c.setTextSelecting(2);
    expect((c.textModeForMessage(1)).value, isFalse);
    expect((c.textModeForMessage(2)).value, isTrue);
    expect([first, second, unrelated], [2, 1, 0]);
    c.dispose();
  });

  test('addIds only notifies when something was added', () {
    final c = ChatSelectionController();
    addTearDown(c.dispose);
    c.enter(1);
    var notifications = 0;
    c.addListener(() => notifications++);

    c.addIds([2, 3]);
    expect(c.count, 3);
    expect(notifications, 1);
    c.addIds([2]); // already selected
    expect(notifications, 1);
  });
}
