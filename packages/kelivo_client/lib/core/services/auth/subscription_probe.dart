import '../../models/auto_retry_options.dart';
import '../../models/provider_oauth.dart';
import '../../models/reasoning_request.dart';
import '../../providers/settings_provider.dart';
import '../api/chat_api_service.dart';
import '../api/stream/stream_chunk.dart';
import '../network/provider_http_exception.dart';
import '../quota/exhaustion.dart';

/// Runs only on an explicit tap. Exercise the same credential refresh,
/// protocol selection, budget gate and streaming parser as a real chat.
Future<void> checkSubscriptionModel(
  ProviderConfig config,
  String model,
  String requestId,
) async {
  if (!config.isOAuth ||
      !config.enabled ||
      !config.isModelEnabled(model) ||
      config.oauthCredentials == null ||
      config.oauthCredentials!.requiresLogin) {
    throw const ProviderOAuthException(ProviderOAuthFailure.loginRequired);
  }
  try {
    await requireSubscriptionReply(
      ChatApiService.sendMessageStream(
        config: config,
        modelId: model,
        requestId: requestId,
        messages: const [
          {'role': 'user', 'content': 'Reply only with OK.'},
        ],
        maxTokens: 128,
        reasoning: ReasoningRequest.off,
        textOnly: true,
        parseMarkdownImageLinks: false,
        skipImageParsing: true,
        retryOverride: const AutoRetryOptions.defaults(),
        requestTimeout: const Duration(seconds: 60),
      ),
    );
  } on ProviderHttpException catch (e) {
    throw ProviderOAuthException(
      e.statusCode == 401
          ? ProviderOAuthFailure.loginRequired
          : knownQuotaFailure(e)
          ? ProviderOAuthFailure.quotaExceeded
          : ProviderOAuthFailure.requestRejected,
      statusCode: e.statusCode,
    );
  } catch (error) {
    if (knownQuotaFailure(error)) {
      throw const ProviderOAuthException(ProviderOAuthFailure.quotaExceeded);
    }
    rethrow;
  }
}

/// Neither a handshake nor usage metadata alone proves an answer arrived.
Future<void> requireSubscriptionReply(Stream<StreamChunk> stream) async {
  var text = false;
  var complete = false;
  await for (final event in stream) {
    if (event is TextDelta && event.text.trim().isNotEmpty) text = true;
    if (event is Finish) {
      complete = !const {
        'error',
        'cancelled',
        'refusal',
        'content_filter',
      }.contains(event.finishReason);
    }
  }
  if (!text || !complete) {
    throw const ProviderOAuthException(ProviderOAuthFailure.requestRejected);
  }
}
