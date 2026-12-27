import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/result.dart';

/// The downloadable files of the natural voices: Supertonic 3, run on the phone without internet.
class VoicePack {
  VoicePack(this.dir, {this.url = _url, this.sha256Hex = _sha256, this.size = _size});

  static const _url =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2';
  static const _sha256 = '82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427';
  static const _size = 128774318;

  /// What the voice needs from the archive, with the exact sizes.
  static const files = {
    'duration_predictor.int8.onnx': 3700147,
    'text_encoder.int8.onnx': 36416150,
    'vector_estimator.int8.onnx': 78400833,
    'vocoder.int8.onnx': 25991073,
    'tts.json': 8253,
    'unicode_indexer.bin': 262144,
    'voice.bin': 517168,
    'LICENSE': 1070,
  };

  /// Two-letter codes the voices speak.
  static const languages = {
    'ar', 'bg', 'cs', 'da', 'de', 'el', 'en', 'es', 'et', 'fi', 'fr', 'hi', 'hr', 'hu', 'id', 'it', //
    'ja', 'ko', 'lt', 'lv', 'nl', 'pl', 'pt', 'ro', 'ru', 'sk', 'sl', 'sv', 'tr', 'uk', 'vi',
  };

  static const _notSaved = 'تعذّر حفظ ملفات الصوت. تأكد من وجود مساحة كافية.';

  final Directory dir;
  final String url, sha256Hex;
  final int size;

  File get _archive => File('${dir.path}.download');
  Directory get _fresh => Directory('${dir.path}.new');

  /// Free space needed while installing: the archive, its unpacked form and the files.
  static const spaceMb = 420;

  bool get installed => files.entries.every((e) {
        final f = File(p.join(dir.path, e.key));
        return f.existsSync() && f.lengthSync() == e.value;
      });

  Future<void> remove() async {
    for (final e in <FileSystemEntity>[dir, _fresh, _archive, File('${_archive.path}.tar')]) {
      if (await e.exists()) await e.delete(recursive: true);
    }
  }

  /// Downloads and unpacks. A broken download continues where it stopped the next time.
  /// [onProgress] gets 0 to 1 while downloading and null while unpacking.
  Future<Result<void>> install(void Function(double? progress) onProgress, {bool Function()? cancelled}) =>
      guard(ErrorCode.network, 'انقطع تنزيل الصوت. اضغط مرة أخرى ليكمل من حيث توقف.', () async {
        if (installed) return;
        await dir.parent.create(recursive: true);
        await _download(onProgress, cancelled ?? () => false);
        onProgress(null);
        final unpacked = await guard(ErrorCode.storage, _notSaved, () => _unpackAside(_archive.path, _fresh.path, sha256Hex));
        if (unpacked case Err(:final error)) throw AppException(error);
        if (unpacked.valueOrNull != true) {
          await _archive.delete();
          fail(ErrorCode.network, 'ملف الصوت المنزّل تالف. حاول مرة أخرى.');
        }
        if (await dir.exists()) await dir.delete(recursive: true);
        await _fresh.rename(dir.path);
        await _archive.delete();
        if (!installed) {
          await remove();
          fail(ErrorCode.storage, _notSaved, {'needMb': spaceMb});
        }
      });

  Future<void> _download(void Function(double?) onProgress, bool Function() cancelled) async {
    var have = await _archive.exists() ? await _archive.length() : 0;
    if (have > size) {
      await _archive.delete();
      have = 0;
    }
    if (have == size) return;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Rasikh';
    try {
      final req = await client.getUrl(Uri.parse(url));
      if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == HttpStatus.ok) {
        have = 0; // The server sends the whole file again.
      } else if (res.statusCode != HttpStatus.partialContent) {
        fail(ErrorCode.network, 'خادم الأصوات لا يستجيب الآن. حاول لاحقاً.', {'status': res.statusCode});
      }
      final sink = _archive.openWrite(mode: have == 0 ? FileMode.write : FileMode.append);
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          if (cancelled()) fail(ErrorCode.network, 'توقف التنزيل.');
          sink.add(chunk);
          have += chunk.length;
          if (have > size) fail(ErrorCode.network, 'ملف الصوت المنزّل تالف. حاول مرة أخرى.');
          onProgress(have / size);
        }
      } finally {
        await sink.close();
      }
      if (have != size) fail(ErrorCode.network, 'انقطع تنزيل الصوت. اضغط مرة أخرى ليكمل من حيث توقف.', {'got': have});
    } finally {
      client.close(force: true);
    }
  }
}

/// On a thread of its own. A function outside the class, so that nothing but the three texts goes along.
Future<bool> _unpackAside(String archive, String to, String hash) => Isolate.run(() => unpack(archive, to, hash));

/// Checks [archive] and writes its known files to the folder [to]. False when it is not the expected file.
Future<bool> unpack(String archive, String to, String hash) async {
  if ('${await sha256.bind(File(archive).openRead()).first}' != hash) return false;
  final tar = '$archive.tar', out = Directory(to);
  if (await out.exists()) await out.delete(recursive: true);
  await out.create(recursive: true);
  final input = InputFileStream(archive), plain = OutputFileStream(tar);
  try {
    BZip2Decoder().decodeStream(input, plain);
  } finally {
    await input.close();
    await plain.close();
  }
  final stream = InputFileStream(tar);
  try {
    for (final f in TarDecoder().decodeStream(stream).files) {
      // Only known names are written, so nothing in the archive can leave the folder.
      final name = p.posix.basename(f.name);
      if (!f.isFile || !VoicePack.files.containsKey(name)) continue;
      final o = OutputFileStream(p.join(to, name));
      f.writeContent(o);
      await o.close();
    }
  } finally {
    await stream.close();
    await File(tar).delete();
  }
  return true;
}
