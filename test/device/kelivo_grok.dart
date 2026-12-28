// Explicit opt-in only. Request a device grant, never open the browser,
// log the codes, exchange tokens, or run an inference.
import 'dart:io';
import 'package:Kelivo/core/models/provider_oauth.dart';
import 'package:Kelivo/core/services/auth/provider_oauth_adapter.dart';
import 'package:Kelivo/core/services/auth/oauth_cancellation.dart';
import 'package:Kelivo/core/services/network/dio_http_client.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final adapter in [GrokOAuthAdapter(), KimiOAuthAdapter()]) {
    test(
      '${adapter.provider.name} accepts Navo device grant and cancellation',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navo-device-grant-',
        );
        final owner = ClientAccess(
          directory: directory,
          namespace: 'fixture',
          isCurrent: () => true,
          reserve: () => true,
        )..activate();
        final client = DioHttpClient(logMode: HttpLogMode.disabled);
        var prompted = false;
        final cancellation = OAuthCancellation();
        try {
          await adapter.login(OAuthWire(client), cancellation, (prompt) async {
            prompted =
                prompt.userCode?.isNotEmpty == true &&
                prompt.url.scheme == 'https';
            cancellation.cancel();
          });
          fail('expected cancellation');
        } on ProviderOAuthException catch (error) {
          expect(error.kind, ProviderOAuthFailure.cancelled);
          expect(prompted, isTrue);
        } finally {
          client.close();
          owner.revoke();
          await directory.delete(recursive: true);
        }
      },
      skip: !(adapter.provider == OAuthProvider.grok
          ? const bool.fromEnvironment('NAVO_TEST_GROK_GRANT')
          : const bool.fromEnvironment('NAVO_TEST_KIMI_GRANT')),
    );
  }
}
