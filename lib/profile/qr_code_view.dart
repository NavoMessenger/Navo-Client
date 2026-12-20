//
//  qr_code_view.dart
//
//  我的二维码 — a personal QR card: a brand-gradient identity header, a
//  brand-tinted QR (high error correction) with the user's avatar inset in the
//  centre, on a shadowed card over a soft gradient. Encodes the user's public Navo
//  profile link. Port of the Swift `QRCodeView`.
//

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'package:navo/theme/glass_surface_style.dart';
import '../chat/chat_invite.dart';
import '../components/desktop.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';

class QRCodeView extends StatefulWidget {
  const QRCodeView({
    super.key,
    this.name = AppStringKeys.chatMeLabel,
    this.chatId,
    this.invite,
    this.profilePhoto,
    this.isGroup = false,
    this.isChannel = false,
  });
  final String name;
  final ChatInvite? invite;
  final TdFileRef? profilePhoto;
  final int? chatId; // non-null → render a group/chat QR instead of 我的二维码
  final bool isGroup;
  final bool isChannel;

  @override
  State<QRCodeView> createState() => _QRCodeViewState();
}

class _QRCodeViewState extends State<QRCodeView> {
  late String _name = widget.name;
  String? _displayLink;
  TdFileRef? _photo;
  String? _link;
  bool _loadDone = false;

