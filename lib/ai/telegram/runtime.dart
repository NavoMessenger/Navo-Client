import 'package:Kelivo/core/services/network/request_logger.dart';
import 'package:Kelivo/navo/ai_device_check.dart';
import 'dart:async';
import 'dart:io' show SocketException, HandshakeException;
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:Kelivo/core/models/model_spec.dart';
import 'package:Kelivo/core/models/auto_retry_options.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/model_spec/model_spec_resolver.dart';
import 'package:Kelivo/features/chat/utils/thinking_tag_parser.dart';
import '../../summary/summary_controller.dart';
import '../client/client_coordinator.dart';
import '../ai_gateway.dart';
import 'preferences.dart';

class TelegramRuntime {
  static int _sequence = 0;
  static List<TaskModel> choices(SettingsProvider settings) {
    final result = <TaskModel>[];
    for (final config in settings.providerConfigs.values) {
      if (!ChatApiService.isConfiguredForChat(config)) continue;
      final auth = config.oauthCredentials;
      final identity = sha256
          .convert(
            utf8.encode(
              jsonEncode([
                config.id,
                config.baseUrl,
                config.oauthProvider?.name,
                auth?.sessionId,
              ]),
            ),
          )
          .toString();
      for (final id in config.enabledModels.toSet()) {
        if (id.trim().isEmpty) continue;
        final spec = ModelSpecResolver.instance.spec(config, id);
        if (spec.type != ModelType.chat) continue;
        result.add(
          TaskModel(
            config.id,
            id,
            config.name.isEmpty ? config.id : config.name,
            identity,
          ),
        );
      }
    }
    final active = result.indexWhere(
      (m) =>
          m.provider == settings.currentModelProvider &&
          m.id == settings.currentModelId,
    );
    if (active > 0) result.insert(0, result.removeAt(active));
    return result;
  }

  static Future<List<TaskModel>> load(SummaryController owner) =>
      ClientCoordinator.instance.withModel(owner, (session, settings) async {
        final choicesList = choices(settings);
        if (owner.telegram.defaultModel == null) {
          final model = choicesList
              .where(
                (m) =>
                    m.provider == settings.currentModelProvider &&
                    m.id == settings.currentModelId,
              )
              .firstOrNull;
          if (model != null) await owner.telegram.select(model);
        }
        return choicesList;
      });

