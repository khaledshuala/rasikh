import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../data/store.dart';
import '../io/ai.dart';
import '../io/package.dart';
import '../io/voice_pack.dart';
import '../l10n/tr.dart';
import '../ui/progress.dart' show percent, timeLeft;
import '../logic/scheduler.dart';
import 'books.dart';
import 'content.dart';
import 'exam_pack.dart';
import 'native.dart';
import 'reminders.dart';
import 'settings.dart';
import 'speech.dart';
import 'voice_download.dart';

/// Services shared by all screens.
class App {
  App({required this.store, required this.settings, required this.docs, required this.temp, required this.factory});
  static late App I;

  final Store store;
  final Settings settings;
  final Directory docs;
  final Directory temp;
  final DatabaseFactory factory;
  late final voicePack = VoicePack(Directory(p.join(docs.path, 'voice', 'supertonic-3')));
  late final voiceDownload = VoiceDownload(voicePack);
  late final speech = Speech(
      pack: voicePack, cache: Directory(p.join(temp.path, 'speech')), naturalVoice: () => settings.voice < 0 ? null : settings.voice,
      load: settings.voiceLoad, lastUsed: settings.readAloudAt, remember: (s) => settings.keepReading(s.load, s.lastUsed));
  final reminders = Reminders();
  late final books = Books(
      store: store, dir: Directory(p.join(docs.path, 'books')), pace: settings.bookPace, rememberPace: settings.keepBookPace);

  /// Opens the connection to an AI service; tests put their own here.
  AiClient Function(AiAccount) aiClient = AiClient.of;

  Planner get planner => Planner(retention: settings.retention);
  Directory get backupDir => Directory(p.join(docs.path, 'backups'));

  static Future<void> start() async {
    final docs = await getApplicationDocumentsDirectory();
    final temp = await getTemporaryDirectory();
    final store = await Store.open(
        databaseFactory, p.join(await getDatabasesPath(), 'rasikh.db'), Directory(p.join(docs.path, 'media')));
    I = App(store: store, settings: await Settings.load(), docs: docs, temp: temp, factory: databaseFactory);
    final speech = I.speech;
    speech.reading.addListener(() =>
        Native.reading(speech.reading.value, title: tr('راسخ يقرأ لك'), stop: tr('إيقاف القراءة')));
    var busy = false;
    Timer? clock;
    I.books.addListener(() {
      final on = I.books.job != null;
      if (on == busy) return;
      busy = on;
      Native.book(on, title: tr('راسخ يلخّص كتابك'), stop: tr('إيقاف التلخيص'));
      clock?.cancel();
      if (!on) return;
      clock = Timer.periodic(const Duration(seconds: 5), (_) {
        final p = I.books.progress;
        if (p != null) Native.bookProgress((p.value * 100).floor(), '${percent(p.value)} · ${timeLeft(p.left)}');
      });
    });
    await I.loadExam();
    await I.books.load();
    Tr.lang = Tr.resolve(I.settings.language);
  }

  /// Work that must not delay the first frame.
  Future<void> afterStart() async {
    try {
      await reminders.apply(settings);
      await refreshWidget();
      store.addListener(refreshWidget);
      await PackageCodec(store, exam: exam).autoBackup(backupDir, DateTime.now());
      await store.cleanMedia(DateTime.now());
      await speech.tidy();
    } catch (e) {
      debugPrint('afterStart: $e');
    }
  }

  Future<void> refreshWidget() async {
    final due = (await store.deckInfos(DateTime.now(), books: false)).fold(0, (s, d) => s + d.today);
    await Native.updateWidget(count: '$due', label: due == 0 ? tr('أنجزت مراجعة اليوم') : tr('بطاقات اليوم'));
  }

  // ---- ready-made content

  /// Description of the opened exam file, null on every phone where none was opened.
  ExamPack? exam;

  File get _examFile => File(p.join(docs.path, 'exam.json'));

  Future<void> loadExam() async {
    try {
      if (await _examFile.exists()) {
        exam = ExamPack.fromJson(jsonDecode(await _examFile.readAsString()) as Map<String, Object?>);
      }
    } catch (e) {
      debugPrint('exam: $e'); // The decks stay usable without the section.
    }
  }

  Future<void> saveExam(ExamPack pack) async {
    final tmp = File('${_examFile.path}.part');
    await tmp.writeAsString(jsonEncode(pack.toJson()), flush: true);
    await tmp.rename(_examFile.path);
    exam = pack;
    store.sessionEnded();
  }

  /// Adds the decks of an exam file. Decks that are already there keep their cards and progress.
  Future<void> installExam(ExamPack pack, List<DeckBundle> bundles) async {
    final have = {
      for (final d in await store.deckInfos(DateTime.now()))
        if (d.subject.name == pack.subject) d.deck.name
    };
    await store.insertBundles([for (final b in bundles) if (!have.contains(b.deck.name)) b], color: 3);
    await saveExam(pack);
  }

  Future<void> installSample(String file, String subject) async => store.insertBundles(
      parseContent(await rootBundle.loadString('assets/decks/$file.txt'), subject: subject), color: 1);
}
