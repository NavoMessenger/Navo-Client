part of 'chat_view.dart';

enum _ChatHeaderAction {
  summary,
  briefing,
  forumMode,
  translate,
  edit,
  info,
  createBadge,
  folders,
  mute,
  voice,
  video,
  createGroup,
  wallpaper,
  resetLegacyWallpaper,
  export,
  autoDelete,
  clear,
  delete,
  leave,
}

enum _ChatTranslationAction { toggle, settings }

NavoMenuItem<T> _chatMenuItem<T>(
  T value,
  String label,
  AppIconData icon, {
  bool enabled = true,
  bool destructive = false,
  bool opensSubmenu = false,
}) => NavoMenuItem(
  title: AppStrings.t(label),
  value: value,
  icon: AppIcon(icon, size: 18),
  trailing: opensSubmenu
      ? Builder(
          builder: (context) => AppIcon(HeroAppIcons.next(context), size: 14),
        )
      : null,
  enabled: enabled,
  destructive: destructive,
);

extension _ChatHeaderMenu on _ChatViewState {
  ({String path, bool blur, bool isMoving})? _conversationWallpaper(
    BuildContext buildContext,
  ) {
    final account =
        buildContext.read<AccountStore>().activeSummary?.userId ??
        _vm.meId ??
        0;
    return buildContext
        .select<ThemeController, ({String path, bool blur, bool isMoving})?>(
          (theme) => theme.conversationWallpaper(account, widget.chatId),
        );
  }

  Future<T?> _showHeaderPopup<T>(BuildContext anchor, List<Widget> items) {
    if (!anchor.mounted) return Future.value();
    final target = anchor.findRenderObject();
    final overlay = Overlay.of(
      anchor,
      rootOverlay: true,
    ).context.findRenderObject();
    if (target is! RenderBox ||
        overlay is! RenderBox ||
        !target.hasSize ||
        !overlay.hasSize) {
      return Future.value();
    }
    final rect =
        target.localToGlobal(Offset.zero, ancestor: overlay) & target.size;
    return showGlassPopupMenu<T>(
      context: anchor,
      position: RelativeRect.fromRect(rect, Offset.zero & overlay.size),
      items: items,
      menuWidth: 260,
    );
  }

  AppIconData get _forumHeaderIcon =>
      _forumTopicsEnabled ? HeroAppIcons.message : HeroAppIcons.hashtag;

  String get _forumHeaderLabel => !_vm.isThreadMode && !_forumTopicsEnabled
      ? AppStringKeys.forumTopicTopicsMode
      : AppStringKeys.forumTopicMessagesMode;

  void _toggleForumHeaderMode() {
    unawaited(
      _forumTopicsEnabled ? _switchToMessagesMode() : _switchToTopicsMode(),
    );
  }

  Future<void> _openHeaderMenu(
    BuildContext anchor, {
    required bool includeHeaderExtras,
  }) async {
    if (_headerMenuBusy) return;
    final td = TdClient.shared;
    final slot = _accountSlot;
    final client = td.clientId(slot);
    if (client == null || !td.isClientActiveForSlot(slot, client)) return;
    bool isCurrent() => mounted && td.isClientActiveForSlot(slot, client);
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) async {
      if (!isCurrent()) throw StateError('Chat is no longer active');
      final result = request.type == 'setChatBackground'
          ? await td.queryTo(
              request,
              client,
              timeout: const Duration(minutes: 3),
            )
          : await td.queryTo(request, client);
      if (!isCurrent()) throw StateError('Chat is no longer active');
      return result;
    }

