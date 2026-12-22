import 'release.dart';
import 'update_key.dart';

/// Only direct builds with a matching native updater may use signed downloads.
/// Keep these IDs stable because snoozes and verified feeds are keyed by ID.
enum Distribution {
  arm64('arm64-v8a'),
  arm32('armeabi-v7a'),
  windows('windows'),
  mac('macos'),
  play('play'),
  ios('ios'),
  macStore('macstore'),
  microsoft('microsoft'),
  playCopy('playCopy'),
  playListing('playListing'),
  otherStore('otherStore'),
  testFlight('testflight'),
  signedIos('signedIos'),
  msix('msix'),
  msixUnverified('msixUnverified'),
  unknown('unknown');

  const Distribution(this.id);
  final String id;

  bool get direct => suffixes.containsKey(id);
  bool get canCheck =>
      direct ||
      switch (this) {
        play || ios || macStore || microsoft => true,
        _ => false,
      };

  static Distribution android(String? build, String installer) {
    if (installer == 'other') return otherStore;
    if (build == 'play') return installer == 'file' ? playCopy : play;
    if (installer == 'play') return playListing;
    return switch (build) {
      'arm64-v8a' => arm64,
      'armeabi-v7a' => arm32,
      _ => unknown,
    };
  }

  static Distribution apple(
    Map<String, dynamic> evidence, {
    required bool macOS,
    required bool sparkle,
  }) {
    final exists = evidence['exists'] == true;
    final receipt = evidence['receipt'];
    final profile = evidence['profile'] == true;
    if (!macOS && (profile || evidence['development'] == true)) {
      return signedIos;
    }
    if (exists && receipt == 'production') return macOS ? macStore : ios;
    // TestFlight may have a sandbox receipt URL before a receipt file exists.
    // A development profile, on its own, is never a TestFlight signal.
    if (receipt == 'sandbox' &&
        !profile &&
        !sparkle &&
        evidence['development'] != true) {
      return testFlight;
    }
    if (macOS &&
        sparkle &&
        !exists &&
        evidence['sparkle'] == true &&
        evidence['publicKey'] == updatePublicKey &&
        evidence['feed'] == '$releases/latest/download/appcast.xml') {
      return mac;
    }
    return unknown;
  }

  static Distribution windowsPackage(String? value) => switch (value) {
    'windows' => windows,
    'microsoft' => microsoft,
    'msix' => msix,
    'msixUnverified' => msixUnverified,
    _ => unknown,
  };
}
