import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import 'table.dart';

/// Reads Anki packages (`.apkg`, `.colpkg`) of all generations: legacy JSON
/// collections and the current zstd-compressed format. Progress is not taken over.
class ApkgImporter {
  ApkgImporter({required this.factory, required this.tempDir, required this.addMedia});
  final DatabaseFactory factory;
  final Directory tempDir;
  final Future<String> Function(List<int> bytes, String extension) addMedia;

  Future<Result<List<DeckBundle>>> read(List<int> bytes) =>
      guard(ErrorCode.importFormat, 'تعذّرت قراءة ملف Anki.', () async {
        final zip = openZip(bytes);
        final modern = zip.findFile('collection.anki21b');
        final file = modern ?? zip.findFile('collection.anki21') ?? zip.findFile('collection.anki2');
        if (file == null) fail(ErrorCode.importFormat, 'هذا ليس ملف Anki صالحاً.');
        final dbBytes = modern == null ? file.content : _unzstd(file.content);
        final dbFile = File(p.join(tempDir.path, 'anki_${DateTime.now().microsecondsSinceEpoch}.db'));
        await dbFile.writeAsBytes(dbBytes, flush: true);
        final db = await factory.openDatabase(dbFile.path, options: OpenDatabaseOptions(singleInstance: false));
        try {
          return await _convert(db, _mediaIndex(zip, modern != null), modern != null);
        } finally {
          await db.close();
          await dbFile.delete();
        }
      });

  static Uint8List _unzstd(Uint8List data) => ZstdDecoder().decodeBytes(data);

  /// Original file name -> archive entry.
  Map<String, ArchiveFile> _mediaIndex(Archive zip, bool modern) {
    final f = zip.findFile('media');
    if (f == null) return const {};
    final names = <String, String>{};
    if (modern) {
      for (final (i, n) in _mediaNames(_unzstd(f.content)).indexed) {
        names['$i'] = n;
      }
    } else {
      final j = jsonDecode(utf8.decode(f.content));
      if (j is Map) j.forEach((k, v) => names['$k'] = '$v');
    }
    return {
      for (final e in names.entries)
        if (zip.findFile(e.key) case final ArchiveFile a) e.value: a
    };
  }

  /// Minimal protobuf reader: message { repeated Entry entries = 1; } Entry { string name = 1; ... }
  static Iterable<String> _mediaNames(Uint8List b) sync* {
    for (final (field, data) in _fields(b)) {
      if (field != 1) continue;
      for (final (f, d) in _fields(data)) {
        if (f == 1) yield utf8.decode(d, allowMalformed: true);
      }
    }
  }

  static Iterable<(int, Uint8List)> _fields(Uint8List b) sync* {
    var i = 0;
    int varint() {
      var v = 0, shift = 0;
      while (true) {
        final x = b[i++];
        v |= (x & 0x7F) << shift;
        if (x < 0x80) return v;
        shift += 7;
      }
    }

    while (i < b.length) {
      final tag = varint();
      switch (tag & 7) {
        case 0:
          varint();
        case 1:
          i += 8;
        case 5:
          i += 4;
        case 2:
          final n = varint();
          yield (tag >> 3, Uint8List.sublistView(b, i, i + n));
          i += n;
        default:
          throw const FormatException('protobuf');
      }
    }
  }

