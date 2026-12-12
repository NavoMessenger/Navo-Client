import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/theme_link_controller.dart';

void main() {
  test('ThemeLinkController queues valid navo theme URLs', () {
    final controller = ThemeLinkController.shared;
    // Clear any leftover from other tests.
    controller.consumePending();

    controller.handleUrl('https://example.com/not-theme');
    expect(controller.pending, isNull);

    const payload =
        'eyJ2IjoyLCJhcHBlYXJhbmNlTW9kZSI6ImxpZ2h0IiwiYnJhbmRDb2xvciI6NDI3ODIyMTU2NywiY2hhdFdhbGxwYXBlcklkIjoiYXVyb3JhIiwid2FsbHBhcGVyU291cmNlIjoiYnVpbHRpbiIsImZvbnRTY2FsZSI6MS4wLCJpbnRlcmZhY2VTY2FsZSI6MS4wLCJmb250Q2hvaWNlIjoic3lzdGVtIiwiY2prRm9udENob2ljZSI6InBpbmdGYW5nIiwibW9ub3NwYWNlRm9udENob2ljZSI6Im1lbmxvIiwiZW1vamlGb250S2V5Ijoic3lzdGVtIiwiZm9udEZhbGxiYWNrQ2hhaW4iOlsiQk0gRG9oeWVvbiJdLCJzaG93TWVzc2FnZU1ldGFJbmRpY2F0b3JzIjp0cnVlLCJzaG93TWVtYmVyVGFncyI6dHJ1ZSwiY2lyY3VsYXJHcm91cEF2YXRhcnMiOmZhbHNlLCJyZWR1Y2VUcmFuc3BhcmVuY3kiOmZhbHNlLCJnbGFzc1F1YWxpdHkiOiJoaWdoIiwiYXBwSWNvbklkIjoiZGVmYXVsdCJ9';
    controller.handleUrl('navo://theme?d=$payload');
    expect(controller.pending, isNotNull);
    expect(controller.pending!.chatWallpaperId, 'aurora');

    final consumed = controller.consumePending();
    expect(consumed?.appearanceMode, 'light');
    expect(controller.pending, isNull);
  });
}
