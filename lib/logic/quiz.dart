import 'dart:math' as math;

import '../data/models.dart';
import 'answer_check.dart';

class QuizQuestion {
  const QuizQuestion(this.card, this.prompt, this.options, this.correct);
  final Flash card;
  final String prompt;
  final List<String> options;
  final int correct;
}

/// Multiple-choice questions whose wrong options come from the other cards.
/// Similar length is preferred, so the right answer does not stand out.
List<QuizQuestion> buildQuiz(List<Flash> cards, math.Random random, {int count = 20, int options = 4}) {
  final usable = cards
      .where((c) => c.type == CardType.basic && c.front.trim().isNotEmpty && c.back.trim().isNotEmpty)
      .toList();
  final answers = <String, String>{for (final c in usable) normalizeAnswer(c.back): c.back.trim()};
  if (answers.length < 2) return const [];
  final asked = [...usable]..shuffle(random);
  return [
    for (final c in asked.take(count))
      () {
        final own = normalizeAnswer(c.back);
        final others = answers.entries.where((e) => e.key != own).map((e) => e.value).toList()..shuffle(random);
        others.sort((a, b) => ((a.length - c.back.length).abs() ~/ 12).compareTo((b.length - c.back.length).abs() ~/ 12));
        final list = [c.back.trim(), ...others.take(options - 1)]..shuffle(random);
        return QuizQuestion(c, c.front, list, list.indexOf(c.back.trim()));
      }(),
  ];
}
