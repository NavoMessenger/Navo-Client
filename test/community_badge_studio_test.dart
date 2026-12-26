import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badge_studio.dart';
import 'package:navo/community_passport/community_passport_views.dart';

void main() {
  test(
    'draft listeners ignore cursor, selection and composing-only changes',
    () {
      final controller = TextEditingController(text: 'Club');
      addTearDown(controller.dispose);
      var edits = 0;
      listenForBadgeTextEdits(controller, () => edits++);
      controller.selection = const TextSelection.collapsed(offset: 2);
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 2,
      );
      controller.value = controller.value.copyWith(
        composing: const TextRange(start: 0, end: 2),
      );
      controller.clearComposing();
      expect(edits, 0);
      controller.text = 'Club 2';
      controller.selection = const TextSelection.collapsed(offset: 6);
      expect(edits, 1);
    },
  );

  const job = CommunityBadgeArtworkJob(
    id: 'job-1',
    status: 'completed',
    drafts: [
      CommunityBadgeArtworkDraft(
        id: 'emblem',
        url: 'https://example.invalid/1',
      ),
      CommunityBadgeArtworkDraft(
        id: 'mascot',
        url: 'https://example.invalid/2',
      ),
      CommunityBadgeArtworkDraft(id: 'glyph', url: 'https://example.invalid/3'),
    ],
  );

  test('templates work immediately and keep only deliberate edits', () {
    final edits = BadgeStudioEdits();
    final event = edits.template(
      CommunityBadgePurpose.event,
      'Club',
      targeted: false,
    );
    expect(event.title, startsWith('Club · '));
    expect(event.brief, contains('Club'));
    expect(event.brief!.length, greaterThanOrEqualTo(8));
    expect(event.targeted, isFalse);
    edits.mark(BadgeStudioField.title);
    edits.mark(BadgeStudioField.brief);
    final restored = BadgeStudioEdits()..restore(edits.toJson());
    final thanks = restored.template(
      CommunityBadgePurpose.contribution,
      'Club',
      targeted: false,
    );
    expect(thanks.title, isNull);
    expect(thanks.brief, isNull);
    expect(thanks.tagline, isNot(event.tagline));
    expect(thanks.targeted, isTrue);
    expect(
      restored
          .template(CommunityBadgePurpose.event, 'Club', targeted: true)
          .targeted,
      isTrue,
    );
    restored.mark(BadgeStudioField.distribution);
    expect(
      restored
          .template(CommunityBadgePurpose.contribution, 'Club', targeted: false)
          .targeted,
      isFalse,
    );
  });

  test('preserve old drafts and explicitly cleared values', () {
    final edits = BadgeStudioEdits()..restore(null);
    final result = edits.template(
      CommunityBadgePurpose.anniversary,
      'Group',
      targeted: true,
    );
    expect(result.title, isNull);
    expect(result.tagline, isNull);
    expect(result.brief, isNull);
    expect(result.targeted, isTrue);
    final custom = BadgeStudioEdits().template(
      CommunityBadgePurpose.custom,
      'Group',
      targeted: false,
    );
    expect(custom.brief, isEmpty);
  });

  test(
    'restore the actual asset, fall back for missing IDs and reject empty batches',
    () {
      final restored = BadgeArtworkSelection.fromJob(
        job,
        'design',
        selectedId: 'glyph',
      )!;
      expect(restored.selected.url, job.drafts.last.url);
      expect(
        BadgeArtworkSelection.fromJob(
          job,
          'design',
          selectedId: 'unknown',
        )!.selected,
        job.drafts.first,
      );
      expect(
        BadgeArtworkSelection.fromJob(
          const CommunityBadgeArtworkJob(
            id: 'empty',
            status: 'completed',
            drafts: [],
          ),
          'other',
        ),
        isNull,
      );
    },
  );

  for (final width in [240.0, 380.0]) {
    testWidgets(
      'all three designs stay on one row at $width and selection keeps the job',
      (tester) async {
        var selection = BadgeArtworkSelection.fromJob(job, 'design')!;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.6),
                  ),
                  child: SizedBox(
                    width: width,
                    child: StatefulBuilder(
                      builder: (context, update) => BadgeArtworkPicker(
                        selection: selection,
                        onSelected: (next) => update(() => selection = next),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final options = find.descendant(
          of: find.byType(BadgeArtworkPicker),
          matching: find.byType(InkWell),
        );
        expect(options, findsNWidgets(3));
        expect(
          tester.getTopLeft(options.first).dy,
          tester.getTopLeft(options.last).dy,
        );
        expect(selection.selected, job.drafts.first);
        await tester.tap(options.at(1));
        await tester.pump(const Duration(milliseconds: 220));
        expect(selection.job.id, 'job-1');
        expect(selection.selected.id, 'mascot');
        expect(selection.selected.url, job.drafts[1].url);
        expect(selection.signature, 'design');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
