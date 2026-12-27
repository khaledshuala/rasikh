import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../io/ai.dart';
import '../io/book_ai.dart';
import '../io/book_file.dart';
import '../logic/book_text.dart';

/// How far a chapter has been worked through.
class ChapterState {
  ChapterState({required this.next, this.done = false, this.left = 0, List<int>? skipped}) : skipped = skipped ?? [];

  /// First page that has not been read yet.
  int next;
  bool done;

  /// Cards left out because the text did not prove them.
  int left;

  /// Pages the AI could not work on.
  final List<int> skipped;

  Map<String, Object?> toJson() => {'next': next, 'done': done, 'left': left, 'skipped': skipped};
  factory ChapterState.fromJson(Map<String, Object?> j) => ChapterState(
      next: j['next'] as int, done: j['done'] as bool, left: j['left'] as int, skipped: (j['skipped'] as List).cast<int>().toList());
}

class Book {
  Book({required this.id, required this.title, required this.pages, required this.chapters, Map<int, ChapterState>? state})
      : state = state ?? {};
  final String id;
  final String title;
  final int pages;
  final List<Chapter> chapters;
  final Map<int, ChapterState> state;

  Map<String, Object?> toJson() => {
        'title': title,
        'pages': pages,
        'chapters': [for (final c in chapters) c.toJson()],
        'state': {for (final e in state.entries) '${e.key}': e.value.toJson()},
      };

  factory Book.fromJson(String id, Map<String, Object?> j) => Book(
        id: id,
        title: j['title'] as String,
        pages: j['pages'] as int,
        chapters: [for (final c in j['chapters'] as List) Chapter.fromJson(c as Map<String, Object?>)],
        state: {
          for (final e in (j['state'] as Map<String, Object?>).entries)
            int.parse(e.key): ChapterState.fromJson(e.value as Map<String, Object?>)
        },
      );
}

enum BookStep { reading, scanning, writing, checking }

typedef BookJob = ({String book, int chapter, BookStep step, int from, int to});

/// PDF books on the phone and the work of turning their chapters into cards.
/// Every finished part is saved at once, so the work goes on where it stopped.
class Books extends ChangeNotifier {
  Books({required this.store, required this.dir, this.open = PdfBook.open});
  final Store store;
  final Directory dir;
  final OpenBook open;

  /// Characters given to the AI at once.
  static const partSize = 42000;

  final list = <Book>[];
  BookJob? job;

  /// Why the work of [failedBook] stopped.
  AppError? error;
  String? failedBook;
  final _queue = <int>[];
  var _stop = false;
  AiTeam? _team;

  /// The AI is busy or the connection is gone; the work goes on by itself.
  var waitingForAi = false;

  int get waiting => _queue.length;

  File pdf(String id) => File(p.join(dir.path, '$id.pdf'));
  File _data(String id) => File(p.join(dir.path, '$id.json'));
  File _scan(String id) => File(p.join(dir.path, '$id.scan.json'));

  Future<void> load() async {
    if (!await dir.exists()) return;
    final found = <(DateTime, Book)>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json') || f.path.endsWith('.scan.json')) continue;
      final id = p.basenameWithoutExtension(f.path);
      try {
        if (!await pdf(id).exists()) continue;
        final b = Book.fromJson(id, jsonDecode(await f.readAsString()) as Map<String, Object?>);
        found.add(((await pdf(id).stat()).modified, b));
      } catch (e) {
        debugPrint('book $id: $e');
      }
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    list
      ..clear()
      ..addAll(found.map((x) => x.$2));
    notifyListeners();
  }

  Future<void> _write(File f, Object data) async {
    final tmp = File('${f.path}.part');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(f.path);
  }

  Future<void> _save(Book b) => _write(_data(b.id), b.toJson());

  /// Takes the file into the app, with [move] without a second copy, and finds its chapters. The same file is added once.
  Future<Result<Book>> add(File source, String title,
          {required String Function(int from, int to) partName, required String frontName, void Function(int page, int of)? onPage, bool move = false}) =>
      guard(ErrorCode.bookFile, 'تعذّر فتح ملف PDF.', () async {
        final id = (await sha1.bind(source.openRead()).first).toString().substring(0, 20);
        final known = list.where((b) => b.id == id).firstOrNull;
        if (known != null) return known;
        await dir.create(recursive: true);
        final file = move ? await _moved(source, pdf(id).path) : await source.copy(pdf(id).path);
        try {
          final doc = await open(file);
          try {
            final pages = <String>[];
            for (var i = 1; i <= doc.pageCount; i++) {
              pages.add(await doc.text(i));
              if (i % 20 == 0) onPage?.call(i, doc.pageCount);
            }
            if (pages.isEmpty) fail(ErrorCode.bookFile, 'تعذّر فتح ملف PDF.');
            final book = Book(
                id: id,
                title: title,
                pages: pages.length,
                chapters: chaptersOf(await doc.outline(), pages, partName: partName, frontName: frontName));
            await _save(book);
            list.insert(0, book);
            notifyListeners();
            return book;
          } finally {
            await doc.close();
          }
        } catch (_) {
          await file.delete();
          rethrow;
        }
      });

