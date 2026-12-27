import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:path/path.dart' as p;
import 'package:speech_to_text/speech_to_text.dart';

import '../io/natural_voice.dart';
import '../io/voice_pack.dart';
import '../logic/reading_plan.dart';
import '../logic/spoken.dart';
import '../ui/markup.dart';

/// Makes the sound files of the natural voice; tests put their own here.
typedef VoiceMaker = Future<String> Function(SpokenPart part, int voice);

/// Reads aloud, with the natural voice when it is installed and otherwise with the phone's, and listens.
class Speech {
  Speech({required this.pack, required this.cache, required this.naturalVoice, this.load, this.lastUsed, this.remember});

  final VoicePack pack;
  final Directory cache;

  /// The voice the user chose, or null for the voice of the phone.
  final int? Function() naturalVoice;

  /// Seconds this phone needs to make one second of natural speech, as last measured.
  double? load;

  /// When something was last read aloud. Only then is speech made before anybody asks for it.
  DateTime? lastUsed;

  /// Keeps [load] and [lastUsed] for the next start of the app.
  final void Function(Speech)? remember;

  late final _tts = FlutterTts();
  late final _stt = SpeechToText();
  var _ready = false;

  // ---- the natural voice

  AudioPlayer? _player;
  NaturalVoice? _voice;
  Timer? _rest;
  Completer<void>? _halt;
  var _run = 0;

  late VoiceMaker make = _make;

  /// How long the first sentence may take.
  Duration patience = const Duration(seconds: 25);

  /// How long the reading may pause for a sentence that is not ready before the phone reads on.
  Duration gap = const Duration(milliseconds: 2500);

  /// How long to collect sentences before the first one. When that is not enough, the phone reads this text.
  Duration longestStart = const Duration(seconds: 6);

  /// Plays a file to its end or until [stop].
  late Future<void> Function(String path, double speed) play = _play;

  /// Reads with the voice of the phone.
  late Future<void> Function(String text, String lang, double rate) phone = _speakByPhone;

  bool get _natural => naturalVoice() != null && pack.installed;

  /// True while a text is being read.
  final reading = ValueNotifier(false);

  /// True while the reading waits for the voice.
  final waiting = ValueNotifier(false);

  /// Reads [text] and returns true when it was read to its end, false when [stop] or another text cut it short.
  /// The sound of [next], the text that will follow, is made meanwhile.
  Future<bool> speak(String text, {String lang = '', double rate = 0.5, int? voice, String next = ''}) async {
    final run = ++_run;
    _preparing?.cancel();
    reading.value = true;
    lastUsed = DateTime.now();
    remember?.call(this);
    try {
      await _silence();
      if (run != _run) return false;
      if (_natural || voice != null) {
        final parts = spokenParts(text, lang: lang);
        if (parts.every((x) => VoicePack.languages.contains(x.lang))) {
          final done = await _speakNaturally(parts, voice ?? naturalVoice()!, rate, run,
              next: spokenParts(next, lang: lang), sample: voice != null);
          if (run != _run) return false;
          if (done) return true;
        }
      }
      await phone(text, lang, rate);
      return run == _run;
    } finally {
      if (run == _run) {
        reading.value = false;
        waiting.value = false;
      }
    }
  }

  /// How many sentences are made ahead of the one being read.
  static const _ahead = 12;

