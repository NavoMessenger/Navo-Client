import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../app/coalescing_task_runner.dart';
import '../media/media_download_coordinator.dart';
import '../platform/download_file_name.dart';
import '../platform/download_foreground_service.dart';
import '../platform/download_name_recovery.dart';
import '../platform/download_storage.dart';
import '../platform/open_local_file.dart'
    show ensureFileNameExtension, inferMimeType;
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';

import 'download_manager_controller.dart';

enum DownloadTransferState {
  idle,
  queued,
  downloading,
  paused,
  completed,
  failed,
}

enum DownloadOfflineState {
  notRequested,
  persisting,
  available,
  deleted,
  failed,
}

enum DownloadExportState {
  notRequested,
  awaitingExport,
  exporting,
  exported,
  failed,
}

@immutable
class DownloadRecord {
  const DownloadRecord({
    required this.key,
    required this.kind,
    this.requestedPurposes = const <DownloadPurpose>{},
    this.transferState = DownloadTransferState.idle,
    this.offlineState = DownloadOfflineState.notRequested,
    this.exportState = DownloadExportState.notRequested,
    this.chatId,
    this.messageId,
    this.fileName,
    this.originalFileName,
    this.nameOrigin = DownloadNameOrigin.legacy,
    this.exportedFileName,
    this.mimeType,
    this.total = 0,
    this.tdlibCachedPath,
    this.offlinePath,
    this.exportedPath,
    this.transferError,
    this.offlineError,
    this.exportError,
    this.historyVisible = true,
    this.updatedAt = 0,
  });

  static const Object _unset = Object();
  final DownloadKey key;
  final DownloadMediaKind kind;
  final Set<DownloadPurpose> requestedPurposes;
  final DownloadTransferState transferState;
  final DownloadOfflineState offlineState;
  final DownloadExportState exportState;
  final int? chatId;
  final int? messageId;
  final String? fileName;
  final String? originalFileName;
  final DownloadNameOrigin nameOrigin;
  final String? exportedFileName;
  final String? mimeType;
  final int total;
  final String? tdlibCachedPath;
  final String? offlinePath;
  final String? exportedPath;
  final String? transferError;
  final String? offlineError;
  final String? exportError;
  final bool historyVisible;
  final int updatedAt;

  DownloadPurpose get purpose =>
      requestedPurposes.contains(DownloadPurpose.export)
      ? DownloadPurpose.export
      : requestedPurposes.contains(DownloadPurpose.offline)
      ? DownloadPurpose.offline
      : requestedPurposes.firstOrNull ?? DownloadPurpose.playback;

  /// Compatibility view for existing UI. New code uses the split states.
  DownloadState get state {
    switch (exportState) {
      case DownloadExportState.exported:
        return DownloadState.exported;
      case DownloadExportState.exporting:
        return DownloadState.exporting;
      case DownloadExportState.awaitingExport:
        return DownloadState.awaitingExport;
      case DownloadExportState.failed:
      case DownloadExportState.notRequested:
        break;
    }
    if (offlineState == DownloadOfflineState.available ||
        transferState == DownloadTransferState.completed) {
      return DownloadState.cached;
    }
    return switch (transferState) {
      DownloadTransferState.queued => DownloadState.queued,
      DownloadTransferState.downloading => DownloadState.downloading,
      DownloadTransferState.paused => DownloadState.paused,
      DownloadTransferState.failed => DownloadState.failed,
      _ => DownloadState.queued,
    };
  }

  String? get cachedPath => tdlibCachedPath;
  String? get actualExportedFileName =>
      exportedFileName ?? exportedNameFromLocation(exportedPath);
  String? get error => exportError ?? offlineError ?? transferError;

  DownloadRecord copyWith({
    DownloadMediaKind? kind,
    Set<DownloadPurpose>? requestedPurposes,
    DownloadTransferState? transferState,
    DownloadOfflineState? offlineState,
    DownloadExportState? exportState,
    Object? chatId = _unset,
    Object? messageId = _unset,
    Object? fileName = _unset,
    Object? originalFileName = _unset,
    DownloadNameOrigin? nameOrigin,
    Object? exportedFileName = _unset,
    Object? mimeType = _unset,
    int? total,
    Object? tdlibCachedPath = _unset,
    Object? offlinePath = _unset,
    Object? exportedPath = _unset,
    Object? transferError = _unset,
    Object? offlineError = _unset,
    Object? exportError = _unset,
    bool? historyVisible,
    int? updatedAt,
  }) => DownloadRecord(
    key: key,
    kind: kind ?? this.kind,
    requestedPurposes: requestedPurposes ?? this.requestedPurposes,
    transferState: transferState ?? this.transferState,
    offlineState: offlineState ?? this.offlineState,
    exportState: exportState ?? this.exportState,
    chatId: identical(chatId, _unset) ? this.chatId : chatId as int?,
    messageId: identical(messageId, _unset)
        ? this.messageId
        : messageId as int?,
    fileName: identical(fileName, _unset) ? this.fileName : fileName as String?,
    originalFileName: identical(originalFileName, _unset)
        ? this.originalFileName
        : originalFileName as String?,
    nameOrigin: nameOrigin ?? this.nameOrigin,
    exportedFileName: identical(exportedFileName, _unset)
        ? this.exportedFileName
        : exportedFileName as String?,
    mimeType: identical(mimeType, _unset) ? this.mimeType : mimeType as String?,
    total: total ?? this.total,
    tdlibCachedPath: identical(tdlibCachedPath, _unset)
        ? this.tdlibCachedPath
        : tdlibCachedPath as String?,
    offlinePath: identical(offlinePath, _unset)
        ? this.offlinePath
        : offlinePath as String?,
    exportedPath: identical(exportedPath, _unset)
        ? this.exportedPath
        : exportedPath as String?,
    transferError: identical(transferError, _unset)
        ? this.transferError
        : transferError as String?,
    offlineError: identical(offlineError, _unset)
        ? this.offlineError
        : offlineError as String?,
    exportError: identical(exportError, _unset)
        ? this.exportError
        : exportError as String?,
    historyVisible: historyVisible ?? this.historyVisible,
    updatedAt: updatedAt ?? DateTime.now().millisecondsSinceEpoch,
  );

