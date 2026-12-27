import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/day.dart';
import '../logic/scheduler.dart';
import 'models.dart';

class DeckInfo {
  const DeckInfo({
    required this.deck,
    required this.total,
    required this.fresh,
    required this.due,
    required this.newToday,
    required this.mastery,
    required this.reading,
    required this.subject,
    this.ofBook = false,
  });
  final Deck deck;
  final Subject subject;
  final int total;

  /// Never studied.
  final int fresh;

  /// Reviews waiting now or later today.
  final int due;

  /// New cards still planned for today.
  final int newToday;
  final double mastery;

  /// Number of reading cards.
  final int reading;

  /// Made from a PDF book: listed under the books, never in the library or today's plan.
  final bool ofBook;

  int get today => due + newToday;
}

class CardFilter {
  const CardFilter({this.deckIds, this.text = '', this.tag, this.starred = false, this.weak = false, this.types});
  final Set<int>? deckIds;
  final String text;
  final String? tag;
  final bool starred;
  final bool weak;
  final Set<CardType>? types;
}

/// Decks with cards, ready to be inserted in one transaction.
class DeckBundle {
  const DeckBundle({required this.deck, required this.cards, this.subject = ''});
  final Deck deck;
  final List<Flash> cards;
  final String subject;
}

/// All persistent study data. Every write notifies listeners.
class Store extends ChangeNotifier {
  Store._(this._db, this.mediaDir);
  final Database _db;
  final Directory mediaDir;

  static const _schema = [
    'CREATE TABLE subjects(id INTEGER PRIMARY KEY, name TEXT NOT NULL, color INTEGER NOT NULL, position INTEGER NOT NULL)',
    'CREATE TABLE decks(id INTEGER PRIMARY KEY, subject_id INTEGER NOT NULL REFERENCES subjects(id) ON DELETE CASCADE, '
        'name TEXT NOT NULL, front_lang TEXT NOT NULL, back_lang TEXT NOT NULL, direction INTEGER NOT NULL, '
        'new_per_day INTEGER NOT NULL, exam_at INTEGER, position INTEGER NOT NULL)',
    'CREATE TABLE cards(id INTEGER PRIMARY KEY, deck_id INTEGER NOT NULL REFERENCES decks(id) ON DELETE CASCADE, '
        'type INTEGER NOT NULL, front TEXT NOT NULL, back TEXT NOT NULL, hint TEXT NOT NULL, '
        'front_images TEXT NOT NULL, back_images TEXT NOT NULL, front_audio TEXT NOT NULL, back_audio TEXT NOT NULL, '
        'extra TEXT NOT NULL, tags TEXT NOT NULL, starred INTEGER NOT NULL, suspended INTEGER NOT NULL, '
        'position INTEGER NOT NULL, phase INTEGER NOT NULL, step INTEGER, stability REAL, difficulty REAL, '
        'due INTEGER, last_review INTEGER, reps INTEGER NOT NULL, lapses INTEGER NOT NULL, confidence INTEGER NOT NULL)',
    'CREATE INDEX cards_deck ON cards(deck_id, position)',
    'CREATE INDEX cards_due ON cards(phase, due)',
    'CREATE TABLE reviews(id INTEGER PRIMARY KEY, card_id INTEGER NOT NULL, deck_id INTEGER NOT NULL, '
        'at INTEGER NOT NULL, confidence INTEGER NOT NULL, duration_ms INTEGER NOT NULL, '
        'was_new INTEGER NOT NULL, was_mature INTEGER NOT NULL)',
    'CREATE INDEX reviews_at ON reviews(at)',
  ];

