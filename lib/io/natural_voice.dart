import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/result.dart';
import '../logic/tashkeel.dart';
import 'fast_cores.dart';
import 'onnx.dart';

/// Model files of the vowel marks, copied from the app to [folder] once.
class TashkeelFiles {
  const TashkeelFiles(this.folder);
  final String folder;
  String get model => p.join(folder, 'tashkeel.onnx');
  String get table => p.join(folder, 'tashkeel.json');
  String get words => p.join(folder, 'words.txt');
}

class _Job {
  const _Job(this.id, this.text, this.lang, this.voice, this.pauseMs, this.out);
  final int id;
  final String text, lang, out;
  final int voice, pauseMs;
}

class _Setup {
  const _Setup(this.port, this.voiceDir, this.tashkeel, this.steps);
  final SendPort port;
  final String voiceDir;
  final TashkeelFiles tashkeel;
  final int steps;
}

/// Speaks into WAV files on a thread of its own, so the screen never waits.
class NaturalVoice {
  NaturalVoice._(this._isolate, this._events);
  final Isolate _isolate;
  final ReceivePort _events;
  late final SendPort _jobs;
  final _waiting = <int, Completer<String>>{};
  var _next = 0, _closed = false;

  /// The voice stumbles and repeats syllables when it is made to speak slower than this, so every sentence is made at
  /// this pace and the player slows it down or speeds it up.
  /// Arabic is faster because its vowel marks count as letters when the voice plans the length.
  static double _pace(String lang) => lang == 'ar' ? 1.3 : 1.1;

  static const _failed = 'تعذّر تشغيل القارئ الطبيعي.';

  /// Seconds the phone needed for one second of speech, averaged over the last sentences.
  double? load;

  /// Passes over each sentence. Speech recognition understood 4 as well as 8 in all three languages; 3 was worse in Arabic.
  static const _steps = 5, _fewSteps = 4;

  /// [load] is what an earlier start measured.
  static Future<NaturalVoice> start(String voiceDir, TashkeelFiles tashkeel, {double? load}) async {
    final events = ReceivePort();
    final isolate = await Isolate.spawn(_work, _Setup(events.sendPort, voiceDir, tashkeel, (load ?? 0) > .6 ? _fewSteps : _steps),
        onError: events.sendPort, onExit: events.sendPort, debugName: 'voice');
    final v = NaturalVoice._(isolate, events)..load = load;
    final ready = Completer<void>();
    events.listen((m) {
      switch (m) {
        case final SendPort jobs:
          v._jobs = jobs;
          ready.complete();
        case (final int id, final String out, final double load):
          v.load = v.load == null ? load : v.load! * .6 + load * .4;
          v._waiting.remove(id)?.complete(out);
        case (final int id, null, final String why):
          v._waiting.remove(id)?.completeError(AppException(AppError(ErrorCode.speech, _failed, {'why': why})));
        default: // The thread ended: an uncaught error or no message at all.
          final e = AppException(AppError(ErrorCode.speech, _failed, {'why': '$m'}));
          if (!ready.isCompleted) ready.completeError(e);
          v._end(e);
      }
    });
    try {
      await ready.future;
    } catch (_) {
      events.close();
      rethrow;
    }
    return v;
  }

  bool get closed => _closed;

  /// Writes [text] to the file [out] and returns its path.
  Future<String> speak(String text, String lang,
      {required int voice, required Duration pause, required String out}) {
    if (_closed) return Future.error(const AppException(AppError(ErrorCode.speech, _failed)));
    final c = _waiting[_next] = Completer<String>();
    _jobs.send(_Job(_next++, text, lang, voice, pause.inMilliseconds, out));
    return c.future;
  }

  void _end(Object error) {
    _closed = true;
    for (final c in _waiting.values) {
      c.completeError(error);
    }
    _waiting.clear();
    _events.close();
  }

  /// Gives the memory of the voice back, after the sentence it is working on.
  void close() {
    if (_closed) return;
    _jobs.send(null);
    _end(const AppException(AppError(ErrorCode.speech, _failed, {'why': 'closed'})));
  }

  void kill() => _isolate.kill(priority: Isolate.immediate);
}

