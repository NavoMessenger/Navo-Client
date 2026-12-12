import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/auto_pagination_trigger.dart';

void main() {
  testWidgets('loads an underfilled first page and waits for page progress', (
    tester,
  ) async {
    var calls = 0;
    var pageKey = 1;
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return ListView(
              children: [
                const SizedBox(height: 80),
                AutoPaginationTrigger(
                  hasMore: true,
                  loading: false,
                  pageKey: pageKey,
                  onLoadMore: () => calls++,
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(calls, 1);

    await tester.pump();
    expect(calls, 1, reason: 'the same cursor must not request twice');

    rebuild(() => pageKey = 2);
    await tester.pump();
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('inactive kept-alive tabs do not page', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TickerMode(
          enabled: false,
          child: ListView(
            children: [
              AutoPaginationTrigger(
                hasMore: true,
                loading: false,
                pageKey: 1,
                onLoadMore: () => calls++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);
  });

  testWidgets('failure waits for an explicit retry', (tester) async {
    var loads = 0;
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            AutoPaginationTrigger(
              hasMore: true,
              loading: false,
              failed: true,
              pageKey: 1,
              onLoadMore: () => loads++,
              onRetry: () => retries++,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(loads, 0);
    await tester.tap(find.byType(TextButton));
    expect(retries, 1);
  });

  testWidgets('near-bottom scrolling requests the next page once', (
    tester,
  ) async {
    var calls = 0;
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          height: 300,
          child: ListView(
            controller: controller,
            children: [
              const SizedBox(height: 1000),
              AutoPaginationTrigger(
                hasMore: true,
                loading: false,
                pageKey: 1,
                threshold: 100,
                onLoadMore: () => calls++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);

    controller.jumpTo(controller.position.maxScrollExtent - 50);
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('single-flights while an asynchronous request is pending', (
    tester,
  ) async {
    var calls = 0;
    final completer = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            AutoPaginationTrigger(
              hasMore: true,
              loading: false,
              pageKey: 1,
              onLoadMore: () {
                calls++;
                return completer.future;
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(calls, 1);

    completer.complete();
    await tester.pump();
    await tester.pump();
    expect(calls, 1, reason: 'completion cannot repeat an unchanged page');
  });

  testWidgets('nested scroll views only load when the footer is visible', (
    tester,
  ) async {
    var calls = 0;
    final inner = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: NestedScrollView(
          headerSliverBuilder: (_, _) => const [
            SliverToBoxAdapter(child: SizedBox(height: 160)),
          ],
          body: ListView(
            controller: inner,
            children: [
              const SizedBox(height: 1000),
              AutoPaginationTrigger(
                hasMore: true,
                loading: false,
                pageKey: 1,
                threshold: 100,
                onLoadMore: () => calls++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);

    inner.jumpTo(inner.position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('viewport resize rechecks an underfilled footer', (tester) async {
    var calls = 0;
    tester.view.physicalSize = const Size(800, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            const SizedBox(height: 500),
            AutoPaginationTrigger(
              hasMore: true,
              loading: false,
              pageKey: 1,
              threshold: 0,
              onLoadMore: () => calls++,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);

    tester.view.physicalSize = const Size(800, 700);
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('scope changes may reuse the same cursor', (tester) async {
    var calls = 0;
    var scope = 'first';
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return ListView(
              children: [
                AutoPaginationTrigger(
                  hasMore: true,
                  loading: false,
                  pageKey: 'same-cursor',
                  scopeKey: scope,
                  onLoadMore: () => calls++,
                ),
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(calls, 1);

    rebuild(() => scope = 'second');
    await tester.pump();
    await tester.pump();
    expect(calls, 2);
  });

  testWidgets('shrink-wrapped grid follows its scrolling parent', (
    tester,
  ) async {
    var calls = 0;
    final outer = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: SingleChildScrollView(
          controller: outer,
          child: Column(
            children: [
              const SizedBox(height: 900),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  const SizedBox(height: 80),
                  AutoPaginationTrigger(
                    hasMore: true,
                    loading: false,
                    pageKey: 1,
                    threshold: 100,
                    onLoadMore: () => calls++,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(calls, 0);

    outer.jumpTo(outer.position.maxScrollExtent);
    await tester.pump();
    await tester.pump();
    expect(calls, 1);
  });
}
