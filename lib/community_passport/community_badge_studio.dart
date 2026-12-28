import 'package:flutter/widgets.dart';

import 'community_badge_engagement.dart';
import 'community_badge_models.dart';

/// Controller listeners also fire for cursor moves and IME composing ranges.
/// Keep programmatic template edits, but only save when the text changes.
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

enum BadgeStudioField {
  title,
  tagline,
  brief,
  distribution,
  supply,
  expiry,
  theme,
}

/// An old draft has no provenance. Treat every value as user input.
class BadgeStudioEdits {
  final _edited = <BadgeStudioField>{};

  bool edited(BadgeStudioField field) => _edited.contains(field);

  void mark(BadgeStudioField field) => _edited.add(field);

  void restore(Object? saved) {
    _edited
      ..clear()
      ..addAll(
        BadgeStudioField.values.where(
          (field) => saved is! List || saved.contains(field.name),
        ),
      );
  }

  List<String> toJson() => _edited.map((field) => field.name).toList();

  ({String? title, String? tagline, String? brief, bool targeted}) template(
    CommunityBadgePurpose purpose,
    String community, {
    required bool targeted,
  }) {
    final custom = purpose == CommunityBadgePurpose.custom;
    final template = custom ? null : badgePurposeTemplate(purpose, community);
    final name = community.trim();
    final label = template?.title ?? '';
    final combined = '$name · $label';
    return (
      title: _edited.contains(BadgeStudioField.title) || custom
          ? null
          : name.isEmpty || combined.runes.length > 32
          ? label
          : combined,
      tagline: _edited.contains(BadgeStudioField.tagline)
          ? null
          : template?.tagline,
      brief: _edited.contains(BadgeStudioField.brief)
          ? null
          : template?.brief ?? '',
      targeted:
          targeted ||
          (!_edited.contains(BadgeStudioField.distribution) &&
              purpose == CommunityBadgePurpose.contribution),
    );
  }
}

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
