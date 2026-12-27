import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../app/exam_pack.dart';
import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'table.dart';

/// `.rasikh` file: a ZIP with `data.json` and the media files the cards use.
class PackageCodec {
  PackageCodec(this.store, {this.exam});
  final Store store;

  /// Goes into personal backups only, never into a shared deck.
  final ExamPack? exam;
  static const format = 1;

  /// With [progress] the file is a personal backup, without it a deck to share.
  Future<Result<Uint8List>> export({Set<int>? deckIds, required bool progress}) =>
      guard(ErrorCode.export, 'تعذّر إنشاء الملف.', () async {
        final bundles = await store.bundles(deckIds);
        final media = <String>{};
        final data = {
          'format': format,
          if (progress && exam != null) 'exam': exam!.toJson(),
          'decks': [
            for (final b in bundles)
              {
                'subject': b.subject,
                'deck': (b.deck.toRow()
                  ..removeWhere((k, _) => {'id', 'subject_id', 'position'}.contains(k) || (!progress && k == 'exam_at'))),
                'cards': [
                  for (final c in b.cards)
                    () {
                      media.addAll(c.media);
                      final row = c.contentRow();
                      if (!progress) row.removeWhere((k, _) => k == 'starred' || k == 'suspended');
                      return {...row, if (progress) ...c.memory.toRow()};
                    }(),
                ],
              }
          ],
        };
        final zip = Archive()..addFile(ArchiveFile.string('data.json', jsonEncode(data)));
        for (final m in media) {
          final f = store.mediaFile(m);
          if (await f.exists()) zip.addFile(ArchiveFile.bytes('media/$m', await f.readAsBytes()));
        }
        return Uint8List.fromList(ZipEncoder().encode(zip));
      });

  static bool isPackage(List<int> bytes) {
    if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) return false;
    try {
      return openZip(bytes).findFile('data.json') != null;
    } catch (_) {
      return false;
    }
  }

  /// The exam description in a package, null when it has none.
  static Future<Result<ExamPack?>> readExam(List<int> bytes) =>
      guard(ErrorCode.importFormat, 'هذا ليس ملف راسخ صالحاً.', () async {
        final f = openZip(bytes).findFile('data.json');
        final data = f == null ? null : jsonDecode(utf8.decode(f.content));
        final e = data is Map<String, Object?> ? data['exam'] : null;
        return e == null ? null : ExamPack.fromJson(e as Map<String, Object?>);
      });

  /// Parses a package completely before anything is stored.
  Future<Result<List<DeckBundle>>> read(List<int> bytes) =>
      guard(ErrorCode.importFormat, 'هذا ليس ملف راسخ صالحاً.', () async {
        final zip = openZip(bytes);
        final f = zip.findFile('data.json');
        if (f == null) fail(ErrorCode.importFormat, 'هذا ليس ملف راسخ صالحاً.');
        final data = jsonDecode(utf8.decode(f.content)) as Map<String, Object?>;
        if (data['format'] is! int || (data['format'] as int) > format) {
          fail(ErrorCode.importFormat, 'الملف من نسخة أحدث. حدّث التطبيق أولاً.');
        }
        final parsed = [
          for (final d in (data['decks'] as List).cast<Map<String, Object?>>())
            DeckBundle(
              subject: d['subject'] as String,
              deck: Deck.fromRow({...d['deck'] as Map<String, Object?>, 'id': 0, 'subject_id': 0, 'position': 0}),
              cards: [for (final c in (d['cards'] as List).cast<Map<String, Object?>>()) Flash.fromRow(c)],
            )
        ];
        // Names from the file are never used as paths; content is hashed again.
        final names = <String, String>{};
        for (final m in {for (final b in parsed) for (final c in b.cards) ...c.media}) {
          final e = zip.findFile('media/$m');
          if (e != null) names[m] = await store.addMedia(e.content, p.extension(m));
        }
        List<String> all(List<String> l) => l.map((m) => names[m]).whereType<String>().toList();
        return [
          for (final b in parsed)
            DeckBundle(subject: b.subject, deck: b.deck, cards: [
              for (final c in b.cards)
                c.copyWith(
                  frontImages: all(c.frontImages),
                  backImages: all(c.backImages),
                  frontAudio: names[c.frontAudio] ?? '',
                  backAudio: names[c.backAudio] ?? '',
                )
            ])
        ];
      });

  /// Keeps one automatic backup per day and the newest [keep] files.
  Future<Result<File?>> autoBackup(Directory dir, DateTime now, {int keep = 5}) =>
      guard(ErrorCode.export, 'تعذّر إنشاء النسخة الاحتياطية.', () async {
        await dir.create(recursive: true);
        String two(int n) => '$n'.padLeft(2, '0');
        final target = File(p.join(dir.path, 'rasikh-${now.year}-${two(now.month)}-${two(now.day)}.rasikh'));
        if (await target.exists()) return null;
        final r = await export(progress: true);
        if (r case Err(:final error)) throw AppException(error);
        final tmp = File('${target.path}.part');
        await tmp.writeAsBytes(r.valueOrNull!, flush: true);
        await tmp.rename(target.path);
        final old = [await for (final f in dir.list()) if (f is File && f.path.endsWith('.rasikh')) f]
          ..sort((a, b) => b.path.compareTo(a.path));
        for (final f in old.skip(keep)) {
          await f.delete();
        }
        return target;
      });
}