  static Future<File> _moved(File f, String to) async {
    try {
      return await f.rename(to);
    } on FileSystemException {
      return f.copy(to); // on another disk
    }
  }

  /// Removes the file, and with [cards] also everything made from it.
  Future<void> remove(Book b, {required bool cards}) async {
    if (job?.book == b.id) stop();
    if (cards) {
      final made = await decks(b.id);
      final infos = await store.deckInfos(DateTime.now(), books: true);
      final subjects = {for (final d in infos) if (made.containsValue(d.deck.id)) d.subject.id};
      for (final d in made.values) {
        await store.deleteDeck(d);
      }
      final used = {for (final d in await store.deckInfos(DateTime.now())) d.subject.id};
      for (final s in subjects.difference(used)) {
        await store.deleteSubject(s);
      }
    }
    list.remove(b);
    for (final f in [pdf(b.id), _data(b.id), _scan(b.id)]) {
      if (await f.exists()) await f.delete();
    }
    notifyListeners();
  }

  /// Deck of each chapter that has cards.
  Future<Map<int, int>> decks(String book) async {
    final votes = <int, Map<int, int>>{};
    for (final c in await store.bookCards(book)) {
      (votes[c.source!.chapter] ??= {}).update(c.deckId, (n) => n + 1, ifAbsent: () => 1);
    }
    return {
      for (final e in votes.entries) e.key: e.value.entries.reduce((a, b) => b.value > a.value ? b : a).key
    };
  }

  void stop() {
    _stop = true;
    _queue.clear();
    _team?.halt();
    notifyListeners();
  }

  /// Works through [chapters] one after another. Calls while it runs are added to the queue of the same book.
  Future<void> make(Book b, List<int> chapters, {required BookAi ai, required String language}) async {
    if (job != null) {
      if (job!.book == b.id) _queue.addAll(chapters.where((c) => c != job!.chapter && !_queue.contains(c)));
      notifyListeners();
      return;
    }
    _stop = false;
    error = null;
    failedBook = null;
    _team = ai.team
      ..patient = true
      ..onWait = (on) {
        waitingForAi = on;
        notifyListeners();
      };
    _queue
      ..clear()
      ..addAll(chapters);
    _report(b, _queue.first, BookStep.reading, 0, 0);
    BookFile? doc;
    final r = await guard(ErrorCode.network, 'انقطع الاتصال. تأكد من الإنترنت ثم أكمل من حيث توقفت.', () async {
      final d = doc = await open(pdf(b.id));
      while (_queue.isNotEmpty && !_stop) {
        try {
          await _chapter(b, d, _queue.removeAt(0), ai, language);
        } on Halted {
          return;
        }
      }
    });
    await doc?.close();
    _queue.clear();
    _team = null;
    waitingForAi = false;
    job = null;
    error = r.errorOrNull;
    if (error != null) {
      debugPrint('book: $error');
      failedBook = b.id;
    }
    notifyListeners();
  }

  void _report(Book b, int chapter, BookStep step, int from, int to) {
    job = (book: b.id, chapter: chapter, step: step, from: from, to: to);
    notifyListeners();
  }

