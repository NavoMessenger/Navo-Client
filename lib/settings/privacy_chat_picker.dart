//
//  privacy_chat_picker.dart
//
//  Multi-select chat picker for privacy Always / Never exceptions.
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';
import 'package:navo/theme/glass_surface_style.dart';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/ui_components.dart';
import '../components/desktop.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

class PrivacyChatPickerPage extends StatefulWidget {
  const PrivacyChatPickerPage({
    super.key,
    required this.title,
    this.initiallySelected = const <int>{},
  });

  final String title;
  final Set<int> initiallySelected;

  @override
  State<PrivacyChatPickerPage> createState() => _PrivacyChatPickerPageState();
}

class _PrivacyChatPickerPageState extends State<PrivacyChatPickerPage> {
  final _client = TdClient.shared;
  var _loading = true;
  final List<ChatSummary> _chats = [];
  late final Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<int>.from(widget.initiallySelected);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final res = await _client.query({
        '@type': 'getChats',
        'chat_list': {'@type': 'chatListMain'},
        'limit': 200,
      });
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      final loaded = <ChatSummary>[];
      for (final id in ids) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          final parsed = TDParse.chat(chat);
          if (parsed != null) loaded.add(parsed);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _chats
          ..clear()
          ..addAll(loaded);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: widget.title,
              onBack: () => Navigator.of(context).pop(),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).pop(_selected),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    AppStrings.t(AppStringKeys.chatInfoCreate),
                    style: AppTextStyle.body(
                      AppTheme.brand,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CircularProgressIndicator.adaptive())
                    : Material(
                        color: surfaceFill(context),
                        child: ListView.builder(
                          itemCount: _chats.length,
                          itemBuilder: (context, index) {
                            final chat = _chats[index];
                            final selected = _selected.contains(chat.id);
                            return CheckboxListTile(
                              shape: DesktopRowStyle.shape,
                              value: selected,
                              activeColor: AppTheme.brand,
                              title: Text(
                                chat.title,
                                style: AppTextStyle.body(c.textPrimary),
                              ),
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selected.add(chat.id);
                                  } else {
                                    _selected.remove(chat.id);
                                  }
                                });
                              },
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
