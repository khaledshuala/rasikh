import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/app/books.dart';
import 'package:rasikh/core/result.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/data/store.dart';
import 'package:rasikh/io/ai.dart';
import 'package:rasikh/io/book_ai.dart';
import 'package:rasikh/io/gemini.dart';
import 'package:rasikh/logic/book_text.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

typedef Ask = ({String model, String kind, String text, int images});

/// Stands in for Gemini: [write], [check] and [scan] decide what it answers.
class FakeAi extends GeminiClient {
  FakeAi() : super(apiKey: 'k');
  final asked = <Ask>[];
  List<Map<String, Object?>> Function(Ask) write = (_) => [];
  bool Function(Map<String, Object?> card) check = (_) => true;
  String Function(int page) scan = (_) => '';
  (int, Object?)? Function(Ask)? instead;

  @override
  Future<List<String>> choices() => flashModels();

  @override
  Future<List<String>> flashModels() async => ['gemini-9-flash', 'gemini-8-flash', 'gemini-8-flash-lite'];

  @override
  Future<(int, Object?)> send(String method, String path, Object? body) async {
    final parts = (((body as Map)['contents'] as List).single as Map)['parts'] as List;
    final texts = [for (final p in parts) if ((p as Map)['text'] case final String t) t];
    final ask = (
      model: RegExp(r'models/(.*):').firstMatch(path)![1]!,
      kind: texts.first.startsWith('You turn') ? 'write' : texts.first.startsWith('You are a strict') ? 'check' : 'scan',
      text: texts.skip(1).join('\n'),
      images: parts.length - texts.length,
    );
    asked.add(ask);
    if (instead?.call(ask) case final r?) return r;
    final Object answer = switch (ask.kind) {
      'write' => write(ask),
      'check' => [
          for (final c in jsonDecode(texts.last.substring('CARDS:\n'.length)) as List)
            {'number': (c as Map)['number'], 'problem': '', 'supported': check(c.cast<String, Object?>())}
        ],
      _ => [for (final m in RegExp(r'PAGE (\d+)').allMatches(ask.text)) {'page': int.parse(m[1]!), 'text': scan(int.parse(m[1]!))}],
    };
    return reply(jsonEncode(answer));
  }

  static (int, Object?) reply(String text, [String reason = 'STOP']) => (200, {
        'candidates': [
          {'finishReason': reason, 'content': {'parts': [{'text': text}]}}
        ]
      });
}

