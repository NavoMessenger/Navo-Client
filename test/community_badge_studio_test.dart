import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badge_studio.dart';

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

  test('old drafts retain their chosen image without generating again', () {
    final choice = BadgeArtworkSelection.fromJob(
      job,
      'legacy',
      selectedId: 'mascot',
    )!;
    expect(choice.selected.url, job.drafts[1].url);
    expect(choice.job.id, 'job-1');
  });
}
