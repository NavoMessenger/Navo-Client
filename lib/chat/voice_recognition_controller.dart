import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';

typedef VoiceQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

/// Shared by duplicate presentations of the same message, scoped to a live
/// TDLib client as well as its account slot (slots can be reused after logout).
class VoiceRecognitionController extends ChangeNotifier {
  VoiceRecognitionController({
    required this.chatId,
    required this.messageId,
    required this.query,
    VoiceRecognitionResult initial = const VoiceRecognitionResult(),
  }) : result = initial;

  static final _pool = <(int, int, int, int), VoiceRecognitionController>{};

  static VoiceRecognitionController? acquire({
    required int slot,
    required int chatId,
    required int messageId,
    required VoiceRecognitionResult initial,
    TdClient? tdClient,
  }) {
    final td = tdClient ?? TdClient.shared;
    final client = td.clientId(slot);
    if (client == null || chatId == 0 || messageId <= 0) return null;
    final key = (slot, client, chatId, messageId);
    final controller = _pool.putIfAbsent(key, () {
      final value = VoiceRecognitionController(
        chatId: chatId,
        messageId: messageId,
        initial: initial,
        query: (request) {
          if (td.clientId(slot) != client) {
            return Future.error(StateError('Account session changed'));
          }
          return td.queryTo(request, client, refresh: true);
        },
      );
      value._subscription = td
          .subscribeAll(
            types: const {
              'updateOption',
              'updateSpeechRecognitionTrial',
              'updateMessageContent',
            },
          )
          .listen((event) {
            final update = event.update;
            if (event.slot == slot &&
                event.clientId == client &&
                update['@type'] == 'updateOption' &&
                update['name'] == 'is_premium') {
              final option = update['value'];
              if (option is Map && option['value'] is bool) {
                value.setPremium(option['value'] == true);
              }
              return;
            }
            if (event.slot == slot &&
                event.clientId == client &&
                update['@type'] == 'updateSpeechRecognitionTrial') {
              unawaited(value.checkPermission());
              return;
            }
            if (event.slot != slot ||
                event.clientId != client ||
                update['@type'] != 'updateMessageContent' ||
                update['chat_id'] != chatId ||
                update['message_id'] != messageId) {
              return;
            }
            final content = update['new_content'];
            if (content is Map<String, dynamic>) {
              final voice = TDParse.voiceAttachment(content);
              if (voice != null) value.accept(voice.recognition);
            }
          });
      return value;
    });
    controller._references++;
    return controller;
  }

  static void release(VoiceRecognitionController controller) {
    controller._references--;
    _removeUnused(controller);
  }

  static void _removeUnused(VoiceRecognitionController controller) {
    if (controller._references != 0 || controller._request != null) return;
    _pool.removeWhere((_, value) => identical(value, controller));
    controller.dispose();
  }

  final int chatId;
  final int messageId;
  final VoiceQuery query;
  VoiceRecognitionResult result;
  bool isPremium = false;
  int _premiumRevision = 0;
  bool? canRecognize;
  bool checking = false;
  bool requesting = false;
  String? requestError;
  bool get busy =>
      result.status == VoiceRecognitionStatus.pending ||
      (requesting && result.status != VoiceRecognitionStatus.text);
  bool get hasResult => result.status != VoiceRecognitionStatus.none;
  bool get showButton =>
      isPremium && (hasResult || canRecognize == true || requestError != null);
  int _revision = 0;
  int _references = 0;
  bool _disposed = false;
  StreamSubscription<TdScopedUpdate>? _subscription;
  Future<void>? _request;
  Future<void>? _permissionRequest;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void setPremium(bool value) {
    _premiumRevision++;
    isPremium = value;
    _changed();
  }

  void accept(VoiceRecognitionResult next) {
    if (_disposed) return;
    result = next;
    _revision++;
    requestError = null;
    _changed();
  }

  Future<void> checkPermission() {
    if (_permissionRequest != null) return _permissionRequest!;
    return _permissionRequest = _checkPermission().whenComplete(() {
      _permissionRequest = null;
    });
  }

  Future<void> _checkPermission() async {
    checking = true;
    _changed();
    try {
      final revision = _premiumRevision;
      final premium = await query({'@type': 'getOption', 'name': 'is_premium'});
      if (premium['@type'] == 'error') throw TdError(premium);
      if (revision == _premiumRevision) {
        isPremium = premium['value'] == true;
      }
      if (!isPremium) {
        canRecognize = false;
        requestError = null;
        return;
      }
      final properties = await query({
        '@type': 'getMessageProperties',
        'chat_id': chatId,
        'message_id': messageId,
      });
      if (properties['@type'] == 'error') throw TdError(properties);
      canRecognize = properties['can_recognize_speech'] == true;
      requestError = null;
    } catch (error) {
      if (result.status != VoiceRecognitionStatus.text) {
        requestError = error is TdError ? error.message : 'NETWORK_ERROR';
      }
    } finally {
      checking = false;
      _changed();
    }
  }

  Future<void> recognize() {
    if (_request != null) return _request!;
    if (busy || result.status == VoiceRecognitionStatus.text) {
      return Future.value();
    }
    return _request = _recognize().whenComplete(() {
      _request = null;
      if (_references == 0 && _pool.containsValue(this)) _removeUnused(this);
    });
  }

  Future<void> _recognize() async {
    requesting = true;
    requestError = null;
    _changed();
    try {
      await checkPermission();
      if (_disposed ||
          !isPremium ||
          canRecognize != true ||
          requestError != null ||
          result.status == VoiceRecognitionStatus.text) {
        return;
      }
      final revision = _revision;
      final response = await query({
        '@type': 'recognizeSpeech',
        'chat_id': chatId,
        'message_id': messageId,
      });
      if (response['@type'] == 'error') throw TdError(response);
      // An update can arrive before the command response. Never overwrite it.
      if (revision == _revision) {
        result = const VoiceRecognitionResult(
          status: VoiceRecognitionStatus.pending,
        );
      }
    } catch (error) {
      if (result.status != VoiceRecognitionStatus.text) {
        requestError = error is TdError ? error.message : 'NETWORK_ERROR';
      }
    } finally {
      requesting = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}

String voiceRecognitionErrorKey(String error) {
  error = error.toUpperCase();
  if (error.contains('VOICE_TOO_LONG')) return 'voiceTranscriptionTooLong';
  if (error.contains('FLOOD') ||
      error.contains('LIMIT') ||
      error.contains('TOO_MANY')) {
    return 'voiceTranscriptionLimit';
  }
  if (error.contains('PREMIUM')) return 'voiceTranscriptionPremium';
  if (error.contains('NOT_SUPPORTED') ||
      error.contains('METHOD_INVALID') ||
      error.contains('NOT_ALLOWED') ||
      error.contains('FORBIDDEN') ||
      error.contains('UNKNOWN CLASS') ||
      error.contains('UNKNOWN FUNCTION')) {
    return 'voiceTranscriptionUnavailable';
  }
  return 'voiceTranscriptionFailed';
}
