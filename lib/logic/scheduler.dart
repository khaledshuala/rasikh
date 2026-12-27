import 'dart:math' as math;

import 'package:fsrs/fsrs.dart' as fsrs;

import '../data/models.dart';

/// Thin typed wrapper around the FSRS-6 scheduler with a 1..5 confidence scale.
class Planner {
  Planner({double retention = 0.9, bool fuzz = true})
      : _s = fsrs.Scheduler(desiredRetention: retention.clamp(0.8, 0.97), enableFuzzing: fuzz, maximumInterval: 3650),
        _exact = fsrs.Scheduler(
            desiredRetention: retention.clamp(0.8, 0.97), enableFuzzing: false, maximumInterval: 3650);

  final fsrs.Scheduler _s;
  final fsrs.Scheduler _exact;

  static const _rating = [fsrs.Rating.again, fsrs.Rating.hard, fsrs.Rating.good, fsrs.Rating.easy, fsrs.Rating.easy];

  /// Extra stretch for "I know it perfectly".
  static const perfectBonus = 1.3;

  /// New memory state after answering with [confidence] (1..5).
  ///
  /// When [examAt] is in the future no interval jumps past the day before it.
  Memory answer(Memory m, int confidence, DateTime now, {DateTime? examAt}) =>
      _answer(_s, m, confidence, now, examAt);

  Memory _answer(fsrs.Scheduler s, Memory m, int confidence, DateTime now, DateTime? examAt) {
    if (confidence < 1 || confidence > 5) throw ArgumentError.value(confidence, 'confidence');
    final utc = now.toUtc();
    // A clock that was set back must not produce a negative elapsed time.
    final last = m.lastReview != null && m.lastReview!.isAfter(utc) ? utc : m.lastReview;
    final card = fsrs.Card(
      cardId: 1,
      state: switch (m.phase) {
        Phase.fresh || Phase.learning => fsrs.State.learning,
        Phase.review => fsrs.State.review,
        Phase.relearning => fsrs.State.relearning,
      },
      step: m.phase == Phase.review ? null : (m.step ?? 0),
      stability: m.stability,
      difficulty: m.difficulty,
      due: m.due ?? utc,
      lastReview: last,
    );
    final next = s.reviewCard(card, _rating[confidence - 1], reviewDateTime: utc).card;
    var wait = next.due.difference(utc);
    if (confidence == 5 && next.state == fsrs.State.review) wait *= perfectBonus;
    var due = utc.add(wait);
    if (examAt != null && next.state == fsrs.State.review) {
      final lastChance = examAt.toUtc().subtract(const Duration(days: 1));
      if (due.isAfter(lastChance) && lastChance.isAfter(utc.add(const Duration(days: 1)))) due = lastChance;
    }
    return Memory(
      phase: switch (next.state) {
        fsrs.State.learning => Phase.learning,
        fsrs.State.review => Phase.review,
        fsrs.State.relearning => Phase.relearning,
      },
      step: next.step,
      stability: next.stability,
      difficulty: next.difficulty,
      due: due,
      lastReview: utc,
      reps: m.reps + 1,
      lapses: m.lapses + (confidence == 1 && m.phase == Phase.review ? 1 : 0),
      confidence: confidence,
    );
  }

  /// Wait before the next showing for each of the five answers.
  List<Duration> preview(Memory m, DateTime now, {DateTime? examAt}) => [
        for (var c = 1; c <= 5; c++) _answer(_exact, m, c, now, examAt).due!.difference(now.toUtc()),
      ];
}

/// 0..1: how firmly the card is anchored. About 30 days of stability counts as mastered.
double masteryOf(Memory m) {
  final s = m.stability;
  if (m.isNew || s == null || s <= 0) return 0;
  return math.min(1, math.log(1 + s) / math.log(31));
}

/// New cards to introduce today so that all are seen a few days before the exam.
int newTarget({required int perDay, required int freshLeft, DateTime? examAt, required DateTime now}) {
  if (examAt == null || freshLeft == 0) return perDay;
  final days = examAt.difference(now).inDays - 3;
  if (examAt.isBefore(now)) return perDay;
  return math.max(perDay, (freshLeft / math.max(1, days)).ceil());
}
