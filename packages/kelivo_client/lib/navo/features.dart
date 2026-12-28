/// Local rollback controls. Disabling an entry never erases user data or
/// restores built-in credentials. Stable navigation branch IDs are retained.
abstract final class ClientFeatures {
  static const enabled = !bool.fromEnvironment('NAVO_DISABLE_AI_CLIENT');
  static const draft =
      enabled && !bool.fromEnvironment('NAVO_DISABLE_AI_DRAFT');
  static const tools =
      enabled && !bool.fromEnvironment('NAVO_DISABLE_AI_TOOLS');
  static const background =
      enabled && !bool.fromEnvironment('NAVO_DISABLE_AI_BACKGROUND');
  static const scheduled =
      enabled && !bool.fromEnvironment('NAVO_DISABLE_AI_SCHEDULED');
}
