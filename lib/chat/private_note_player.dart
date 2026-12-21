import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../call/call_session_coordinator.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../media/media_session_coordinator.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_reports.dart';
import 'voice_audio.dart';

// This guards the interval between first playback and the server deletion
// update. Only message identifiers are kept, scoped to the current TDLib client.
final _consumed = <(int, int, int)>{};
final _viewers = <(int, int, int)>{};

Future<void> openPrivateNote(
  BuildContext context,
  ChatMessage message,
  int slot,
) async {
  final owner = TdMediaReports(accountSlot: slot);
  final chat = message.chatId;
  if (chat == null ||
      !owner.isCurrent ||
      message.id <= 0 ||
      (message.isOneTimeNote && message.isOutgoing)) {
    return;
  }
  final key = (owner.clientId, chat, message.id);
  if (_consumed.contains(key) || !_viewers.add(key)) return;
  try {
    if (message.isOneTimeNote &&
        !await confirmDialog(
          context,
          title: AppStringKeys.oneTimeNote,
          message: AppStringKeys.oneTimeConfirm,
        )) {
      return;
    }
    if (!context.mounted ||
        !owner.isCurrent ||
        !await CallSessionCoordinator.shared.requestStop()) {
      return;
    }
    if (!context.mounted || !owner.isCurrent) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _NoteDialog(message, owner),
    );
  } finally {
    _viewers.remove(key);
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog(this.message, this.owner);
  final ChatMessage message;
  final TdMediaReports owner;
  @override
  State<_NoteDialog> createState() => _Player();
}

class _Player extends State<_NoteDialog> with WidgetsBindingObserver {
  final voice = VoicePlayer();
  VideoPlayerController? video;
  bool done = false, ready = false;
  Timer? watch;
  bool get active =>
      mounted &&
      !done &&
      widget.owner.isCurrent &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode &&
      !CallSessionCoordinator.shared.occupied;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CallSessionCoordinator.shared.registerInterruption(this, close);
    watch = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!active) unawaited(close());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(start());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) unawaited(close());
  }

  Future<void> close() async {
    if (!mounted || done) return;
    done = true;
    watch?.cancel();
    final route = ModalRoute.of(context);
    if (route != null && route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> start() async {
    final msg = widget.message;
    final td = TdClient.shared;
    final owner = widget.owner;
    try {
      final raw = await td.queryTo({
        '@type': 'getMessage',
        'chat_id': msg.chatId,
        'message_id': msg.id,
      }, owner.clientId);
      if (!active) return;
      final current = TDParse.message(raw);
      if (current == null ||
          current.id != msg.id ||
          current.chatId != msg.chatId ||
          current.isOneTimeNote != msg.isOneTimeNote ||
          (current.isOneTimeNote && current.isOutgoing)) {
        throw const FormatException();
      }
      final file = current.videoNote ?? current.voice?.file;
      if (file == null || file.id != (msg.videoNote ?? msg.voice?.file)?.id) {
        throw const FormatException();
      }
      // Read directly from TDLib; never copy into the share, playlist or download history.
      final downloaded = await td.queryTo({
        '@type': 'downloadFile',
        'file_id': file.id,
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      }, owner.clientId);
      if (!active) return;
      final local = downloaded.obj('local');
      final path = local?.str('path') ?? '';
      if (path.isEmpty || local?['is_downloading_completed'] != true) {
        throw const FormatException();
      }
      if (current.videoNote != null) {
        final v = video = MediaSessionCoordinator.shared.createFileController(
          path,
        );
        await v.initialize();
        if (!active) return;
        v.addListener(onProgress);
        await v.play();
      } else {
        voice.addListener(onProgress);
        await voice.toggleLocal(path);
        if (!voice.isPlaying) throw const FormatException();
      }
      if (!active) return;
      if (msg.isOneTimeNote) {
        _consumed.add((owner.clientId, msg.chatId!, msg.id));
        if (_consumed.length > 256) _consumed.remove(_consumed.first);
      }
      setState(() => ready = true);
      if (!await owner.opened(msg.chatId!, msg.id) && msg.isOneTimeNote) {
        await close();
      }
    } catch (_) {
      if (mounted && !done) {
        showToast(context, AppStringKeys.topicPostContentActionFailed);
      }
      await close();
    }
  }

  void onProgress() {
    if (!mounted || !ready || done) return;
    final v = video?.value;
    if (v != null ? v.isCompleted || v.hasError : !voice.isPlaying) {
      unawaited(close());
    }
  }

  @override
  void dispose() {
    done = true;
    WidgetsBinding.instance.removeObserver(this);
    CallSessionCoordinator.shared.unregisterInterruption(this);
    watch?.cancel();
    voice.removeListener(onProgress);
    voice.dispose();
    final v = video;
    if (v != null) {
      v.removeListener(onProgress);
      unawaited(MediaSessionCoordinator.shared.disposeController(v));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      AppStrings.t(
        widget.message.isOneTimeNote
            ? AppStringKeys.oneTimeNote
            : AppStringKeys.tdMessageVideoMessage,
      ),
    ),
    content: SizedBox(
      width: 300,
      child: !ready
          ? const LinearProgressIndicator()
          : video != null
          ? AspectRatio(
              aspectRatio: 1,
              child: ClipOval(child: VideoPlayer(video!)),
            )
          : AnimatedBuilder(
              animation: voice,
              builder: (_, _) => LinearProgressIndicator(
                value: voice.total.inMilliseconds <= 0
                    ? null
                    : (voice.position.inMilliseconds /
                              voice.total.inMilliseconds)
                          .clamp(0, 1),
              ),
            ),
    ),
    actions: [
      TextButton(
        onPressed: close,
        child: Text(MaterialLocalizations.of(context).closeButtonLabel),
      ),
    ],
  );
}