  /// Reads [parts] without gaps: it starts when enough is ready, and a phone that cannot keep up reads with its own voice.
  /// False when nothing was read, so that the phone can read it all. A [sample] is always read with the natural voice.
  Future<bool> _speakNaturally(List<SpokenPart> parts, int voice, double rate, int run,
      {List<SpokenPart> next = const [], bool sample = false}) async {
    final made = [for (final _ in parts) Completer<String>()..future.ignore()];
    final ready = List.filled(parts.length, false);
    var at = 0;
    var moved = Completer<void>(), news = Completer<void>();
    void tell(Completer<void> c) => c.isCompleted ? null : c.complete();
    Future<void> makeAll() async {
      for (final (i, part) in parts.indexed) {
        while (run == _run && i > at + _ahead) {
          await moved.future;
        }
        if (run != _run) return;
        try {
          made[i].complete(await _produce(part, voice).catchError((Object _) => _produce(part, voice)));
        } catch (e) {
          made[i].completeError(e);
        }
        ready[i] = true;
        tell(news);
      }
      for (final part in next.take(_ahead)) {
        if (run != _run) return;
        await _produce(part, voice).catchError((Object _) => '');
      }
    }

    double lack() => headStart(parts, (i) => ready[i] || _file(parts[i], voice).existsSync(), load: load ?? .5, speed: .5 + rate);
    unawaited(makeAll());
    waiting.value = true;
    try {
      final watch = Stopwatch()..start();
      while (parts.isNotEmpty && (!ready[0] || lack() > .3)) {
        // The voice itself needs a moment to start, so the clock allows more than the sentences alone need.
        final left = (sample || load == null ? patience : longestStart * 2) - watch.elapsed;
        final tooSlow = !sample && load != null && lack() * 1000 > longestStart.inMilliseconds;
        if (tooSlow || left <= Duration.zero) {
          if (ready[0] && !tooSlow) break;
          // Better the voice of the phone from the start than gaps. The sound is still made and kept for the next time.
          at = parts.length;
          tell(moved);
          return false;
        }
        const tick = Duration(milliseconds: 300);
        await Future.any([news.future, Future<void>.delayed(left < tick ? left : tick)]);
        if (run != _run) return true;
        if (news.isCompleted) news = Completer<void>();
      }
      for (final (i, part) in parts.indexed) {
        at = i;
        tell(moved);
        moved = Completer<void>();
        try {
          if (!ready[i]) waiting.value = true;
          final file = await made[i].future.timeout(sample ? patience : gap);
          if (run != _run) return true;
          waiting.value = false;
          await _playSurely(file, .5 + rate);
        } on TimeoutException {
          if (run != _run) return true;
          waiting.value = false;
          at = parts.length;
          tell(moved);
          // One change of voice is better than a gap before every sentence.
          for (final rest in parts.skip(i)) {
            await phone(rest.text, rest.lang, rate).catchError((Object e) => debugPrint('voice: $e'));
            if (run != _run) return true;
          }
          return true;
        } catch (e) {
          debugPrint('voice: $e');
          if (run != _run) return true;
          waiting.value = false;
          if (i == 0) return false;
          await phone(part.text, part.lang, rate).catchError((Object e) => debugPrint('voice: $e'));
        }
        if (run != _run) return true;
      }
      return true;
    } finally {
      if (run == _run) waiting.value = false;
      tell(moved);
    }
  }

  Timer? _preparing;

  /// Makes the sound of a text on the screen before anybody asks for it, when reading aloud was used in the last days.
  void prepare(String text, {String lang = ''}) {
    _preparing?.cancel();
    final voice = naturalVoice(), used = lastUsed;
    if (voice == null || !_natural || used == null || DateTime.now().difference(used) > const Duration(days: 7)) return;
    // Cards that are only passed by cost nothing.
    late final Timer mine;
    mine = _preparing = Timer(const Duration(milliseconds: 700), () async {
      final parts = spokenParts(text, lang: lang);
      if (!parts.every((x) => VoicePack.languages.contains(x.lang))) return;
      // A quick phone needs only a start.
      for (final part in parts.take((load ?? 1) < .5 ? 2 : _ahead)) {
        if (_preparing != mine || reading.value) return;
        try {
          await _produce(part, voice);
        } catch (e) {
          return debugPrint('voice: $e');
        }
      }
    });
  }

  /// Makes one part. The voice holds a lot of memory; it is let go when nothing was asked of it for three minutes.
  Future<String> _produce(SpokenPart part, int voice) async {
    _rest?.cancel();
    try {
      return await make(part, voice);
    } finally {
      _rest?.cancel();
      _rest = Timer(const Duration(minutes: 3), releaseVoice);
    }
  }

  /// A player that broke is replaced once.
  Future<void> _playSurely(String file, double speed) async {
    try {
      await play(file, speed);
    } catch (e) {
      debugPrint('voice: $e');
      final broken = _player;
      _player = null;
      unawaited(broken?.dispose().catchError((Object _) {}));
      await play(file, speed);
    }
  }

  void releaseVoice() {
    _rest?.cancel();
    _rest = null;
    _voice?.close();
    _voice = null;
  }