  static Stream<String> stream(
    SummaryController owner,
    TelegramTask task,
    String system,
    String user,
    double temperature,
    Duration? timeout,
    int? maxTokens,
  ) {
    late final StreamController<String> output;
    final id =
        'telegram-${DateTime.now().microsecondsSinceEpoch}-${++_sequence}';
    final generation = owner.generation, revision = owner.telegram.revision;
    final model = owner.telegram.model(task);
    bool cancelled = false;
    bool current() =>
        !cancelled &&
        owner.generation == generation &&
        owner.telegram.revision == revision &&
        owner.isConfigured;
    void stop() {
      cancelled = true;
      ChatApiService.cancelRequest(id);
    }

    void changed() {
      if (!current()) stop();
    }

    Future<void> run() async {
      if (task == TelegramTask.reply) aiStep(AiStep.modelStarted);
      owner.addListener(changed);
      try {
        if (model == null || !current())
          throw AiGatewayException(AiErrorKind.notConfigured, 'not_configured');
        await ClientCoordinator.instance.withModel(owner, (
          session,
          settings,
        ) async {
          if (!current()) throw StateError('cancelled');
          if (!choices(settings).any(model.matches))
            throw AiGatewayException(
              AiErrorKind.modelNotFound,
              'model_not_found',
            );
          if (task == TelegramTask.reply) aiStep(AiStep.modelConnected);
          final config = settings.getProviderConfig(model.provider);
          final buffer = StringBuffer();
          int? tokens;
          var shown = 0;
          final limit = timeout ?? const Duration(seconds: 120);
          final stream = ChatApiService.sendMessageStream(
            config: config,
            modelId: model.id,
            messages: [
              {'role': 'system', 'content': system},
              {'role': 'user', 'content': user},
            ],
            requestId: id,
            temperature: temperature,
            maxTokens: maxTokens ?? 4096,
            requestTimeout: limit,
            textOnly: true,
            skipImageParsing: true,
            parseMarkdownImageLinks: false,
            builtInToolMode: BuiltInToolMode.none,
            retryOverride: const AutoRetryOptions.defaults(),
          );
          final timer = Timer(limit, () => ChatApiService.cancelRequest(id));
          try {
            await for (final event in stream.timeout(limit)) {
              if (!current()) throw StateError('cancelled');
              session.access.check();
              if (event is Usage && !event.estimated)
                tokens = event.usage.totalTokens;
              if (event is! TextDelta) continue;
              if (task == TelegramTask.reply &&
                  buffer.isEmpty &&
                  event.text.isNotEmpty)
                aiStep(AiStep.modelText);
              buffer.write(event.text);
              if (buffer.length > AiGateway.maxOutputChars)
                throw StateError('overflow');
              final text = buffer.toString();
              final visible = text.contains('<')
                  ? ThinkingTagParser.parseWithRanges(text).visibleContent
                  : text;
              // Hold incomplete inline thinking delimiters across network frames.
              final end = visible.lastIndexOf('<') > visible.lastIndexOf('>')
                  ? visible.lastIndexOf('<')
                  : visible.length;
              if (end > shown) {
                output.add(visible.substring(shown, end));
                shown = end;
              }
            }
            if (!current()) throw StateError('cancelled');
            final visible = ThinkingTagParser.parseWithRanges(
              buffer.toString(),
            ).visibleContent;
            if (visible.trim().isEmpty)
              throw AiGatewayException(AiErrorKind.empty, 'empty');
            if (visible.length > shown) output.add(visible.substring(shown));
            if (task == TelegramTask.reply) aiStep(AiStep.modelFinished);
          } finally {
            timer.cancel();
            if (owner.generation == generation)
              owner.recordAiUsage(
                inputChars: user.length + system.length,
                outputChars: buffer.length,
                tokens: tokens,
              );
          }
        });
      } catch (e, st) {
        if (!output.isClosed && output.hasListener) {
          if (task == TelegramTask.reply) aiStep(AiStep.rejected);
          final reason = e.toString();
          final kind = cancelled
              ? AiErrorKind.cancelled
              : e is TimeoutException
              ? AiErrorKind.timeout
              : e is SocketException || e is HandshakeException
              ? AiErrorKind.network
              : e is StateError && e.message == 'ai_personal_key_required'
              ? AiErrorKind.notConfigured
              : reason.contains('402') || reason.contains('insufficient_quota')
              ? AiErrorKind.quota
              : reason.contains('401') || reason.contains('403')
              ? AiErrorKind.auth
              : reason.contains('429')
              ? AiErrorKind.rateLimited
              : AiErrorKind.server;
          output.addError(
            e is AiGatewayException ? e : AiGatewayException(kind, kind.name),
            st,
          );
        }
      } finally {
        owner.removeListener(changed);
        unawaited(output.close());
      }
    }

    // A reply is usable for 120 seconds from the original message. Bound
    // the whole operation, including cold session startup and credential
    // refresh, leaving time to verify the source and use the draft.
    Timer? deadline;
    output = StreamController(
      onListen: () {
        if (task == TelegramTask.reply) {
          deadline = Timer(timeout ?? const Duration(seconds: 90), () {
            if (output.isClosed || !output.hasListener) return;
            stop();
            output.addError(AiGatewayException(AiErrorKind.timeout, 'timeout'));
            unawaited(output.close());
          });
        }
        unawaited(RequestLogger.withoutLogging(run));
      },
      onCancel: () {
        deadline?.cancel();
        stop();
      },
    );
    return output.stream;
  }
}