  Map<String, dynamic> toJson() => {
    'version': 2,
    'account_slot': key.accountSlot,
    'file_id': key.fileId,
    'kind': kind.name,
    'requested_purposes': requestedPurposes.map((e) => e.name).toList(),
    'transfer_state': transferState.name,
    'offline_state': offlineState.name,
    'export_state': exportState.name,
    if (chatId != null) 'chat_id': chatId,
    if (messageId != null) 'message_id': messageId,
    if (fileName != null) 'file_name': fileName,
    if (originalFileName != null) 'original_file_name': originalFileName,
    'name_origin': nameOrigin.name,
    if (exportedFileName != null) 'exported_file_name': exportedFileName,
    if (mimeType != null) 'mime_type': mimeType,
    'total': total,
    if (tdlibCachedPath != null) 'tdlib_cached_path': tdlibCachedPath,
    if (offlinePath != null) 'offline_path': offlinePath,
    if (exportedPath != null) 'exported_path': exportedPath,
    if (transferError != null) 'transfer_error': transferError,
    if (offlineError != null) 'offline_error': offlineError,
    if (exportError != null) 'export_error': exportError,
    'history_visible': historyVisible,
    'updated_at': updatedAt,
  };

  static DownloadRecord? fromJson(Map<String, dynamic> json) {
    final slot = (json['account_slot'] as num?)?.toInt();
    final fileId = (json['file_id'] as num?)?.toInt();
    final kind = DownloadMediaKind.values
        .where((e) => e.name == json['kind'])
        .firstOrNull;
    if (slot == null || fileId == null || kind == null) return null;
    if ((json['version'] as num?)?.toInt() == 2) {
      final purposes = (json['requested_purposes'] as List? ?? const [])
          .whereType<String>()
          .map(
            (name) =>
                DownloadPurpose.values.where((e) => e.name == name).firstOrNull,
          )
          .whereType<DownloadPurpose>()
          .toSet();
      return DownloadRecord(
        key: DownloadKey(slot, fileId),
        kind: kind,
        requestedPurposes: purposes,
        transferState: _enumByName(
          DownloadTransferState.values,
          json['transfer_state'],
          DownloadTransferState.idle,
        ),
        offlineState: _enumByName(
          DownloadOfflineState.values,
          json['offline_state'],
          DownloadOfflineState.notRequested,
        ),
        exportState: _enumByName(
          DownloadExportState.values,
          json['export_state'],
          DownloadExportState.notRequested,
        ),
        chatId: (json['chat_id'] as num?)?.toInt(),
        messageId: (json['message_id'] as num?)?.toInt(),
        fileName: json['file_name'] as String?,
        originalFileName: json['original_file_name'] as String?,
        nameOrigin: _enumByName(
          DownloadNameOrigin.values,
          json['name_origin'],
          DownloadNameOrigin.legacy,
        ),
        exportedFileName: json['exported_file_name'] as String?,
        mimeType: json['mime_type'] as String?,
        total: (json['total'] as num?)?.toInt() ?? 0,
        tdlibCachedPath: json['tdlib_cached_path'] as String?,
        offlinePath: json['offline_path'] as String?,
        exportedPath: json['exported_path'] as String?,
        transferError: json['transfer_error'] as String?,
        offlineError: json['offline_error'] as String?,
        exportError: json['export_error'] as String?,
        historyVisible: json['history_visible'] != false,
        updatedAt: (json['updated_at'] as num?)?.toInt() ?? 0,
      );
    }
    return _fromV1(json, slot, fileId, kind);
  }

  static DownloadRecord _fromV1(
    Map<String, dynamic> json,
    int slot,
    int fileId,
    DownloadMediaKind kind,
  ) {
    final purpose = DownloadPurpose.values
        .where((e) => e.name == json['purpose'])
        .firstOrNull;
    final oldState = DownloadState.values
        .where((e) => e.name == json['state'])
        .firstOrNull;
    return DownloadRecord(
      key: DownloadKey(slot, fileId),
      kind: kind,
      requestedPurposes: {?purpose},
      transferState: switch (oldState) {
        DownloadState.downloading => DownloadTransferState.downloading,
        DownloadState.paused => DownloadTransferState.paused,
        DownloadState.failed => DownloadTransferState.failed,
        DownloadState.cached ||
        DownloadState.awaitingExport ||
        DownloadState.exporting ||
        DownloadState.exported => DownloadTransferState.completed,
        _ => DownloadTransferState.queued,
      },
      offlineState: purpose == DownloadPurpose.offline
          ? DownloadOfflineState.persisting
          : DownloadOfflineState.notRequested,
      exportState: switch (oldState) {
        DownloadState.exported => DownloadExportState.exported,
        DownloadState.exporting ||
        DownloadState.awaitingExport => DownloadExportState.awaitingExport,
        _ =>
          purpose == DownloadPurpose.export && oldState == DownloadState.failed
              ? DownloadExportState.failed
              : DownloadExportState.notRequested,
      },
      chatId: (json['chat_id'] as num?)?.toInt(),
      messageId: (json['message_id'] as num?)?.toInt(),
      fileName: json['file_name'] as String?,
      mimeType: json['mime_type'] as String?,
      total: (json['total'] as num?)?.toInt() ?? 0,
      tdlibCachedPath: json['cached_path'] as String?,
      exportedPath: json['exported_path'] as String?,
      transferError: json['error'] as String?,
    );
  }
}

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) =>
    values.where((value) => value.name == name).firstOrNull ?? fallback;

/// Progress/state changes are allowed; identity, visibility and a resolved name
/// are not. Epoch/client checks at the call site also reject remove/recreate.
bool canApplyRecoveredDownloadName(
  DownloadRecord captured,
  DownloadRecord? current,
) =>
    current != null &&
    current.key == captured.key &&
    current.historyVisible &&
    current.chatId == captured.chatId &&
    current.messageId == captured.messageId &&
    current.nameOrigin == DownloadNameOrigin.legacy;

