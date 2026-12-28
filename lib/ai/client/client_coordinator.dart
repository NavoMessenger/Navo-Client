import 'dart:async';

import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:Kelivo/navo/session.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../auth/local_account_scope.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/app_lock_controller.dart';
import '../../summary/summary_controller.dart';
import 'client_store.dart';

/// Branch navigators can keep a hidden AI page alive. Only the last visible
/// owner can attach a navigator and the upstream usage recorder at a time.
class ClientCoordinator extends ChangeNotifier {
  static final instance = ClientCoordinator._();
  ClientCoordinator._() {
    LocalAccountScope.shared.addListener(_invalidate);
    AppLockController.shared.addListener(_lockChanged);
    AccountAiVault.beforeDelete = _drainSlot;
  }
  final List<Object> _owners = [];
  Future<void> _tail = Future.value();
  ClientSession? _session;
  bool _disposed = false;
  final _taskOwner = Object();
  SettingsProvider? _taskSettings;
  SettingsProvider? _visibleSettings;
  Future<ClientSession>? _starting;
  Timer? _idle;
  int _tasks = 0;

  void bind(ClientSession session, SettingsProvider settings) {
    session.access.check();
    if (identical(session, _session)) _visibleSettings = settings;
  }

  // A transient consumer may borrow a visible session, never push a route or
  // displace its conversation. All cold callers join the same activation.
  Future<T> withModel<T>(
    SummaryController summary,
    Future<T> Function(ClientSession, SettingsProvider) run,
  ) async {
    final revision = summary.accountScope.revision;
    final generation = summary.generation;
    final activation = _epoch;
    _idle?.cancel();
    _tasks++;
    try {
      if (_locked || _disposed || summary.busy) throw StateError('ai_locked');
      if (_owners.isEmpty && _session?.access.valid == false) _queueClose();
      final ClientSession? client;
      if (_owners.isEmpty) {
        client = await (_starting ??= _coldStart(summary));
      } else {
        await _tail;
        client = _session;
      }
      if (client == null ||
          activation != _epoch ||
          generation != summary.generation ||
          revision != summary.accountScope.revision ||
          client.access.namespace !=
              'navo.ai.v1.${summary.accountScope.slot}') {
        throw StateError('stale_ai_session');
      }
      client.access.check();
      final settings = _visibleSettings ?? _taskSettings;
      if (settings == null) throw StateError('ai_not_ready');
      await settings.loaded;
      client.access.check();
      final result = await run(client, settings);
      client.access.check();
      return result;
    } finally {
      _tasks--;
      if (_tasks == 0 && _owners.isEmpty) {
        _idle = Timer(const Duration(seconds: 30), () {
          if (_owners.isEmpty && _tasks == 0) _queueClose();
        });
      }
    }
  }

  Future<ClientSession> _coldStart(SummaryController summary) async {
    final activation = _epoch;
    try {
      final client = await open(_taskOwner, summary, fresh: false);
      client.access.check();
      client.access.visible = false;
      client.access.diagnosticScope = (_) => false;
      final settings = _taskSettings = SettingsProvider(client.preferences);
      await settings.loaded;
      client.access.check();
      await connectPersonalModel(settings, summary);
      client.access.check();
      return client;
    } catch (_) {
      if (_epoch == activation && _owners.isEmpty) _queueClose();
      rethrow;
    }
  }

  int _epoch = 0;
  int get epoch => _epoch;

  bool owns(Object owner) => _owners.lastOrNull == owner;
  void attach(Object owner) {
    _owners.add(owner);
    _invalidate();
  }

  void detach(Object owner) {
    final wasCurrent = owns(owner);
    _owners.remove(owner);
    if (wasCurrent) _invalidate();
  }

  bool get _locked =>
      AppLockController.shared.locked || AppLockController.shared.decoyMode;

  bool _wasLocked = false;
  void _lockChanged() {
    if (_wasLocked == _locked) return;
    _wasLocked = _locked;
    if (!_locked) {
      // A very fast unlock may have skipped the intermediate locked frame.
      if (_owners.isNotEmpty) _invalidate();
      return;
    }
    // Revoke synchronously. The locked branch will unmount on the next
    // frame, so it must not receive a request to reopen the database.
    _session?.access.revoke();
    _queueClose();
  }

