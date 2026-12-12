import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/startup_trace.dart';

void main() {
  test('startup routes are normalized without chat or account details', () {
    expect(StartupTrace.normalizedRoute('/onboarding'), 'onboarding');
    expect(StartupTrace.normalizedRoute('/terms'), 'terms');
    expect(StartupTrace.normalizedRoute('/splash'), 'splash');
    expect(StartupTrace.normalizedRoute('/login/account-restore'), 'login');
    expect(StartupTrace.normalizedRoute('/app/messages'), 'messages');
    expect(
      StartupTrace.normalizedRoute('/app/messages/chat/123/456'),
      'messages',
    );
    expect(StartupTrace.normalizedRoute('/broken-route'), 'error');
  });

  test('startup trace source freezes the first non-splash route', () {
    final trace = StartupTrace.testing();
    trace.recordRoute('/splash');
    expect(trace.initialRoute, isNull);
    trace.recordRoute('/app/messages');
    expect(trace.initialRoute, 'messages');
    trace.recordRoute('/login/account-restore');
    expect(trace.initialRoute, 'messages');
  });
}