class DownloadCoordinator extends ChangeNotifier {
  DownloadCoordinator._();
  @visibleForTesting
  DownloadCoordinator.forTesting({
    required File ledger,
    required Iterable<DownloadRecord> records,
  }) {
    _ledger = ledger;
    _records.addEntries(records.map((record) => MapEntry(record.key, record)));
    _initialization = Future<void>.value();
  }
  static final DownloadCoordinator shared = DownloadCoordinator._();

  final Map<DownloadKey, DownloadRecord> _records = {};
  final Map<DownloadKey, Future<String?>> _fullTransfers = {};
  final Map<DownloadKey, Future<void>> _offlineCopies = {};
  final Map<DownloadKey, int> _transferGenerations = {};
  final Set<DownloadKey> _exportLeases = {};
  final Set<DownloadKey> _pausePending = {};
  final Set<int> _removedSlots = {};
  File? _ledger;
  Directory? _offlineRoot;
  Future<void>? _initialization;
  late final _ledgerWrites = CoalescingTaskRunner(_writeLedger);
  int _ledgerRevision = 0;
  int _persistedRevision = 0;

  List<DownloadRecord> recordsFor(int accountSlot) => List.unmodifiable(
    _records.values.where((record) => record.key.accountSlot == accountSlot),
  );
  DownloadRecord? recordFor(int fileId, {int? accountSlot}) =>
      _records[DownloadKey(accountSlot ?? TdClient.shared.activeSlot, fileId)];
  final _nameRecovery = DownloadNameRecoveryQueue<DownloadKey>();
  final _nameEpochs = <DownloadKey, int>{};

  /// Invoked by a built row or an explicit action, never during startup restore.
  Future<void> recoverDisplayName(
    DownloadKey key, {
    bool localOnly = false,
  }) async {
    final record = _records[key];
    if (record == null ||
        !record.historyVisible ||
        record.nameOrigin != DownloadNameOrigin.legacy) {
      return;
    }
    final client = TdClient.shared;
    final clientId = client.clientId(key.accountSlot);
    if (clientId == null) return;
    final epoch = _nameEpochs[key] ?? 0;
    await _nameRecovery.schedule(key, () async {
      bool valid() {
        final current = _records[key];
        return client.clientId(key.accountSlot) == clientId &&
            (_nameEpochs[key] ?? 0) == epoch &&
            canApplyRecoveredDownloadName(record, current);
      }

      if (!valid()) return;
      ResolvedDownloadName resolved;
      final date = DateTime.fromMillisecondsSinceEpoch(record.updatedAt);
      if ((record.chatId ?? 0) != 0 && (record.messageId ?? 0) != 0) {
        try {
          final request = <String, dynamic>{
            '@type': 'getMessageLocally',
            'chat_id': record.chatId,
            'message_id': record.messageId,
          };
          Map<String, dynamic> message;
          try {
            message = await client.queryTo(
              request,
              clientId,
              timeout: const Duration(seconds: 2),
            );
          } on TdError {
            if (localOnly) rethrow;
            request['@type'] = 'getMessage';
            message = await client.queryTo(
              request,
              clientId,
              timeout: const Duration(seconds: 12),
            );
          }
          if (message['@type'] != 'message') return;
          resolved =
              DownloadManagerController.messageContainsFile(message, key.fileId)
              ? DownloadManagerController.nameFromMessage(message, date: date)
              : resolveDownloadName(
                  kind: record.kind.name,
                  mimeType:
                      record.mimeType ??
                      inferMimeType(fileName: record.fileName),
                  date: date,
                );
        } on TdError catch (error) {
          if (localOnly) rethrow;
          // Only the definitive missing-message response permits a fallback.
          if (error.code != 404 &&
              !(error.code == 400 &&
                  {
                    'message not found',
                    'message_id_invalid',
                  }.contains(error.message.toLowerCase()))) {
            rethrow;
          }
          resolved = resolveDownloadName(
            kind: record.kind.name,
            mimeType:
                record.mimeType ?? inferMimeType(fileName: record.fileName),
            date: date,
          );
        }
      } else {
        // No metadata can prove whether a numeric legacy name was genuine.
        if (record.fileName?.isNotEmpty == true) return;
        resolved = resolveDownloadName(
          kind: record.kind.name,
          mimeType: record.mimeType,
          date: date,
        );
      }
      if (!valid()) return;
      final current = _records[key]!;
      _records[key] = current.copyWith(
        fileName: resolved.fileName,
        originalFileName: resolved.originalFileName,
        nameOrigin: resolved.origin,
        updatedAt: current.updatedAt,
      );
      DownloadManagerController.shared.applyRecoveredName(
        key,
        resolved,
        chatId: record.chatId,
        messageId: record.messageId,
      );
      _publish();
    });
  }

  Future<void> initialize() => _initialization ??= _initialize();

  /// Clears only completed history for one account. Persistent offline files
  /// and external exports remain represented by their independent states.
  Future<bool> clearRecentFor(int accountSlot) async {
    await initialize();
    final manager = DownloadManagerController.shared;
    final previous = <DownloadKey, DownloadRecord>{};
    final hidden = <DownloadKey, DownloadRecord>{};
    for (final item in manager.recentDownloads) {
      if (item.accountSlot != accountSlot) continue;
      final key = DownloadKey(accountSlot, item.fileId);
      final record = _records[key];
      if (record != null) previous[key] = record;
      hidden[key] =
          (record ??
                  DownloadRecord(
                    key: key,
                    kind: DownloadMediaKind.document,
                    transferState: DownloadTransferState.completed,
                    fileName: item.fileName,
                    tdlibCachedPath: item.localPath,
                  ))
              .copyWith(historyVisible: false);
    }
    for (final entry in _records.entries.toList(growable: false)) {
      final record = entry.value;
      if (entry.key.accountSlot != accountSlot ||
          record.transferState == DownloadTransferState.queued ||
          record.transferState == DownloadTransferState.downloading ||
          record.transferState == DownloadTransferState.paused ||
          record.transferState == DownloadTransferState.failed ||
          !(record.transferState == DownloadTransferState.completed ||
              record.offlineState == DownloadOfflineState.available ||
              record.exportState == DownloadExportState.awaitingExport ||
              record.exportState == DownloadExportState.exported) ||
          record.exportState == DownloadExportState.exporting ||
          record.offlineState == DownloadOfflineState.persisting) {
        continue;
      }
      previous.putIfAbsent(entry.key, () => record);
      hidden[entry.key] = record.copyWith(historyVisible: false);
    }
    for (final key in hidden.keys) {
      _nameEpochs[key] = (_nameEpochs[key] ?? 0) + 1;
    }
    _records.addAll(hidden);
    try {
      await _persist();
      if (!await manager.clearRecent(accountSlot: accountSlot)) {
        manager.forgetCompletedLocally(accountSlot);
      }
      notifyListeners();
      return true;
    } catch (error) {
      for (final key in hidden.keys) {
        if (previous[key] case final record?) {
          _records[key] = record;
        } else {
          _records.remove(key);
        }
      }
      debugPrint('download history persist failed: $error');
      notifyListeners();
      return false;
    }
  }

