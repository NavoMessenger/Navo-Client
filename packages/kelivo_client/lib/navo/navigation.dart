import 'package:flutter/material.dart';

enum MessageCommand { copy, select, edit, delete }

/// Fit Navo's navigation into the conversation toolbar. Keep upstream title,
/// drawer, minimap, temporary chat and desktop side-panel controls.
class ClientNavigation extends InheritedWidget {
  const ClientNavigation({
    super.key,
    required this.back,
    required this.buildMenu,
    required this.messageMenu,
    required this.outgoing,
    required this.composer,
    required this.newChat,
    required this.card,
    required this.row,
    required this.budget,
    required this.budgetLabel,
    required this.openBudget,
    this.openTelegram,
    this.openRecords,
    required this.header,
    required this.pill,
    required this.content,
    this.starter,
    this.failure,
    required super.child,
  });
  final Widget? back;
  final Future<MessageCommand?> Function(
    BuildContext,
    Rect,
    Map<MessageCommand, String>,
  )
  messageMenu;
  final Color Function(BuildContext) outgoing;
  final Widget Function(Widget child) composer;
  final Widget Function(String label, VoidCallback create) newChat;
  final Widget Function(
    VoidCallback history,
    VoidCallback? map,
    VoidCallback? temporary,
  )
  buildMenu;
  final Widget Function(List<Widget>) card;
  final Widget Function(
    IconData icon,
    String title,
    VoidCallback tap,
    Widget? detail,
  )
  row;
  final Widget budget;
  final String budgetLabel;
  final VoidCallback openBudget;
  final VoidCallback? openTelegram, openRecords;
  final PreferredSizeWidget Function(
    String title,
    VoidCallback back,
    List<Widget> actions,
  )
  header;
  final Widget Function(Widget child) pill, content;
  final Widget Function(ValueChanged<String> insert)? starter;
  final Widget? failure;
  static ClientNavigation? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ClientNavigation>();

  Widget leading(Widget drawer) => back == null
      ? drawer
      : Row(
          children: [
            SizedBox(width: 44, child: back),
            Expanded(child: drawer),
          ],
        );

  @override
  bool updateShouldNotify(ClientNavigation oldWidget) =>
      back != oldWidget.back ||
      buildMenu != oldWidget.buildMenu ||
      budget != oldWidget.budget ||
      starter != oldWidget.starter ||
      failure != oldWidget.failure;
}

/// Only for simple back pages. Editors with custom leading actions or a
/// segmented/tab bar own their original navigation and dismissal logic.
PreferredSizeWidget clientPageBar(BuildContext context, AppBar bar) {
  final host = ClientNavigation.of(context);
  final title = bar.title;
  if (host == null ||
      title is! Text ||
      title.data == null ||
      bar.bottom != null)
    return bar;
  return host.header(
    title.data!,
    () => Navigator.of(context).maybePop(),
    bar.actions ?? const [],
  );
}