  Future<NaturalVoice>? _starting;
  final _making = <String, Future<String>>{};

  Future<NaturalVoice> _start() async {
    final folder = Directory(p.join(pack.dir.parent.path, 'tashkeel-1'));
    final files = TashkeelFiles(folder.path);
    await folder.create(recursive: true);
    for (final path in [files.model, files.table, files.words]) {
      final data = await rootBundle.load('assets/voice/${p.basename(path)}');
      final f = File(path);
      if (await f.exists() && await f.length() == data.lengthInBytes) continue;
      await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    return NaturalVoice.start(pack.dir.path, files, load: load);
  }

  File _file(SpokenPart part, int voice) => File(p.join(cache.path,
      '${sha1.convert(utf8.encode('2|$voice|${part.lang}|${part.pause.inMilliseconds}|${part.text}'))}.wav'));

  Future<String> _make(SpokenPart part, int voice) async {
    final out = _file(part, voice), key = out.path;
    if (await out.exists()) {
      unawaited(out.setLastModified(DateTime.now()).catchError((Object _) {}));
      return out.path;
    }
    await cache.create(recursive: true);
    if (_voice == null || _voice!.closed) {
      _voice = await (_starting ??= _start().whenComplete(() => _starting = null));
    }
    // A sentence asked for again while it is being made is not made twice.
    final maker = _voice!;
    return _making[key] ??= maker.speak(part.text, part.lang, voice: voice, pause: part.pause, out: out.path).whenComplete(() {
      _making.remove(key);
      load = maker.load;
      remember?.call(this);
    });
  }

  Future<void> _play(String path, double speed) async {
    final player = _player ??= AudioPlayer();
    final halt = _halt = Completer<void>();
    final ended = player.onPlayerComplete.first..ignore();
    await player.play(DeviceFileSource(path));
    // Changes the pace and keeps the pitch.
    await player.setPlaybackRate(speed);
    // 16-bit mono at 44.1 kHz; a lost "finished" event must not end the reading.
    final length = Duration(milliseconds: (await File(path).length() * 1000 / 88200 / speed).round() + 4000);
    await Future.any([ended, halt.future, Future<void>.delayed(length)]);
  }

  Future<void> _silence() async {
    final halt = _halt;
    if (halt != null && !halt.isCompleted) halt.complete();
    await _player?.stop();
    if (_ready) await _tts.stop();
  }

  /// Keeps the newest sound files, at most [limit] bytes.
  Future<void> tidy({int limit = 80 << 20}) async {
    if (!await cache.exists()) return;
    final files = [
      await for (final f in cache.list())
        if (f is File) (f, await f.stat())
    ]..sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var sum = 0;
    for (final (f, s) in files) {
      sum += s.size;
      if (sum > limit || f.path.endsWith('.part')) await f.delete();
    }
  }

  // ---- the voice of the phone

  Future<void> _speakByPhone(String text, String lang, double rate) async {
    final run = _run, plain = plainText(text);
    if (plain.isEmpty) return;
    if (!_ready) {
      await _tts.awaitSpeakCompletion(true);
      _ready = true;
    }
    await _tts.setLanguage(lang.isEmpty ? guessLanguage(plain) : lang);
    await _tts.setSpeechRate(rate);
    // Android refuses long texts in one go, and some voices give up in the middle of them.
    for (final piece in pieces(plain, 600)) {
      if (run != _run) return;
      await _tts.speak(piece);
    }
  }

  Future<void> stop() {
    _run++;
    _preparing?.cancel();
    _preparing = null;
    reading.value = false;
    waiting.value = false;
    return _silence();
  }

  /// Listens once. Returns false when the phone has no speech service or permission is denied.
  Future<bool> listen({required String lang, required void Function(String text, bool done) onText}) async {
    try {
      if (!await _stt.initialize(onStatus: (_) {}, onError: (_) => onText('', true))) return false;
      final want = lang.split('-').first;
      final locales = await _stt.locales();
      final match = locales.where((l) => l.localeId.replaceAll('_', '-').split('-').first == want).firstOrNull;
      await _stt.listen(
        onResult: (r) => onText(r.recognizedWords, r.finalResult),
        listenOptions: SpeechListenOptions(
          localeId: match?.localeId,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> stopListening() => _stt.stop();
}
