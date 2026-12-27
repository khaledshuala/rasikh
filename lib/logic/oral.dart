import 'dart:math';

import '../data/models.dart';

/// One question of an oral exam.
class OralItem {
  OralItem(this.card, this.topic);
  final Flash card;
  final String topic;

  /// Self rating 1..5; 0 = not reached.
  int rating = 0;
}

/// Weak and unseen cards come up more often than well-known ones.
double oralWeight(Flash c) => switch (c.memory.confidence) { 0 => 3, 1 => 5, 2 => 4, 3 => 2, 4 => 1, _ => .5 };

/// Draws an exam: [cases] first and in between, then questions, at most two per topic while topics last.
List<OralItem> drawExam(List<OralItem> pool, Random random, {int cases = 2, int questions = 6, required String caseTag}) {
  List<OralItem> draw(List<OralItem> from, int n) {
    final left = [...from];
    final perTopic = <String, int>{};
    final out = <OralItem>[];
    while (out.length < n && left.isNotEmpty) {
      var options = left.where((i) => (perTopic[i.topic] ?? 0) < 2).toList();
      if (options.isEmpty) options = left;
      var at = random.nextDouble() * options.fold(0.0, (s, i) => s + oralWeight(i.card));
      var pick = options.last;
      for (final i in options) {
        at -= oralWeight(i.card);
        if (at <= 0) {
          pick = i;
          break;
        }
      }
      left.remove(pick);
      out.add(pick);
      perTopic[pick.topic] = (perTopic[pick.topic] ?? 0) + 1;
    }
    return out;
  }

  final c = draw(pool.where((i) => i.card.tags.contains(caseTag)).toList(), cases);
  final q = draw(pool.where((i) => !i.card.tags.contains(caseTag)).toList(), questions);
  if (c.isEmpty) return q;
  // Every case is followed by an equal share of the questions.
  final share = (q.length / c.length).ceil();
  return [
    for (final (i, x) in c.indexed) ...[x, ...q.skip(i * share).take(share)]
  ];
}

/// Share of reached points, counting only answered items.
double oralScore(Iterable<OralItem> items) {
  final done = items.where((i) => i.rating > 0).toList();
  return done.isEmpty ? 0 : done.fold(0, (s, i) => s + i.rating - 1) / (4 * done.length);
}
