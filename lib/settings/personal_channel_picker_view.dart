//
//  personal_channel_picker_view.dart
//
//  Picker for linking a personal channel to the current user's profile.
//  Uses getSuitablePersonalChats + getChat; returns the chosen chat_id via
//  Navigator.pop (or 0 to remove).
//

import 'package:navo/components/page_layout.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

class PersonalChannelPickerView extends StatefulWidget {
  const PersonalChannelPickerView({super.key, this.selectedChatId = 0});

  final int selectedChatId;

  @override
  State<PersonalChannelPickerView> createState() =>
      _PersonalChannelPickerViewState();
}

class _PersonalChannelPickerViewState extends State<PersonalChannelPickerView> {
  final TdClient _client = TdClient.shared;
  bool _loading = true;
  List<_PersonalChannelCandidate> _items = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final out = <_PersonalChannelCandidate>[];
    try {
      final res = await _client.query({'@type': 'getSuitablePersonalChats'});
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      for (final id in ids) {
        try {
          final chat = await _client.query({'@type': 'getChat', 'chat_id': id});
          out.add(
            _PersonalChannelCandidate(
              chatId: id,
              title: chat.str('title') ?? '$id',
              photo: TDParse.smallPhoto(chat.obj('photo')),
            ),
          );
        } catch (_) {}
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = out;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasSelection = widget.selectedChatId != 0;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.editProfilePersonalChannel),
            ),
            Expanded(
              child: NavoPageContent(
                child: _loading
                    ? const Center(child: CupertinoActivityIndicator())
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.xxl,
                          12,
                          AppSpacing.xxl,
                          24,
                        ),
                        children: [
                          if (hasSelection)
                            glassCard(
                              margin: const EdgeInsets.only(bottom: 12),
                              child: ListTile(
                                shape: DesktopRowStyle.shape,
                                leading: AppIcon(
                                  HeroAppIcons.ban,
                                  size: 22,
                                  color: context.colors.danger,
                                ),
                                title: Text(
                                  AppStrings.t(
                                    AppStringKeys
                                        .editProfilePersonalChannelRemove,
                                  ),
                                  style: AppTextStyle.bodyLarge(
                                    context.colors.danger,
                                  ),
                                ),
                                onTap: () => Navigator.of(context).pop(0),
                              ),
                            ),
                          if (_items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
                              child: Center(
                                child: Text(
                                  AppStrings.t(
                                    AppStringKeys
                                        .editProfilePersonalChannelEmpty,
                                  ),
                                  style: AppTextStyle.body(c.textSecondary),
                                ),
                              ),
                            )
                          else
                            glassCard(
                              child: Column(
                                children: [
                                  for (var i = 0; i < _items.length; i++) ...[
                                    if (i > 0)
                                      const InsetDivider(leadingInset: 70),
                                    _tile(_items[i]),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(_PersonalChannelCandidate item) {
    final c = context.colors;
    final selected = item.chatId == widget.selectedChatId;
    return ListTile(
      shape: DesktopRowStyle.shape,
      leading: PhotoAvatar(title: item.title, photo: item.photo, size: 44),
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.bodyLarge(c.textPrimary),
      ),
      trailing: selected
          ? AppIcon(HeroAppIcons.check, size: 20, color: context.colors.action)
          : null,
      onTap: () => Navigator.of(context).pop(item.chatId),
    );
  }
}

class _PersonalChannelCandidate {
  const _PersonalChannelCandidate({
    required this.chatId,
    required this.title,
    this.photo,
  });
  final int chatId;
  final String title;
  final TdFileRef? photo;
}
