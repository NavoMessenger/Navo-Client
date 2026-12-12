import 'dart:async';

import '../tdlib/td_client.dart';

bool isTransientChatMetadataError(Object error) {
  if (error is TimeoutException) return true;
  if (error is! TdError) return false;
  if (error.code == 401 || error.code == 403 || error.code == 404) return false;
  return error.code >= 500 ||
      RegExp(
        r'NETWORK|CONNECTION|TIMEOUT',
        caseSensitive: false,
      ).hasMatch(error.message);
}

/// Each query owns its timeout; late responses never commit directly to a VM.
Future<T> queryInitialChatMetadata<T>({
  required Future<T> Function() query,
  required bool Function() isCurrent,
  Duration timeout = const Duration(seconds: 2),
  Duration backoff = const Duration(milliseconds: 500),
}) async {
  for (var attempt = 0; attempt < 2; attempt++) {
    if (!isCurrent()) throw const ChatMetadataCancelled();
    try {
      final value = await query().timeout(timeout);
      if (!isCurrent()) throw const ChatMetadataCancelled();
      return value;
    } catch (error) {
      if (!isCurrent()) throw const ChatMetadataCancelled();
      if (attempt != 0 || !isTransientChatMetadataError(error)) rethrow;
      await Future<void>.delayed(backoff);
    }
  }
  throw StateError('unreachable metadata retry');
}

class ChatMetadataCancelled implements Exception {
  const ChatMetadataCancelled();
}
