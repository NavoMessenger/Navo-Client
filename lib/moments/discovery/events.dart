import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import '../../config/telemetry_config.dart';

enum DiscoveryEvent {
  open,
  radarCreate,
  seriesCreate,
  firstHit,
  hitOpen,
  resume,
  quota,
  paywall,
  purchase,
}

Future<void> logDiscovery(DiscoveryEvent event) async {
  if (!TelemetryConfig.analyticsEnabled || Firebase.apps.isEmpty) return;
  try {
    await FirebaseAnalytics.instance.logEvent(
      name: 'discovery_${event.name}',
      parameters: {'channel': TelemetryConfig.storeChannel},
    );
  } catch (_) {}
}
