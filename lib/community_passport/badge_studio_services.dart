part of 'community_passport_views.dart';

enum BadgeImageSource { gallery, file, library }

/// Seams for the local assistant and the authenticated private-draft API.
/// Publication always uses the existing owner-checked issue path.
class BadgeStudioServices {
  const BadgeStudioServices();
  BadgeAiSession assistant(BadgeAccount account, SummaryController summary) =>
      BadgeAiSession(account, summary);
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
  Future<void> check(int chat, int owner) =>
      CommunityPassportApi.checkArtwork(chat, owner);
  Future<CommunityBadgeArtworkJob> upload(
    int chat,
    int owner,
    String key,
    String artwork,
  ) => CommunityPassportApi.uploadArtwork(
    chatId: chat,
    ownerTgUserId: owner,
    idempotencyKey: key,
    artwork: artwork,
  );

  Future<CommunityBadgeReference?> choose(
    BuildContext context,
    BadgeImageSource source,
    BadgeAiSession ai,
    bool Function() current,
  ) async {
    XFile? file;
    if (source == BadgeImageSource.library) {
      file = await ai.use((session, settings, _) async {
        final images = await session.media.repository.recentImages(
          RecentImageSource.creation,
          offset: 0,
          limit: 60,
        );
        if (!context.mounted || !current()) return null;
        if (images.isEmpty) {
          showToast(context, tgText('暂无可用图片', 'No images yet'));
          return null;
        }
        final index = await showGlassSheet<int>(
          context: context,
          showDragHandle: true,
          useSafeArea: true,
          builder: (ctx) => GridView.builder(
            shrinkWrap: true,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            itemCount: images.length,
            itemBuilder: (_, i) => FutureBuilder(
              future: SandboxPathResolver.managedFile(images[i].path),
              builder: (_, snapshot) {
                final item = snapshot.data;
                if (item == null) return const SizedBox.shrink();
                return InkWell(
                  onTap: () => Navigator.pop(ctx, i),
                  child: Image.file(
                    item,
                    cacheWidth: 240,
                    fit: BoxFit.cover,
                    semanticLabel: images[i].title,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                );
              },
            ),
          ),
        );
        if (index == null || !current()) return null;
        final item = await SandboxPathResolver.managedFile(images[index].path);
        return item == null ? null : XFile(item.path);
      });
    } else if (source == BadgeImageSource.file) {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
      );
      final path = result?.files.single.path;
      if (path != null) file = XFile(path);
    } else {
      file = await ImagePicker().pickImage(source: ImageSource.gallery);
    }
    if (file == null || !current()) return null;
    if (await file.length() > CommunityBadgeReference.maxSourceBytes) {
      if (context.mounted && current()) {
        showToast(context, AppStrings.t('badgeCommunityImageTooLarge'));
      }
      return null;
    }
    return CommunityBadgeReference.prepare(await file.readAsBytes());
  }
}
