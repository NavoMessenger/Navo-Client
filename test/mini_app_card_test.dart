import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_card.dart';

class _Transport extends Fake implements HttpClient {
  // The production tokenization client closes this request.
  // ignore: close_sinks
  final request = _Request();
  Uri? target;
  bool closed = false;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> postUrl(Uri url) async {
    target = url;
    return request;
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _Request extends Fake implements HttpClientRequest {
  @override
  bool followRedirects = true;
  @override
  final headers = _Headers();
  bool closed = false;
  String? body;
  @override
  void add(List<int> data) {
    body = utf8.decode(data);
  }

  @override
  Future<HttpClientResponse> close() async {
    closed = true;
    return _Response();
  }
}

class _Response extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 200;
  @override
  Stream<List<int>> timeout(
    Duration timeLimit, {
    void Function(EventSink<List<int>> sink)? onTimeout,
  }) => Stream.value(utf8.encode('{"id":"tok_demo","data":{"token":"demo"}}'));
}

void main() {
  for (final stripe in [true, false]) {
    testWidgets(
      'native ${stripe ? "Stripe" : "SmartGlocal"} form returns only masked title and token',
      (tester) async {
        final transport = _Transport();
        Map<String, dynamic>? credential;
        String? label;
        await HttpOverrides.runZoned(() async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MiniAppCard(
                  provider: stripe
                      ? {
                          '@type': 'paymentProviderStripe',
                          'publishable_key': 'pk_test_sample',
                        }
                      : {
                          '@type': 'paymentProviderSmartGlocal',
                          'public_token': 'sample',
                        },
                  test: true,
                  onToken: (token, title) {
                    credential = token;
                    label = title;
                  },
                ),
              ),
            ),
          );
          final fields = find.byType(TextField);
          for (final (index, value) in [
            '4242424242424242',
            '01',
            '99',
            '123',
          ].indexed) {
            await tester.enterText(fields.at(index), value);
          }
          await tester.tap(find.byKey(const ValueKey('mini-app-submit-card')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }, createHttpClient: (_) => transport);
        expect(
          transport.target?.host,
          stripe ? 'api.stripe.com' : 'tgb-playground.smart-glocal.com',
        );
        expect(transport.request.followRedirects, isFalse);
        expect(transport.closed, isTrue);
        expect(transport.request.closed, isTrue);
        final body = transport.request.body!;
        if (stripe) {
          expect(Uri.splitQueryString(body)['card[exp_year]'], '2099');
        } else {
          expect(jsonDecode(body)['card']['expiration_month'], '01');
        }
        expect(credential, {
          'type': 'card',
          if (stripe) 'id': 'tok_demo' else 'token': 'demo',
        });
        expect(label, '•••• 4242');
        expect(find.text('4242424242424242'), findsNothing);
        expect(find.text('123'), findsNothing);
      },
    );
  }
}
