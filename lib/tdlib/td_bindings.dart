//
//  td_bindings.dart
//
//  Dart FFI bindings to TDLib's `tdjson` JSON client — the four stable C entry
//  points (the Flutter equivalent of the Swift bridging header). No generated
//  headers are required; the symbols are resolved from the platform library:
//
//   • Android  → libtdjson.so   (bundled in jniLibs, opened by name)
//   • iOS      → tdjson.framework (embedded in Runner.app/Frameworks)
//
//  The returned `char*` from td_receive / td_execute is owned by tdjson's
//  thread-local storage and must NOT be freed; we copy it to a Dart string
//  immediately. Because the receive loop runs on its own isolate, each isolate
//  opens its own handle to the (process-global) library.
//

import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

// C signatures
typedef _CreateClientIdC = Int32 Function();
typedef _CreateClientIdDart = int Function();

typedef _SendC = Void Function(Int32 clientId, Pointer<Utf8> request);
typedef _SendDart = void Function(int clientId, Pointer<Utf8> request);

typedef _ReceiveC = Pointer<Utf8> Function(Double timeout);
typedef _ReceiveDart = Pointer<Utf8> Function(double timeout);

typedef _ExecuteC = Pointer<Utf8> Function(Pointer<Utf8> request);
typedef _ExecuteDart = Pointer<Utf8> Function(Pointer<Utf8> request);

typedef _ExportSessionStringC =
    Pointer<Utf8> Function(
      Pointer<Utf8> sourcePath,
      Int32 apiId,
      Int32 testMode,
      Int64 userId,
    );
typedef _ExportSessionStringDart =
    Pointer<Utf8> Function(
      Pointer<Utf8> sourcePath,
      int apiId,
      int testMode,
      int userId,
    );

typedef _ImportSessionStringC =
    Int32 Function(Pointer<Utf8> sessionString, Pointer<Utf8> destinationPath);
typedef _ImportSessionStringDart =
    int Function(Pointer<Utf8> sessionString, Pointer<Utf8> destinationPath);

typedef _LastErrorC = Pointer<Utf8> Function();
typedef _LastErrorDart = Pointer<Utf8> Function();

/// Opens the tdjson library and binds its four entry points. Safe to construct
/// in any isolate — `dlopen` reference-counts, so every isolate shares the same
/// underlying (process-global) tdjson state.
class TdBindings {
  TdBindings._(DynamicLibrary lib)
    : _createClientId = lib
          .lookupFunction<_CreateClientIdC, _CreateClientIdDart>(
            'td_create_client_id',
          ),
      _send = lib.lookupFunction<_SendC, _SendDart>('td_send'),
      _receive = lib.lookupFunction<_ReceiveC, _ReceiveDart>('td_receive'),
      _execute = lib.lookupFunction<_ExecuteC, _ExecuteDart>('td_execute'),
      _exportSessionString = _lookupExportSessionString(lib),
      _importSessionString = _lookupImportSessionString(lib),
      _lastError = _lookupLastError(lib);

  factory TdBindings.open() => TdBindings._(_openLibrary());

  final _CreateClientIdDart _createClientId;
  final _SendDart _send;
  final _ReceiveDart _receive;
  final _ExecuteDart _execute;
  final _ExportSessionStringDart? _exportSessionString;
  final _ImportSessionStringDart? _importSessionString;
  final _LastErrorDart? _lastError;

  /// Creates a fresh per-process client id.
  int createClientId() => _createClientId();

  bool get supportsSessionStringBackup =>
      _exportSessionString != null &&
      _importSessionString != null &&
      _lastError != null;

  static T? _lookupFirstAvailable<T extends Function>(
    DynamicLibrary lib,
    List<String> names,
    T Function(String name) bind,
  ) {
    for (final name in names) {
      try {
        return bind(name);
      } on ArgumentError {
        continue;
      }
    }
    return null;
  }

