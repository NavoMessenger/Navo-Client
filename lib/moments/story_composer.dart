import 'dart:io';
import 'package:file_picker/file_picker.dart';
import '../media/telegram_video_export.dart';
import '../components/confirm_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker/image_picker.dart';
import '../app/navo_router.dart';
import '../community_passport/community_badge_actions.dart';
import '../community_passport/community_passport_api.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_client.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_models.dart';
import '../chat/chat_picker_view.dart';
import 'story_management.dart';

/// The preview is generated from the actual upload bytes. No watermark,
/// implicit audience expansion, or changes to the selected source file.
Uint8List storyPhoto(Uint8List bytes) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) throw const FormatException();
  final source = image.bakeOrientation(decoded);
  final surface = image.Image(width: 1080, height: 1920);
  image.fill(surface, color: image.ColorRgb8(14, 20, 34));
  final scaled = source.width * 1920 >= source.height * 1080
      ? image.copyResize(
          source,
          width: 1080,
          interpolation: image.Interpolation.linear,
        )
      : image.copyResize(
          source,
          height: 1920,
          interpolation: image.Interpolation.linear,
        );
  image.compositeImage(
    surface,
    scaled,
    dstX: (1080 - scaled.width) ~/ 2,
    dstY: (1920 - scaled.height) ~/ 2,
  );
  return image.encodePng(surface, level: 2);
}

Future<void> openStoryComposer(
  BuildContext context, {
  int? posterChatId,
}) async {
  final td = TdClient.shared,
      slot = TdClient.shared.activeSlot,
      id = TdClient.shared.requestClientId;
  TelegramVideo? video;
  try {
    String? posterName;
    if (posterChatId != null) {
      final chat = await td.queryTo({
        '@type': 'getChat',
        'chat_id': posterChatId,
      }, id);
      if (!context.mounted || !td.isClientActiveForSlot(slot, id)) return;
      if (chat.int64('id') != posterChatId || posterChatId >= 0)
        throw const FormatException();
      posterName = chat.str('title') ?? '$posterChatId';
    }
    final isVideo = await showNavoGlassActionSheet<bool>(
      context: context,
      title: AppStrings.t(AppStringKeys.navoNewStory),
      actions: [
        NavoGlassAction(
          value: false,
          label: AppStrings.t(AppStringKeys.composerImage),
          icon: const Icon(Icons.photo_outlined),
        ),
        NavoGlassAction(
          value: true,
          label: AppStrings.t(AppStringKeys.navoVideoFirstMinute),
          icon: const Icon(Icons.movie_outlined),
        ),
      ],
    );
    if (isVideo == null ||
        !context.mounted ||
        !td.isClientActiveForSlot(slot, id))
      return;
    Uint8List? data;
    if (isVideo) {
      final path = Platform.isAndroid || Platform.isIOS
          ? (await ImagePicker().pickVideo(source: ImageSource.gallery))?.path
          : (await FilePicker.platform.pickFiles(
              type: FileType.video,
            ))?.files.single.path;
      if (path == null ||
          !context.mounted ||
          !td.isClientActiveForSlot(slot, id))
        return;
      video = await prepareTelegramVideo(context, path, story: true);
      if (video == null) return;
    } else {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2160,
        maxHeight: 3840,
      );
      if (file == null ||
          !context.mounted ||
          !td.isClientActiveForSlot(slot, id)) {
        return;
      }
      data = await compute<Uint8List, Uint8List>(
        storyPhoto,
        await File(file.path).readAsBytes(),
      );
      if (data.length > 10 * 1024 * 1024) throw const FormatException();
    }
    if (!context.mounted || !td.isClientActiveForSlot(slot, id)) return;
    await NavoRouter.pushPage<void>(
      context,
      _StoryComposer(data, video, slot, id, posterChatId, posterName),
    );
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStringKeys.momentsPickPhotoFailed);
    }
  } finally {
    await video?.discard();
  }
}

class _StoryComposer extends StatefulWidget {
  const _StoryComposer(
    this.photo,
    this.video,
    this.slot,
    this.clientId,
    this.initialPoster,
    this.initialTitle,
  );
  final int? initialPoster;
  final String? initialTitle;
  final Uint8List? photo;
  final TelegramVideo? video;
  final int slot, clientId;
  @override
  State<_StoryComposer> createState() => _StoryComposerState();
}

class _StoryComposerState extends State<_StoryComposer> {
  final caption = TextEditingController();
  bool busy = false;
  bool premium = false, protect = false, keep = false;
  int period = 86400, captionLimit = 200;
  @override
  void initState() {
    super.initState();
    _loadLimits();
  }

  Future<void> _loadLimits() async {
    try {
      final results = await Future.wait([
        for (final name in ['is_premium', 'story_caption_length_max'])
          TdClient.shared.queryTo({
            '@type': 'getOption',
            'name': name,
          }, widget.clientId),
      ]);
      if (!active) return;
      setState(() {
        premium = results[0].boolean('value') == true;
        final maximum = results[1].int64('value');
        if (maximum != null && maximum > 0) captionLimit = maximum;
      });
    } catch (_) {
      /* retain the standard limits */
    }
  }

