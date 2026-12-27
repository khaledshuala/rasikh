import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/app/content.dart';
import 'package:rasikh/app/exam_pack.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/l10n/strings_de.dart';
import 'package:rasikh/l10n/strings_en.dart';
import 'package:rasikh/logic/oral.dart';
import 'package:rasikh/ui/editor_screen.dart';

void main() {
  test('content format: reading page, question, case', () {
    final b = parseContent('@deck D\n@src Buch\nR| T\nText\nQ| f?\nA| ja\nF| Fall\nH| Hinweis\nA| so', subject: 'S').single;
    expect(b.cards.map((c) => c.type), [CardType.reading, CardType.basic, CardType.basic]);
    expect(b.cards.first.back, contains('Quelle: Buch'));
    expect(b.cards.last.tags, [caseTag]);
    expect(b.cards.last.hint, 'Hinweis');
  });

  test('exam description: round trip and validation', () {
    const ok = {
      'subject': 'S',
      'title': {'ar': 'امتحان', 'en': 'Exam'},
      'periods': [{'start': '2027-03-15', 'end': '2027-03-19', 'deadline': '2027-01-22'}],
    };
    final e = ExamPack.fromJson(ok);
    expect(ExamPack.fromJson(e.toJson()).toJson(), e.toJson());
    expect(e.periods.single.deadline, DateTime(2027, 1, 22));
    for (final bad in [
      {...ok, 'subject': ' '},
      {...ok, 'title': <String, Object?>{}},
      {...ok, 'linkUrl': 'http://x.de'},
    ]) {
      expect(() => ExamPack.fromJson(bad), throwsFormatException);
    }
  });

  test('starter decks', () {
    for (final f in Directory('assets/decks').listSync().cast<File>()) {
      final decks = parseContent(f.readAsStringSync(), subject: 'S');
      expect(decks, isNotEmpty, reason: f.path);
      for (final d in decks) {
        expect(d.deck.backLang, 'ar');
        expect(d.cards.map((c) => c.front).toSet().length, d.cards.length, reason: d.deck.name);
      }
    }
  });

  test('oral exam draw: cases lead, no repeats, topics spread', () {
    final pool = [
      for (var i = 0; i < 40; i++)
        OralItem(Flash(id: i, front: '$i', back: 'a', tags: i % 8 == 0 ? const [caseTag] : const []), 'T${i % 10}')
    ];
    for (var seed = 0; seed < 50; seed++) {
      final e = drawExam(pool, Random(seed), cases: 2, questions: 6, caseTag: caseTag);
      expect(e.length, 8);
      expect(e.toSet().length, 8);
      expect(e[0].card.tags, [caseTag]);
      expect(e[4].card.tags, [caseTag]);
    }
    expect(drawExam(const [], Random(1), caseTag: caseTag), isEmpty);
    expect(drawExam(pool.take(2).toList(), Random(1), caseTag: caseTag).length, 2);
  });

  test('oral score counts only answered items', () {
    final i = [for (var n = 0; n < 3; n++) OralItem(const Flash(front: 'x'), 't')];
    expect(oralScore(i), 0);
    i[0].rating = 5;
    i[1].rating = 1;
    expect(oralScore(i), .5);
  });

  test('cloze numbers', () {
    expect(clozeNumbers('a {{c2::b}} {{c1::d::hint}} {{c2::e}}'), [1, 2]);
    expect(clozeNumbers('a {{b}}'), [0]);
    expect(clozeNumbers('plain'), isEmpty);
  });

  group('translations', () {
    final keys = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.contains('strings_')) continue;
      final s = f.readAsStringSync();
      for (final re in [
        RegExp(r"\btr\(\s*'([^']*)'"),
        RegExp(r"(?:AppError|guard|fail)\(\s*ErrorCode\.\w+,\s*'([^']*)'"),
        RegExp(r"\w+: '([^'\n]*[\u0600-\u06ff][^'\n]*)'"),
      ]) {
        keys.addAll(re.allMatches(s).map((m) => m[1]!).where((k) => RegExp('[\u0600-\u06ff]').hasMatch(k)));
      }
    }
    keys.remove('العربية'); // also the name of a language, shown as it is
    List<String> holes(String s) => (RegExp(r'\{\w+\}').allMatches(s).map((m) => m[0]!).toList()..sort());
    for (final (name, table) in [('en', stringsEn), ('de', stringsDe)]) {
      test('$name covers every text', () {
        expect(keys.length, greaterThan(300));
        expect(keys.where((k) => !table.containsKey(k)), isEmpty);
        for (final e in table.entries) {
          expect(holes(e.value), holes(e.key), reason: e.key);
          expect(e.value, isNot(matches('[\u0600-\u06ff]')), reason: e.key);
        }
      });
    }
  });
}
