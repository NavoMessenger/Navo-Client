import 'dart:convert';

import 'package:flutter/material.dart';

import '../chat/rich_text_composer_view.dart';
import '../components/confirm_dialog.dart';
import '../components/navo_glass_components.dart';
import '../components/navo_glass_dialog.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';

List<int> storyPeriods(bool premium) =>
    premium ? const [21600, 43200, 86400, 172800] : const [86400];

enum StoryCommand { caption, cover, profile, privacy, delete }

List<StoryCommand> storyCommands(TdObject s) {
  if (s.type != 'story' ||
      s['is_being_posted'] == true ||
      s['is_being_edited'] == true)
    return const [];
  return [
    if (s['can_be_edited'] == true) ...[
      StoryCommand.caption,
      if ((s.obj('content')?.obj('video')?.dbl('duration') ?? 0) > 0)
        StoryCommand.cover,
    ],
    if (s['can_toggle_is_posted_to_chat_page'] == true) StoryCommand.profile,
    if (s['can_set_privacy_settings'] == true &&
        (s.int64('poster_chat_id') ?? 0) > 0)
      StoryCommand.privacy,
    if (s['can_be_deleted'] == true) StoryCommand.delete,
  ];
}

/// Keep the confirmation scoped to the story and rights seen when opening
/// the menu. Null content/areas preserve the existing media and hotspots.
TdObject? storyMutation(
  TdObject original,
  TdObject fresh,
  StoryCommand command, {
  TdObject? caption,
  TdObject? privacy,
  double? cover,
}) {
  final chat = original.int64('poster_chat_id'), id = original.integer('id');
  if (chat == null ||
      chat == 0 ||
      id == null ||
      id <= 0 ||
      fresh.int64('poster_chat_id') != chat ||
      fresh.integer('id') != id ||
      !storyCommands(original).contains(command) ||
      !storyCommands(fresh).contains(command))
    return null;
  bool stale(String key) => jsonEncode(original[key]) != jsonEncode(fresh[key]);
  final identity = {'story_poster_chat_id': chat, 'story_id': id};
  switch (command) {
    case StoryCommand.caption:
      if (caption == null || caption['text'] is! String || stale('caption'))
        return null;
      return {
        '@type': 'editStory',
        ...identity,
        'content': null,
        'areas': null,
        'caption': {'@type': 'formattedText', ...caption},
      };
    case StoryCommand.cover:
      final video = fresh.obj('content')?.obj('video');
      if (cover == null ||
          !cover.isFinite ||
          cover < 0 ||
          cover >= (video?.dbl('duration') ?? 0) ||
          video?.obj('video')?.integer('id') !=
              original
                  .obj('content')
                  ?.obj('video')
                  ?.obj('video')
                  ?.integer('id') ||
          video?.dbl('cover_frame_timestamp') !=
              original
                  .obj('content')
                  ?.obj('video')
                  ?.dbl('cover_frame_timestamp'))
        return null;
      return {
        '@type': 'editStoryCover',
        ...identity,
        'cover_frame_timestamp': cover,
      };
    case StoryCommand.profile:
      if (stale('is_posted_to_chat_page')) return null;
      return {
        '@type': 'toggleStoryIsPostedToChatPage',
        ...identity,
        'is_posted_to_chat_page': fresh['is_posted_to_chat_page'] != true,
      };
    case StoryCommand.privacy:
      if (privacy == null || stale('privacy_settings')) return null;
      return {
        '@type': 'setStoryPrivacySettings',
        'story_id': id,
        'privacy_settings': privacy,
      };
    case StoryCommand.delete:
      return {'@type': 'deleteStory', ...identity};
  }
}

