import 'package:flutter/widgets.dart';

import 'community_badge_models.dart';

/// Controller listeners also fire for cursor moves and IME composing ranges.
/// Only save when the text changes.
void listenForBadgeTextEdits(
  TextEditingController controller,
  VoidCallback onEdit,
) {
  var previous = controller.text;
  controller.addListener(() {
    if (previous == controller.text) return;
    previous = controller.text;
    onEdit();
  });
}

enum BadgeStudioField { title, tagline, distribution, supply, expiry }

/// Keep the preview and the two IDs sent at publication in one selection.
class BadgeArtworkSelection {
  BadgeArtworkSelection._(this.job, this.selected, this.signature);
  final CommunityBadgeArtworkJob job;
  final CommunityBadgeArtworkDraft selected;
  final String signature;

  static BadgeArtworkSelection? fromJob(
    CommunityBadgeArtworkJob job,
    String signature, {
    String? selectedId,
  }) {
    if (job.id.isEmpty || job.drafts.isEmpty) return null;
    final draft = job.drafts.firstWhere(
      (d) => d.id == selectedId,
      orElse: () => job.drafts.first,
    );
    return BadgeArtworkSelection._(job, draft, signature);
  }

  BadgeArtworkSelection choose(String id) => BadgeArtworkSelection._(
    job,
    job.drafts.firstWhere((d) => d.id == id),
    signature,
  );
}
