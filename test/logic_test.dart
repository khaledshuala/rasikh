import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/core/day.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/logic/answer_check.dart';
import 'package:rasikh/logic/generator.dart';
import 'package:rasikh/logic/quiz.dart';
import 'package:rasikh/logic/scheduler.dart';
import 'package:rasikh/logic/session.dart';
import 'package:rasikh/logic/stats.dart';

void main() {
  final now = DateTime.utc(2027, 1, 10, 12);
  final planner = Planner(fuzz: false);

  group('planner', () {
    test('higher confidence never shortens the wait', () {
      for (final m in [const Memory(), planner.answer(const Memory(), 4, now)]) {
        final at = m.due ?? now;
        final w = planner.preview(m, at);
        for (var i = 1; i < 5; i++) {
          expect(w[i], greaterThanOrEqualTo(w[i - 1]), reason: '$w');
        }
      }
    });

    test('a forgotten card relearns and counts a lapse', () {
      var m = planner.answer(const Memory(), 5, now);
      expect(m.phase, Phase.review);
      m = planner.answer(m, 1, m.due!);
      expect(m.phase, Phase.relearning);
      expect(m.lapses, 1);
      expect(m.due!.difference(m.lastReview!), lessThan(const Duration(hours: 1)));
    });

    test('exam date caps the interval', () {
      final exam = now.add(const Duration(days: 10));
      var m = planner.answer(const Memory(), 5, now);
      m = planner.answer(m, 5, now.add(const Duration(days: 1)), examAt: exam);
      expect(m.due!.isAfter(exam), isFalse);
      // A past exam changes nothing.
      expect(planner.answer(const Memory(), 5, now, examAt: now.subtract(const Duration(days: 3))).due,
          planner.answer(const Memory(), 5, now).due);
    });

    test('clock set back does not break scheduling', () {
      final m = planner.answer(const Memory(), 4, now);
      final back = planner.answer(m, 3, now.subtract(const Duration(days: 30)));
      expect(back.stability!.isFinite, isTrue);
      expect(back.due!.isAfter(now.subtract(const Duration(days: 30))), isTrue);
    });

    test('new cards per day grow towards the exam', () {
      expect(newTarget(perDay: 5, freshLeft: 100, examAt: now.add(const Duration(days: 13)), now: now), 10);
      expect(newTarget(perDay: 5, freshLeft: 100, examAt: null, now: now), 5);
      expect(newTarget(perDay: 5, freshLeft: 9, examAt: now.add(const Duration(days: 1)), now: now), 9);
    });
  });

  group('session', () {
    Flash card(int id) => Flash(id: id, front: '$id', back: 'b$id');
    StudySession make({bool cram = false}) =>
        StudySession([card(1), card(2), card(3)], cram: cram, dayEnd: now.add(const Duration(hours: 10)));

    test('learning cards return, finished ones leave, undo restores', () {
      final s = make();
      final a = s.current(now)!;
      s.answer(a, a.copyWith(memory: planner.answer(a.memory, 1, now)), 1, reviewId: 7);
      expect(s.current(now)!.id, 2);
      expect(s.current(now.add(const Duration(minutes: 2)))!.id, 1);
      expect(s.remaining, 3);
      final u = s.undo()!;
      expect(u.reviewId, 7);
      expect(s.current(now)!.id, 1);
      expect(s.current(now)!.memory.isNew, isTrue);
      expect(s.canUndo, isFalse);
      for (var i = 0; i < 3; i++) {
        final c = s.current(now)!;
        s.answer(c, c.copyWith(memory: planner.answer(c.memory, 5, now)), 5);
      }
      expect(s.current(now), isNull);
      expect(s.done, 3);
    });

    test('cram repeats weak answers without rescheduling', () {
      final s = make(cram: true);
      s.answer(s.current(now)!, s.current(now)!, 1);
      expect(s.remaining, 3);
      s.answer(s.current(now)!, s.current(now)!, 3);
      s.answer(s.current(now)!, s.current(now)!, 3);
      expect(s.current(now)!.id, 1);
      expect(s.current(now)!.memory.isNew, isTrue);
    });

    test('edit and remove during the session survive undo', () {
      final s = make();
      final a = s.current(now)!;
      s.answer(a, a.copyWith(memory: planner.answer(a.memory, 5, now)), 5);
      s.replace(card(1).copyWith(front: 'edited'));
      s.remove(2);
      expect(s.current(now)!.id, 3);
      expect(s.undo()!.card.front, 'edited');
      expect(s.remaining, 2);
    });
  });

  test('answer check', () {
    expect(checkAnswer('das haus', 'Haus'), Verdict.correct);
    expect(checkAnswer('كِتَاب', 'كتاب'), Verdict.correct);
    expect(checkAnswer('strasse', 'Straße'), Verdict.correct);
    expect(checkAnswer('Propofoll', 'Propofol'), Verdict.close);
    expect(checkAnswer('Ketamin', 'Propofol / Ketamin'), Verdict.correct);
    expect(checkAnswer('300 mg Amiodaron', '150 mg Amiodaron'), Verdict.wrong);
    expect(checkAnswer('', 'x'), Verdict.wrong);
  });

  test('quiz has unique options and the right index', () {
    final cards = [for (var i = 0; i < 9; i++) Flash(id: i, front: 'q$i', back: i == 8 ? 'a0' : 'a$i')];
    final q = buildQuiz(cards, Random(1));
    expect(q, hasLength(9));
    for (final x in q) {
      expect(x.options.toSet(), hasLength(4));
      expect(x.options[x.correct], x.card.back);
    }
    expect(buildQuiz([const Flash(front: 'a', back: 'b')], Random(1)), isEmpty);
  });

  test('study day and stats', () {
    expect(studyDay(DateTime(2027, 1, 5, 2, 59)), DateTime(2027, 1, 4));
    expect(studyDay(DateTime(2027, 1, 5, 3)), DateTime(2027, 1, 5));
    final today = DateTime(2027, 3, 30, 12); // crosses the daylight-saving change
    Review r(int daysAgo, {int c = 3, bool mature = false}) => Review(
        at: DateTime(2027, 3, 30 - daysAgo, 12).toUtc(), confidence: c, durationMs: 1000, wasNew: false, wasMature: mature, deckId: 1);
    final s = computeStats([r(6), r(5), r(4), r(2, c: 1, mature: true), r(1, mature: true)],
        [DateTime(2027, 3, 1), DateTime(2027, 3, 31, 12), DateTime(2027, 6)], today);
    expect(s.streak, 2);
    expect(s.bestStreak, 3);
    expect(s.retention, 0.5);
    expect(s.forecast.take(3), [1, 1, 0]);
  });

  test('reading cards from text', () {
    final c = readingFromText('# Atemweg\nErster Absatz.\n\nZweiter Absatz.\n\nBeatmung\nText dazu.\n\n${'Satz eins. ' * 200}');
    expect(c.map((e) => e.front).take(3), ['Atemweg', 'Beatmung', 'Beatmung (2)']);
    expect(c.every((e) => e.type == CardType.reading && e.back.length <= 910), isTrue);
    expect(readingFromText('nur eine Zeile').single.back, 'nur eine Zeile');
  });

  test('cards from notes', () {
    final c = cardsFromNotes('- MAC: Minimale Konzentration\n1. Was ist ASA? Eine Klasse\nما هو القلب؟\nعضلة\n{{Dantrolen}} hilft\nnur Text');
    expect(c, hasLength(4));
    expect(c[0].back, 'Minimale Konzentration');
    expect(c[2].back, 'عضلة');
    expect(c[3].type, CardType.cloze);
  });
}
