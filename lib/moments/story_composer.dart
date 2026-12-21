import 'dart:io';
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

Future<void> openStoryComposer(BuildContext context) async {
  final td = TdClient.shared,
      slot = TdClient.shared.activeSlot,
      id = TdClient.shared.requestClientId;
  try {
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
    final data = await compute(storyPhoto, await File(file.path).readAsBytes());
    if (data.length > 10 * 1024 * 1024) throw const FormatException();
    if (!context.mounted || !td.isClientActiveForSlot(slot, id)) return;
    await NavoRouter.pushPage<void>(context, _StoryComposer(data, slot, id));
  } catch (_) {
    if (context.mounted) {
      showToast(context, AppStringKeys.momentsPickPhotoFailed);
    }
  }
}

class _StoryComposer extends StatefulWidget {
  const _StoryComposer(this.photo, this.slot, this.clientId);
  final Uint8List photo;
  final int slot, clientId;
  @override
  State<_StoryComposer> createState() => _StoryComposerState();
}

class _StoryComposerState extends State<_StoryComposer> {
  final caption = TextEditingController();
  bool busy = false;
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
        pngBytes: widget.photo,
        caption: caption.text,
        privacy: audience,
        slot: widget.slot,
        clientId: widget.clientId,
        rememberAudience: false,
      );
    } on CommunityPassportException catch (e) {
      close = e.code == 'story_pending';
      response = switch (e.code) {
        'story_pending' => AppStringKeys.communityPassportStoryPending,
        'story_premium_required' => AppStringKeys.communityPassportStoryPremium,
        'story_active_limit' ||
        'story_weekly_limit' ||
        'story_monthly_limit' => AppStringKeys.communityPassportStoryLimit,
        _ => AppStringKeys.topicPostContentActionFailed,
      };
    } catch (_) {
      response = AppStringKeys.communityPassportStoryPending;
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
                  child: Image.memory(widget.photo, fit: BoxFit.contain),
                ),
                TextField(
                  controller: caption,
                  enabled: !busy,
                  maxLines: 3,
                  minLines: 1,
                  maxLength: 200,
                  decoration: InputDecoration(
                    labelText: AppStrings.t(
                      AppStringKeys.communityPassportStoryCaption,
                    ),
                  ),
                ),
                Text(AppStrings.t(AppStringKeys.communityPassportStoryPrivacy)),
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
                NavoGlassButton(
                  prominent: true,
                  onPressed: busy ? null : post,
                  child: Text(
                    busy
                        ? AppStrings.t(
                            AppStringKeys.communityPassportStoryPublishing,
                          )
                        : '${AppStrings.t(AppStringKeys.communityPassportStoryPublish)} · 24 h',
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
