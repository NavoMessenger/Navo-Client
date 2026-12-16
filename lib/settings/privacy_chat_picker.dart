import 'package:flutter/material.dart';
import '../chat/chat_picker_view.dart';

class PrivacyChatPickerPage extends StatelessWidget {
  const PrivacyChatPickerPage({
    super.key,
    required this.title,
    this.initiallySelected = const <int>{},
  });

  final String title;
  final Set<int> initiallySelected;

  @override
  Widget build(BuildContext context) =>
      ChatPickerView(title: title, initiallySelected: initiallySelected);
}
