import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_invite.dart';
import 'package:navo/components/share_text.dart';

void main() {
  const channel = MethodChannel('dev.fluttercommunity.plus/share');
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final shares = <MethodCall>[];
  final clipboardWrites = <Object?>[];
  var fail = false;
  var result = 'shared';

  setUp(() {
    shares.clear();
    clipboardWrites.clear();
    fail = false;
    result = 'shared';
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      shares.add(call);
      if (fail) throw PlatformException(code: 'unavailable');
      return result;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardWrites.add(call.arguments);
        }
        return null;
      },
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    );
  });

  Future<BuildContext> mount(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            context = ctx;
            return const Scaffold(body: SizedBox());
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('passes content unchanged and forwards the iPad anchor', (
    tester,
  ) async {
    final context = await mount(tester);
    await shareTextLink(
      context,
      '@Alice t.me/News/10\nhttps://t.me/Example?start=a%2Bb navo.social/News ',
      sharePositionOrigin: const Rect.fromLTWH(10, 20, 36, 36),
    );
    expect(shares.single.method, 'share');
    expect(shares.single.arguments, {
      'text':
          '@Alice t.me/News/10\nhttps://t.me/Example?start=a%2Bb navo.social/News ',
      'originX': 10.0,
      'originY': 20.0,
      'originWidth': 36.0,
      'originHeight': 36.0,
    });
    expect(clipboardWrites, isEmpty);
  });

  testWidgets('dismissal does not copy content', (tester) async {
    final context = await mount(tester);
    result = 'dev.fluttercommunity.plus/share/dismissed';
    await shareTextLink(
      context,
      'https://t.me/socks?server=example.invalid&port=1080',
    );
    expect(shares, hasLength(1));
    expect(clipboardWrites, isEmpty);
  });

  testWidgets('failure copies exact content and shows a toast', (tester) async {
    final context = await mount(tester);
    fail = true;
    await shareTextLink(
      context,
      '@Alice t.me/News/10\nhttps://t.me/Example?start=a%2Bb navo.social/News ',
    );
    expect(clipboardWrites, [
      {
        'text':
            '@Alice t.me/News/10\nhttps://t.me/Example?start=a%2Bb navo.social/News ',
      },
    ]);
    await tester.pump();
    expect(find.byType(Text), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('failed public invite share copies the same Navo URL', (
    tester,
  ) async {
    final context = await mount(tester);
    fail = true;
    const invite = ChatInvite.public('Example');
    await shareTextLink(context, invite.url);
    expect(shares.single.arguments['text'], 'https://navo.social/Example');
    expect(clipboardWrites.single, {'text': 'https://navo.social/Example'});
    await tester.pump();
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  testWidgets('blank content does not open a share sheet', (tester) async {
    final context = await mount(tester);
    await shareTextLink(context, ' \n ');
    expect(shares, isEmpty);
    expect(clipboardWrites, isEmpty);
  });
}