  /// Removes one row from history without deleting the cache, offline copy,
  /// or external file. A later explicit download may show it again.
  Future<bool> removeHistory(DownloadKey key) async {
    _nameEpochs[key] = (_nameEpochs[key] ?? 0) + 1;
    await initialize();
    final manager = DownloadManagerController.shared;
    final item = manager.itemFor(key.fileId, accountSlot: key.accountSlot);
    if (item != null && !item.isCompleted) {
      return false;
    }
    final record = _records[key];
    _records[key] =
        (record ??
                DownloadRecord(
                  key: key,
                  kind: DownloadMediaKind.document,
                  transferState: DownloadTransferState.completed,
                  fileName: item?.fileName,
                  tdlibCachedPath: item?.localPath,
                ))
            .copyWith(historyVisible: false);
    try {
      await _persist();
      if (item != null &&
          !await manager.remove(key.fileId, accountSlot: key.accountSlot)) {
        manager.forgetCompletedLocally(key.accountSlot, fileId: key.fileId);
      }
      notifyListeners();
      return true;
    } catch (error) {
      if (record == null) {
        _records.remove(key);
      } else {
        _records[key] = record;
      }
      debugPrint('download history removal failed: $error');
      notifyListeners();
      return false;
    }
  }

  Future<void> markCacheMissing(DownloadKey key) async {
    await initialize();
    final record = _records[key];
    if (record == null) return;
    _records[key] = record.copyWith(
      transferState: DownloadTransferState.failed,
      transferError: 'file_missing',
      tdlibCachedPath: null,
    );
    _publish();
  }

  Future<void> _initialize() async {
    final support = await getApplicationSupportDirectory();
    _ledger = File(_joinPath([support.path, 'downloads-v2.json']));
    _offlineRoot = Directory(_joinPath([support.path, 'offline']));
    await _offlineRoot!.create(recursive: true);
    await excludeDownloadPathFromBackup(_offlineRoot!.path);
    final backup = File('${_ledger!.path}.bak');
    if (!await _ledger!.exists() && await backup.exists()) {
      try {
        await backup.rename(_ledger!.path);
      } catch (_) {}
    }
    await _load();
    if (_records.isEmpty) {
      await _loadV1(File(_joinPath([support.path, 'downloads-v1.json'])));
    }
    DownloadManagerController.shared.addListener(_syncManagedRecords);
    DownloadForegroundService.registerActions(
      'coordinator',
      pauseAll: _pauseAllContextless,
      cancelAll: _cancelAllContextless,
    );
    for (final original in _records.values.toList(growable: false)) {
      var record = original;
      if (record.exportState == DownloadExportState.exporting) {
        record = record.copyWith(
          exportState: DownloadExportState.awaitingExport,
        );
      }
      if (record.offlineState == DownloadOfflineState.available &&
          !await _fileExists(record.offlinePath)) {
        record = record.copyWith(
          offlineState: DownloadOfflineState.persisting,
          offlinePath: null,
        );
      }
      _records[record.key] = record;
      if (record.fileName != null) {
        DownloadManagerController.shared.seedResolvedName(
          record.key,
          ResolvedDownloadName(
            record.fileName!,
            record.nameOrigin,
            record.originalFileName,
          ),
        );
      }
      if (record.offlineState == DownloadOfflineState.persisting ||
          record.transferState == DownloadTransferState.downloading ||
          record.transferState == DownloadTransferState.queued) {
        unawaited(_resume(record));
      }
    }
    await _persist();
  }

  void _syncManagedRecords() {
    var changed = false;
    for (final entry in _records.entries.toList(growable: false)) {
      final record = entry.value;
      if ((record.chatId ?? 0) == 0 || (record.messageId ?? 0) == 0) continue;
      final item = DownloadManagerController.shared.itemFor(
        record.key.fileId,
        accountSlot: record.key.accountSlot,
      );
      if (item == null) continue;
      final syncName = item.nameOrigin != DownloadNameOrigin.legacy;
      final transfer = item.isCompleted
          ? DownloadTransferState.completed
          : item.isPaused
          ? DownloadTransferState.paused
          : item.isActive
          ? DownloadTransferState.downloading
          : DownloadTransferState.queued;
      if (transfer == record.transferState &&
          item.localPath == record.tdlibCachedPath &&
          (!syncName ||
              (item.fileName == record.fileName &&
                  item.nameOrigin == record.nameOrigin &&
                  item.originalFileName == record.originalFileName)) &&
          !(item.isActive && !record.historyVisible)) {
        continue;
      }
      _records[entry.key] = record.copyWith(
        fileName: syncName ? item.fileName : record.fileName,
        originalFileName: syncName
            ? item.originalFileName
            : record.originalFileName,
        nameOrigin: syncName ? item.nameOrigin : record.nameOrigin,
        transferState: transfer,
        tdlibCachedPath: item.localPath,
        transferError: null,
        historyVisible: item.isActive ? true : record.historyVisible,
      );
      changed = true;
      if (item.isCompleted &&
          record.offlineState == DownloadOfflineState.persisting) {
        unawaited(_finishOfflinePersistence(entry.key, item.localPath));
      }
    }
    if (changed) _publish();
  }

