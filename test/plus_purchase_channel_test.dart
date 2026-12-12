import 'package:flutter_test/flutter_test.dart';
import 'package:navo/platform/google_play_services.dart';
import 'package:navo/plus/plus_purchase_channel.dart';

void main() {
  test('routes Apple, Play, non-Play Android and Windows independently', () {
    expect(
      currentPlusPurchaseChannel(
        ios: true,
        macos: false,
        android: false,
        windows: false,
      ),
      PlusPurchaseChannel.appStore,
    );
    expect(
      currentPlusPurchaseChannel(
        ios: false,
        macos: false,
        android: true,
        windows: false,
        storeChannel: 'play',
      ),
      PlusPurchaseChannel.googlePlay,
    );
    expect(
      currentPlusPurchaseChannel(
        ios: false,
        macos: false,
        android: true,
        windows: false,
        storeChannel: 'china',
      ),
      PlusPurchaseChannel.hisouBot,
    );
    expect(
      currentPlusPurchaseChannel(
        ios: false,
        macos: false,
        android: false,
        windows: true,
      ),
      PlusPurchaseChannel.hisouBot,
    );
    expect(
      currentPlusPurchaseChannel(
        ios: false,
        macos: false,
        android: false,
        windows: false,
      ),
      PlusPurchaseChannel.unavailable,
    );
  });

  test('maps native GMS states used by Play and bot checkout messaging', () {
    expect(
      googlePlayServicesStatusFromValue('missing'),
      GooglePlayServicesStatus.missing,
    );
    expect(
      googlePlayServicesStatusFromValue('update_required'),
      GooglePlayServicesStatus.updateRequired,
    );
    expect(
      googlePlayServicesStatusFromValue('updating'),
      GooglePlayServicesStatus.updating,
    );
    expect(
      googlePlayServicesStatusFromValue(null),
      GooglePlayServicesStatus.unknown,
    );
  });
}