Future<void> manageStory(
  BuildContext context,
  int poster,
  int storyId,
  Future<TdObject> Function(TdObject) query,
  bool Function() current,
) async {
  Future<TdObject> read() async {
    if (!current()) throw StateError('Inactive story');
    final s = await query({
      '@type': 'getStory',
      'story_poster_chat_id': poster,
      'story_id': storyId,
      'only_local': false,
    });
    if (!current() ||
        s.int64('poster_chat_id') != poster ||
        s.integer('id') != storyId ||
        s.type != 'story')
      throw StateError('Unavailable story');
    return s;
  }

  final original = await read();
  if (!context.mounted || !current()) return;
  final available = storyCommands(original);
  if (available.isEmpty) throw StateError('Story permissions changed');
  final labels = {
    StoryCommand.caption: AppStringKeys.messageActionEdit,
    StoryCommand.cover: AppStringKeys.navoStoryCover,
    StoryCommand.profile: original['is_posted_to_chat_page'] == true
        ? AppStringKeys.navoStoryHide
        : AppStringKeys.navoStoryKeep,
    StoryCommand.privacy: AppStringKeys.communityPassportStoryPrivacy,
    StoryCommand.delete: AppStringKeys.chatDelete,
  };
  final cmd = await showNavoGlassActionSheet<StoryCommand>(
    context: context,
    actions: [
      for (final action in available)
        NavoGlassAction(
          value: action,
          label: AppStrings.t(labels[action]!),
          destructive: action == StoryCommand.delete,
        ),
    ],
  );
  if (cmd == null || !context.mounted || !current()) return;
  TdObject? caption, privacy;
  double? cover;
  switch (cmd) {
    case StoryCommand.caption:
      final source = original.obj('caption');
      final edit = await showRichTextComposerSheet(
        context,
        initialText: source?.str('text') ?? '',
        initialEntities: source?.objects('entities') ?? const [],
        allowMedia: false,
        title: AppStringKeys.communityPassportStoryCaption,
        submitText: AppStringKeys.botEditSave,
      );
      if (edit == null) return;
      caption = {'text': edit.text, 'entities': edit.entities};
    case StoryCommand.cover:
      final video = original.obj('content')!.obj('video')!;
      final maximum = video.dbl('duration')! * .999;
      var value = (video.dbl('cover_frame_timestamp') ?? 0.0).clamp(
        0.0,
        maximum,
      );
      cover = await showNavoGlassDialog<double>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setState) => NavoGlassDialog(
            title: Text(AppStrings.t(labels[cmd]!)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${value.toStringAsFixed(1)} s'),
                Slider(
                  value: value,
                  max: maximum,
                  onChanged: (v) => setState(() => value = v),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(AppStrings.t(AppStringKeys.countryPickerCancel)),
              ),
              NavoGlassButton(
                prominent: true,
                onPressed: () => Navigator.pop(ctx, value),
                child: Text(AppStrings.t(AppStringKeys.botEditSave)),
              ),
            ],
          ),
        ),
      );
      if (cover == null) return;
    case StoryCommand.privacy:
      privacy = await showNavoGlassActionSheet<TdObject>(
        context: context,
        title: AppStrings.t(labels[cmd]!),
        message: AppStrings.t(AppStringKeys.navoStoryPrivacyChange),
        actions: [
          NavoGlassAction(
            label: AppStrings.t(
              AppStringKeys.communityPassportStoryCloseFriends,
            ),
            value: {'@type': 'storyPrivacySettingsCloseFriends'},
          ),
          NavoGlassAction(
            label: AppStrings.t(AppStringKeys.communityPassportStoryContacts),
            value: {
              '@type': 'storyPrivacySettingsContacts',
              'except_user_ids': <int>[],
            },
          ),
          NavoGlassAction(
            label: AppStrings.t(AppStringKeys.communityPassportStoryEveryone),
            value: {
              '@type': 'storyPrivacySettingsEveryone',
              'except_user_ids': <int>[],
            },
          ),
        ],
      );
      if (privacy == null) return;
    case StoryCommand.delete:
      if (!await confirmDialog(
        context,
        title: AppStrings.t(AppStringKeys.navoStoryDelete),
        confirmText: AppStrings.t(AppStringKeys.chatDelete),
      ))
        return;
    case StoryCommand.profile:
      break;
  }
  if (!current() || !context.mounted || ModalRoute.isCurrentOf(context) != true)
    return;
  final fresh = await read();
  final mutation = storyMutation(
    original,
    fresh,
    cmd,
    caption: caption,
    privacy: privacy,
    cover: cover,
  );
  if (!context.mounted || !current() || ModalRoute.isCurrentOf(context) != true)
    return;
  if (mutation == null || (await query(mutation)).type != 'ok')
    throw StateError('Story changed');
}