    _headerMenuBusy = true;
    try {
      final request = {'@type': 'getChat', 'chat_id': widget.chatId};
      final snapshot =
          td.cachedRead(request, clientId: client) ?? await query(request);
      if (!mounted || !isCurrent() || !anchor.mounted) return;
      final peerId = _vm.peerUserId;
      final peer = peerId == null
          ? null
          : td.cachedRead({
              '@type': 'getUser',
              'user_id': peerId,
            }, clientId: client);
      final editBot = peer?.obj('type')?.boolean('can_be_edited') == true;
      final editContact =
          !_vm.isGroup &&
          !_vm.isSavedMessages &&
          !_vm.isPeerDeleted &&
          peer?.boolean('is_contact') == true;
      final wholeChat = !_vm.isThreadMode && !_vm.isDirectMessagesGroup;
      final sponsored = widget.initialChat?.isMtprotoProxySponsored == true;
      final accountId = _vm.chatTranslationAccountId;
      final legacyWallpaper = accountId == null
          ? null
          : context.read<ThemeController>().conversationWallpaper(
              accountId,
              widget.chatId,
            );
      final peerWallpaper = ConversationWallpaperPermissions.isPeer(
        snapshot,
        savedMessages:
            _vm.isSavedMessages ||
            (peerId != null && peerId == _vm.chatTranslationAccountId),
        deletedPeer:
            _vm.isPeerDeleted || peer?.obj('type')?.type == 'userTypeDeleted',
        sponsored: sponsored,
      );
      final groupWallpaper =
          wholeChat &&
          !sponsored &&
          _vm.canEditGroupInfo &&
          snapshot.obj('type')?.type == 'chatTypeSupergroup';
      final history = ChatHeaderHistoryActions.fromChat(
        snapshot,
        wholeChat: wholeChat,
        sponsored: sponsored,
        isGroup: _vm.isGroup,
        isMember: _vm.canLeaveCurrentGroup,
        isSecret: _vm.isSecretChat,
      );
      final groupVideo =
          _vm.isGroup &&
          !_vm.isDirectMessagesGroup &&
          GroupCallManager.releaseEnabled &&
          (_vm.canManageGroupCall ||
              (snapshot.obj('video_chat')?.integer('group_call_id') ?? 0) > 0);
      final callDetails = _vm.canOfferPrivateCall && peerId != null
          ? td.cachedRead({
              '@type': 'getUserFullInfo',
              'user_id': peerId,
            }, clientId: client)
          : null;
      final privateCall =
          _vm.canOfferPrivateCall &&
          callDetails?.boolean('can_be_called') == true;
      final privateVideo =
          privateCall && callDetails?.boolean('supports_video_calls') == true;
      final action = await _showHeaderPopup<_ChatHeaderAction>(anchor, [
        if (includeHeaderExtras) ...[
          _chatMenuItem(
            _ChatHeaderAction.summary,
            AppStringKeys.summarySheetTitle,
            HeroAppIcons.wandMagicSparkles,
          ),
          _chatMenuItem(
            _ChatHeaderAction.briefing,
            AppStringKeys.briefingSheetTitle,
            HeroAppIcons.file,
          ),
          if (_vm.isForum)
            _chatMenuItem(
              _ChatHeaderAction.forumMode,
              _forumHeaderLabel,
              _forumHeaderIcon,
            ),
          const glass.GlassMenuDivider(),
        ],
        if (!_vm.isSecretChat) ...[
          _chatMenuItem(
            _ChatHeaderAction.translate,
            AppStringKeys.chatMenuTranslate,
            HeroAppIcons.language,
            opensSubmenu: true,
          ),
          const glass.GlassMenuDivider(),
        ],
        if (_vm.canEditGroupInfo || editBot || editContact)
          _chatMenuItem(
            _ChatHeaderAction.edit,
            AppStringKeys.chatMenuEdit,
            HeroAppIcons.penToSquare,
          ),
        _chatMenuItem(
          _ChatHeaderAction.info,
          AppStringKeys.chatInfoTitle,
          HeroAppIcons.circleInfo,
        ),
        if (wholeChat && !sponsored && _vm.isGroup && _vm.isChatOwner)
          NavoMenuItem(
            value: _ChatHeaderAction.createBadge,
            title: AppStrings.t(AppStringKeys.chatMenuCreateBadge),
            subtitle: AppStrings.t(AppStringKeys.chatMenuCreateBadgeSubtitle),
            icon: const AppIcon(HeroAppIcons.star, size: 18),
          ),
        if (wholeChat && !sponsored)
          _chatMenuItem(
            _ChatHeaderAction.folders,
            AppStringKeys.chatInfoChatFolders,
            HeroAppIcons.folder,
            opensSubmenu: true,
          ),
        if (!_vm.isSavedMessages)
          _chatMenuItem(
            _ChatHeaderAction.mute,
            _vm.isMuted ? AppStringKeys.chatUnmute : AppStringKeys.chatListMute,
            _vm.isMuted ? HeroAppIcons.bell : HeroAppIcons.bellSlash,
          ),
        if (privateCall)
          _chatMenuItem(
            _ChatHeaderAction.voice,
            AppStringKeys.composerVoiceCall,
            HeroAppIcons.phone,
          ),
        if (privateVideo || groupVideo)
          _chatMenuItem(
            _ChatHeaderAction.video,
            groupVideo
                ? gc(anchor, _vm.isChannel ? 'Live' : 'VideoChat')
                : AppStringKeys.composerVideoCall,
            HeroAppIcons.video,
          ),
        if (_vm.canCreateGroupWithPeer)
          _chatMenuItem(
            _ChatHeaderAction.createGroup,
            AppStringKeys.createGroupStartGroupChat,
            HeroAppIcons.users,
          ),
        if (wholeChat && (peerWallpaper || groupWallpaper))
          _chatMenuItem(
            _ChatHeaderAction.wallpaper,
            AppStringKeys.chatMenuWallpaper,
            HeroAppIcons.image,
            opensSubmenu: true,
          )
        else if (legacyWallpaper != null)
          _chatMenuItem(
            _ChatHeaderAction.resetLegacyWallpaper,
            AppStringKeys.wallpaperDefault,
            HeroAppIcons.rotateLeft,
          ),
        if (history.canExport)
          _chatMenuItem(
            _ChatHeaderAction.export,
            AppStringKeys.chatMenuExport,
            HeroAppIcons.download,
            enabled: !_exportingChatHistory && !_changingChatHistory,
            opensSubmenu: true,
          ),
        if ((wholeChat && _vm.canChangeMessageAutoDelete) ||
            history.canClear ||
            history.canLeave)
          const glass.GlassMenuDivider(),
        if (wholeChat && _vm.canChangeMessageAutoDelete)
          _chatMenuItem(
            _ChatHeaderAction.autoDelete,
            AppStringKeys.chatInfoAutoDeleteMessages,
            HeroAppIcons.clock,
            opensSubmenu: true,
          ),
        if (history.canClear)
          _chatMenuItem(
            _ChatHeaderAction.clear,
            AppStringKeys.chatInfoClearHistory,
            HeroAppIcons.circleXmark,
            enabled: !_changingChatHistory && !_exportingChatHistory,
          ),
        if (history.canLeave || history.canDelete)
          _chatMenuItem(
            history.canLeave
                ? _ChatHeaderAction.leave
                : _ChatHeaderAction.delete,
            history.canLeave
                ? (_vm.isChannel
                      ? AppStringKeys.topicChatLeaveChannel
                      : AppStringKeys.chatInfoLeaveGroup)
                : AppStringKeys.chatListDeleteChat,
            history.canLeave
                ? HeroAppIcons.rightFromBracket
                : HeroAppIcons.trash,
            enabled: !_changingChatHistory && !_exportingChatHistory,
            destructive: true,
          ),
      ]);
      if (!mounted || !isCurrent() || !anchor.mounted || action == null) return;

      switch (action) {
        case _ChatHeaderAction.summary:
          await _onSummaryButtonTap();
        case _ChatHeaderAction.briefing:
          await _onBriefingButtonTap();
        case _ChatHeaderAction.forumMode:
          _toggleForumHeaderMode();
        case _ChatHeaderAction.translate:
          await _showTranslationMenu(anchor, isCurrent);
        case _ChatHeaderAction.edit:
          final title = _vm.peerTitle;
          if (_vm.isGroup) {
            await NavoRouter.pushPage<void>(
              context,
              _vm.isChannel
                  ? ChannelManagementView(chatId: widget.chatId, title: title)
                  : GroupManagementView(chatId: widget.chatId, title: title),
            );
          } else if (peerId != null) {
            await NavoRouter.pushPage<void>(
              context,
              editBot
                  ? BotEditView(userId: peerId, title: title)
                  : ContactEditView(userId: peerId, title: title),
            );
          }
        case _ChatHeaderAction.info:
          _openHeaderDetails();
        case _ChatHeaderAction.createBadge:
          final supergroupId = snapshot.obj('type')?.int64('supergroup_id');
          String username = '';
          if (supergroupId != null) {
            final request = {
              '@type': 'getSupergroup',
              'supergroup_id': supergroupId,
            };
            final group =
                td.cachedRead(request, clientId: client) ??
                await query(request);
            username = TDParse.primaryUsername(group);
          }
          if (!mounted || !isCurrent() || !_vm.isChatOwner) return;
          await NavoRouter.pushPage<void>(
            context,
            CommunityBadgeStudioView(
              chatId: widget.chatId,
              title: _vm.peerTitle,
              username: username,
              isChannel: _vm.isChannel,
            ),
          );
        case _ChatHeaderAction.folders:
          await NavoRouter.pushPage<void>(
            context,
            ChatFolderMembershipView(chatId: widget.chatId),
          );
        case _ChatHeaderAction.mute:
          await _vm.toggleMute(reportFailure: true);
        case _ChatHeaderAction.voice:
          if (_vm.canOfferPrivateCall) await _startCall(false);
        case _ChatHeaderAction.video:
          if (_vm.isGroup) {
            await openGroupCall(context, widget.chatId);
          } else if (_vm.canOfferPrivateCall) {
            await _startCall(true);
          }
        case _ChatHeaderAction.createGroup:
          if (peerId != null) {
            await NavoRouter.pushPage<void>(
              context,
              CreateGroupView(initiallySelected: {peerId}),
            );
          }
        case _ChatHeaderAction.wallpaper:
          await _showConversationWallpaperMenu(
            query,
            isCurrent,
            peerWallpaper: peerWallpaper,
            current: ConversationAppearance(
              theme: snapshot.obj('theme'),
              background: snapshot.obj('background'),
            ),
          );
        case _ChatHeaderAction.resetLegacyWallpaper:
          if (accountId != null) {
            await context.read<ThemeController>().setConversationWallpaper(
              accountId,
              widget.chatId,
            );
          }
        case _ChatHeaderAction.export:
          final options = await showChatHistoryExportSheet(context);
          if (options != null && isCurrent()) {
            unawaited(
              _exportChatHistory(
                query,
                isCurrent,
                accountSlot: slot,
                options: options,
              ),
            );
          }
        case _ChatHeaderAction.autoDelete:
          final seconds = await showChatAutoDeleteSettings(
            context,
            _vm.messageAutoDeleteTime,
          );
          if (seconds != null && isCurrent()) {
            await _vm.setMessageAutoDeleteTime(seconds);
          }
        case _ChatHeaderAction.clear:
        case _ChatHeaderAction.delete:
        case _ChatHeaderAction.leave:
          await _confirmHeaderHistoryAction(
            action,
            isCurrent: isCurrent,
            canClearForSelf: history.canClearForSelf,
            canRevoke: history.canRevoke,
          );
      }
    } catch (_) {
      if (mounted && isCurrent()) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
    } finally {
      _headerMenuBusy = false;
    }
  }

  Future<void> _showTranslationMenu(
    BuildContext anchor,
    bool Function() isCurrent,
  ) async {
    final enabled = _vm.chatAutoTranslateEnabled;
    final action = await _showHeaderPopup<_ChatTranslationAction>(anchor, [
      _chatMenuItem(
        _ChatTranslationAction.toggle,
        enabled
            ? AppStringKeys.translationDontTranslate
            : AppStringKeys.translationChatAutoTranslate,
        enabled ? HeroAppIcons.circleXmark : HeroAppIcons.language,
      ),
      _chatMenuItem(
        _ChatTranslationAction.settings,
        AppStringKeys.translationSettingsTitle,
        HeroAppIcons.gear,
      ),
    ]);
    if (!mounted || !isCurrent() || action == null) return;
    if (action == _ChatTranslationAction.settings) {
      await NavoRouter.pushPage<void>(context, const TranslationSettingsView());
      return;
    }
    final translation = context.read<TranslationController>();
    context.read<AutoTranslateChatStore>().setChatEnabled(
      widget.chatId,
      !enabled,
      accountId: _vm.chatTranslationAccountId,
    );
    if (!enabled && !translation.enabled) translation.enabled = true;
  }

  Future<void> _showConversationWallpaperMenu(
    ConversationAppearanceQuery query,
    bool Function() isCurrent, {
    required bool peerWallpaper,
    required ConversationAppearance current,
  }) async {
    final account = _vm.chatTranslationAccountId;
    final theme = context.read<ThemeController>();
    final previous = account == null
        ? null
        : theme.conversationWallpaper(account, widget.chatId);

    var permissions = ConversationWallpaperPermissions(peer: peerWallpaper);
    if (!peerWallpaper) {
      final boost = await query({
        '@type': 'getChatBoostStatus',
        'chat_id': widget.chatId,
      });
      final features = await query({
        '@type': 'getChatBoostLevelFeatures',
        'is_channel': _vm.isChannel,
        'level': boost.integer('level') ?? 0,
      });
      permissions = ConversationWallpaperPermissions(
        themeBackgroundCount:
            features.integer('chat_theme_background_count') ?? 0,
        customGroupBackground:
            features.boolean('can_set_custom_background') == true,
      );
    }
    if (!mounted || !isCurrent()) return;
    if (!permissions.canChange) {
      final open = await confirmDialog(
        context,
        title: AppStringKeys.boostAdminTitle,
        message: AppStringKeys.chatAppearanceBoostRequired,
        confirmText: AppStringKeys.boostFeatures,
      );
      if (open && mounted && isCurrent()) {
        await ChatBoostView.show(
          context,
          chatId: widget.chatId,
          title: _vm.peerTitle,
          openFeatures: true,
        );
      }
      return;
    }

    final td = TdClient.shared;
    final clientId = td.clientId(_accountSlot);
    final me = account == null || !peerWallpaper || _vm.isSecretChat
        ? null
        : td.cachedRead({
            '@type': 'getUser',
            'user_id': account,
          }, clientId: clientId);
    await showConversationAppearancePicker(
      context,
      chatId: widget.chatId,
      permissions: permissions,
      themes: _vm.emojiChatThemes,
      current: current,
      query: query,
      hasLegacyWallpaper: previous != null,
      useThemeColors:
          account == null ||
          theme.conversationUsesThemeColors(account, widget.chatId),
      onThemeColorsChanged: (value) async {
        if (account != null && isCurrent()) {
          await theme.setConversationThemeColors(account, widget.chatId, value);
        }
      },
      canShareWallpaper: me?.boolean('is_premium') == true,
      onApplied: () async {
        if (previous != null && account != null && isCurrent()) {
          await theme.setConversationWallpaper(account, widget.chatId);
        }
      },
    );
  }

  Future<void> _deleteMenuTempDirectory(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException catch (error) {
      debugPrint(
        'Chat menu could not remove temporary files: ${error.osError?.message}',
      );
    }
  }

  Future<void> _confirmHeaderHistoryAction(
    _ChatHeaderAction action, {
    required bool Function() isCurrent,
    required bool canClearForSelf,
    required bool canRevoke,
  }) async {
    if (_changingChatHistory || _exportingChatHistory) return;
    final removing = action != _ChatHeaderAction.clear;
    final leave = action == _ChatHeaderAction.leave;
    bool? revoke = false;
    if (!leave && canClearForSelf) {
      revoke = await showClearHistoryConfirm(
        context,
        canRevokeForBoth: canRevoke,
        removeChat: removing,
      );
    } else {
      final title = switch (action) {
        _ChatHeaderAction.leave =>
          _vm.isChannel
              ? AppStringKeys.topicChatLeaveChannel
              : AppStringKeys.chatInfoLeaveGroup,
        _ChatHeaderAction.delete => AppStringKeys.chatListDeleteChatQuestion,
        _ => AppStringKeys.chatInfoClearHistoryQuestion,
      };
      final confirmed = await confirmDialog(
        context,
        title: title,
        message: leave
            ? AppStrings.t(AppStringKeys.channelManagementLeaveConfirm, {
                'value1': _vm.peerTitle,
              })
            : (!canClearForSelf
                  ? AppStringKeys.chatInfoClearForEveryone
                  : AppStringKeys.chatInfoClearHistoryIrreversibleWarning),
        confirmText: leave
            ? title
            : (removing
                  ? AppStringKeys.chatDelete
                  : AppStringKeys.chatInfoClear),
        destructive: true,
      );
      if (!confirmed) return;
      revoke = !leave && !canClearForSelf && canRevoke;
    }
    if (revoke == null || !isCurrent()) return;
    _changingChatHistory = true;
    try {
      await _vm.changeChatHistory(
        removeChat: removing,
        revoke: revoke,
        leave: leave,
      );
      if (removing && mounted && isCurrent()) {
        (widget.onBack ?? () => NavoRouter.backFromChat(context))();
      }
    } finally {
      _changingChatHistory = false;
    }
  }

  Future<void> _exportChatHistory(
    ChatHistoryExportQuery query,
    bool Function() isCurrent, {
    required int accountSlot,
    required ChatHistoryExportOptions options,
  }) async {
    if (_exportingChatHistory || _changingChatHistory) return;
    _exportingChatHistory = true;
    final withAttachments = options.includesAttachments;
    Directory? temp;
    try {
      showToast(context, AppStringKeys.chatMenuExportPreparing);
      final snapshot = await query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      if (snapshot.boolean('has_protected_content') != false ||
          _vm.isSecretChat) {
        throw StateError('Chat does not allow exporting');
      }
      temp = await Directory.systemTemp.createTemp('navo-history-');
      final file = File('${temp.path}/history.txt');
      final sink = file.openWrite();
      final files = <int, ChatHistoryArchiveEntry>{};
      try {
        await writeChatHistory(
          sink,
          chatId: widget.chatId,
          title: _vm.peerTitle,
          query: query,
          options: options,
          exportAttachment: !withAttachments
              ? null
              : (attachment) async {
                  if (!isCurrent()) {
                    throw StateError('Chat is no longer active');
                  }
                  final cached = files[attachment.fileId];
                  if (cached != null) return cached.name;
                  final path = await TdFileCenter.shared.path(
                    attachment.fileId,
                    accountSlot: accountSlot,
                    priority: 1,
                  );
                  if (path == null) {
                    throw StateError('Attachment is unavailable');
                  }
                  if (!isCurrent()) {
                    throw StateError('Chat is no longer active');
                  }
                  final limit = options.maxMediaBytes;
                  if (limit != null && await File(path).length() > limit) {
                    return null;
                  }
                  final entry = (
                    name: chatHistoryArchiveAttachmentName(attachment, path),
                    path: path,
                  );
                  files[attachment.fileId] = entry;
                  return entry.name;
                },
        );
      } finally {
        await sink.close();
      }
      if (!isCurrent()) return;
      final path = withAttachments ? '${temp.path}/history.zip' : file.path;
      if (withAttachments) {
        await writeChatHistoryArchive(path, [
          (name: 'history.txt', path: file.path),
          ...files.values,
        ]);
      }
      if (!mounted || !isCurrent()) return;
      final extension = withAttachments ? 'zip' : 'txt';
      final result = await exportLocalFile(
        context,
        path: path,
        fileName: '${_vm.peerTitle}-${widget.chatId}.$extension',
        mimeType: withAttachments ? 'application/zip' : 'text/plain',
        chooseLocation: true,
      );
      if (!mounted || !isCurrent()) return;
      switch (result.status) {
        case ExportLocalFileStatus.exported:
          showToast(context, AppStringKeys.downloadManagerSavedToDevice);
        case ExportLocalFileStatus.cancelled:
          break;
        case ExportLocalFileStatus.failed:
        case ExportLocalFileStatus.missing:
          showToast(context, AppStringKeys.chatMenuExportFailed);
      }
    } catch (_) {
      if (mounted && isCurrent()) {
        showToast(context, AppStringKeys.chatMenuExportFailed);
      }
    } finally {
      _exportingChatHistory = false;
      if (temp != null) await _deleteMenuTempDirectory(temp);
    }
  }
}
