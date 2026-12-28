import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart' show CancelToken;
import 'package:uuid/uuid.dart';
import '../core/models/media_creation.dart';
import '../core/services/api/chat_api_helpers.dart';
import '../core/services/auth/provider_oauth_service.dart';
import '../core/services/media/media_models.dart';
import '../core/services/media/media_request.dart';
import '../core/services/media/media_file_store.dart';
import '../core/services/media/media_adapter.dart';
import '../core/services/media/media_adapter_resolver.dart';
import '../core/services/network/provider_http_client.dart';
import 'access.dart';

/// Use the same authenticated, metered transport as the creation workspace.
/// Files exist only until the host has the normalized preview.
Future<Uint8List> createBadgeImage(
  MediaModelChoice choice,
  String prompt,
  Uint8List? reference,
) async {
  final access = ClientAccess.current;
  final provider = choice.provider;
  final model = choice.spec.id;
  final adapter = const MediaAdapterResolver().resolve(
    provider,
    MediaMode.image,
    modelId: model,
  );
  final bounds = choice.capabilities.referenceLimits(const {});
  final count = reference == null ? 0 : 1;
  if (adapter == null || count < bounds.min || count > bounds.max)
    throw StateError('image_unsupported');
  final folder = await Directory.systemTemp.createTemp('navo_badge_');
  final token = CancelToken();
  final raw = providerHttpClient(
    provider,
    cancelToken: token,
    timeout: choice.capabilities.requestTimeout ?? const Duration(minutes: 3),
    logMode: HttpLogMode.disabled,
  );
  void stop() {
    token.cancel();
    raw.close();
  }

  try {
    access.track(stop);
    final auth = ProviderOAuthService.instance.authenticatedClient(
      raw,
      provider,
      cancelToken: token,
    );
    final refs = <MediaReference>[];
    if (reference != null) {
      final file = await File('${folder.path}/ref.png').writeAsBytes(reference);
      refs.add(MediaReference(file.path));
    }
    access.check();
    final ctx = MediaContext(
      provider: provider,
      client: auth,
      apiKey: provider.isOAuth ? '' : apiKeyForRequest(provider, model),
      cancelToken: token,
      requestId: const Uuid().v4(),
    );
    final request = MediaRequest(
      modelId: model,
      mode: MediaMode.image,
      prompt: prompt,
      references: refs,
    );
    await for (final event
        in adapter.generate(ctx, request).timeout(const Duration(minutes: 4))) {
      access.check();
      if (event is! MediaOutput || event.results.isEmpty) continue;
      final result = event.results.first;
      if (result.bytes != null) return result.bytes!;
      if (result.base64 != null)
        return base64Decode(result.base64!.substring(result.base64Offset));
      final file = File('${folder.path}/result');
      await MediaFileStore.downloadResult(raw, result, file);
      if (await file.length() > 10485760) throw StateError('image_size');
      return await file.readAsBytes();
    }
    throw StateError('image_empty');
  } finally {
    access.untrack(stop);
    stop();
    await folder.delete(recursive: true);
  }
}