  Future<DownloadRecord> requestOffline({
    required int fileId,
    required DownloadMediaKind kind,
    int? accountSlot,
    int? chatId,
    int? messageId,
    String? fileName,
    String? mimeType,
    int total = 0,
  }) async {
    await initialize();
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    _removedSlots.remove(slot);
    final key = DownloadKey(slot, fileId);
    if (_records[key]?.transferState == DownloadTransferState.idle) {
      await _fullTransfers[key];
    }
    final record =
        _mergeRequest(
          key: key,
          purpose: DownloadPurpose.offline,
          kind: kind,
          chatId: chatId,
          messageId: messageId,
          fileName: fileName,
          mimeType: mimeType,
          total: total,
        ).copyWith(
          offlineState: DownloadOfflineState.persisting,
          offlineError: null,
        );
    _records[key] = record;
    _publish();
    unawaited(recoverDisplayName(key));
    unawaited(_resume(record));
    return record;
  }

  Future<DownloadRecord> enqueueOffline({
    required int fileId,
    required DownloadMediaKind kind,
    int? accountSlot,
    int? chatId,
    int? messageId,
    String? fileName,
    String? mimeType,
    int total = 0,
  }) => requestOffline(
    fileId: fileId,
    kind: kind,
    accountSlot: accountSlot,
    chatId: chatId,
    messageId: messageId,
    fileName: fileName,
    mimeType: mimeType,
    total: total,
  );

  Future<DownloadRecord> prepareExport({
    required int fileId,
    required DownloadMediaKind kind,
    int? accountSlot,
    int? chatId,
    int? messageId,
    String? fileName,
    String? mimeType,
    int total = 0,
  }) async {
    await initialize();
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    _removedSlots.remove(slot);
    final key = DownloadKey(slot, fileId);
    if (_records[key]?.transferState == DownloadTransferState.idle) {
      await _fullTransfers[key];
    }
    final record =
        _mergeRequest(
          key: key,
          purpose: DownloadPurpose.export,
          kind: kind,
          chatId: chatId,
          messageId: messageId,
          fileName: fileName,
          mimeType: mimeType,
          total: total,
        ).copyWith(
          exportState: DownloadExportState.awaitingExport,
          exportError: null,
        );
    _records[key] = record;
    _publish();
    final generation = _transferGenerations[key] ?? 0;
    final recovery = recoverDisplayName(key, localOnly: true);
    final path = await _ensureFullFile(record);
    await recovery;
    if ((_transferGenerations[key] ?? 0) != generation ||
        !_records.containsKey(key)) {
      return _records[key] ?? record;
    }
    final current = _records[key] ?? record;
    _records[key] = path == null
        ? current.copyWith(
            transferState: DownloadTransferState.failed,
            exportState: DownloadExportState.failed,
            transferError: 'download_failed',
            exportError: 'download_failed',
          )
        : current.copyWith(
            transferState: DownloadTransferState.completed,
            exportState: DownloadExportState.awaitingExport,
            tdlibCachedPath: path,
            transferError: null,
            exportError: null,
          );
    _publish();
    return _records[key]!;
  }

  DownloadRecord _mergeRequest({
    required DownloadKey key,
    required DownloadPurpose purpose,
    required DownloadMediaKind kind,
    int? chatId,
    int? messageId,
    String? fileName,
    String? mimeType,
    int total = 0,
  }) {
    final existing = _records[key];
    if (existing == null ||
        (chatId != null && chatId != existing.chatId) ||
        (messageId != null && messageId != existing.messageId)) {
      _nameEpochs[key] = (_nameEpochs[key] ?? 0) + 1;
    }
    final resolved = resolveDownloadName(
      originalFileName: fileName,
      mimeType: mimeType,
      kind: kind.name,
    );
    final keep = existing?.fileName != null;
    return (existing ?? DownloadRecord(key: key, kind: kind)).copyWith(
      kind: kind,
      historyVisible: true,
      requestedPurposes: {...?existing?.requestedPurposes, purpose},
      transferState: existing?.transferState == DownloadTransferState.completed
          ? DownloadTransferState.completed
          : DownloadTransferState.queued,
      chatId: chatId ?? existing?.chatId,
      messageId: messageId ?? existing?.messageId,
      fileName: keep ? existing!.fileName : resolved.fileName,
      originalFileName: keep
          ? existing!.originalFileName
          : resolved.originalFileName,
      nameOrigin: keep
          ? existing!.nameOrigin
          : ((chatId ?? 0) != 0 && (messageId ?? 0) != 0
                ? DownloadNameOrigin.legacy
                : resolved.origin),
      mimeType: mimeType ?? existing?.mimeType,
      total: total > 0 ? total : existing?.total,
    );
  }

  Future<void> _resume(DownloadRecord record) async {
    final generation = _transferGenerations[record.key] ?? 0;
    final path = await _ensureFullFile(record);
    if ((_transferGenerations[record.key] ?? 0) != generation ||
        !_records.containsKey(record.key)) {
      return;
    }
    final current = _records[record.key] ?? record;
    if (path == null) {
      _records[record.key] = current.copyWith(
        transferState: DownloadTransferState.failed,
        offlineState:
            current.requestedPurposes.contains(DownloadPurpose.offline)
            ? DownloadOfflineState.failed
            : current.offlineState,
        transferError: 'download_failed',
        offlineError:
            current.requestedPurposes.contains(DownloadPurpose.offline)
            ? 'download_failed'
            : current.offlineError,
      );
      _publish();
      return;
    }
    _records[record.key] = current.copyWith(
      transferState: DownloadTransferState.completed,
      tdlibCachedPath: path,
      transferError: null,
    );
    _publish();
    if (current.requestedPurposes.contains(DownloadPurpose.offline)) {
      await _finishOfflinePersistence(record.key, path);
    }
  }

