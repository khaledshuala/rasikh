import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../core/result.dart';
import '../data/models.dart';

const maxUnpacked = 600 * 1024 * 1024;

/// UTF-8 or UTF-16 with byte-order mark; anything else is read as Latin-1.
String decodeText(List<int> bytes) {
  if (bytes.length >= 2 && ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final little = bytes[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < bytes.length; i += 2)
        little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1]
    ]);
  }
  try {
    final s = utf8.decode(bytes);
    return s.startsWith('\uFEFF') ? s.substring(1) : s;
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// CSV/TSV/semicolon text to rows. Quotes follow RFC 4180. The separator is
/// the candidate that splits most lines, so commas inside answers are safe.
List<List<String>> parseTable(String text) {
  final lines = const LineSplitter().convert(text).where((l) => l.trim().isNotEmpty).take(50).toList();
  if (lines.isEmpty) return const [];
  var sep = '\t';
  var best = 0;
  for (final c in ['\t', ';', ',', '|']) {
    final n = lines.where((l) => l.contains(c)).length;
    if (n > best) {
      best = n;
      sep = c;
    }
  }
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  void endCell() {
    row.add(cell.toString().trim());
    cell.clear();
  }

  void endRow() {
    endCell();
    if (row.any((c) => c.isNotEmpty)) rows.add(row);
    row = [];
  }

  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && cell.toString().trim().isEmpty) {
      cell.clear();
      quoted = true;
    } else if (c == sep) {
      endCell();
    } else if (c == '\n') {
      endRow();
    } else if (c != '\r') {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

const _header = {
  'front', 'question', 'term', 'word', 'back', 'answer', 'definition', 'translation',
  'السؤال', 'سؤال', 'الجواب', 'جواب', 'الكلمة', 'المعنى', 'الوجه', 'الظهر',
  'frage', 'antwort', 'vorderseite', 'rückseite', 'begriff',
};

/// Columns: front, back, hint, tags. A header row is skipped.
List<Flash> cardsFromRows(List<List<String>> rows) => [
      for (final (i, r) in rows.indexed)
        if (!(i == 0 && _header.contains(r.first.toLowerCase())) && r.first.isNotEmpty)
          Flash(
            type: r.first.contains('{{') && r.first.contains('}}') ? CardType.cloze : CardType.basic,
            front: r.first,
            back: r.length > 1 ? r[1] : '',
            hint: r.length > 2 ? r[2] : '',
            tags: r.length > 3 ? parseTags(r[3]) : const [],
          )
    ];

String toCsv(List<Flash> cards) {
  String q(String s) => '"${s.replaceAll('"', '""')}"';
  return [
    'front,back,hint,tags',
    for (final c in cards) [c.front, c.back, c.hint, c.tags.join('; ')].map(q).join(','),
  ].join('\r\n');
}

/// Opens a ZIP and refuses archives that would unpack to an absurd size.
Archive openZip(List<int> bytes) {
  final a = ZipDecoder().decodeBytes(Uint8List.fromList(bytes));
  if (a.files.fold<int>(0, (s, f) => s + f.size) > maxUnpacked) {
    fail(ErrorCode.importTooLarge, 'الملف كبير جداً.');
  }
  return a;
}

/// First non-empty sheet of an Excel workbook.
List<List<String>> parseXlsx(List<int> bytes) {
  final zip = openZip(bytes);
  XmlDocument? doc(String name) {
    final f = zip.findFile(name);
    return f == null ? null : XmlDocument.parse(utf8.decode(f.content));
  }

  String textOf(XmlElement e) => e.findAllElements('t').where((t) {
        // Phonetic guides are not cell text.
        return !t.ancestorElements.any((a) => a.name.local == 'rPh');
      }).map((t) => t.innerText).join();
  final shared = [
    for (final si in doc('xl/sharedStrings.xml')?.findAllElements('si') ?? const <XmlElement>[]) textOf(si)
  ];
  final sheets = zip.files.map((f) => f.name).where((n) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(n)).toList()
    ..sort((a, b) => a.length == b.length ? a.compareTo(b) : a.length - b.length);
  if (sheets.isEmpty) fail(ErrorCode.importFormat, 'هذا ليس ملف Excel صالحاً.');
  for (final s in sheets) {
    final rows = <List<String>>[];
    for (final r in doc(s)!.findAllElements('row')) {
      final cells = <String>[];
      for (final c in r.findElements('c')) {
        final ref = RegExp('^[A-Z]+').stringMatch(c.getAttribute('r') ?? '');
        final col = ref == null ? cells.length : ref.codeUnits.fold(0, (n, u) => n * 26 + u - 64) - 1;
        if (col > 50) break;
        while (cells.length < col) {
          cells.add('');
        }
        final v = c.getElement('v')?.innerText ?? '';
        cells.add(switch (c.getAttribute('t')) {
          's' => shared.elementAtOrNull(int.tryParse(v) ?? -1) ?? '',
          'inlineStr' => textOf(c),
          _ => v.endsWith('.0') ? v.substring(0, v.length - 2) : v,
        }
            .trim());
      }
      if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
    }
    if (rows.isNotEmpty) return rows;
  }
  return const [];
}
