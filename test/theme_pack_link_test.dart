import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/theme_pack.dart';

void main() {
  test('tryParseLink accepts https hash and navo query', () {
    final pack = ThemePack(
      version: 2,
      appearanceMode: 'light',
      brandColor: 4278221567,
      chatWallpaperId: 'aurora',
      wallpaperSource: 'builtin',
      fontScale: 1.0,
      interfaceScale: 1.0,
      fontChoice: 'system',
      cjkFontChoice: 'pingFang',
      monospaceFontChoice: 'menlo',
      emojiFontKey: 'system',
      fontFallbackChain: const ['BM Dohyeon'],
      showMessageMetaIndicators: true,
      showMemberTags: true,
      circularGroupAvatars: false,
      glassPreset: 'immersive',
      appIconId: 'default',
    );
    final https = pack.toShareLink();
    expect(https, startsWith('https://www.navo.im/theme#'));

    final fromHttps = ThemePack.tryParseLink(https);
    expect(fromHttps, isNotNull);
    expect(fromHttps!.appearanceMode, 'light');
    expect(fromHttps.chatWallpaperId, 'aurora');
    expect(fromHttps.brandColor, 4278221567);

    final fromApex = ThemePack.tryParseLink(
      https.replaceFirst('https://www.navo.im/', 'https://navo.im/'),
    );
    expect(fromApex?.chatWallpaperId, 'aurora');

    final fragment = Uri.parse(https).fragment;
    final fromNavo = ThemePack.tryParseLink('navo://theme?d=$fragment');
    expect(fromNavo, isNotNull);
    expect(fromNavo!.glassPreset, 'immersive');
    expect(fromNavo.appIconId, 'default');
  });

  test('tryParseLink rejects unrelated URLs', () {
    expect(ThemePack.tryParseLink('https://example.com/theme#abc'), isNull);
    expect(ThemePack.tryParseLink('navo://other?d=abc'), isNull);
    expect(ThemePack.tryParseLink('not-a-url'), isNull);
  });

  test('sample user payload parses', () {
    // Payload from product share link (padding restored by tryParsePayload).
    const payload =
        'eyJ2IjoyLCJhcHBlYXJhbmNlTW9kZSI6ImxpZ2h0IiwiYnJhbmRDb2xvciI6NDI3ODIyMTU2NywiY2hhdFdhbGxwYXBlcklkIjoiYXVyb3JhIiwid2FsbHBhcGVyU291cmNlIjoiYnVpbHRpbiIsImZvbnRTY2FsZSI6MS4wLCJpbnRlcmZhY2VTY2FsZSI6MS4wLCJmb250Q2hvaWNlIjoic3lzdGVtIiwiY2prRm9udENob2ljZSI6InBpbmdGYW5nIiwibW9ub3NwYWNlRm9udENob2ljZSI6Im1lbmxvIiwiZW1vamlGb250S2V5Ijoic3lzdGVtIiwiZm9udEZhbGxiYWNrQ2hhaW4iOlsiQk0gRG9oeWVvbiJdLCJzaG93TWVzc2FnZU1ldGFJbmRpY2F0b3JzIjp0cnVlLCJzaG93TWVtYmVyVGFncyI6dHJ1ZSwiY2lyY3VsYXJHcm91cEF2YXRhcnMiOmZhbHNlLCJyZWR1Y2VUcmFuc3BhcmVuY3kiOmZhbHNlLCJnbGFzc1F1YWxpdHkiOiJoaWdoIiwiYXBwSWNvbklkIjoiZGVmYXVsdCJ9';
    final pack = ThemePack.tryParsePayload(payload);
    expect(pack, isNotNull);
    expect(pack!.version, 2);
    expect(pack.appearanceMode, 'light');
    expect(
      ThemePack.tryParseLink('navo://theme?d=$payload')?.chatWallpaperId,
      'aurora',
    );
    expect(
      ThemePack.tryParseLink('https://www.navo.im/theme#$payload')?.brandColor,
      4278221567,
    );
  });

  test('theme links preserve wallpaper motion and gradient rotation', () {
    const pack = ThemePack(
      version: ThemePack.currentVersion,
      wallpaperIsMoving: true,
      wallpaperRotationAngle: 135,
      wallpaperIntensity: 35,
      wallpaperIsInverted: true,
    );
    final restored = ThemePack.tryParseLink(pack.toShareLink());
    expect(restored?.wallpaperIsMoving, isTrue);
    expect(restored?.wallpaperRotationAngle, 135);
    expect(restored?.wallpaperIntensity, 35);
    expect(restored?.wallpaperIsInverted, isTrue);
  });
}