  Future<String?> _ensureFullFile(DownloadRecord record) =>
      _fullTransfers.putIfAbsent(record.key, () async {
        final generation = _transferGenerations[record.key] ?? 0;
        try {
          _records[record.key] = (_records[record.key] ?? record).copyWith(
            transferState: DownloadTransferState.downloading,
            transferError: null,
          );
          _publish();
          if ((record.chatId ?? 0) != 0 && (record.messageId ?? 0) != 0) {
            MediaDownloadCoordinator.shared.beginManagedDownload(
              record.key.fileId,
              accountSlot: record.key.accountSlot,
            );
            try {
              await DownloadManagerController.shared.enqueue(
                fileId: record.key.fileId,
                chatId: record.chatId!,
                messageId: record.messageId!,
                accountSlot: record.key.accountSlot,
                fileName: record.fileName,
                originalFileName: record.originalFileName,
                nameOrigin: record.nameOrigin,
              );
              if ((_transferGenerations[record.key] ?? 0) != generation) {
                await DownloadManagerController.shared.remove(
                  record.key.fileId,
                  accountSlot: record.key.accountSlot,
                );
                return null;
              }
              if (_pausePending.remove(record.key)) {
                await DownloadManagerController.shared.setPaused(
                  record.key.fileId,
                  true,
                  accountSlot: record.key.accountSlot,
                );
              }
              if (!await DownloadManagerController.shared.waitUntilCompleted(
                record.key,
              )) {
                return null;
              }
              if ((_transferGenerations[record.key] ?? 0) != generation) {
                return null;
              }
              return await TdFileCenter.shared.existingLocalPath(
                record.key.fileId,
                accountSlot: record.key.accountSlot,
              );
            } finally {
              MediaDownloadCoordinator.shared.endManagedDownload(
                record.key.fileId,
                accountSlot: record.key.accountSlot,
              );
            }
          }
          if (record.kind == DownloadMediaKind.video ||
              record.kind == DownloadMediaKind.animation) {
            await MediaDownloadCoordinator.shared.continueToCompletion(
              record.key.fileId,
              total: record.total,
              accountSlot: record.key.accountSlot,
            );
          }
          return await TdFileCenter.shared.path(
            record.key.fileId,
            accountSlot: record.key.accountSlot,
          );
        } catch (_) {
          return null;
        } finally {
          _fullTransfers.remove(record.key)?.ignore();
        }
      });

  Future<void> _finishOfflinePersistence(DownloadKey key, String? sourcePath) =>
      _offlineCopies.putIfAbsent(key, () async {
        try {
          await _persistOfflineCopy(key, sourcePath);
        } finally {
          _offlineCopies.remove(key)?.ignore();
        }
      });

  Future<void> _persistOfflineCopy(DownloadKey key, String? sourcePath) async {
    final record = _records[key];
    if (record == null ||
        _removedSlots.contains(key.accountSlot) ||
        sourcePath == null ||
        sourcePath.isEmpty) {
      return;
    }
    final source = File(sourcePath);
    if (!await source.exists()) return;
    _records[key] = record.copyWith(
      offlineState: DownloadOfflineState.persisting,
      offlineError: null,
    );
    _publish();
    try {
      final sourceLength = await source.length();
      if (!await hasDownloadStorageCapacity(
        record.total > 0 ? record.total : sourceLength,
        path: _offlineRoot!.path,
      )) {
        throw const FileSystemException(
          'not_enough_space',
          '',
          OSError('disk full', 28),
        );
      }
      final directory = Directory(
        _joinPath([_offlineRoot!.path, '${key.accountSlot}', '${key.fileId}']),
      );
      await directory.create(recursive: true);
      final name = sanitizeExportFileName(
        ensureFileNameExtension(
              record.fileName ?? _pathBaseName(source.path),
              record.mimeType,
            ) ??
            record.fileName ??
            _pathBaseName(source.path),
        fallback: 'file-${key.fileId}',
      );
      final target = File(_joinPath([directory.path, name]));
      final partial = File('${target.path}.navo-part');
      final backup = File('${target.path}.navo-backup');
      if (await partial.exists()) await partial.delete();
      if (await backup.exists()) await backup.delete();
      await source.copy(partial.path);
      final copiedLength = await partial.length();
      final expected = record.total > 0 ? record.total : sourceLength;
      if (expected > 0 && copiedLength < expected) {
        await partial.delete();
        throw const FileSystemException('offline_copy_incomplete');
      }
      if (await target.exists()) await target.rename(backup.path);
      try {
        await partial.rename(target.path);
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (!await target.exists() && await backup.exists()) {
          await backup.rename(target.path);
        }
        rethrow;
      }
      if (_removedSlots.contains(key.accountSlot) ||
          !_records.containsKey(key)) {
        if (await directory.exists()) await directory.delete(recursive: true);
        return;
      }
      _records[key] = (_records[key] ?? record).copyWith(
        offlineState: DownloadOfflineState.available,
        offlinePath: target.path,
        offlineError: null,
      );
    } on FileSystemException catch (error) {
      _records[key] = (_records[key] ?? record).copyWith(
        offlineState: DownloadOfflineState.failed,
        offlineError: _isNoSpaceError(error)
            ? 'not_enough_space'
            : 'offline_copy_failed',
      );
    }
    _publish();
  }

  Future<bool> beginExport(DownloadKey key) async {
    await initialize();
    if (!_exportLeases.add(key)) return false;
    final record = _records[key];
    if (record == null) {
      _exportLeases.remove(key);
      return false;
    }
    _records[key] = record.copyWith(
      exportState: DownloadExportState.exporting,
      exportError: null,
    );
    _publish();
    return true;
  }

  Future<void> markExporting(DownloadKey key) async {
    await beginExport(key);
  }

  Future<void> markExportCancelled(DownloadKey key) => markAwaitingExport(key);
  Future<void> markAwaitingExport(DownloadKey key) async {
    await initialize();
    _exportLeases.remove(key);
    final record = _records[key];
    if (record == null) return;
    _records[key] = record.copyWith(
      exportState: DownloadExportState.awaitingExport,
      exportError: null,
    );
    _publish();
  }

  Future<void> markExportFailed(DownloadKey key, String error) async {
    await initialize();
    _exportLeases.remove(key);
    final record = _records[key];
    if (record == null) return;
    _records[key] = record.copyWith(
      exportState: DownloadExportState.failed,
      exportError: error,
    );
    _publish();
  }

