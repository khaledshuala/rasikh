import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/core/result.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/data/store.dart';
import 'package:rasikh/io/apkg.dart';
import 'package:rasikh/io/gemini.dart';
import 'package:rasikh/io/package.dart';
import 'package:rasikh/io/table.dart';
import 'package:rasikh/logic/scheduler.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late Store store;
  final now = DateTime.now();

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('rasikh');
    store = await Store.open(databaseFactoryFfi, '${dir.path}/a.db', Directory('${dir.path}/media'));
  });
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  Future<int> deck([int cards = 3, int perDay = 2]) async => (await store.insertBundles([
        DeckBundle(
            deck: Deck(subjectId: 0, name: 'D', newPerDay: perDay),
            subject: 'S',
            cards: [for (var i = 0; i < cards; i++) Flash(front: 'q$i', back: 'a$i')])
      ]))
          .single;

  test('today queue respects the daily limit; record and undo are exact', () async {
    final id = await deck();
    var q = await store.todayQueue({id}, now);
    expect(q.map((c) => c.front), ['q0', 'q1']);
    final before = q.first;
    final after = before.copyWith(memory: Planner(fuzz: false).answer(before.memory, 1, now));
    final rid = await store.record(
        after, Review(at: now, confidence: 1, durationMs: 5, wasNew: true, deckId: id, cardId: before.id));
    q = await store.todayQueue({id}, now);
    expect(q.map((c) => c.front), ['q0', 'q1']);
    expect((await store.deckInfos(now)).single.today, 2);
    await store.undo(before, rid);
    expect((await store.card(before.id))!.memory.isNew, isTrue);
    expect(await store.reviews(), isEmpty);
  });

  test('editing content keeps progress; search treats wildcards as text', () async {
    final id = await deck();
    final c = (await store.cards(CardFilter(deckIds: {id}))).first;
    final m = Planner().answer(c.memory, 5, now);
    await store.record(c.copyWith(memory: m), Review(at: now, confidence: 5, durationMs: 1, wasNew: true, deckId: id));
    await store.saveCard(c.copyWith(front: '100% sicher', tags: ['x', 'yy']));
    final got = (await store.card(c.id))!;
    expect(got.memory.phase, Phase.review);
    expect(await store.cards(const CardFilter(text: '100%')), hasLength(1));
    expect(await store.cards(const CardFilter(text: '%')), hasLength(1));
    expect(await store.cards(const CardFilter(tag: 'y')), isEmpty);
    expect(await store.cards(const CardFilter(tag: 'yy')), hasLength(1));
  });

  test('deleting a subject removes decks and cards', () async {
    await deck();
    await store.deleteSubject((await store.subjects()).single.id);
    expect(await store.deckInfos(now), isEmpty);
    expect(await store.cards(const CardFilter()), isEmpty);
  });

  test('backup round trip keeps media and progress; shared deck has none', () async {
    final id = await deck(1);
    final img = await store.addMedia([1, 2, 3], 'PNG');
    var c = (await store.cards(const CardFilter())).single;
    await store.saveCard(c.copyWith(frontImages: [img], type: CardType.occlusion, masks: [const Mask(.1, .2, .3, .4)]));
    c = (await store.card(c.id))!;
    await store.record(c.copyWith(memory: Planner().answer(c.memory, 5, now)),
        Review(at: now, confidence: 5, durationMs: 1, wasNew: true, deckId: id));
    final codec = PackageCodec(store);
    final backup = (await codec.export(progress: true)).valueOrNull!;
    final shared = (await codec.export(progress: false, deckIds: {id})).valueOrNull!;
    final a = (await codec.read(backup)).valueOrNull!.single.cards.single;
    expect(a.memory.phase, Phase.review);
    expect(a.masks.single.w, .3);
    expect(await store.mediaFile(a.frontImages.single).readAsBytes(), [1, 2, 3]);
    expect((await codec.read(shared)).valueOrNull!.single.cards.single.memory.isNew, isTrue);
    expect((await codec.read(utf8.encode('junk'))).errorOrNull!.toJson()['success'], isFalse);
    final auto = Directory('${dir.path}/auto');
    for (var d = 1; d <= 7; d++) {
      await codec.autoBackup(auto, DateTime(2027, 1, d));
    }
    expect((await auto.list().toList()), hasLength(5));
  });

  for (final f in ['legacy', 'modern']) {
    test('Anki $f package', () async {
      final r = await ApkgImporter(factory: databaseFactoryFfi, tempDir: dir, addMedia: store.addMedia)
          .read(await File('test/fixtures/$f.apkg').readAsBytes());
      expect(r.errorOrNull, isNull);
      final b = r.valueOrNull!.single;
      expect(b.deck.name, 'Medizin › Test');
      expect(b.cards, hasLength(4));
      expect(b.cards[0].front, 'Was ist **MAC**?');
      expect(b.cards[0].back, 'Minimale alveoläre Konzentration\n50 %');
      expect(b.cards[0].backImages, hasLength(1));
      expect(b.cards[1].back, 'كلب');
      expect(b.cards.skip(2).map((c) => c.clozeIndex), [1, 2]);
      expect(b.cards[0].tags, ['t1']);
    });
  }

  test('tables', () async {
    final x = cardsFromRows(parseXlsx(await File('test/fixtures/table.xlsx').readAsBytes()));
    expect(x.map((c) => '${c.front}=${c.back}'), ['Haus=بيت', 'Zahl=42']);
    expect(x.first.tags, ['a', 'b']);
    expect(parseTable('a;"b;\n""c"""\nd;e'), [['a', 'b;\n"c"'], ['d', 'e']]);
    expect(parseTable('Haus\tبيت, منزل\nHund\tكلب').first, ['Haus', 'بيت, منزل']);
    final cards = [const Flash(front: 'a,"b"', back: 'c\nd', tags: ['t', 'u'])];
    final back = cardsFromRows(parseTable(toCsv(cards))).single;
    expect([back.front, back.back, back.tags], ['a,"b"', 'c\nd', ['t', 'u']]);
    expect(decodeText([0xFF, 0xFE, 0x28, 0x06]), 'ب');
  });

  group('gemini', () {
    late HttpServer server;
    late List<String> paths;
    late (int, Object) Function(String path) reply;
    setUp(() async {
      paths = [];
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        paths.add(r.uri.path);
        await r.drain<void>();
        final (s, b) = reply(r.uri.path);
        r.response.statusCode = s;
        r.response.write(jsonEncode(b));
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));
    Future<Result<List<Flash>>> ask() => GeminiClient(apiKey: 'k', base: 'http://127.0.0.1:${server.port}')
        .createCards(text: 'x', kind: AiKind.both, count: 5, language: 'Deutsch');
    Object ok(Object cards) => {
          'candidates': [
            {'content': {'parts': [{'text': jsonEncode(cards)}]}}
          ]
        };

    test('keeps valid cards, falls back when the model is retired', () async {
      reply = (p) => p.contains(GeminiClient.defaultModel)
          ? (404, {})
          : p.endsWith('/models')
              ? (200, {'models': [
                  {'name': 'models/gemini-4-flash', 'supportedGenerationMethods': ['generateContent']},
                  {'name': 'models/gemini-3-flash', 'supportedGenerationMethods': ['generateContent']},
                ]})
              : (200, ok([
                  {'kind': 'question', 'front': 'a', 'back': 'b'},
                  {'kind': 'reading', 'front': 'h', 'back': 't'},
                  {'kind': 'question', 'front': '', 'back': 'b'},
                  7
                ]));
      final r = (await ask()).valueOrNull!;
      expect(r.map((c) => c.type), [CardType.basic, CardType.reading]);
      expect(paths.last, '/models/gemini-4-flash:generateContent');
    });

    test('maps failures', () async {
      for (final (s, b, code) in <(int, Object, ErrorCode)>[
        (429, {}, ErrorCode.aiQuota),
        (403, {}, ErrorCode.aiKey),
        (400, {'error': {'message': 'API_KEY_INVALID'}}, ErrorCode.aiKey),
        (500, {}, ErrorCode.aiResponse),
        (200, ok('no list'), ErrorCode.aiResponse),
      ]) {
        reply = (_) => (s, b);
        expect((await ask()).errorOrNull?.errorCode, code, reason: '$s');
      }
    });
  });
}