  Future<List<DeckBundle>> _convert(Database db, Map<String, ArchiveFile> media, bool modern) async {
    final deckNames = <int, String>{};
    if (modern) {
      // SELECT * avoids the name index, whose collation only Anki has.
      for (final r in await db.rawQuery('SELECT * FROM decks NOT INDEXED')) {
        deckNames[r['id'] as int] = (r['name'] as String).replaceAll('\x1f', ' › ');
      }
    } else {
      final j = jsonDecode((await db.rawQuery('SELECT decks FROM col')).first['decks'] as String) as Map;
      j.forEach((k, v) => deckNames[int.parse('$k')] = '${(v as Map)['name']}'.replaceAll('::', ' › '));
    }
    final rows = await db.rawQuery('SELECT c.nid AS nid, c.did AS did, c.ord AS ord, n.flds AS flds, n.tags AS tags '
        'FROM cards c JOIN notes n ON n.id = c.nid ORDER BY c.did, c.nid, c.ord');
    final byDeck = <int, List<Flash>>{};
    final seen = <int>{};
    for (final r in rows) {
      final fields = (r['flds'] as String).split('\x1f');
      final tags = (r['tags'] as String).trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
      final cloze = RegExp(r'\{\{c\d+::').hasMatch(fields.first);
      // Reversed twins of a note are one card here; the deck direction covers them.
      if (!cloze && !seen.add(r['nid'] as int)) continue;
      if (cloze && fields.first.contains('image-occlusion:')) continue;
      final images = <String>[], backImages = <String>[], audio = <String>[], backAudio = <String>[];
      final front = await _text(fields.first, media, images, audio);
      final back = <String>[
        for (final f in fields.skip(1)) await _text(f, media, backImages, backAudio),
      ].where((t) => t.isNotEmpty).join('\n');
      if (front.isEmpty && images.isEmpty && audio.isEmpty) continue;
      byDeck.putIfAbsent(r['did'] as int, () => []).add(Flash(
            type: cloze ? CardType.cloze : CardType.basic,
            front: front,
            back: back,
            clozeIndex: cloze ? (r['ord'] as int) + 1 : 0,
            frontImages: images,
            backImages: backImages,
            frontAudio: audio.firstOrNull ?? '',
            backAudio: backAudio.firstOrNull ?? '',
            tags: tags,
          ));
    }
    if (byDeck.isEmpty) fail(ErrorCode.importEmpty, 'لا توجد بطاقات في هذا الملف.');
    return [
      for (final e in byDeck.entries)
        DeckBundle(deck: Deck(subjectId: 0, name: deckNames[e.key] ?? 'Anki'), cards: e.value, subject: 'Anki')
    ];
  }

  final _stored = <String, String>{};

  Future<String> _text(String html, Map<String, ArchiveFile> media, List<String> images, List<String> audio) async {
    Future<void> take(String name, List<String> into) async {
      final f = media[htmlToText(name)] ?? media[Uri.decodeFull(name.replaceAll(RegExp('%(?![0-9A-Fa-f]{2})'), '%25'))];
      if (f == null) return;
      var id = _stored[name];
      if (id == null) {
        final raw = f.content;
        final zstd = raw.length > 4 && raw[0] == 0x28 && raw[1] == 0xB5 && raw[2] == 0x2F && raw[3] == 0xFD;
        id = _stored[name] = await addMedia(zstd ? _unzstd(raw) : raw, p.extension(name));
      }
      into.add(id);
    }

    for (final m in RegExp(r'''<img[^>]*?src\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''', caseSensitive: false).allMatches(html)) {
      await take(m.group(1) ?? m.group(2) ?? m.group(3)!, images);
    }
    for (final m in RegExp(r'\[sound:([^\]]+)\]').allMatches(html)) {
      await take(m.group(1)!, audio);
    }
    return htmlToText(html);
  }
}

/// Anki field HTML to the app's light markup.
String htmlToText(String html) {
  var s = html
      .replaceAll(RegExp(r'\[sound:[^\]]*\]'), '')
      .replaceAll(RegExp(r'<(style|script)[^>]*>.*?</\1>', caseSensitive: false, dotAll: true), '')
      .replaceAll(RegExp(r'\s*\n\s*'), ' ')
      .replaceAll(RegExp(r'<(br|hr)[^>]*>|</(div|p|li|tr|h\d)>|<(div|p|ul|ol|table)(\s[^>]*)?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '\n• ')
      .replaceAll(RegExp(r'</?(b|strong)(\s[^>]*)?>', caseSensitive: false), '**')
      .replaceAll(RegExp(r'</?(i|em)(\s[^>]*)?>', caseSensitive: false), '*')
      .replaceAll(RegExp('<[^>]+>'), '')
      .replaceAll('****', '');
  const named = {'nbsp': ' ', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'amp': '&'};
  s = s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|\w+);'), (m) {
    final e = m[1]!;
    if (!e.startsWith('#')) return named[e] ?? m[0]!;
    final code = e[1] == 'x' ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
    return code == null || code > 0x10FFFF ? '' : String.fromCharCode(code);
  });
  return s
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t\u00A0]+'), ' ').trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
