import '../../models/model_spec.dart';
import '../../models/media_creation.dart';
import '../media/media_models.dart';
import '../../providers/settings_provider.dart';
import '../api/chat_api_service.dart';
import 'model_spec_resolver.dart';

/// Check local configuration only. Never make a paid probe or substitute a provider.
bool canUseChatModel(
  SettingsProvider settings,
  String? providerId,
  String? id,
) {
  if (providerId == null || id == null || id.trim().isEmpty) return false;
  final provider = settings.providerConfigs[providerId];
  return provider != null &&
      ChatApiService.isConfiguredForChat(provider) &&
      provider.isModelEnabled(id) &&
      ModelSpecResolver.instance.spec(provider, id).type == ModelType.chat;
}

bool hasSelectableModel(SettingsProvider settings, {CreationModelSlot? slot}) {
  final mode = slot?.mode;
  return settings.providerConfigs.values.any((provider) {
    if (!ChatApiService.isConfiguredForChat(provider)) return false;
    return provider.enabledModels.any((id) {
      if (id.trim().isEmpty) return false;
      if (mode != null) return resolveMediaModel(provider, id, mode) != null;
      final type = ModelSpecResolver.instance.spec(provider, id).type;
      return type == ModelType.chat;
    });
  });
}