  Future<void> markExportCompleted(
    DownloadKey key, {
    String? exportedPath,
    String? exportedFileName,
  }) async {
    await initialize();
    _exportLeases.remove(key);
    final record = _records[key];
    if (record == null) return;
    _records[key] = record.copyWith(
      exportState: DownloadExportState.exported,
      exportedPath: exportedPath,
      exportedFileName:
          exportedFileName ?? exportedNameFromLocation(exportedPath),
      exportError: null,
    );
    _publish();
  }

  Future<void> markExported(DownloadKey key, {String? exportedPath}) =>
      markExportCompleted(key, exportedPath: exportedPath);

  Future<bool> deleteTdlibCache(DownloadKey key) async {
    await initialize();
    final managed = DownloadManagerController.shared.itemFor(
      key.fileId,
      accountSlot: key.accountSlot,
    );
    if (managed != null) {
      if (!await DownloadManagerController.shared.remove(
        key.fileId,
        accountSlot: key.accountSlot,
        deleteFromCache: true,
      )) {
        return false;
      }
    } else {
      final clientId = TdClient.shared.clientId(key.accountSlot);
      if (clientId == null) return false;
      try {
        await TdClient.shared.queryTo({
          '@type': 'deleteFile',
          'file_id': key.fileId,
        }, clientId);
      } catch (error) {
        debugPrint('download cache delete failed: $error');
        return false;
      }
    }
    TdFileCenter.shared.clearCachedPath(
      key.fileId,
      accountSlot: key.accountSlot,
    );
    final record = _records[key];
    if (record == null) return true;
    _records[key] = record.copyWith(
      transferState: DownloadTransferState.idle,
      tdlibCachedPath: null,
    );
    _publish();
    return true;
  }

  Future<void> cancelTransfer(DownloadKey key) async {
    await initialize();
    _pausePending.remove(key);
    if (DownloadManagerController.shared.itemFor(
              key.fileId,
              accountSlot: key.accountSlot,
            ) !=
            null &&
        !await DownloadManagerController.shared.remove(
          key.fileId,
          accountSlot: key.accountSlot,
        )) {
      return;
    }
    _transferGenerations[key] = (_transferGenerations[key] ?? 0) + 1;
    TdFileCenter.shared.cancelDownload(
      key.fileId,
      accountSlot: key.accountSlot,
    );
    final record = _records[key];
    if (record == null) return;
    final purposes = {...record.requestedPurposes};
    if (record.offlineState != DownloadOfflineState.available) {
      purposes.remove(DownloadPurpose.offline);
    }
    if (record.exportState != DownloadExportState.exported) {
      purposes.remove(DownloadPurpose.export);
    }
    _records[key] = record.copyWith(
      requestedPurposes: purposes,
      transferState: DownloadTransferState.idle,
      offlineState: record.offlineState == DownloadOfflineState.available
          ? DownloadOfflineState.available
          : DownloadOfflineState.notRequested,
      transferError: null,
      offlineError: null,
      exportState: record.exportState == DownloadExportState.exported
          ? DownloadExportState.exported
          : DownloadExportState.notRequested,
      exportError: null,
      historyVisible:
          record.offlineState == DownloadOfflineState.available ||
          record.exportState == DownloadExportState.exported,
    );
    _publish();
  }

