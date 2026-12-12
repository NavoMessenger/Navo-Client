//
//  settings_split_shell.dart
//
//  Settings branch root. Wide list/detail composition is owned by the app's
//  StatefulShellRoute; this widget never maintains a second navigation stack.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

import '../app/navo_router.dart';
import 'chat_folders_view.dart';
import 'settings_view.dart';

class SettingsShell extends StatefulWidget {
  const SettingsShell({
    super.key,
    this.initialDetailId,
    this.initialDetailBuilder,
    this.showBackButton = false,
    this.onBack,
    this.onOpenDetail,
    this.listFooter,
  });

  final String? initialDetailId;
  final Widget Function({required bool showBackButton})? initialDetailBuilder;
  final bool showBackButton;
  final VoidCallback? onBack;
  final SettingsOpenDetail? onOpenDetail;
  final Widget? listFooter;

  static SettingsShell chatFolders() => SettingsShell(
    initialDetailId: 'chat_folders',
    initialDetailBuilder: ({required bool showBackButton}) =>
        ChatFoldersView(showBackButton: showBackButton),
  );

  @override
  State<SettingsShell> createState() => _SettingsShellState();
}

class _SettingsShellState extends State<SettingsShell> {
  @override
  void initState() {
    super.initState();
    final builder = widget.initialDetailBuilder;
    if (builder == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        NavoRouter.pushPage<void>(
          context,
          builder(showBackButton: true),
          pageKey: widget.initialDetailId,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final list = SettingsView(
      onOpenDetail: widget.onOpenDetail,
      showBackButton: widget.showBackButton,
      onBack: widget.onBack,
    );
    return glass.GlassPage(
      enableBackgroundSampling: false,
      child: widget.listFooter == null
          ? list
          : Column(
              children: [
                Expanded(child: list),
                widget.listFooter!,
              ],
            ),
    );
  }
}
