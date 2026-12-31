part of 'community_passport_views.dart';

enum BadgeImageSource { gallery, file, sticker, assistant }

/// Pick local artwork and upload it to the authenticated private draft.
/// Publication always uses the existing owner-checked issue path.
class BadgeStudioServices {
  const BadgeStudioServices();
  Future<CommunityBadgeStudioDraft?> load(int chat, int owner) =>
      CommunityPassportApi.loadStudioDraft(chatId: chat, ownerTgUserId: owner);
  Future<CommunityBadgeStudioDraft> save(
    int chat,
    int owner,
    int revision,
    int step,
    Map<String, dynamic> payload,
  ) => CommunityPassportApi.saveStudioDraft(
    chatId: chat,
    ownerTgUserId: owner,
    expectedRevision: revision,
    step: step,
    payload: payload,
  );
  Future<CommunityBadgeArtworkJob> upload(
    int chat,
    int owner,
    String key,
    CommunityBadgeReference artwork,
  ) => CommunityPassportApi.uploadArtwork(
    chatId: chat,
    ownerTgUserId: owner,
    idempotencyKey: key,
    artwork: artwork.dataUrl,
    photoFit: artwork.photoFit,
    mediaKind: artwork.mediaKind,
    media: artwork.mediaBytes,
  );

  // Decode one file at a time. A selection may contain large videos.
  Future<List<Future<CommunityBadgeReference> Function()>> choose(
    BuildContext context,
    BadgeImageSource source,
    bool Function() current,
    int limit,
  ) async {
    final List<XFile> files;
    if (source == BadgeImageSource.file) {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowMultiple: limit > 1,
        allowedExtensions: BadgeMediaImport.extensions,
      );
      files = [
        for (final file in result?.files ?? <PlatformFile>[])
          if (file.path != null) XFile(file.path!),
      ];
    } else {
      files = await ImagePicker().pickMultipleMedia(
        requestFullMetadata: false,
        limit: limit,
      );
    }
    if (!current()) return [];
    if (files.length > limit) throw const FormatException('style_limit');
    return [for (final file in files) () => BadgeMediaImport.read(file)];
  }
}