  Future<void> setTransferPaused(DownloadKey key, bool paused) async {
    await initialize();
    final record = _records[key];
    if (record == null) return;
    if ((record.chatId ?? 0) != 0 && (record.messageId ?? 0) != 0) {
      if (DownloadManagerController.shared.itemFor(
            key.fileId,
            accountSlot: key.accountSlot,
          ) ==
          null) {
        if (paused) {
          _pausePending.add(key);
        } else {
          _pausePending.remove(key);
        }
        _records[key] = record.copyWith(
          transferState: paused
              ? DownloadTransferState.paused
              : DownloadTransferState.queued,
        );
        _publish();
        return;
      }
      await DownloadManagerController.shared.setPaused(
        key.fileId,
        paused,
        accountSlot: key.accountSlot,
      );
      return;
    }
    if (paused) {
      _transferGenerations[key] = (_transferGenerations[key] ?? 0) + 1;
      TdFileCenter.shared.cancelDownload(
        key.fileId,
        accountSlot: key.accountSlot,
      );
      _records[key] = record.copyWith(
        transferState: DownloadTransferState.paused,
      );
      _publish();
      return;
    }
    _records[key] = record.copyWith(
      transferState: DownloadTransferState.queued,
    );
    _transferGenerations[key] = (_transferGenerations[key] ?? 0) + 1;
    _publish();
    final previous = _fullTransfers[key];
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }
    unawaited(_resume(_records[key]!));
  }

  Future<void> setAllContextlessPausedFor(int accountSlot, bool paused) async {
    await initialize();
    final keys = _records.values
        .where(
          (record) =>
              record.key.accountSlot == accountSlot &&
              (record.chatId ?? 0) == 0 &&
              (record.messageId ?? 0) == 0 &&
              (record.transferState == DownloadTransferState.downloading ||
                  record.transferState == DownloadTransferState.queued ||
                  record.transferState == DownloadTransferState.paused),
        )
        .map((record) => record.key)
        .toList(growable: false);
    for (final key in keys) {
      await setTransferPaused(key, paused);
    }
  }

  Future<void> _pauseAllContextless() async {
    final keys = _records.values
        .where(
          (record) =>
              (record.chatId ?? 0) == 0 &&
              (record.messageId ?? 0) == 0 &&
              record.transferState == DownloadTransferState.downloading,
        )
        .map((record) => record.key)
        .toList(growable: false);
    for (final key in keys) {
      await setTransferPaused(key, true);
    }
  }

  Future<void> _cancelAllContextless() async {
    final keys = _records.values
        .where(
          (record) =>
              (record.chatId ?? 0) == 0 &&
              (record.messageId ?? 0) == 0 &&
              (record.transferState == DownloadTransferState.downloading ||
                  record.transferState == DownloadTransferState.queued ||
                  record.transferState == DownloadTransferState.paused),
        )
        .map((record) => record.key)
        .toList(growable: false);
    for (final key in keys) {
      await cancelTransfer(key);
    }
  }

  Future<void> deleteOfflineCopy(DownloadKey key) async {
    await initialize();
    final record = _records[key];
    if (record == null) return;
    final directory = record.offlinePath == null
        ? Directory(
            _joinPath([
              _offlineRoot!.path,
              '${key.accountSlot}',
              '${key.fileId}',
            ]),
          )
        : File(record.offlinePath!).parent;
    if (await directory.exists()) await directory.delete(recursive: true);
    final purposes = {...record.requestedPurposes}
      ..remove(DownloadPurpose.offline);
    _records[key] = record.copyWith(
      requestedPurposes: purposes,
      offlineState: DownloadOfflineState.deleted,
      offlinePath: null,
      offlineError: null,
    );
    _publish();
  }

  Future<void> removeAccountDownloads(int accountSlot) async {
    await initialize();
    _removedSlots.add(accountSlot);
    DownloadManagerController.shared.forgetResolvedNamesForAccount(accountSlot);
    final keys = _records.keys
        .where((key) => key.accountSlot == accountSlot)
        .toList();
    for (final key in keys) {
      TdFileCenter.shared.cancelDownload(key.fileId, accountSlot: accountSlot);
      _records.remove(key);
      _fullTransfers.remove(key)?.ignore();
      _offlineCopies.remove(key)?.ignore();
      _nameEpochs[key] = (_nameEpochs[key] ?? 0) + 1;
      _transferGenerations.remove(key);
      _exportLeases.remove(key);
    }
    final directory = Directory(
      _joinPath([_offlineRoot!.path, '$accountSlot']),
    );
    if (await directory.exists()) await directory.delete(recursive: true);
    _publish();
  }

  Future<void> removeAccount(int accountSlot) =>
      removeAccountDownloads(accountSlot);

  Future<void> _load() async {
    final ledger = _ledger;
    if (ledger == null || !await ledger.exists()) return;
    try {
      await _decodeLedger(ledger);
    } catch (_) {
      try {
        await ledger.rename(
          '${ledger.path}.corrupt-${DateTime.now().millisecondsSinceEpoch}',
        );
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _loadV1(File ledger) async {
    if (!await ledger.exists()) return;
    try {
      await _decodeLedger(ledger);
      await _persist();
    } catch (_) {}
  }

  Future<void> _decodeLedger(File ledger) async {
    final raw = jsonDecode(await ledger.readAsString());
    if (raw is! List) return;
    for (final item in raw.whereType<Map>()) {
      final record = DownloadRecord.fromJson(Map<String, dynamic>.from(item));
      if (record != null) _records[record.key] = record;
    }
  }

  /// Does not initialize a downloader during exit. Pending snapshots already
  /// contain durable intents, including transfers resumed on the next launch.
  Future<void> flushPendingWrites() async {
    await _ledgerWrites.flush();
    // A previously failed background write may already have left the runner
    // idle. Keep dirty state until disk confirms it; exit must not lose it.
    if (_persistedRevision < _ledgerRevision) await _ledgerWrites.request();
    await _ledgerWrites.flush();
  }

  Map<String, int> get persistenceSnapshot => {
    ..._ledgerWrites.debugSnapshot,
    'dirty': _persistedRevision < _ledgerRevision ? 1 : 0,
  };

  Future<void> _persist() {
    if (_ledger == null) return Future.value();
    _ledgerRevision++;
    return _ledgerWrites.request();
  }

  Future<void> _writeLedger() async {
    final ledger = _ledger;
    if (ledger == null) return;
    final revision = _ledgerRevision;
    final payload = jsonEncode(_records.values.map((e) => e.toJson()).toList());
    await ledger.parent.create(recursive: true);
    final temp = File('${ledger.path}.tmp');
    final backup = File('${ledger.path}.bak');
    await temp.writeAsString(payload, flush: true);
    if (await backup.exists()) await backup.delete();
    if (await ledger.exists()) await ledger.rename(backup.path);
    try {
      await temp.rename(ledger.path);
      if (await backup.exists()) await backup.delete();
    } catch (_) {
      if (!await ledger.exists() && await backup.exists()) {
        await backup.rename(ledger.path);
      }
      rethrow;
    }
    _persistedRevision = revision;
  }

  void _publish() {
    notifyListeners();
    unawaited(
      _persist().catchError((Object error, StackTrace stack) {
        debugPrint('download ledger persist failed: $error');
      }),
    );
    final contextless = _records.values.where(
      (record) => (record.chatId ?? 0) == 0 && (record.messageId ?? 0) == 0,
    );
    final active = contextless
        .where(
          (record) => record.transferState == DownloadTransferState.downloading,
        )
        .toList(growable: false);
    final paused = contextless
        .where((record) => record.transferState == DownloadTransferState.paused)
        .length;
    unawaited(
      DownloadForegroundService.syncSource(
        'coordinator',
        activeCount: active.length,
        pausedCount: paused,
        downloaded: active
            .where(
              (record) =>
                  record.transferState == DownloadTransferState.completed,
            )
            .fold(0, (sum, record) => sum + record.total),
        total: active.fold(0, (sum, record) => sum + record.total),
      ),
    );
  }

  static Future<bool> _fileExists(String? path) async =>
      path != null && path.isNotEmpty && await File(path).exists();

  static bool _isNoSpaceError(FileSystemException error) {
    final code = error.osError?.errorCode;
    final message = '${error.message} ${error.osError?.message ?? ''}'
        .toLowerCase();
    return code == 28 ||
        code == 112 ||
        message.contains('no space') ||
        message.contains('disk full');
  }
}

String _joinPath(Iterable<String> parts) =>
    parts.where((part) => part.isNotEmpty).join(Platform.pathSeparator);

String _pathBaseName(String value) {
  final normalized = value.replaceAll('\\', '/');
  final separator = normalized.lastIndexOf('/');
  return separator < 0 ? normalized : normalized.substring(separator + 1);
}