void _work(_Setup s) {
  sherpa.initBindings();
  String f(String name) => p.join(s.voiceDir, name);
  // Phones with the SME unit but not SME2, such as those with the Snapdragon 8 Elite Gen 5, get other kernels from the runtime
  // that crawl or fail there. The ordinary ones are quick on every phone.
  var provider = 'cpu';
  try {
    final plain = File(f('engine.conf'))..writeAsStringSync('SessionConfig.mlas.disable_kleidiai=1\n', flush: true);
    provider = 'cpu:${plain.path}';
  } on FileSystemException catch (_) {} // The voice works without it, only slower on some phones.
  final cores = FastCores.find();
  // The threads of the voice are started here and stay on the fast cores.
  final tts = cores.run(() => sherpa.OfflineTts(sherpa.OfflineTtsConfig(
    model: sherpa.OfflineTtsModelConfig(
      supertonic: sherpa.OfflineTtsSupertonicModelConfig(
        durationPredictor: f('duration_predictor.int8.onnx'),
        textEncoder: f('text_encoder.int8.onnx'),
        vectorEstimator: f('vector_estimator.int8.onnx'),
        vocoder: f('vocoder.int8.onnx'),
        ttsJson: f('tts.json'),
        unicodeIndexer: f('unicode_indexer.bin'),
        voiceStyle: f('voice.bin'),
      ),
      provider: provider,
      numThreads: cores.threads,
    ),
  )));
  SequenceModel? model;
  Tashkeel? marks;
  Tashkeel loadMarks() {
    final table = jsonDecode(File(s.tashkeel.table).readAsStringSync()) as Map<String, Object?>;
    final m = model = SequenceModel(s.tashkeel.model, input: 'input', output: 'gated_cls');
    return Tashkeel(
        letters: (table['letters']! as Map).cast<String, int>(),
        marks: (table['marks']! as Map).cast<String, int>(),
        words: File(s.tashkeel.words).readAsStringSync(),
        predict: m.run);
  }

  final jobs = ReceivePort();
  // Fewer passes on a phone that cannot keep up, so that the reading never stutters.
  var steps = s.steps, slow = 0;
  jobs.listen((job) {
    if (job is! _Job) {
      tts.free();
      model?.close();
      jobs.close();
      return;
    }
    try {
      final watch = Stopwatch()..start();
      final text = job.lang == 'ar' ? (marks ??= loadMarks()).add(job.text) : job.text;
      final config = sherpa.OfflineTtsGenerationConfig(
          sid: job.voice, speed: NaturalVoice._pace(job.lang), numSteps: steps, extra: {'lang': job.lang});
      final audio = cores.run(() => tts.generateWithConfig(text: text, config: config));
      if (audio.samples.isEmpty) throw StateError('no sound');
      final sound = trimmed(audio.samples, audio.sampleRate);
      final load = watch.elapsedMilliseconds / 1000 / (audio.samples.length / audio.sampleRate);
      if (load > .8 && ++slow >= 2) steps = NaturalVoice._fewSteps;
      final part = File('${job.out}.part')..writeAsBytesSync(wav(sound, audio.sampleRate, job.pauseMs));
      part.renameSync(job.out);
      s.port.send((job.id, job.out, load));
    } catch (e) {
      s.port.send((job.id, null, '$e'));
    }
  });
  s.port.send(jobs.sendPort);
}

/// [s] without the silence around it, so that the pauses between sentences are the wanted ones.
Float32List trimmed(Float32List s, int rate) {
  bool loud(double x) => x.abs() > .008;
  final first = s.indexWhere(loud), last = s.lastIndexWhere(loud);
  if (first < 0) return s;
  final margin = rate ~/ 20;
  return s.sublist((first - margin).clamp(0, s.length), (last + margin).clamp(0, s.length));
}

/// 16-bit mono WAV, even in loudness, with [pauseMs] of silence at the end.
Uint8List wav(Float32List samples, int rate, int pauseMs) {
  var peak = 0.0;
  for (final x in samples) {
    if (x.abs() > peak) peak = x.abs();
  }
  final gain = peak < .01 ? 1.0 : (.89 / peak).clamp(.5, 3.0);
  final silence = rate * pauseMs ~/ 1000, bytes = (samples.length + silence) * 2;
  final d = ByteData(44 + bytes);
  void tag(int at, String t) {
    for (var i = 0; i < 4; i++) {
      d.setUint8(at + i, t.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  d.setUint32(4, 36 + bytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  d
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  d.setUint32(40, bytes, Endian.little);
  for (final (i, x) in samples.indexed) {
    d.setInt16(44 + i * 2, (x * gain * 32767).round().clamp(-32768, 32767), Endian.little);
  }
  return d.buffer.asUint8List();
}
