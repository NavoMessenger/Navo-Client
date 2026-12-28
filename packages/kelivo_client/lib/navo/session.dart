import 'dart:async';
import 'dart:io';
import '../core/services/logging/flutter_logger.dart';

import '../core/database/app_database.dart';
import '../core/database/business_preferences.dart';
import '../core/database/chat_database_gateway.dart';
import '../core/services/backup/restore_startup_gate.dart';
import '../core/services/chat/chat_service.dart';
import '../core/services/chat/conversation_titles.dart';
import '../core/services/media/media_file_store.dart';
import '../core/services/media/media_generation_runner.dart';
import '../core/services/scheduled_tasks_service.dart';
import '../core/services/notification_service.dart';
import '../core/services/mobile_background.dart';
import '../core/services/usage/usage_recorder.dart';
import '../core/services/network/request_logger.dart';
import '../core/services/logging/context_logger.dart';
import '../utils/sandbox_path_resolver.dart';
import '../core/services/sandbox/workspace_channel.dart';
import 'access.dart';

/// One instance per activation. Opening/closing is serialized by the Navo
/// host so a late database release cannot detach another account's ledger.
final class ClientSession {
  ClientSession(this.access, this.secrets);
  final ClientAccess access;
  final ClientSecrets secrets;
  final _gateway = ChatDatabaseGateway();
  late final ChatDatabaseLease lease;
  late final BusinessPreferences preferences;
  late final ChatService chat;
  late final MediaGenerationRunner media;
  bool _leased = false;
  bool _running = false;
  Future<void>? _close;
  Future<void>? _titleRepair;

  Future<void> open() async {
    access.activate();
    NotificationService.clearNavigation();
    try {
      final directory = await access.directory.create(recursive: true);
      await SandboxPathResolver.init();
      access.check();
      await RestoreStartupGate.recoverAndRequireBusinessReady(
        appDataDirectory: directory,
      );
      access.check();
      lease = await _gateway.acquire(
        File('${directory.path}/${AppDatabase.databaseFileName}'),
      );
      _leased = true;
      preferences = BusinessPreferences(
        lease.businessRepository,
        secrets: secrets,
      );
      await preferences.load();
      access.check();
      chat = ChatService(existingRepository: lease.chatRepository);
      media = MediaGenerationRunner(
        repository: lease.mediaRepository,
        files: const MediaFileStore(),
        assistantForConversation: (id) => chat.getConversation(id)?.assistantId,
      );
      _running = true;
      UsageRecorder.instance
        ..isTemporaryConversation = chat.isTemporaryConversation
        ..attach(lease.chatRepository.usageLedger);
      // Finish database admission before exposing routes. A quick back gesture
      // must not leave a detached HomePage initializing chat against another slot.
      await Future.wait([chat.init(), media.initialized]);
      access.check();
      access.diagnosticScope = (id) {
        final selected = chat.currentConversationId;
        return selected != null &&
            (id == null || id == selected) &&
            !chat.isTemporaryConversation(selected);
      };
      chat.onSelectionChanged = () {
        unawaited(RequestLogger.setEnabled(false));
        unawaited(ContextLogger.setEnabled(false));
        unawaited(FlutterLogger.setEnabled(false));
      };
      await WorkspaceChannel.attach(access);
      access.check();
      ScheduledTasksService.configureDevice(preferences);
      _titleRepair = ConversationTitles.backfill(chat, () => access.valid);
    } catch (_) {
      await close();
      rethrow;
    }
  }

  String? get lastAnswer {
    if (!_running || !access.valid) return null;
    final id = chat.currentConversationId;
    if (id == null) return null;
    final message = chat.getMessages(id).lastOrNull;
    if (message == null || message.role != 'assistant' || message.isStreaming) {
      return null;
    }
    final answer = message.content.trim();
    return answer.isEmpty ? null : answer;
  }

  Future<void> close() => _close ??= _shutdown();
  Future<void> _shutdown() async {
    access.revoke();
    try {
      if (_running) {
        _running = false;
        try {
          await Future.wait([
            WorkspaceChannel.detach(access),
            ScheduledTasksService.instance.stopForExit(),
            MobileBackgroundCoordinator.detachAccount(),
            RequestLogger.setEnabled(false),
            ContextLogger.setEnabled(false),
            FlutterLogger.setEnabled(false),
            media.shutdown(),
            if (_titleRepair != null) _titleRepair!,
          ]);
        } finally {
          await UsageRecorder.instance.detach();
          UsageRecorder.instance.isTemporaryConversation = null;
          await chat.close();
          chat.dispose();
          media.dispose();
        }
      }
    } finally {
      if (_leased) {
        try {
          await preferences.close();
        } finally {
          await lease.release();
        }
      }
      await _gateway.shutdown();
    }
  }
}