  void _invalidate() {
    _epoch++;
    _session?.access.revoke();
    _queueClose();
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  Future<void> _drainSlot(int slot) async {
    if (_session?.access.namespace == 'navo.ai.v1.$slot') {
      _session?.access.revoke();
      _queueClose();
    }
    // Also wait for an earlier close or an activation still opening its vault.
    await _tail;
  }

  @visibleForTesting
  Future<void> finishIdleTasks() async {
    if (_owners.isEmpty && _tasks == 0) _queueClose();
    await _tail;
  }

  void _queueClose() {
    _idle?.cancel();
    _starting = null;
    _visibleSettings = null;
    _taskSettings?.dispose();
    _taskSettings = null;
    final session = _session;
    _session = null;
    if (session != null) {
      _tail = _tail.then((_) => session.close()).catchError((Object e) {
        debugPrint('AI session cleanup: ${e.runtimeType}');
      });
    }
  }

  Future<ClientSession> open(
    Object owner,
    SummaryController summary, {
    required bool fresh,
  }) {
    final activation = _epoch;
    final scope = summary.accountScope;
    final slot = scope.slot;
    final revision = scope.revision;
    final generation = summary.generation;
    final source = summary.baseUrl;
    final model = summary.model;
    final endpoint = Uri.tryParse(source);
    bool current() =>
        !_disposed &&
        !_locked &&
        (identical(owner, _taskOwner) ? _owners.isEmpty : owns(owner)) &&
        activation == _epoch &&
        !AccountAiVault.isDeleting(slot) &&
        scope.revision == revision &&
        summary.generation == generation &&
        scope.slot == slot;
    final operation = _tail.then((_) async {
      final vault = AccountAiVault(
        await getApplicationSupportDirectory(),
        slot,
      );
      if (!current()) throw StateError('stale_ai_session');
      final session = ClientSession(
        ClientAccess(
          namespace: vault.namespace,
          fresh: fresh,
          reload: () {
            if (current()) _invalidate();
          },
          backgroundLabel: () => AppStrings.t('aiClientBackground'),
          updateLabel: () => AppStrings.t('aiClientUpdate'),
          importLabel: () => AppStrings.t('aiClientImport'),
          mediaError: () => AppStrings.t('aiClientImage'),
          directory: vault.data,
          isCurrent: current,
          paused: () => summary.aiRequestsPaused,
          resolveCredential: (destination) {
            if (!current() ||
                summary.baseUrl != source ||
                summary.model != model ||
                endpoint == null ||
                !summary.hasConfiguration ||
                endpoint.origin != destination.origin ||
                !destination.path.startsWith(
                  '${endpoint.path.replaceFirst(RegExp(r'/+$'), '')}/',
                )) {
              return null;
            }
            return summary.effectiveApiKey;
          },
          reserve: () => current() && summary.tryReserveAiRequest(),
        ),
        vault,
      );
      _session = session;
      try {
        await session.open();
        session.access.check();
        return session;
      } catch (_) {
        if (identical(_session, session)) _session = null;
        await session.close();
        rethrow;
      }
    });
    _tail = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace _) {
        if (kDebugMode) {
          debugPrint('AI client initialization: ${error.runtimeType}');
        }
      },
    );
    return operation;
  }

  @override
  void dispose() {
    _disposed = true;
    AccountAiVault.beforeDelete = null;
    AppLockController.shared.removeListener(_lockChanged);
    LocalAccountScope.shared.removeListener(_invalidate);
    _queueClose();
    super.dispose();
  }
}

/// Existing Navo credentials remain owned by SummaryController. Rehydrate
/// the reference in memory only. Never turn on Telegram summarization.
Future<void> connectPersonalModel(
  SettingsProvider settings,
  SummaryController summary,
) async {
  if (!summary.hasConfiguration) return;
  const key = AccountAiVault.personal;
  final config = ProviderConfig(
    id: key,
    name: Uri.parse(summary.baseUrl).host,
    enabled: true,
    providerType: ProviderKind.openai,
    baseUrl: summary.baseUrl,
    models: [summary.model],
    apiKey: ClientAccess.credentialReference,
  );
  await settings.setProviderConfig(key, config);
  if (settings.currentModelProvider == null ||
      settings.currentModelProvider == key) {
    await settings.setCurrentModel(key, summary.model);
  }
}