  static _ExportSessionStringDart? _lookupExportSessionString(
    DynamicLibrary lib,
  ) {
    return _lookupFirstAvailable(
      lib,
      const [
        'td_navo_export_session_string',
        // Legacy symbol from older local libraries.
        'td_mithka_export_session_string',
      ],
      (name) => lib.lookupFunction<_ExportSessionStringC, _ExportSessionStringDart>(
        name,
      ),
    );
  }

  static _ImportSessionStringDart? _lookupImportSessionString(
    DynamicLibrary lib,
  ) {
    return _lookupFirstAvailable(
      lib,
      const [
        'td_navo_import_session_string',
        'td_mithka_import_session_string',
      ],
      (name) => lib.lookupFunction<_ImportSessionStringC, _ImportSessionStringDart>(
        name,
      ),
    );
  }

  static _LastErrorDart? _lookupLastError(DynamicLibrary lib) {
    return _lookupFirstAvailable(
      lib,
      const [
        'td_navo_last_error',
        'td_mithka_last_error',
      ],
      (name) => lib.lookupFunction<_LastErrorC, _LastErrorDart>(name),
    );
  }

  static DynamicLibrary _openLibrary() {
    if (Platform.isAndroid) {
      return DynamicLibrary.open('libtdjson.so');
    }
    if (Platform.isIOS || Platform.isMacOS) {
      try {
        return DynamicLibrary.open('tdjson.framework/tdjson');
      } on ArgumentError {
        return DynamicLibrary.process();
      }
    }
    if (Platform.isWindows) return DynamicLibrary.open('tdjson.dll');
    return DynamicLibrary.open('libtdjson.so');
  }

  /// Sends a UTF-8 JSON request to a specific client (fire-and-forget).
  void send(int clientId, String request) {
    final ptr = request.toNativeUtf8();
    try {
      _send(clientId, ptr);
    } finally {
      malloc.free(ptr);
    }
  }

  /// Blocks up to [timeout] seconds for the next incoming event (any client).
  /// Returns the raw JSON string, or null on timeout. Must be called on the
  /// owning isolate's thread only.
  String? receive(double timeout) {
    final ptr = _receive(timeout);
    if (ptr == nullptr) return null;
    return ptr.toDartString();
  }

  /// Synchronous, network-free request (e.g. log level). Returns the JSON.
  String? execute(String request) {
    final reqPtr = request.toNativeUtf8();
    try {
      final out = _execute(reqPtr);
      if (out == nullptr) return null;
      return out.toDartString();
    } finally {
      malloc.free(reqPtr);
    }
  }

  String exportSessionString(
    String sourcePath, {
    required int apiId,
    required bool testMode,
    required int userId,
  }) {
    final exportSessionString = _exportSessionString;
    if (exportSessionString == null) {
      throw UnsupportedError('TDLib session string export is unavailable');
    }

    final sourcePtr = sourcePath.toNativeUtf8();
    try {
      final result = exportSessionString(
        sourcePtr,
        apiId,
        testMode ? 1 : 0,
        userId,
      );
      if (result == nullptr) {
        final errorPtr = _lastError?.call();
        final message = errorPtr == null || errorPtr == nullptr
            ? 'Unknown TDLib session string export error'
            : errorPtr.toDartString();
        throw StateError(message);
      }
      return result.toDartString();
    } finally {
      malloc.free(sourcePtr);
    }
  }

  void importSessionString(String sessionString, String destinationPath) {
    final importSessionString = _importSessionString;
    if (importSessionString == null) {
      throw UnsupportedError('TDLib session string import is unavailable');
    }

    final sessionPtr = sessionString.toNativeUtf8();
    final destinationPtr = destinationPath.toNativeUtf8();
    try {
      final code = importSessionString(sessionPtr, destinationPtr);
      if (code != 0) {
        final errorPtr = _lastError?.call();
        final message = errorPtr == null || errorPtr == nullptr
            ? 'Unknown TDLib session string import error'
            : errorPtr.toDartString();
        throw StateError(message);
      }
    } finally {
      malloc.free(sessionPtr);
      malloc.free(destinationPtr);
    }
  }
}
