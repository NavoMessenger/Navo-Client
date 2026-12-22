//
//  message_optimistic.dart
//
//  Shared optimistic mutations for poll votes / reaction chips so every surface
//  (chat, replies, moments, topics) paints before TDLib confirms.
//

import 'dart:math' as math;

import '../tdlib/td_models.dart';

MessagePoll optimisticPollAnswer(MessagePoll poll, List<int> optionIds) {
  final chosen = optionIds.toSet();
  final wasChosen = poll.options.any((o) => o.isChosen);
  final willChoose = chosen.isNotEmpty;
  var totalDelta = 0;
  if (!wasChosen && willChoose) {
    totalDelta = 1;
  } else if (wasChosen && !willChoose) {
    totalDelta = -1;
  }
  final options = <MessagePollOption>[];
  for (var i = 0; i < poll.options.length; i++) {
    final option = poll.options[i];
    final nextChosen = chosen.contains(i);
    var voters = option.voterCount;
    if (option.isChosen && !nextChosen) {
      voters = math.max(0, voters - 1);
    } else if (!option.isChosen && nextChosen) {
      voters += 1;
    }
    options.add(
      MessagePollOption(
        id: option.id,
        text: option.text,
        entities: option.entities,
        voterCount: voters,
        isChosen: nextChosen,
        isBeingChosen: option.isBeingChosen,
        image: option.image,
        imageWidth: option.imageWidth,
        imageHeight: option.imageHeight,
      ),
    );
  }
  return MessagePoll(
    question: poll.question,
    questionEntities: poll.questionEntities,
    descriptionEntities: poll.descriptionEntities,
    optionOrder: poll.optionOrder,
    canSeeResults: poll.canSeeResults,
    allowsRevoting: poll.allowsRevoting,
    restricted: poll.restricted,
    correctOptionIds: poll.correctOptionIds,
    explanation: poll.explanation,
    explanationEntities: poll.explanationEntities,
    explanationImage: poll.explanationImage,
    options: options,
    totalVoterCount: math.max(0, poll.totalVoterCount + totalDelta),
    isAnonymous: poll.isAnonymous,
    allowMultipleAnswers: poll.allowMultipleAnswers,
    isClosed: poll.isClosed,
    isQuiz: poll.isQuiz,
    description: poll.description,
    image: poll.image,
    imageWidth: poll.imageWidth,
    imageHeight: poll.imageHeight,
  );
}

void optimisticBumpReaction(ChatMessage message, String emoji) {
  final reactions = List<MessageReaction>.from(message.reactions);
  final index = reactions.indexWhere((r) => r.emoji == emoji);
  if (index >= 0) {
    final reaction = reactions[index];
    if (reaction.chosen) return;
    reactions[index] = reaction.copyWith(
      count: reaction.count + 1,
      chosen: true,
    );
  } else {
    reactions.add(MessageReaction(emoji: emoji, count: 1, chosen: true));
  }
  message.reactions = reactions;
}

void optimisticDropReaction(ChatMessage message, String emoji) {
  final reactions = List<MessageReaction>.from(message.reactions);
  final index = reactions.indexWhere((r) => r.emoji == emoji);
  if (index < 0) return;
  final reaction = reactions[index];
  if (!reaction.chosen) return;
  if (reaction.count <= 1) {
    reactions.removeAt(index);
  } else {
    reactions[index] = reaction.copyWith(
      count: reaction.count - 1,
      chosen: false,
    );
  }
  message.reactions = reactions;
}

bool reactionChosen(ChatMessage message, String emoji) =>
    message.reactions.any((r) => r.emoji == emoji && r.chosen);