  static Future<Store> open(DatabaseFactory factory, String path, Directory mediaDir) async {
    await mediaDir.create(recursive: true);
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          for (final s in _schema) {
            await db.execute(s);
          }
        },
      ),
    );
    return Store._(db, mediaDir);
  }

  Future<void> close() => _db.close();

  // ---- subjects and decks

  Future<List<Subject>> subjects() async =>
      (await _db.query('subjects', orderBy: 'position, id')).map(Subject.fromRow).toList();

  Future<int> saveSubject(Subject s) async {
    final int id;
    if (s.id == 0) {
      id = await _db.insert('subjects', {...s.toRow(), 'position': await _nextPosition(_db, 'subjects')});
    } else {
      id = s.id;
      await _db.update('subjects', s.toRow(), where: 'id = ?', whereArgs: [id]);
    }
    notifyListeners();
    return id;
  }

  Future<void> deleteSubject(int id) async {
    await _db.delete('subjects', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  Future<int> saveDeck(Deck d) async {
    final int id;
    if (d.id == 0) {
      id = await _db.insert('decks', {...d.toRow(), 'position': await _nextPosition(_db, 'decks')});
    } else {
      id = d.id;
      await _db.update('decks', d.toRow(), where: 'id = ?', whereArgs: [id]);
    }
    notifyListeners();
    return id;
  }

  Future<void> deleteDeck(int id) async {
    await _db.delete('decks', where: 'id = ?', whereArgs: [id]);
    notifyListeners();
  }

  /// Stores the given order of rows of [table] (`subjects`, `decks` or `cards`).
  Future<void> _reorder(String table, List<int> ids) async {
    final b = _db.batch();
    for (var i = 0; i < ids.length; i++) {
      b.update(table, {'position': i}, where: 'id = ?', whereArgs: [ids[i]]);
    }
    await b.commit(noResult: true);
    notifyListeners();
  }

  Future<void> reorderSubjects(List<int> ids) => _reorder('subjects', ids);
  Future<void> reorderDecks(List<int> ids) => _reorder('decks', ids);
  Future<void> reorderCards(List<int> ids) => _reorder('cards', ids);

  /// Sets the exam date of every deck in a subject.
  Future<void> setExam(int subjectId, DateTime? at) async {
    await _db.update('decks', {'exam_at': at?.toUtc().millisecondsSinceEpoch},
        where: 'subject_id = ?', whereArgs: [subjectId]);
    notifyListeners();
  }

  static Future<int> _nextPosition(DatabaseExecutor db, String table, [int? deckId]) async {
    final r = await db.rawQuery(
        'SELECT COALESCE(MAX(position), -1) + 1 AS n FROM $table${deckId == null ? '' : ' WHERE deck_id = $deckId'}');
    return r.first['n'] as int;
  }

  /// With [books] only the decks of books (true) or only the others (false).
  Future<List<DeckInfo>> deckInfos(DateTime now, {int? deckId, bool? books}) async {
    final end = endOfStudyDay(now).millisecondsSinceEpoch;
    final start = startOf(studyDay(now)).millisecondsSinceEpoch;
    final where = deckId == null ? '' : 'WHERE deck_id = $deckId';
    final counts = await _db.rawQuery(
        'SELECT deck_id, COUNT(*) AS total, SUM(type = ${CardType.reading.index}) AS reading, '
        'SUM(phase = 0 AND suspended = 0) AS fresh, SUM(instr(extra, \'"book":"\') > 0) AS of_book, '
        'SUM(phase > 0 AND suspended = 0 AND due < ?) AS due FROM cards $where GROUP BY deck_id',
        [end]);
    final strengths = await _db.rawQuery('SELECT deck_id, stability FROM cards '
        '${where.isEmpty ? 'WHERE' : '$where AND'} phase > 0 AND stability IS NOT NULL');
    final learned = await _db.rawQuery(
        'SELECT deck_id, COUNT(*) AS n FROM reviews WHERE was_new = 1 AND at >= ? GROUP BY deck_id', [start]);
    final mastery = <int, double>{};
    for (final r in strengths) {
      final m = masteryOf(Memory(phase: Phase.review, stability: (r['stability'] as num).toDouble()));
      mastery.update(r['deck_id'] as int, (v) => v + m, ifAbsent: () => m);
    }
    final byDeck = {for (final r in counts) r['deck_id'] as int: r};
    final learnedBy = {for (final r in learned) r['deck_id'] as int: r['n'] as int};
    final subjectBy = {for (final s in await subjects()) s.id: s};
    final decks = await _db.query('decks',
        where: deckId == null ? null : 'id = ?', whereArgs: deckId == null ? null : [deckId], orderBy: 'position, id');
    final all = [
      for (final row in decks)
        () {
          final d = Deck.fromRow(row);
          final c = byDeck[d.id];
          final total = c?['total'] as int? ?? 0;
          final fresh = c?['fresh'] as int? ?? 0;
          final target = newTarget(perDay: d.newPerDay, freshLeft: fresh, examAt: d.examAt, now: now);
          return DeckInfo(
            deck: d,
            subject: subjectBy[d.subjectId]!,
            total: total,
            fresh: fresh,
            reading: c?['reading'] as int? ?? 0,
            due: c?['due'] as int? ?? 0,
            newToday: (target - (learnedBy[d.id] ?? 0)).clamp(0, fresh),
            mastery: total == 0 ? 0 : (mastery[d.id] ?? 0) / total,
            ofBook: (c?['of_book'] as int? ?? 0) * 2 > total,
          );
        }(),
    ];
    return books == null ? all : all.where((d) => d.ofBook == books).toList();
  }

  // ---- cards

  Future<List<Flash>> cards(CardFilter f, {int? limit}) async {
    final where = <String>[];
    final args = <Object?>[];
    if (f.deckIds != null) where.add('deck_id IN (${f.deckIds!.join(',')})');
    if (f.starred) where.add('starred = 1');
    if (f.weak) where.add('phase > 0 AND confidence <= 2 AND suspended = 0');
    if (f.types != null) where.add('type IN (${f.types!.map((t) => t.index).join(',')})');
    if (f.tag != null) {
      where.add('instr(tags, ?) > 0');
      args.add(',${f.tag},');
    }
    for (final w in f.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty)) {
      where.add("(front || ' ' || back || ' ' || hint || ' ' || tags) LIKE ? ESCAPE '\\'");
      args.add('%${w.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%');
    }
    final rows = await _db.query('cards',
        where: where.isEmpty ? null : where.join(' AND '), whereArgs: args, orderBy: 'position, id', limit: limit);
    return rows.map(Flash.fromRow).toList();
  }

  /// Today's queue: due reviews first (most overdue first), new cards spread between them.
  Future<List<Flash>> todayQueue(Set<int> deckIds, DateTime now) async {
    if (deckIds.isEmpty) return const [];
    final due = (await _db.query('cards',
            where: 'deck_id IN (${deckIds.join(',')}) AND suspended = 0 AND phase > 0 AND due < ?',
            whereArgs: [endOfStudyDay(now).millisecondsSinceEpoch],
            orderBy: 'due'))
        .map(Flash.fromRow)
        .toList();
    final fresh = <Flash>[];
    for (final i in await deckInfos(now)) {
      if (!deckIds.contains(i.deck.id) || i.newToday == 0) continue;
      final rows = await _db.query('cards',
          where: 'deck_id = ? AND suspended = 0 AND phase = 0',
          whereArgs: [i.deck.id],
          orderBy: 'position, id',
          limit: i.newToday);
      fresh.addAll(rows.map(Flash.fromRow));
    }
    if (fresh.isEmpty || due.isEmpty) return [...due, ...fresh];
    final out = <Flash>[];
    final gap = due.length / fresh.length;
    var taken = 0;
    for (var i = 0; i < fresh.length; i++) {
      final upTo = ((i + 1) * gap).round();
      while (taken < upTo && taken < due.length) {
        out.add(due[taken++]);
      }
      out.add(fresh[i]);
    }
    return out..addAll(due.skip(taken));
  }

  /// Cards made from a book, in book order.
  Future<List<Flash>> bookCards(String book) async => [
        for (final r in await _db.query('cards',
            where: 'instr(extra, ?) > 0', whereArgs: ['"book":"$book"'], orderBy: 'deck_id, position, id'))
          Flash.fromRow(r)
      ];

  Future<Flash?> card(int id) async {
    final r = await _db.query('cards', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : Flash.fromRow(r.first);
  }

  Future<Flash> saveCard(Flash c) async {
    if (c.id == 0) {
      final n = c.copyWith(position: await _nextPosition(_db, 'cards', c.deckId));
      final id = await _db.insert('cards', n.toRow());
      notifyListeners();
      return n.copyWith(id: id);
    }
    // Content only: study progress is never touched by an edit.
    await _db.update('cards', {...c.contentRow(), 'deck_id': c.deckId}, where: 'id = ?', whereArgs: [c.id]);
    notifyListeners();
    return c;
  }

  Future<void> _updateCards(Iterable<int> ids, Map<String, Object?> values) async {
    if (ids.isEmpty) return;
    await _db.update('cards', values, where: 'id IN (${ids.join(',')})');
    notifyListeners();
  }

  Future<void> setStarred(Iterable<int> ids, bool v) => _updateCards(ids, {'starred': v ? 1 : 0});
  Future<void> setSuspended(Iterable<int> ids, bool v) => _updateCards(ids, {'suspended': v ? 1 : 0});
  Future<void> moveCards(Iterable<int> ids, int deckId) => _updateCards(ids, {'deck_id': deckId});
  Future<void> resetProgress(Iterable<int> ids) => _updateCards(ids, const Memory().toRow());

  Future<void> addTag(Iterable<int> ids, String tag) async {
    await _db.transaction((t) async {
      for (final r in await t.query('cards', where: 'id IN (${ids.join(',')})')) {
        final c = Flash.fromRow(r);
        if (c.tags.contains(tag)) continue;
        await t.update('cards', {'tags': ',${[...c.tags, tag].join(',')},'}, where: 'id = ?', whereArgs: [c.id]);
      }
    });
    notifyListeners();
  }

  Future<void> deleteCards(Iterable<int> ids) async {
    if (ids.isEmpty) return;
    await _db.delete('cards', where: 'id IN (${ids.join(',')})');
    notifyListeners();
  }

  Future<List<String>> tags(int deckId) async {
    final rows = await _db.rawQuery("SELECT DISTINCT tags FROM cards WHERE deck_id = ? AND tags <> ''", [deckId]);
    return rows.expand((r) => (r['tags'] as String).split(',')).where((t) => t.isNotEmpty).toSet().toList()..sort();
  }

  // ---- reviews

  /// Saves an answer: new memory state and history row in one transaction.
  Future<int> record(Flash after, Review review) => _db.transaction((t) async {
        await t.update('cards', after.memory.toRow(), where: 'id = ?', whereArgs: [after.id]);
        return t.insert('reviews', review.toRow());
      });

  Future<void> undo(Flash before, int reviewId) => _db.transaction((t) async {
        await t.update('cards', before.memory.toRow(), where: 'id = ?', whereArgs: [before.id]);
        await t.delete('reviews', where: 'id = ?', whereArgs: [reviewId]);
      });

  /// Screens reload after a session instead of after every answer.
  void sessionEnded() => notifyListeners();

  Future<List<Review>> reviews({DateTime? since, int? deckId}) async {
    final rows = await _db.query('reviews',
        where: 'at >= ?${deckId == null ? '' : ' AND deck_id = $deckId'}',
        whereArgs: [since?.millisecondsSinceEpoch ?? 0],
        orderBy: 'at');
    return rows.map(Review.fromRow).toList();
  }

  /// Due dates of all active cards, for the forecast.
  Future<List<DateTime>> dueDates() async => [
        for (final r in await _db.query('cards', columns: ['due'], where: 'phase > 0 AND suspended = 0 AND due IS NOT NULL'))
          DateTime.fromMillisecondsSinceEpoch(r['due'] as int, isUtc: true)
      ];

  // ---- bulk

  /// Inserts decks and cards all-or-nothing. A subject with the same name is reused.
  Future<List<int>> insertBundles(List<DeckBundle> bundles, {String fallbackSubject = 'عام', int color = 0}) async {
    final ids = await _db.transaction((t) async {
      final out = <int>[];
      for (final b in bundles) {
        var subjectId = b.deck.subjectId;
        if (subjectId == 0) {
          final name = b.subject.isEmpty ? fallbackSubject : b.subject;
          final found = await t.query('subjects', where: 'name = ?', whereArgs: [name]);
          subjectId = found.isNotEmpty
              ? found.first['id'] as int
              : await t.insert(
                  'subjects', Subject(name: name, color: color, position: await _nextPosition(t, 'subjects')).toRow());
        }
        final deckId = await t.insert('decks',
            b.deck.copyWith(id: 0, subjectId: subjectId, position: await _nextPosition(t, 'decks')).toRow());
        await _insertCards(t, deckId, b.cards);
        out.add(deckId);
      }
      return out;
    });
    notifyListeners();
    return ids;
  }

  Future<void> insertCards(int deckId, List<Flash> cards) async {
    await _db.transaction((t) => _insertCards(t, deckId, cards));
    notifyListeners();
  }

  static Future<void> _insertCards(Transaction t, int deckId, List<Flash> cards) async {
    var pos = await _nextPosition(t, 'cards', deckId);
    final batch = t.batch();
    for (final c in cards) {
      batch.insert('cards', c.copyWith(id: 0, deckId: deckId, position: pos++).toRow());
    }
    await batch.commit(noResult: true);
  }

  /// Everything of the given decks (all when null), for export.
  Future<List<DeckBundle>> bundles([Set<int>? deckIds]) async {
    final names = {for (final s in await subjects()) s.id: s.name};
    return [
      for (final r in await _db.query('decks', orderBy: 'position, id'))
        if (deckIds == null || deckIds.contains(r['id']))
          DeckBundle(
            deck: Deck.fromRow(r),
            subject: names[r['subject_id']] ?? '',
            cards: await cards(CardFilter(deckIds: {r['id'] as int})),
          )
    ];
  }

  // ---- media

  File mediaFile(String name) => File(p.join(mediaDir.path, p.basename(name)));

  /// Copies bytes into the media folder; equal content is stored once.
  Future<String> addMedia(List<int> bytes, String extension) async {
    final ext = extension.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final name = '${sha1.convert(bytes)}.${ext.isEmpty ? 'bin' : ext}';
    final f = mediaFile(name);
    if (!await f.exists()) {
      final tmp = File('${f.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(f.path);
    }
    return name;
  }

  /// Removes files no card uses. Fresh files are kept: a card may still be in the editor.
  Future<int> cleanMedia(DateTime now) async {
    final used = <String>{};
    for (final r in await _db.query('cards', columns: ['front', 'front_images', 'back_images', 'front_audio', 'back_audio'])) {
      used.addAll(Flash.fromRow(r).media);
    }
    var removed = 0;
    await for (final f in mediaDir.list()) {
      if (f is! File || used.contains(p.basename(f.path))) continue;
      if (now.difference((await f.stat()).modified) < const Duration(days: 1)) continue;
      await f.delete();
      removed++;
    }
    return removed;
  }
}
