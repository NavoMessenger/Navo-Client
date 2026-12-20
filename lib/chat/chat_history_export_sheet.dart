import 'package:flutter/material.dart';

import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'chat_history_export.dart';

Future<ChatHistoryExportOptions?> showChatHistoryExportSheet(
  BuildContext context,
) => showAdaptiveSheet(
  context: context,
  builder: (_) => const _ChatHistoryExportSheet(),
);

class _ChatHistoryExportSheet extends StatefulWidget {
  const _ChatHistoryExportSheet();

  @override
  State<_ChatHistoryExportSheet> createState() =>
      _ChatHistoryExportSheetState();
}

class _ChatHistoryExportSheetState extends State<_ChatHistoryExportSheet> {
  final _media = ChatExportMedia.values.toSet();
  bool _includeMedia = true;
  bool _expanded = false;
  DateTime? _start;
  DateTime? _end;
  int _maxMb = 100;

  String _mediaLabel(ChatExportMedia media) => AppStrings.t(switch (media) {
    ChatExportMedia.photos => AppStringKeys.composerImagePreview,
    ChatExportMedia.videos => AppStringKeys.chatInfoGroupVideos,
    ChatExportMedia.voice => AppStringKeys.chatExportVoice,
    ChatExportMedia.videoNotes => AppStringKeys.tdMessageVideoMessage,
    ChatExportMedia.stickers => AppStringKeys.tdMessageStickerPreview,
    ChatExportMedia.animations => AppStringKeys.chatExportAnimations,
    ChatExportMedia.files => AppStringKeys.chatInfoGroupFiles,
  });

  Future<void> _chooseDate({required bool start}) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final first = start ? DateTime(1970) : (_start ?? DateTime(1970));
    final last = start ? (_end ?? today) : today;
    final date = start ? _start : _end;
    final picked = await showDatePicker(
      context: context,
      initialDate: date ?? last,
      firstDate: first,
      lastDate: last,
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (start) {
        _start = picked;
      } else {
        _end = picked;
      }
    });
  }

  Widget _dateRow({required bool start}) {
    final date = start ? _start : _end;
    return ListTile(
      title: Text(
        AppStrings.t(
          start ? AppStringKeys.chatExportFrom : AppStringKeys.chatExportTo,
        ),
      ),
      subtitle: Text(
        date == null
            ? AppStrings.t(
                start
                    ? AppStringKeys.chatExportEarliest
                    : AppStringKeys.chatExportNow,
              )
            : MaterialLocalizations.of(context).formatMediumDate(date),
      ),
      onTap: () => _chooseDate(start: start),
      trailing: date == null
          ? const Icon(Icons.chevron_right)
          : NavoGlassIconButton(
              tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
              icon: const Icon(NavoGlyph.xmark),
              onPressed: () => setState(() {
                if (start) {
                  _start = null;
                } else {
                  _end = null;
                }
              }),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .76,
        ),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(AppRadius.sheet),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.chatMenuExport)),
                trailing: NavoGlassIconButton(
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(NavoGlyph.xmark),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    ExpansionTile(
                      title: Row(
                        children: [
                          Text(AppStrings.t(AppStringKeys.chatExportMedia)),
                          Icon(
                            _expanded
                                ? NavoGlyph.chevronUp
                                : NavoGlyph.chevronDown,
                          ),
                        ],
                      ),
                      onExpansionChanged: (expanded) =>
                          setState(() => _expanded = expanded),
                      subtitle: Text(
                        '${_includeMedia ? _media.length : 0}/${ChatExportMedia.values.length}',
                      ),
                      trailing: NavoGlassSwitch(
                        value: _includeMedia,
                        onChanged: (value) =>
                            setState(() => _includeMedia = value),
                      ),
                      children: [
                        for (final media in ChatExportMedia.values)
                          CheckboxListTile(
                            title: Text(_mediaLabel(media)),
                            value: _includeMedia && _media.contains(media),
                            onChanged: _includeMedia
                                ? (checked) => setState(() {
                                    if (checked == true) {
                                      _media.add(media);
                                    } else {
                                      _media.remove(media);
                                    }
                                  })
                                : null,
                          ),
                      ],
                    ),
                    if (_includeMedia && _media.isNotEmpty)
                      ListTile(
                        title: Text(
                          AppStrings.t(AppStringKeys.chatExportMaxSize),
                        ),
                        trailing: DropdownButton<int>(
                          value: _maxMb,
                          items: [
                            for (final size in [
                              10,
                              25,
                              50,
                              100,
                              250,
                              500,
                              1000,
                              2000,
                            ])
                              DropdownMenuItem(
                                value: size,
                                child: Text('$size MB'),
                              ),
                          ],
                          onChanged: (size) {
                            if (size != null) setState(() => _maxMb = size);
                          },
                        ),
                      ),
                    _dateRow(start: true),
                    _dateRow(start: false),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: NavoGlassButton(
                    prominent: true,
                    onPressed: () => Navigator.of(context).pop(
                      ChatHistoryExportOptions(
                        media: _includeMedia
                            ? Set.unmodifiable(_media)
                            : const {},
                        start: _start,
                        end: _end,
                        maxMediaBytes: _maxMb * 1024 * 1024,
                      ),
                    ),
                    child: Text(AppStrings.t(AppStringKeys.chatMenuExport)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
