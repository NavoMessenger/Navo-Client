import 'dart:async';

import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';

/// Initializes the default Firebase app independently from telemetry policy.
///
/// Analytics can be disabled for a distribution channel while Android FCM is
/// still needed. The single-flight is isolate-local, which is intentional: the
/// Firebase Messaging background isolate must initialize its own plugin state.
abstract final class FirebaseBootstrap {
  static Future<FirebaseApp>? _initializing;

  static Future<FirebaseApp> ensureInitialized({FirebaseOptions? options}) {
    if (Firebase.apps.isNotEmpty) return Future.value(Firebase.app());
    return _initializing ??= Firebase.initializeApp(
      options: options ?? DefaultFirebaseOptions.currentPlatform,
    ).whenComplete(() => _initializing = null);
  }
}