  Future<void> _chapter(Book b, BookFile doc, int n, BookAi ai, String language) async {
    final c = b.chapters[n];
    var deck = (await decks(b.id))[n];
    var s = b.state[n];
    // Without its deck a chapter starts again from its first page.
    if (s == null || s.done || deck == null) s = b.state[n] = ChapterState(next: c.from);
    _report(b, n, BookStep.reading, c.from, c.to);
    final texts = {for (var i = s.next; i <= c.to; i++) i: await doc.text(i)};
    // Arabic text stored in the file has the right numbers but not always in the right place.
    final layer = {for (final e in texts.entries) if (isReadable(e.value) && isArabic(e.value)) e.key: e.value};
    await _readScans(b, doc, n, texts, ai);
    var size = partSize;
    while (s.next <= c.to) {
      if (_stop) return;
      final part = <int, String>{};
      var chars = 0, last = s.next;
      for (var i = s.next; i <= c.to; i++) {
        final t = texts[i]!;
        if (part.isNotEmpty && chars + t.length > size) break;
        if (isReadable(t)) part[i] = t;
        chars += t.length;
        last = i;
      }
      if (part.isNotEmpty) {
        try {
          _report(b, n, BookStep.writing, s.next, last);
          final drafts = await ai.write(part, chapter: c.title, language: language);
          if (_stop) return;
          final sure = proven(drafts, part, layer: layer);
          _report(b, n, BookStep.checking, s.next, last);
          final kept = await ai.confirm(sure, part);
          if (_stop) return;
          s.left += drafts.length - kept.length;
          deck = await _store(b, n, deck, kept);
        } on TooMuch catch (e) {
          debugPrint('book part ${s.next}-$last: ${e.reason}');
          if (part.length > 1) {
            size = chars ~/ 2;
            continue;
          }
          s.skipped.addAll(part.keys);
        }
      }
      s.next = last + 1;
      size = partSize;
      s.done = s.next > c.to;
      if (list.contains(b)) await _save(b);
    }
  }

  /// Arabic pages, and pages without readable text when they are a real part of the chapter,
  /// are read from their picture.
  Future<void> _readScans(Book b, BookFile doc, int n, Map<int, String> texts, BookAi ai) async {
    final f = _scan(b.id);
    final known = await f.exists() ? jsonDecode(await f.readAsString()) as Map<String, Object?> : <String, Object?>{};
    final empty = [for (final e in texts.entries) if (!isReadable(e.value)) e.key];
    final blank = [
      if (empty.length * 10 >= texts.length * 3) ...empty,
      for (final e in texts.entries) if (isReadable(e.value) && isArabic(e.value)) e.key,
    ]..sort();
    for (final i in blank) {
      if (known['$i'] case final String t) texts[i] = t;
    }
    final todo = blank.where((i) => !known.containsKey('$i')).toList();
    for (var a = 0; a < todo.length && !_stop; a += 6) {
      final some = todo.skip(a).take(6).toList();
      _report(b, n, BookStep.scanning, some.first, some.last);
      Map<int, String> read;
      try {
        read = await ai.transcribe({for (final i in some) i: await doc.jpeg(i)});
      } on TooMuch catch (e) {
        debugPrint('scan ${some.first}: ${e.reason}');
        read = {};
        for (final i in some) {
          try {
            read.addAll(await ai.transcribe({i: await doc.jpeg(i)}));
          } on TooMuch {
            b.state[n]!.skipped.add(i);
          }
        }
      }
      for (final i in some) {
        texts[i] = read[i] ?? '';
        if (read.containsKey(i)) known['$i'] = read[i];
      }
      await _write(f, known);
    }
  }

  static String _key(bool reading, String front) => '${reading ? '#' : ''}${Compact(front).text}';

  Future<int?> _store(Book b, int n, int? deck, List<Draft> drafts) async {
    // After an interruption the same part may have been stored already.
    final have = {if (deck != null) for (final c in await store.cards(CardFilter(deckIds: {deck}))) _key(c.type == CardType.reading, c.front)};
    final cards = [
      for (final d in drafts)
        if (have.add(_key(d.reading, d.front)))
          Flash(
            type: d.reading ? CardType.reading : CardType.basic,
            front: d.front,
            back: d.back,
            hint: d.hint,
            source: Source(
              book: b.id,
              title: b.title,
              chapter: n,
              passages: [for (final e in d.evidence) Passage(e.page, e.quote)],
              important: d.important,
              asked: d.asked,
            ),
          )
    ];
    if (cards.isEmpty) return deck;
    if (deck != null) {
      await store.insertCards(deck, cards);
      return deck;
    }
    final number = '${n + 1}'.padLeft(2, '0');
    final ids = await store.insertBundles([
      DeckBundle(subject: b.title, deck: Deck(subjectId: 0, name: '$number ${b.chapters[n].title}'), cards: cards)
    ], color: 2);
    // Chapters may be done in any order; the library lists them in the order of the book.
    final all = await decks(b.id);
    final inBook = [for (final k in all.keys.toList()..sort()) all[k]!];
    if (inBook.length > 1) {
      final others = [for (final d in await store.deckInfos(DateTime.now())) if (!inBook.contains(d.deck.id)) d.deck.id];
      await store.reorderDecks([...others, ...inBook]);
    }
    return ids.first;
  }
}