Map<String, Object?> card(String kind, String front, String back, int page, String quote, {bool important = false, bool asked = false}) => {
      'kind': kind, 'front': front, 'back': back, 'important': important, 'asked_in_book': asked,
      'evidence': [{'page': page, 'quote': quote}],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('quotations', () {
    const page = 'Das Aus-\nrauschen wird ver\u00ADhindert [3, 4].\nDie Dosis be­trägt 0,5 mg/kg; sie darf nicht überschritten werden.';
    test('line breaks, hyphens, accents and references do not matter', () {
      expect(findQuote(page, 'Das Ausrauschen wird verhindert. Die Dosis beträgt'), isNotEmpty);
      expect(findQuote(page, 'die dosis betra\u0308gt 0,5 mg/kg'), isNotEmpty);
      final (a, b) = findQuote(page, 'darf nicht überschritten').single;
      expect(page.substring(a, b), 'darf nicht überschritten');
    });
    test('a changed, shortened or invented wording is refused', () {
      expect(findQuote(page, 'sie darf überschritten werden'), isEmpty);
      expect(findQuote(page, 'Die Dosis soll reduziert werden'), isEmpty);
      expect(findQuote(page, 'Dosis'), isEmpty, reason: 'too short to prove anything');
    });
    test('Arabic: vowel signs, letter forms and digits', () {
      expect(findQuote('تُستخدم عقدة الوتد لتثبيت الحبل، ١٠ سم', 'تستخدم عقده الوتد لتثبيت الحبل 10 سم'), isNotEmpty);
      expect(cleanPage('\uFEB3\uFEFC\uFEE1'), 'سلام');
      expect(isArabic('هذه صفحة عربية فيها نص يكفي للتعرف على لغتها بسهولة'), isTrue);
    });
  });

  test('lines of a paragraph are joined, headings and lists stay', () {
    expect(flowing('1 Der Knoten\nDas freie Ende soll lang sein und darf\nnicht kurz sein. Der Zwischen-\nraum zählt, Vor-\nund Nachteile\n• eins\n• zwei'),
        '1 Der Knoten\nDas freie Ende soll lang sein und darf nicht kurz sein. Der Zwischenraum zählt, Vor- und Nachteile\n• eins\n• zwei');
  });

  test('numbers: tenfold errors, wrong units and missing values are found', () {
    const s = 'Propofol 1,5–2,5 mg/kg, Remifentanil 0,1 µg/kg/min, 1.000 ml, 12 000 IE, 75 %, SpO2 90%, nach 10 min.';
    for (final ok in ['1,5 mg', '2.5 mg/kg', '0,10 µg', '1000 ml', '12000 IE', '75%', '3 Kriterien', '10 دقائق', '1.5–2.5 ملغ', 'nach 10 Minuten', 'SpO2 von 90 %']) {
      expect(wrongNumbers(ok, s), isEmpty, reason: ok);
    }
    for (final bad in ['15 mg', '0,1 mg/kg', '100 ml', '25 mg', '7 mg', '10 h', '80 %', '0,01 µg', '1,5 g', '1.5 مكغ', '75 mg', '90 ml', 'SpO3']) {
      expect(wrongNumbers(bad, s), isNotEmpty, reason: bad);
    }
    expect(numbersMissing('60 % و 10 سم', '، 60 من ١٠ %'), isEmpty);
    expect(numbersMissing('80 %', '، 60 من ١٠ %'), ['80']);
  });

  test('a full part of an Arabic book is checked without holding up the screen', () {
    final pages = {for (var p = 1; p <= 14; p++) p: [for (var i = 0; i < 430; i++) 'كلمةٌ${p * 1000 + i}'].join(' ')};
    final drafts = [
      for (var i = 0; i < 45; i++)
        Draft(reading: false, front: 'سؤال', back: 'جواب', evidence: [
          for (var k = 0; k < 6; k++)
            (page: 1, quote: k == 5 && i.isOdd ? 'عبارة لا توجد في الكتاب إطلاقاً' : 'كلمة${(i % 14 + 1) * 1000 + k} كلمة${(i % 14 + 1) * 1000 + k + 1} كلمة${(i % 14 + 1) * 1000 + k + 2}')
        ])
    ];
    final w = Stopwatch()..start();
    expect(proven(drafts, pages).length, 23);
    expect(w.elapsedMilliseconds, lessThan(1500));
  });

  group('chapters', () {
    List<String> pages(int n) => List.filled(n, 'x');
    List<String> cut(List<Outline> o, List<String> p) => [
          for (final c in chaptersOf(o, p, partName: (a, b) => 'S', frontName: 'V')) '${c.title} ${c.from}-${c.to}'
        ];
    test('from the table of contents; long chapters are divided', () {
      expect(cut([const Outline('A', 3), const Outline('B', 10), const Outline('kaputt', 0)], pages(20)), ['V 1-2', 'A 3-9', 'B 10-20']);
      expect(cut([const Outline('Buch', 1, [Outline('A', 1), Outline('B', 5), Outline('C', 9)])], pages(12)), ['A 1-4', 'B 5-8', 'C 9-12']);
      expect(cut([const Outline('A', 1, [Outline('a1', 2), Outline('a2', 40)]), const Outline('B', 80), const Outline('C', 90)], pages(99)),
          ['A 1-1', 'a1 2-39', 'a2 40-79', 'B 80-89', 'C 90-99']);
    });
    test('many tiny sections are joined', () {
      final c = chaptersOf([for (var i = 1; i <= 40; i++) Outline('T$i', i)], pages(40), partName: (a, b) => '', frontName: 'V');
      expect([for (final x in c) '${x.title} ${x.from}-${x.to}'], ['T1 1-8', 'T9 9-16', 'T17 17-24', 'T25 25-32', 'T33 33-40']);
    });
    test('a chapter starting in the middle of a page shares it', () {
      final p = pages(6)..[3] = '${'lorem ipsum ' * 30} 2 Zweites Kapitel';
      expect(cut([const Outline('Eins', 1), const Outline('2 Zweites Kapitel', 4)], p), ['Eins 1-4', '2 Zweites Kapitel 4-6']);
    });
    test('from headings, else equal parts', () {
      final p = pages(9)..[0] = 'Kapitel 1 A\nKapitel 2 B\nKapitel 3 C'..[1] = 'Kapitel 1 A\nText'..[4] = 'Kapitel 2 B\n'..[7] = 'Kapitel 3 C';
      expect(cut(const [], p), ['V 1-1', 'Kapitel 1 A 2-4', 'Kapitel 2 B 5-7', 'Kapitel 3 C 8-9']);
      final a = pages(5)..[0] = 'الفصل الأول\nنص'..[2] = 'الفصل الثاني\nنص'..[4] = 'الفصل الثالث';
      expect(cut(const [], a), ['الفصل الأول 1-2', 'الفصل الثاني 3-4', 'الفصل الثالث 5-5']);
      expect(cut(const [], pages(32)), ['S 1-15', 'S 16-30', 'S 31-32']);
    });
  });

  group('book', () {
    late Directory dir;
    late Store store;
    late FakeAi fake;
    late Books books;
    final waits = <Duration>[];
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('rasikh_book');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      store = await Store.open(databaseFactoryFfi, '${dir.path}/a.db', Directory('${dir.path}/media'));
      fake = FakeAi();
      books = Books(store: store, dir: Directory('${dir.path}/books'));
      waits.clear();
    });
    tearDown(() async {
      await store.close();
      await dir.delete(recursive: true);
    });
    BookAi ai() => BookAi(AiTeam(fake, wait: (d) async => waits.add(d)));
    Future<Book> add(String f) async =>
        (await books.add(File('test/fixtures/$f'), f, partName: (a, b) => '$a-$b', frontName: 'V')).valueOrNull!;

    final good = card('question', 'Wie lang soll das freie Ende sein?', '**8–10 cm**, nicht kürzer als 5 cm.', 2,
        'Das freie Ende soll 8–10 cm lang sein und darf nicht kürzer als 5 cm sein.', asked: true);

    test('a real PDF: chapters, cards with sources, every planted error is left out', () async {
      final b = await add('book_de.pdf');
      expect([for (final c in b.chapters) '${c.title} ${c.from}-${c.to}'],
          ['Musterbuch der Knotenkunde 1-1', '1 Der Palstek 2-3', '2 Der Achterknoten 4-4', '3 Der Webeleinstek 4-4']);
      expect(await add('book_de.pdf'), same(b), reason: 'the same file is added once');
      fake.write = (_) => [
            card('reading', 'Palstek', 'Eine feste Schlaufe, Seil ab 0,5 cm.', 3, 'Er wird mit einem Seil von mindestens 0,5 cm Durchmesser geknüpft', important: true),
            good,
            card('question', 'Zehnfach?', 'Mindestens 5 mm oder 0,05 cm.', 2, 'mit einem Seil von mindestens 0,5 cm Durchmesser'),
            card('question', 'Komma verloren?', 'Mindestens 05 oder 50 cm.', 2, 'mit einem Seil von mindestens 05 cm Durchmesser'),
            card('question', 'Erfunden?', 'Der Palstek stammt aus Holland.', 2, 'Der Palstek stammt ursprünglich aus Holland'),
            card('question', 'Zahl von außen?', 'Er hält 80 %.', 2, 'Der Palstek ist ein Knoten, der eine feste'),
            card('question', 'Falsch gedeutet?', 'Der Palstek darf unter Last gelöst werden.', 2, 'Der Palstek darf unter Last nicht gelöst werden.'),
            {'kind': 'question', 'front': 'Ohne Beleg?', 'back': 'Ja', 'evidence': <Object>[]},
          ];
      fake.check = (c) => c['answer'] != 'Der Palstek darf unter Last gelöst werden.';
      await books.make(b, [1], ai: ai(), language: 'Deutsch');
      expect(books.error, isNull);
      final cards = await store.bookCards(b.id);
      expect(cards.map((c) => c.front), ['Palstek', 'Wie lang soll das freie Ende sein?']);
      expect(cards.first.type, CardType.reading);
      expect(cards.first.source!.passages.single.page, 2, reason: 'a wrong page number is corrected');
      expect(cards.first.source!.important, isTrue);
      expect(cards.last.source!.asked, isTrue);
      expect(cards.first.source!.passages.single.quote, 'Er wird mit einem Seil von mindestens 0,5 cm Durchmesser geknüpft');
      expect(b.state[1]!.left, 6);
      expect(b.state[1]!.done, isTrue);
      expect(fake.asked.map((a) => a.kind), ['write', 'check']);
      expect(fake.asked[0].model, isNot(fake.asked[1].model), reason: 'a second model checks the first');
      expect(fake.asked.first.text, isNot(contains('Achterknoten')), reason: 'only the chosen chapter is sent');

      // Kept apart from the library, and still there after a restart.
      expect((await store.deckInfos(DateTime.now(), books: false)), isEmpty);
      expect((await store.deckInfos(DateTime.now(), books: true)).single.deck.name, '02 1 Der Palstek');
      final again = Books(store: store, dir: books.dir);
      await again.load();
      expect(again.list.single.state[1]!.done, isTrue);
      expect(await again.decks(b.id), hasLength(1));

      // Editing a card keeps its source.
      await store.saveCard(cards.last.copyWith(back: 'neu'));
      expect((await store.card(cards.last.id))!.source!.passages.single.quote, startsWith('Das freie Ende'));

      await books.remove(b, cards: true);
      expect(await store.subjects(), isEmpty);
      expect(books.dir.listSync(), isEmpty);
    });

    test('the progress grows from 0 to 1 and the pace is kept', () async {
      final seen = <double>[], taking = <double>[];
      final b = (await books.add(File('test/fixtures/book_de.pdf'), 'x', partName: (a, b) => '$a-$b', frontName: 'V', onProgress: taking.add))
          .valueOrNull!;
      expect(taking, List.of(taking)..sort());
      expect(taking.last, closeTo(1, .001));
      fake.write = (_) => [good];
      books.addListener(() {
        if (books.progress case final p?) seen.add(p.value);
      });
      await books.make(b, [0, 1, 2, 3], ai: ai(), language: 'x');
      expect(seen.first, 0);
      expect(seen, List.of(seen)..sort());
      expect(seen.last, greaterThan(.5));
      expect(books.error, isNull);
      expect([for (final c in b.state.values) c.done], [true, true, true, true]);
      expect(books.progress, isNull);
      expect(books.pace, isNotNull);
    });

    test('the whole text can be taken out, scanned pages after the AI has read them', () async {
      final b = await add('book_de.pdf');
      final pages = (await books.text(b)).valueOrNull!;
      expect(pages.length, b.pages);
      expect(pages[1], contains('Das freie Ende soll 8–10 cm lang sein'));
      fake.scan = (n) => 'Gelesene Seite $n mit allem, was darauf gedruckt steht.';
      final share = <double>[];
      expect((await books.readPictures(b, [1, 3], ai: ai(), stop: () => false, onProgress: share.add)).errorOrNull, isNull);
      expect(share.last, 1);
      final after = (await books.text(b)).valueOrNull!;
      expect(after[0], contains('Gelesene Seite 1'));
      expect(after[1], pages[1]);
      expect(after[2], contains('Gelesene Seite 3'));
    });

    test('the daily limit moves to the next model, then pauses; the work goes on without repeats', () async {
      final b = await add('book_de.pdf');
      fake.write = (a) => a.text.contains('Achterknoten') ? [] : [good];
      const perDay = (429, {'error': {'details': [{'quotaId': 'GenerateRequestsPerDayPerProjectPerModel-FreeTier'}, {'retryDelay': '5s'}]}});
      const perMinute = (429, {'error': {'details': [{'quotaId': 'GenerateRequestsPerMinute'}, {'retryDelay': '7s'}]}});
      var n = 0;
      fake.instead = (a) => a.model == 'gemini-9-flash' ? perDay : (n++ == 0 ? perMinute : null);
      await books.make(b, [1], ai: ai(), language: 'Deutsch');
      expect(books.error, isNull);
      expect(waits, [const Duration(seconds: 8)]);
      expect(await store.bookCards(b.id), hasLength(1));

      fake.instead = (_) => perDay;
      await books.make(b, [2, 3], ai: ai(), language: 'Deutsch');
      expect(books.error!.errorCode, ErrorCode.aiQuota);
      expect(books.failedBook, b.id);
      expect(books.job, isNull);
      expect(b.state[2]!.done, isFalse);
      fake.instead = null;
      await books.make(b, [2, 3], ai: ai(), language: 'Deutsch');
      expect(b.state[2]!.done && b.state[3]!.done, isTrue);
      expect(await store.bookCards(b.id), hasLength(1));
    });

    test('an answer that is cut off is asked again in smaller parts', () async {
      final b = await add('book_de.pdf');
      fake.write = (a) => a.text.contains('[[PAGE 2]]') ? [good] : [];
      fake.instead = (a) => a.kind == 'write' && a.text.contains('PAGE 2') && a.text.contains('PAGE 3') ? FakeAi.reply('[{"kind":', 'MAX_TOKENS') : null;
      await books.make(b, [1], ai: ai(), language: 'Deutsch');
      expect(await store.bookCards(b.id), hasLength(1));
      expect(b.state[1]!.skipped, isEmpty);
      fake.instead = (a) => a.kind == 'write' ? FakeAi.reply('', 'RECITATION') : null;
      await books.make(b, [2], ai: ai(), language: 'Deutsch');
      expect(b.state[2]!.skipped, [4], reason: 'a page that cannot be read is named, not hidden');
    });

    test('Arabic pages are read from their picture, and misread numbers are caught', () async {
      final b = await add('book_ar.pdf');
      fake.scan = (_) => 'الفصل الأول: عقدة الوتد\nتُستخدم عقدة الوتد لتثبيت الحبل على عمود، ويجب ألا يقل طول الطرف الحر عن ١٠ سم. '
          'لا تُستخدم وحدها لحمل الأوزان الثقيلة، لأن قوتها تبلغ نحو 80 % من قوة الحبل.';
      fake.write = (_) => [
            card('question', 'ما أقل طول للطرف الحر؟', '10 سم', 1, 'ويجب ألا يقل طول الطرف الحر عن ١٠ سم'),
            card('question', 'كم تبلغ قوتها؟', 'نحو 80 % من قوة الحبل', 1, 'لأن قوتها تبلغ نحو 80 % من قوة الحبل'),
          ];
      await books.make(b, [0], ai: ai(), language: 'العربية');
      expect(books.error, isNull);
      expect(fake.asked.first.kind, 'scan');
      expect(fake.asked.first.images, 1);
      expect((await store.bookCards(b.id)).map((c) => c.back), ['10 سم'], reason: 'the page says 60 %');
    });

    test('a file that is no PDF gives a clear error and leaves nothing behind', () async {
      final f = File('${dir.path}/x.pdf')..writeAsStringSync('kein PDF');
      final r = await books.add(f, 'x', partName: (a, b) => '', frontName: '');
      expect(r.errorOrNull!.errorCode, ErrorCode.bookFile);
      expect(books.dir.listSync(), isEmpty);
    });
  });
}
