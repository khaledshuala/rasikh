import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/app/speech.dart';
import 'package:rasikh/core/result.dart';
import 'package:rasikh/io/fast_cores.dart';
import 'package:rasikh/io/natural_voice.dart';
import 'package:rasikh/io/voice_pack.dart';
import 'package:rasikh/logic/reading_plan.dart';
import 'package:rasikh/logic/spoken.dart';
import 'package:rasikh/logic/tashkeel.dart';

/// Knows no vowels by itself, so that only the word list and the written marks show.
Tashkeel marks([List<int> Function(List<int>)? predict]) {
  final t = jsonDecode(File('assets/voice/tashkeel.json').readAsStringSync()) as Map<String, Object?>;
  return Tashkeel(
      letters: (t['letters']! as Map).cast<String, int>(),
      marks: (t['marks']! as Map).cast<String, int>(),
      words: File('assets/voice/words.txt').readAsStringSync(),
      predict: predict ?? (ids) => List.filled(ids.length, 0));
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('voice'));
  tearDown(() => dir.delete(recursive: true));

  group('voice tashkeel', () {
    test('known medical words get their vowels behind prefixes', () {
      final m = marks();
      expect(m.add('التخدير النخاعي'), 'التَّخْدِير النُّخَاعِي');
      expect(m.add('والقصور'), contains('لْقُصُور'));
      expect(m.add('بطين'), 'بُطَيْن');
      expect(m.add('الكلوية'), 'الْكُلْوِيَّة');
      expect(m.add('الاستقلابي'), 'الِاسْتِقْلَابِي');
    });

    test('written marks win, and other text is untouched', () {
      final t = jsonDecode(File('assets/voice/tashkeel.json').readAsStringSync()) as Map;
      final fatha = (t['marks'] as Map)['\u064E'] as int;
      final m = marks((ids) => List.filled(ids.length, fatha));
      expect(m.add('يُعطى دواء'), 'يُعَطَىَ دَوَاَءَ'.replaceAll(RegExp('\u064E\$'), ''));
      expect(m.add('Narkose 5'), 'Narkose 5');
    });

    test('definitions and nouns before a number are read as meant', () {
      expect(marks().add('يعرف المرض بأنه'), startsWith('يُعَرَّف '));
      final t = jsonDecode(File('assets/voice/tashkeel.json').readAsStringSync()) as Map;
      final tanwin = (t['marks'] as Map)['\u064D'] as int;
      final m = marks((ids) => [for (var i = 0; i < ids.length; i++) i == 2 ? tanwin : 0]);
      expect(m.add('سنة وَاحِد'), 'سنةِ وَاحِد');
      expect(m.add('سنة طويلة'), 'سنةٍ طويلة');
    });

    test('the short ending is dropped before a pause', () {
      final t = jsonDecode(File('assets/voice/tashkeel.json').readAsStringSync()) as Map;
      final kasra = (t['marks'] as Map)['\u0650'] as int;
      final m = marks((ids) => List.filled(ids.length, kasra));
      expect(m.add('بيت، بيت.'), 'بِيِت، بِيِت.');
      expect(m.add('فورًا.'), endsWith('ًا.'));
    });
  });

  test('voice sound files have a header, silence and no clipping', () {
    final w = wav(Float32List.fromList([0, .5, -2, 1.5]), 1000, 10);
    expect(ascii.decode(w.sublist(0, 4)), 'RIFF');
    expect(w.length, 44 + (4 + 10) * 2);
    final d = ByteData.sublistView(w);
    expect(d.getUint32(24, Endian.little), 1000);
    expect(d.getInt16(44 + 4, Endian.little), -32767);
    expect(d.getInt16(w.length - 2, Endian.little), 0);
  });

  test('voice silence around a sentence is cut, soft ends are kept', () {
    final s = Float32List(1000)
      ..[300] = .5
      ..[600] = .01;
    final t = trimmed(s, 1000);
    expect(t.length, 400);
    expect(t.contains(.5), isTrue);
    expect(trimmed(Float32List(5), 1000).length, 5);
  });

  group('voice pack', () {
    late List<int> archive;
    late HttpServer server;
    late List<String?> ranges;
    var cutAt = -1;

    setUp(() async {
      final tar = Archive();
      for (final e in VoicePack.files.entries) {
        // Real sizes would take minutes; the unpacking itself is what is tested here.
        tar.addFile(ArchiveFile.bytes('pack/${e.key}', List.filled(20, 65)));
      }
      tar.addFile(ArchiveFile.bytes('../evil.txt', [1]));
      archive = BZip2Encoder().encodeBytes(TarEncoder().encodeBytes(tar));
      ranges = [];
      cutAt = -1;
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        final range = r.headers.value('range');
        ranges.add(range);
        final from = range == null ? 0 : int.parse(range.split('=')[1].split('-')[0]);
        r.response.statusCode = range == null ? 200 : 206;
        r.response.contentLength = archive.length - from;
        if (cutAt > 0) {
          final s = await r.response.detachSocket();
          s.add(archive.sublist(from, cutAt));
          await s.flush();
          s.destroy();
          return;
        }
        r.response.add(archive.sublist(from));
        await r.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    VoicePack pack([String? hash]) => VoicePack(Directory('${dir.path}/v/s'),
        url: 'http://127.0.0.1:${server.port}/x', sha256Hex: hash ?? '${sha256.convert(archive)}', size: archive.length);

    test('unpacks only the known files', () async {
      final f = File('${dir.path}/a')..writeAsBytesSync(archive);
      expect(await unpack(f.path, '${dir.path}/out', '${sha256.convert(archive)}'), isTrue);
      expect(Directory('${dir.path}/out').listSync().length, VoicePack.files.length);
      expect(File('${dir.path}/evil.txt').existsSync(), isFalse);
      expect(await unpack(f.path, '${dir.path}/out2', 'x'), isFalse);
    });

    test('a broken download continues where it stopped', () async {
      cutAt = archive.length ~/ 2;
      final p = pack('wrong');
      final first = await p.install((_) {});
      expect(first.errorOrNull?.errorCode, ErrorCode.network);
      final have = File('${dir.path}/v/s.download').lengthSync();
      expect(have, greaterThan(0));
      cutAt = -1;
      final second = await p.install((_) {});
      expect(ranges.last, 'bytes=$have-');
      // The damaged file is thrown away, so the next try starts afresh.
      expect(second.errorOrNull?.message, contains('تالف'));
      expect(File('${dir.path}/v/s.download').existsSync(), isFalse);
      expect(p.installed, isFalse);
    });

    test('files of a wrong size are not taken for a voice', () async {
      final p = pack();
      // Like the screen, the listener holds something that cannot go to another thread.
      final port = ReceivePort();
      addTearDown(port.close);
      expect((await p.install((_) => port.hashCode)).errorOrNull?.errorCode, ErrorCode.storage);
      expect(p.installed, isFalse);
      expect(p.dir.existsSync(), isFalse);
    });
  });

  test('fast cores are all but the slowest kind', () {
    expect(fastCores([2000, 2000, 2400, 2400].map((k) => k * 1000).toList()), [2, 3]);
    expect(fastCores([1800, 1800, 2400, 2800].map((k) => k * 1000).toList()), [2, 3]);
    expect(fastCores([3530, 3530, 4320].map((k) => k * 1000).toList()), isEmpty);
    expect(fastCores([2000, 2000].map((k) => k * 1000).toList()), isEmpty);
    expect(fastCores([]), isEmpty);
    expect(FastCores.find().run(() => 7), 7);
  });

  test('the wait before reading covers every later sentence', () {
    final parts = [for (var i = 0; i < 4; i++) SpokenPart('x' * 40, 'de', Duration.zero)]; // 3 seconds each
    double wait(double load, [int made = 0]) => headStart(parts, (i) => i < made, load: load, speed: 1);
    expect(wait(.5), closeTo(3 * .5 * 1.15, .01));
    expect(wait(2), closeTo(12 * 2.3 - 9, .01));
    expect(wait(2, 4), 0);
    expect(wait(.5, 1), 0);
  });

  group('voice reading', () {
    late Speech speech;
    late List<String> log;
    setUp(() async {
      final pack = VoicePack(Directory('${dir.path}/pack'));
      await pack.dir.create();
      for (final e in VoicePack.files.entries) {
        final f = await File('${pack.dir.path}/${e.key}').open(mode: FileMode.write);
        await f.truncate(e.value);
        await f.close();
      }
      log = [];
      speech = Speech(pack: pack, cache: Directory('${dir.path}/cache'), naturalVoice: () => 5)
        ..make = ((part, voice) async {
          log.add('make ${part.text}');
          return part.text;
        })
        ..play = ((path, speed) async {
          log.add('play $path');
          await Future<void>.delayed(const Duration(milliseconds: 5));
        });
    });
    tearDown(() => speech.releaseVoice());

    test('prepares the next sentence while one plays, in order', () async {
      final all = [for (var i = 1; i <= 8; i++) 'Das ist ${'gut ' * i}so.'];
      expect(await speech.speak(all.join(' '), lang: 'de-DE'), isTrue);
      List<String> only(String what) => [for (final l in log) if (l.startsWith(what)) l.substring(what.length + 1)];
      expect(only('make'), all);
      expect(only('play'), all);
    });

    /// A phone that needs [ms] for every sentence of about 1.3 seconds, played a hundred times faster than real.
    void phoneThatNeeds(int ms, {double? load}) => speech
      ..load = load
      ..make = ((part, voice) async {
        await Future<void>.delayed(Duration(milliseconds: ms));
        log.add('make ${part.text}');
        return part.text;
      })
      ..play = ((path, speed) async {
        log.add('play $path');
        await Future<void>.delayed(const Duration(milliseconds: 40));
      })
      ..phone = ((text, lang, rate) async => log.add('phone $text'));

    test('makes at most twelve sentences ahead', () async {
      final all = [for (var i = 1; i <= 30; i++) 'Satz $i ist gut.'];
      await speech.speak(all.join(' '), lang: 'de-DE');
      expect(log.take(log.indexWhere((l) => l.startsWith('play'))).length, lessThanOrEqualTo(13));
    });

    test('a phone known to be too slow reads with its own voice from the start, and the sound is kept', () async {
      phoneThatNeeds(5, load: 9);
      final text = [for (var i = 1; i <= 6; i++) 'Das ist der Satz Nummer $i.'].join(' ');
      expect(await speech.speak(text, lang: 'de'), isTrue);
      expect(log.where((l) => !l.startsWith('make')), ['phone $text']);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(log.where((l) => l.startsWith('make')).length, 6);
    });

    test('collects sentences first when the phone is a little too slow', () async {
      phoneThatNeeds(30, load: 1.2);
      await speech.speak('Das ist der erste Satz. Das ist der zweite Satz. Das ist der dritte Satz.', lang: 'de');
      expect(log.first, startsWith('make'));
      expect(log.where((l) => l.startsWith('phone')), isEmpty);
      expect(log.where((l) => l.startsWith('play')).length, 3);
    });

    test('a sentence that is late is read by the phone after a short pause, and so is the rest', () async {
      speech
        ..gap = const Duration(milliseconds: 30)
        ..make = ((part, voice) => part.text.startsWith('Zwei') ? Completer<String>().future : Future.value(part.text))
        ..phone = (text, lang, rate) async => log.add('phone $text');
      final waits = <bool>[];
      speech.waiting.addListener(() => waits.add(speech.waiting.value));
      speech.longestStart = const Duration(milliseconds: 300);
      speech.load = .1;
      expect(await speech.speak('Eins ist gut. Zwei ist besser. Drei ist genug.', lang: 'de'), isTrue);
      expect(log, ['play Eins ist gut.', 'phone Zwei ist besser.', 'phone Drei ist genug.']);
      expect(waits.first, isTrue);
      expect(speech.waiting.value, isFalse);
    });

    test('makes the sound of the text on the screen before it is asked for, only for people who listen', () async {
      speech.prepare('Eins ist gut. Zwei ist besser.', lang: 'de');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(log, isEmpty);
      speech.lastUsed = DateTime.now();
      speech
        ..prepare('Nur kurz gesehen.', lang: 'de')
        ..prepare('Eins ist gut. Zwei ist besser.', lang: 'de');
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(log, ['make Eins ist gut.', 'make Zwei ist besser.']);
      speech.prepare('Drei.', lang: 'de');
      await speech.stop();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(log.length, 2);
    });

    test('makes the next page while this one is read', () async {
      await speech.speak('Eins ist gut.', lang: 'de', next: 'Zwei ist besser.');
      expect(log, contains('make Zwei ist besser.'));
      expect(log, isNot(contains('play Zwei ist besser.')));
    });

    test('a sentence that fails is tried again, then read by the phone, and the reading goes on', () async {
      final make = speech.make;
      var once = true;
      speech
        ..make = ((part, voice) async {
          if (part.text.startsWith('Zwei') && once) {
            once = false;
            throw StateError('no sound');
          }
          if (part.text.startsWith('Drei')) throw StateError('no sound');
          return make(part, voice);
        })
        ..phone = (text, lang, rate) async => log.add('phone $text');
      expect(await speech.speak('Eins ist gut. Zwei ist besser. Drei ist genug. Vier ist viel.', lang: 'de'), isTrue);
      expect(log.where((l) => !l.startsWith('make')),
          ['play Eins ist gut.', 'play Zwei ist besser.', 'phone Drei ist genug.', 'play Vier ist viel.']);
    });

    test('a player that breaks once does not end the reading', () async {
      var broken = true;
      speech.play = (path, speed) async {
        if (broken && path.startsWith('Zwei')) {
          broken = false;
          throw StateError('player');
        }
        log.add('play $path');
      };
      expect(await speech.speak('Eins ist gut. Zwei ist besser. Drei ist genug.', lang: 'de'), isTrue);
      expect(log.where((l) => l.startsWith('play')), ['play Eins ist gut.', 'play Zwei ist besser.', 'play Drei ist genug.']);
      expect(speech.reading.value, isFalse);
    });

    test('stops at once and a new text replaces the old one', () async {
      final started = Completer<void>(), hold = Completer<void>();
      speech.play = (path, speed) async {
        log.add('play $path');
        if (!started.isCompleted) {
          started.complete();
          await hold.future;
        }
      };
      final old = speech.speak('Alt eins. Alt zwei. Alt drei.', lang: 'de');
      await started.future;
      final fresh = speech.speak('Neu.', lang: 'de');
      hold.complete();
      await Future.wait([old, fresh]);
      expect(log.where((l) => l.startsWith('play')), ['play Alt eins.', 'play Neu.']);
    });

    test('the voice of the phone reads when the first sentence takes too long', () async {
      speech
        ..patience = const Duration(milliseconds: 20)
        ..make = ((part, voice) => Completer<String>().future)
        ..phone = (text, lang, rate) async => log.add('phone $text');
      await speech.speak('Eins ist gut.', lang: 'de');
      expect(log, ['phone Eins ist gut.']);
    });

    test('old sound files make room for new ones', () async {
      await speech.cache.create();
      for (var i = 0; i < 4; i++) {
        final f = File('${speech.cache.path}/$i.wav')..writeAsBytesSync(List.filled(100, 0));
        await f.setLastModified(DateTime(2026, 1, 1 + i));
      }
      await speech.tidy(limit: 250);
      expect(speech.cache.listSync().map((f) => f.path.split('/').last).toSet(), {'3.wav', '2.wav'});
    });
  });

  // The real voice: RASIKH_VOICE names the folder of the unpacked files, RASIKH_OUT where to put the sound.
  final real = Platform.environment['RASIKH_VOICE'];
  test('voice speaks the medical samples', () async {
    final out = Directory(Platform.environment['RASIKH_OUT'] ?? dir.path);
    final v = await NaturalVoice.start(real!, const TashkeelFiles('assets/voice'));
    final lines = File('test/voice_samples.txt').readAsLinesSync().where((l) => l.isNotEmpty);
    for (final (i, line) in lines.indexed) {
      final lang = line.split('|').first;
      for (final (j, part) in spokenParts(line.substring(lang.length + 1), lang: lang).indexed) {
        final path = await v.speak(part.text, part.lang,
            voice: i.isEven ? 0 : 5, pause: part.pause, out: '${out.path}/${i.toString().padLeft(2, '0')}_${j}_${part.lang}.wav');
        expect(await File(path).length(), greaterThan(20000), reason: part.text);
        await File('$path.txt').writeAsString(part.text);
      }
    }
    v.close();
  }, skip: real == null ? 'needs the voice files' : false, timeout: const Timeout(Duration(minutes: 5)));

  final file = Platform.environment['RASIKH_ARCHIVE'];
  test('voice archive installs as published', () async {
    final p = VoicePack(Directory('${dir.path}/v/s'));
    await p.dir.parent.create(recursive: true);
    await File(file!).copy('${p.dir.path}.download');
    final r = await p.install((_) {});
    expect(r.errorOrNull, isNull);
    expect(p.installed, isTrue);
    expect(p.dir.parent.listSync().length, 1, reason: 'nothing temporary is left');
  }, skip: file == null ? 'needs the archive' : false, timeout: const Timeout(Duration(minutes: 5)));
}