  late int? poster = widget.initialPoster;
  late String? posterTitle = widget.initialTitle;
  Future<void> choosePoster() async {
    if (!active || busy) return;
    if (poster != null) {
      setState(() {
        poster = null;
        posterTitle = null;
      });
      return;
    }
    setState(() => busy = true);
    try {
      final chats = await TdClient.shared.queryTo({
        '@type': 'getChatsToPostStories',
      }, widget.clientId);
      if (!mounted || !active) return;
      final ids =
          chats.int64Array('chat_ids')?.where((i) => i < 0).toSet() ?? {};
      if (ids.isEmpty) {
        showToast(context, AppStringKeys.storyNoPostChats);
        return;
      }
      final picked = await NavoRouter.pushPage<ChatSummary>(
        context,
        ChatPickerView(chatFilter: (row) => ids.contains(row.id)),
      );
      if (active && picked != null && ids.contains(picked.id)) {
        setState(() {
          poster = picked.id;
          posterTitle = picked.title;
        });
      }
    } catch (_) {
      if (active)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  CommunityBadgeStoryPrivacy audience = CommunityBadgeStoryPrivacy.contacts;
  static const labels = {
    CommunityBadgeStoryPrivacy.contacts:
        AppStringKeys.communityPassportStoryContacts,
    CommunityBadgeStoryPrivacy.closeFriends:
        AppStringKeys.communityPassportStoryCloseFriends,
    CommunityBadgeStoryPrivacy.everyone:
        AppStringKeys.communityPassportStoryEveryone,
  };
  bool get active =>
      mounted &&
      TdClient.shared.isClientActiveForSlot(widget.slot, widget.clientId);
  @override
  void dispose() {
    caption.dispose();
    super.dispose();
  }

  Future<void> post() async {
    if (!active || busy) return;
    setState(() => busy = true);
    var response = AppStringKeys.navoStorySent;
    var close = true;
    try {
      await CommunityBadgeTelegramActions.publishCommunityBadgeStory(
        pngBytes: widget.photo ?? Uint8List(0),
        video: widget.video,
        caption: caption.text,
        privacy: audience,
        activePeriod: period,
        protectContent: protect,
        keepOnProfile: keep,
        slot: widget.slot,
        clientId: widget.clientId,
        rememberAudience: false,
        posterChatId: poster,
      );
    } on CommunityPassportException catch (e) {
      close = e.code == 'story_pending';
      response = switch (e.code) {
        'story_pending' => AppStringKeys.communityPassportStoryPending,
        'story_boost_required' => AppStringKeys.storyNoPostChats,
        'story_premium_required' => AppStringKeys.communityPassportStoryPremium,
        'story_active_limit' ||
        'story_weekly_limit' ||
        'story_monthly_limit' => AppStringKeys.communityPassportStoryLimit,
        _ => AppStringKeys.topicPostContentActionFailed,
      };
    } catch (_) {
      close = false;
      response = AppStringKeys.topicPostContentActionFailed;
    }
    if (!mounted || !active) return;
    setState(() => busy = false);
    showToast(context, response);
    if (close && ModalRoute.isCurrentOf(context) == true) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: NavoGlassAppBar(
        title: Text(AppStrings.t(AppStringKeys.navoNewStory)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                SizedBox(
                  height: MediaQuery.sizeOf(context).height * .5,
                  child: widget.video == null
                      ? Image.memory(widget.photo!, fit: BoxFit.contain)
                      : TelegramVideoPreview(widget.video!),
                ),
                TextField(
                  controller: caption,
                  enabled: !busy,
                  maxLines: 3,
                  minLines: 1,
                  maxLength: captionLimit,
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      AppStringKeys.communityPassportStoryCaption,
                    ),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    AppStrings.t(AppStringKeys.storyPostAs, {
                      'value1':
                          posterTitle ??
                          AppStrings.t(AppStringKeys.storyMyProfile),
                    }),
                  ),
                  subtitle: poster == null
                      ? null
                      : Text(
                          AppStrings.t(
                            AppStringKeys.communityPassportStoryEveryone,
                          ),
                        ),
                  trailing: const Icon(Icons.swap_horiz),
                  onTap: busy ? null : choosePoster,
                ),
                if (poster == null) ...[
                  Text(
                    AppStrings.t(AppStringKeys.communityPassportStoryPrivacy),
                  ),
                  DropdownButton<CommunityBadgeStoryPrivacy>(
                    value: audience,
                    isExpanded: true,
                    items: [
                      for (final entry in labels.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(AppStrings.t(entry.value)),
                        ),
                    ],
                    onChanged: busy
                        ? null
                        : (v) => setState(() => audience = v ?? audience),
                  ),
                ],
                if (premium)
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final seconds in storyPeriods(true))
                        ChoiceChip(
                          label: Text('${seconds ~/ 3600} h'),
                          selected: period == seconds,
                          onSelected: busy
                              ? null
                              : (_) => setState(() => period = seconds),
                        ),
                    ],
                  ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(AppStrings.t(AppStringKeys.navoStoryKeep)),
                  value: keep,
                  onChanged: busy ? null : (v) => setState(() => keep = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(AppStrings.t(AppStringKeys.navoStoryProtect)),
                  value: protect,
                  onChanged: busy ? null : (v) => setState(() => protect = v),
                ),
                NavoGlassButton(
                  prominent: true,
                  onPressed: busy ? null : post,
                  child: Text(
                    busy
                        ? AppStrings.t(
                            AppStringKeys.communityPassportStoryPublishing,
                          )
                        : '${AppStrings.t(AppStringKeys.communityPassportStoryPublish)} · ${period ~/ 3600} h',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
