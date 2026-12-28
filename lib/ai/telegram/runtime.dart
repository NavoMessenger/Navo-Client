import 'package:Kelivo/core/services/network/request_logger.dart';
import 'dart:async';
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
      if (!config.enabled ||
          config.isOAuth && config.oauthCredentials?.requiresLogin != false)
        continue;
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
      for (final id in config.enabledModels) {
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
          final reason = e.toString();
          final kind = cancelled
              ? AiErrorKind.cancelled
              : e is TimeoutException
              ? AiErrorKind.timeout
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

    output = StreamController(
      onListen: () => unawaited(RequestLogger.withoutLogging(run)),
      onCancel: stop,
    );
    return output.stream;
  }
}