  @override
  void initState() {
    super.initState();
    final invite = widget.invite;
    if (invite != null) {
      // A peer profile must never fall through to the signed-in user's QR.
      _displayLink = invite.display;
      _link = invite.url;
      _photo = widget.profilePhoto;
      _loadDone = true;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    if (widget.chatId != null) {
      await _loadGroup();
      return;
    }
    try {
      final me = await TdClient.shared.query({'@type': 'getMe'});
      final id = me.int64('id');
      final parsed = TDParse.userName(me);
      final username = TDParse.primaryUsername(me);
      String? link;
      if (username.isNotEmpty) {
        link = ChatInvite.public(username).url;
      } else {
        try {
          final res = await TdClient.shared.query({'@type': 'getUserLink'});
          link = res.str('url');
        } catch (_) {}
        link ??= id != null ? 'tg://user?id=$id' : null;
      }
      if (!mounted) return;
      setState(() {
        if (parsed.isNotEmpty) _name = parsed;
        _displayLink = username.isEmpty
            ? null
            : ChatInvite.public(username).display;
        _photo = TDParse.smallPhoto(me.obj('profile_photo'));
        _link = link;
        _loadDone = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loadDone = true);
    }
  }

  /// Group QR: a public chat → its navo.social/username link; a private group → its
  /// primary invite link (from full info). Falls back to a "no link" message.
  Future<void> _loadGroup() async {
    Map<String, dynamic>? chat;
    try {
      chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
    } catch (_) {}
    ChatInvite? link;
    final type = chat?.obj('type');
    try {
      if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        final sg = await TdClient.shared.query({
          '@type': 'getSupergroup',
          'supergroup_id': sgid,
        });
        final uname = TDParse.primaryUsername(sg);
        if (uname.isNotEmpty) {
          link = ChatInvite.public(uname);
        } else {
          final full = await TdClient.shared.query({
            '@type': 'getSupergroupFullInfo',
            'supergroup_id': sgid,
          });
          final url = ChatInvite.originalUrl(full);
          if (url != null && url.isNotEmpty) link = ChatInvite.original(url);
        }
      } else if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        final full = await TdClient.shared.query({
          '@type': 'getBasicGroupFullInfo',
          'basic_group_id': gid,
        });
        final url = ChatInvite.originalUrl(full);
        if (url != null && url.isNotEmpty) link = ChatInvite.original(url);
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      final t = chat?.str('title');
      if (t != null && t.isNotEmpty) _name = t;
      _photo = TDParse.smallPhoto(chat?.obj('photo'));
      _displayLink = link?.display;
      _link = link?.url;
      _loadDone = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              AppTheme.brand.withValues(alpha: .10),
              c.groupedBackground,
            ],
          ),
        ),
        child: Column(
          children: [
            NavHeader(
              title: widget.isChannel
                  ? AppStringKeys.tabChannels
                  : widget.isGroup
                  ? AppStringKeys.qrCodeGroupTitle
                  : widget.invite != null
                  ? AppStringKeys.peerProfileActionQr
                  : AppStringKeys.qrCodeMineTitle,
              onBack: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(26, 36, 26, 36),
                child: _card(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card() {
    final c = context.colors;
    return glassCard(
      borderRadius: BorderRadius.circular(AppRadius.card),
      child: Column(
        children: [
          _identityHeader(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 26),
            child: _qr(),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 26, left: 16, right: 16),
            child: Text(
              (widget.isChannel
                      ? AppStringKeys.chatJoinChannel
                      : widget.isGroup
                      ? AppStringKeys.qrCodeScanToJoinGroup
                      : widget.invite != null
                      ? AppStringKeys.chatInfoShareLink
                      : AppStringKeys.qrCodeScanToAddFriend)
                  .l10n(context),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _identityHeader() {
    final circleGroups = context.watch<ThemeController>().circularGroupAvatars;
    final squareGroupAvatar = widget.isGroup && !circleGroups;
    return Container(
      constraints: const BoxConstraints(minHeight: 92),
      decoration: BoxDecoration(gradient: AppTheme.brandGradient),
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Container(
            decoration: BoxDecoration(
              shape: squareGroupAvatar ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: squareGroupAvatar
                  ? BorderRadius.circular(AppRadius.control)
                  : null,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.9),
                width: 2,
              ),
            ),
            child: PhotoAvatar(
              title: _name.l10n(context),
              photo: _photo,
              square: squareGroupAvatar,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name.l10n(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodyLarge(
                    Colors.white,
                    weight: AppTextWeight.semibold,
                  ).copyWith(fontSize: 18),
                ),
                if ((_displayLink ?? '').isNotEmpty) ...[
                  const SizedBox(height: 3),
                  DesktopClickable(
                    tooltip: AppStrings.t(
                      AppStringKeys.channelManagementInviteCopy,
                    ),
                    onTap: () async {
                      final url = _link;
                      if (url == null || url.isEmpty) return;
                      await Clipboard.setData(ClipboardData(text: url));
                      if (mounted)
                        showToast(
                          context,
                          AppStringKeys.channelManagementInviteCopied,
                        );
                    },
                    child: Text(
                      _displayLink!,
                      style: AppTextStyle.footnote(
                        Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _qr() {
    final c = context.colors;
    final circleGroups = context.watch<ThemeController>().circularGroupAvatars;
    final squareGroupAvatar = widget.isGroup && !circleGroups;
    if (_link == null) {
      return SizedBox(
        width: 224,
        height: 224,
        child: Center(
          child: _loadDone
              ? Text(
                  AppStringKeys.qrCodeNoGroupQrCode.l10n(context),
                  style: AppTextStyle.callout(c.textSecondary),
                )
              : const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                ),
        ),
      );
    }
    return SizedBox(
      width: 224,
      height: 224,
      child: Stack(
        alignment: Alignment.center,
        children: [
          QrImageView(
            data: _link!,
            size: 224,
            errorCorrectionLevel: QrErrorCorrectLevel.H,
            // Fancy custom QR: rounded position eyes + circular data dots.
            eyeStyle: QrEyeStyle(
              eyeShape: QrEyeShape.circle,
              color: context.colors.action,
            ),
            dataModuleStyle: QrDataModuleStyle(
              dataModuleShape: QrDataModuleShape.circle,
              color: context.colors.action,
            ),
          ),
          // Avatar inset (H correction keeps it scannable).
          Container(
            decoration: BoxDecoration(
              shape: squareGroupAvatar ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: squareGroupAvatar
                  ? BorderRadius.circular(AppRadius.control)
                  : null,
              border: Border.all(color: Colors.white, width: 3),
            ),
            child: PhotoAvatar(
              title: _name.l10n(context),
              photo: _photo,
              size: 46,
              square: squareGroupAvatar,
            ),
          ),
        ],
      ),
    );
  }
}
