import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../moments/discovery/discovery.dart';
import '../platform/prefs_migration.dart';

/// Stable, account-scoped identity for a Telegram video playback position.
class VideoResumeIdentity {
  const VideoResumeIdentity({
    required this.accountSlot,
    required this.fileId,
    this.sourceChatId,
    this.messageId,
  });

  final int accountSlot;
  final int fileId;
  final int? sourceChatId;
  final int? messageId;

  static const prefix = 'navo.video.resume.';

  String get key {
    final chatId = sourceChatId;
    final id = messageId;
    if (chatId != null && id != null) {
      return '$prefix$accountSlot.$chatId.$id';
    }
    return '$prefix$accountSlot.file.$fileId';
  }

  /// Key used before resume positions were isolated by account slot.
  String get legacyKey {
    final chatId = sourceChatId;
    final id = messageId;
    if (chatId != null && id != null) return '$prefix$chatId.$id';
    return '$prefix$fileId';
  }
}

class VideoResumeStore {
  VideoResumeStore(this.identity);

  final VideoResumeIdentity identity;

  static const saveStep = Duration(seconds: 2);
  static const minimum = Duration(seconds: 3);
  static const endSlack = Duration(seconds: 8);
  static final Map<String, Future<void>> _pendingWrites = {};

  Future<Duration> load(Duration duration) async {
    await _pendingWrites[identity.key];
    try {
      final session = Discovery.shared.current;
      final chat = identity.sourceChatId, message = identity.messageId;
      if (session != null &&
          session.slot == identity.accountSlot &&
          chat != null &&
          message != null &&
          session.tracks(chat, message)) {
        final progress = session.playback(chat, message);
        if (progress != null) {
          return progress['watched'] == true
              ? Duration.zero
              : normalize(
                  Duration(milliseconds: progress['position'] as int),
                  duration,
                );
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await PrefsMigration.migratePrefixedKeys(
        prefs,
        VideoResumeIdentity.prefix,
      );
      var milliseconds = prefs.getInt(identity.key);
      if (milliseconds == null) {
        milliseconds = prefs.getInt(identity.legacyKey);
        if (milliseconds != null) {
          await prefs.setInt(identity.key, milliseconds);
          await prefs.remove(identity.legacyKey);
        }
      }
      return normalize(Duration(milliseconds: milliseconds ?? 0), duration);
    } catch (_) {
      return Duration.zero;
    }
  }

  Future<void> save(Duration position, Duration duration) {
    final session = Discovery.shared.current;
    final chat = identity.sourceChatId, message = identity.messageId;
    if (session != null &&
        session.slot == identity.accountSlot &&
        chat != null &&
        message != null) {
      session.progress(
        chat,
        message,
        position.inMilliseconds,
        duration.inMilliseconds,
      );
    }
    final key = identity.key;
    final previous = _pendingWrites[key] ?? Future<void>.value();
    final write = previous.catchError((_) {}).then<void>((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final normalized = normalize(position, duration);
        if (normalized == Duration.zero) {
          await prefs.remove(key);
        } else {
          await prefs.setInt(key, normalized.inMilliseconds);
        }
      } catch (_) {}
    });
    _pendingWrites[key] = write;
    return write.whenComplete(() {
      if (identical(_pendingWrites[key], write)) _pendingWrites.remove(key);
    });
  }

  static Duration normalize(Duration position, Duration duration) {
    if (position < minimum) return Duration.zero;
    if (duration > Duration.zero && duration - position <= endSlack) {
      return Duration.zero;
    }
    if (duration > Duration.zero && position > duration) return Duration.zero;
    return position;
  }
}
