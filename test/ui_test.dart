import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rasikh/app/app.dart';
import 'package:rasikh/io/ai.dart';
import 'package:rasikh/ui/ai_screen.dart';
import 'package:rasikh/app/content.dart';
import 'package:rasikh/app/exam_pack.dart';
import 'package:rasikh/app/settings.dart';
import 'package:rasikh/data/models.dart';
import 'package:rasikh/data/store.dart';
import 'package:rasikh/io/package.dart';
import 'package:rasikh/l10n/tr.dart';
import 'package:rasikh/main.dart';
import 'package:rasikh/ui/book_screens.dart';
import 'package:rasikh/ui/book_text_screen.dart';
import 'package:rasikh/ui/home_screen.dart';
import 'package:rasikh/ui/import_screen.dart';
import 'package:rasikh/ui/library_tab.dart';
import 'package:rasikh/io/voice_pack.dart';
import 'package:rasikh/ui/reader_screen.dart';
import 'package:rasikh/ui/source_view.dart';
import 'package:rasikh/ui/voice_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'book_test.dart' show FakeAi, card;

class BadKey extends FakeAi {
  @override
  Future<List<String>> choices() async => wrongKey();
}


/// A small exam file: two topics and one with cases.
List<int> examFile() {
  Map<String, Object?> deck(String name, List<Flash> cards) => {
        'subject': 'Muster',
        'deck': Deck(subjectId: 0, name: name, frontLang: 'de-DE', backLang: 'de-DE', newPerDay: 2).toRow()
          ..removeWhere((k, _) => {'id', 'subject_id', 'position'}.contains(k)),
        'cards': [for (final c in cards) c.contentRow()],
      };
  Flash page(int i) => Flash(type: CardType.reading, front: 'Seite $i', back: 'Text $i');
  Flash ask(int i, [String tag = '']) => Flash(front: 'Frage $i?', back: 'Antwort $i', tags: [if (tag.isNotEmpty) tag]);
  final data = {
    'format': 1,
    'exam': {
      'subject': 'Muster',
      'title': {'en': 'Musterprüfung'},
      'facts': {'en': '• mündlich'},
      'periods': [{'start': '2099-01-02', 'end': '2099-01-03', 'deadline': '2098-12-01'}],
    },
    'decks': [
      deck('01 Thema', [page(1), page(2), ask(1), ask(2)]),
      deck('02 Thema', [page(3), ask(3), ask(4)]),
      deck('03 Fälle', [ask(5, caseTag), ask(6, caseTag)]),
    ],
  };
  return ZipEncoder().encode(Archive()..addFile(ArchiveFile.string('data.json', jsonEncode(data))));
}

void main() {
  sqfliteFfiInit();
  late Directory dir;

  /// Lets real database work finish, then rebuilds.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await t.pump(const Duration(milliseconds: 120));
    }
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    // Lists only build what is near the visible part.
    for (final dy in [500.0, 500.0, 500.0, 500.0, -400.0, -400.0, -400.0, -400.0, -400.0, -400.0]) {
      if (f.evaluate().isNotEmpty) break;
      await t.drag(find.byType(Scrollable).last, Offset(0, dy), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.ensureVisible(f.first);
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(f.first);
    await settle(t);
  }

  Future<void> back(WidgetTester t) => tap(t, find.byType(BackButton));

  Future<void> start(WidgetTester t, String lang, {double text = 1}) async {
    t.view.physicalSize = const Size(360 * 3, 740 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    for (final c in ['flutter_tts', 'plugin.csdcorp.com/speech_to_text', 'xyz.luan/audioplayers', 'xyz.luan/audioplayers.global', 'com.llfbandit.record/messages']) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (m) async => m.method.startsWith('is') || m.method == 'hasPermission' ? false : null);
    }
    // Cached assets belong to the finished test before this one.
    rootBundle.clear();
    t.binding.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) async =>
        channel.startsWith('xyz.luan/audioplayers') ? const StandardMethodCodec().encodeSuccessEnvelope(null) : await handler?.call(message);
    SharedPreferences.setMockInitialValues({'language': lang, 'textScale': text});
    await t.runAsync(() async {
      for (final f in ['Regular', 'Medium', 'Bold']) {
        await (FontLoader('Plex')..addFont(Future.value(ByteData.sublistView(File('assets/fonts/IBMPlexSansArabic-$f.ttf').readAsBytesSync())))).load();
      }
      dir = await Directory.systemTemp.createTemp('rasikh_ui');
      App.I = App(
        store: await Store.open(databaseFactoryFfi, '${dir.path}/a.db', Directory('${dir.path}/media')),
        settings: await Settings.load(),
        docs: dir,
        temp: dir,
        factory: databaseFactoryFfi,
      );
    });
    Tr.lang = lang;
    await t.pumpWidget(const RasikhApp());
    await settle(t);
  }

  Future<void> stop(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      await App.I.store.close();
      await dir.delete(recursive: true);
    });
  }

  Future<void> open(WidgetTester t, List<int> bytes) async {
    unawaited(openImport(t.element(find.byType(HomeScreen)), 'x.rasikh.bin', bytes));
    await settle(t);
  }

  for (final (lang, scale) in [('ar', 1.0), ('de', 1.3), ('en', 1.0)]) {
    testWidgets('exam flow in $lang: open file, read, study, simulate', (t) async {
      await start(t, lang, text: scale);
      // Nobody sees an exam before a file with one was opened.
      expect(find.byType(ExamCard), findsNothing);
      await open(t, examFile());
      expect(find.text('Musterprüfung'), findsWidgets);
      await tap(t, find.text(tr('حدد موعد الامتحان')));
      await tap(t, find.text(tr('موعد آخر')));
      Navigator.of(t.element(find.byType(DatePickerDialog))).pop(DateTime.now().add(const Duration(days: 100)));
      await settle(t);
      expect(find.text(tr('بقي {n} يوماً', {'n': 100})), findsOneWidget);

      // Read the first page of the first topic and rate it.
      await tap(t, find.byType(DeckTile));
      await tap(t, find.text(tr('اقرأ')));
      expect(find.text(tr('كم فهمت من هذه الصفحة؟')), findsOneWidget);
      await tap(t, find.text('4'));
      final reviews = await t.runAsync(() => App.I.store.reviews());
      expect(reviews!.single.confidence, 4);
      await back(t);
      await back(t);

      // Study with undo.
      await tap(t, find.byType(FilledButton));
      expect(find.byIcon(Icons.undo), findsOneWidget);
      if (find.text(tr('أظهر الجواب')).evaluate().isNotEmpty) await tap(t, find.text(tr('أظهر الجواب')));
      await tap(t, find.text('1'));
      expect((await t.runAsync(() => App.I.store.reviews()))!.length, 2);
      await tap(t, find.byIcon(Icons.undo));
      expect((await t.runAsync(() => App.I.store.reviews()))!.length, 1);
      await back(t);

      // Oral simulation: answer one, then end it.
      await tap(t, find.text(tr('محاكاة الامتحان الشفوي')));
      await tap(t, find.text(tr('ابدأ الامتحان')));
      await tap(t, find.text(tr('أنهيت إجابتي')));
      expect(find.text(tr('الجواب المرجعي')), findsOneWidget);
      await tap(t, find.text('5'));
      await tap(t, find.byIcon(Icons.close));
      await tap(t, find.text(tr('إنهاء')));
      expect(find.text('100%'), findsWidgets);
      await tap(t, find.text(tr('تم')));
      await back(t);
      expect(find.byType(ExamCard), findsOneWidget);
      await t.runAsync(() async {
        final before = (await App.I.store.reviews()).length, store = App.I.store;
        final r = await PackageCodec(store).read(examFile());
        await App.I.installExam((await PackageCodec.readExam(examFile())).valueOrNull!, r.valueOrNull!);
        expect((await store.deckInfos(DateTime.now())).length, 3, reason: 'opening the file again adds nothing');
        expect((await store.reviews()).length, before);
        Future<ExamPack?> inside({required bool progress}) async => (await PackageCodec.readExam(
                (await PackageCodec(store, exam: App.I.exam).export(progress: progress)).valueOrNull!))
            .valueOrNull;
        expect((await inside(progress: true))?.subject, 'Muster');
        expect(await inside(progress: false), isNull, reason: 'a shared deck never carries the exam');
        App.I.exam = null;
        await App.I.loadExam();
        expect(App.I.exam?.subject, 'Muster', reason: 'kept after a restart');
      });
      for (final tab in ['المكتبة', 'التقدم', 'الإعدادات']) {
        await tap(t, find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(tab))));
      }
      await stop(t);
    });
  }

  for (final (lang, scale) in [('ar', 1.0), ('de', 1.3)]) {
    testWidgets('book flow in $lang: add a PDF, summarise, read, open the source', (t) async {
      await start(t, lang, text: scale);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
      final secrets = <String, String>{'gemini': 'k'};
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (m) async => m.method == 'read' ? secrets[(m.arguments as Map)['key']] : null);
      Finder tab(String s) => find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(s)));
      await tap(t, tab('الكتب'));
      expect(find.text(tr('أضف كتاب PDF')), findsWidgets);
      unawaited(openBookFile(t.element(find.byType(HomeScreen)), File('test/fixtures/book_de.pdf'), 'Knotenkunde'));
      for (var i = 0; i < 6 && find.byType(BookScreen).evaluate().isEmpty; i++) {
        await settle(t);
      }
      expect(find.byType(BookScreen), findsOneWidget);
      // The whole text, to use it elsewhere.
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (m) async {
        if (m.method == 'Clipboard.setData') copied = (m.arguments as Map)['text'] as String;
        return null;
      });
      await tap(t, find.byTooltip(tr('نص الكتاب للنسخ')));
      expect(find.byType(BookTextScreen), findsOneWidget);
      await tap(t, find.text(tr('نسخ النص كله')));
      expect(copied, contains('Das freie Ende soll 8–10 cm lang sein'));
      await back(t);
      final fake = FakeAi()
        ..write = (_) => [
              for (var i = 0; i < 3; i++)
                card('reading', 'Palstek $i', 'Der **Palstek** ist ein Knoten mit fester Schlaufe.', 2, 'Der Palstek ist ein Knoten, der eine feste', important: true),
              card('question', 'Wie lang soll das freie Ende sein?', '8–10 cm', 2, 'Das freie Ende soll 8–10 cm lang sein', asked: true),
            ];
      App.I.aiClient = (_) => fake;
      await tap(t, find.byTooltip(tr('لخّص هذا الفصل')).at(1));
      await tap(t, find.text(tr('موافق، ابدأ')));
      await settle(t);
      expect(App.I.books.error, isNull);
      expect(App.I.books.job, isNull);
      await tap(t, find.text(tr('المواضيع المهمة ({n})', {'n': 3})));
      expect(find.byType(SourceChip), findsOneWidget);
      await tap(t, find.byType(ActionChip));
      expect(find.text(tr('المس الاقتباس لتفتح صفحته في الكتاب.')), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      await back(t);
      await tap(t, find.text(tr('الأسئلة الشائعة ({n})', {'n': 1})));
      expect(find.byType(SourceChip), findsNothing, reason: 'the source would give the answer away');
      await tap(t, find.text(tr('أظهر الجواب')));
      expect(find.byType(SourceChip), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      await t.binding.handlePopRoute();
      await settle(t);
      // Neither in the library nor in today's plan.
      await tap(t, tab('المكتبة'));
      expect(find.byType(DeckTile), findsNothing);
      await tap(t, tab('اليوم'));
      expect(find.byType(DeckTile), findsNothing);
      await tap(t, tab('الكتب'));
      expect(find.byType(BookCard), findsOneWidget);
      await stop(t);
    });
  }

  for (final (lang, scale) in [('ar', 1.0), ('de', 1.3)]) {
    testWidgets('choose the AI in $lang: own keys, two services together', (t) async {
      await start(t, lang, text: scale);
      final secrets = <String, String>{};
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (m) async {
        final a = m.arguments as Map;
        if (m.method == 'write') secrets[a['key'] as String] = a['value'] as String;
        if (m.method == 'delete') secrets.remove(a['key']);
        return m.method == 'read' ? secrets[a['key']] : null;
      });
      App.I.aiClient = (a) => a.key == 'bad' ? BadKey() : FakeAi();
      await tap(t, find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('الإعدادات'))));
      await t.scrollUntilVisible(find.byType(AiTile), 200, scrollable: find.byType(Scrollable).first);
      await tap(t, find.byType(AiTile));
      Future<void> add(AiService s, String key) async {
        await t.scrollUntilVisible(find.text(aiName(s)), 100, scrollable: find.byType(Scrollable).last);
        await tap(t, find.text(aiName(s)).first);
        await t.enterText(find.widgetWithText(TextField, tr('الصق المفتاح هنا')), key);
        await tap(t, find.text(tr('تحقق واحفظ')));
      }

      await add(AiService.claude, 'bad');
      expect(secrets, isEmpty, reason: 'a key that does not work is not saved');
      await back(t);
      await add(AiService.gemini, 'g');
      await tap(t, find.text(tr('تلقائي: الأنسب للبطاقات')));
      await tap(t, find.textContaining('gemini-8-flash-lite'));
      expect(App.I.settings.aiModel(AiService.gemini), 'gemini-8-flash-lite');
      await back(t);
      await add(AiService.claude, 'c');
      await back(t);
      expect(secrets, {'gemini': 'g', 'claude': 'c'});
      expect((await App.I.settings.aiTeam()).map((a) => a.service), [AiService.gemini]);
      final checker = find.text(tr('الخدمة نفسها بنموذج آخر'));
      await t.scrollUntilVisible(checker, 100, scrollable: find.byType(Scrollable).last);
      await tap(t, checker);
      await tap(t, find.text('Claude').last);
      expect((await App.I.settings.aiTeam()).map((a) => a.service), [AiService.gemini, AiService.claude]);
      // The service that writes can be changed, and a deleted key leaves no trace.
      App.I.settings.aiWriter = AiService.claude;
      App.I.settings.aiChecker = AiService.gemini;
      expect((await App.I.settings.aiTeam()).map((a) => a.service), [AiService.claude, AiService.gemini]);
      await App.I.settings.setAiKey(AiService.claude, '');
      expect((await App.I.settings.aiTeam()).map((a) => a.service), [AiService.gemini]);
      await stop(t);
    });

    testWidgets('natural voice in $lang: get it, listen, choose, delete', (t) async {
      await start(t, lang, text: scale);
      final said = <String>[];
      App.I.speech.make = (part, voice) async => '$voice ${part.lang}';
      App.I.speech.play = (path, speed) async => said.add(path);
      await tap(t, find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('الإعدادات'))));
      await t.scrollUntilVisible(find.byType(VoiceTile), 200, scrollable: find.byType(Scrollable).first);
      await tap(t, find.byType(VoiceTile));
      expect(find.textContaining('128'), findsOneWidget);
      // The files as they are after a download.
      await t.runAsync(() async {
        await App.I.voicePack.dir.create(recursive: true);
        for (final e in VoicePack.files.entries) {
          final f = await File('${App.I.voicePack.dir.path}/${e.key}').open(mode: FileMode.write);
          await f.truncate(e.value);
          await f.close();
        }
        await App.I.voiceDownload.start();
      });
      await settle(t);
      expect(App.I.voiceDownload.error, isNull);
      await tap(t, find.byTooltip(tr('استمع')).at(1));
      expect(said, ['5 ar', '5 de', '5 en']);
      await tap(t, find.text(tr('صوت رجالي {n}', {'n': '1'})));
      expect(App.I.settings.voice, 5);
      await tap(t, find.byTooltip(tr('حذف الأصوات الطبيعية')));
      await tap(t, find.text(tr('حذف')));
      expect(App.I.voicePack.installed, isFalse);
      await stop(t);
      App.I.speech.releaseVoice();
    });
  }

  testWidgets('reading aloud goes on to the last page and can be stopped', (t) async {
    await start(t, 'de');
    final heard = <String>[];
    Completer<void>? hold;
    App.I.speech.phone = (text, lang, rate) async {
      heard.add(text);
      await (hold?.future ?? Future<void>.delayed(const Duration(milliseconds: 300)));
    };
    final deck = Deck(id: 1, subjectId: 1, name: 'Lesen');
    final pages = [for (var i = 1; i < 4; i++) Flash(id: i, deckId: 1, type: CardType.reading, front: 'S$i')];
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(deck: deck, pages: pages))));
    await settle(t);
    App.I.settings.voiceOffered = true;
    await tap(t, find.byTooltip(tr('قراءة بصوت')));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(heard.length, 3);
    expect(find.text('3/3'), findsOneWidget);
    hold = Completer<void>();
    await t.tap(find.byTooltip(tr('قراءة بصوت')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byTooltip(tr('إيقاف القراءة')));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byTooltip(tr('قراءة بصوت')), findsOneWidget);
    hold.complete();
    await stop(t);
  });

  testWidgets('create a deck, add cards, search, practise', (t) async {
    await start(t, 'ar');
    await tap(t, find.text('أنشئ مجموعتك الأولى'));
    await t.enterText(find.byType(TextField).last, 'تجربة');
    await tap(t, find.text('حفظ'));
    await tap(t, find.byType(FloatingActionButton));
    for (var i = 0; i < 3; i++) {
      await t.enterText(find.widgetWithText(TextField, 'السؤال'), 'سؤال $i');
      await t.enterText(find.widgetWithText(TextField, 'الجواب'), 'جواب $i');
      await tap(t, find.text('حفظ وإضافة أخرى'));
    }
    // Cloze with two numbered blanks makes two cards.
    await tap(t, find.text('فراغات'));
    await t.enterText(find.widgetWithText(TextField, 'النص'), '{{c1::القلب}} يضخ {{c2::الدم}}');
    await tap(t, find.text('حفظ'));
    final cards = (await t.runAsync(() => App.I.store.cards(const CardFilter())))!;
    expect(cards.length, 5);
    expect(cards.where((c) => c.type == CardType.cloze).map((c) => c.clozeIndex), [1, 2]);

    await t.enterText(find.byType(TextField).first, 'سؤال 1');
    await settle(t);
    expect(find.text('سؤال 2'), findsNothing);
    await t.enterText(find.byType(TextField).first, '');
    await settle(t);

    await tap(t, find.text('اختبار اختيارات'));
    expect(find.text('1 / 3'), findsOneWidget);
    await back(t);
    await tap(t, find.text('كتابة ونطق'));
    await t.enterText(find.byType(TextField), 'خطأ تماماً');
    await tap(t, find.text('تحقق'));
    expect(find.text('غير مطابق'), findsOneWidget);
    await tap(t, find.text('التالي'));
    await back(t);
    await tap(t, find.text('تصفح'));
    await tap(t, find.byIcon(Icons.shuffle));
    await tap(t, find.byIcon(Icons.vertical_split_outlined));
    await back(t);
    await stop(t);
  });
}
