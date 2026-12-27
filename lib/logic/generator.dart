import '../data/models.dart';

final _bullet = RegExp(r'^\s*(?:[-•*–]|\d{1,3}[.)])\s+');

/// Splits a long text into reading cards. Headings are Markdown `#` lines or
/// short lines followed by text; long sections are cut at paragraph ends.
List<Flash> readingFromText(String text, {String title = '', int maxChars = 900}) {
  final cards = <Flash>[];
  var heading = title.trim();
  var part = 1;
  final body = StringBuffer();
  void flush() {
    final t = body.toString().trim();
    body.clear();
    if (t.isEmpty) return;
    final base = heading.isEmpty ? _firstWords(t) : heading;
    cards.add(Flash(type: CardType.reading, front: part > 1 ? '$base ($part)' : base, back: t));
    part++;
  }

  final blocks = text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'));
  for (final block in blocks) {
    final lines = block.trim().split('\n');
    if (lines.first.trim().isEmpty) continue;
    final first = lines.first.trim();
    final marked = RegExp(r'^#{1,6}\s+(.+)$').firstMatch(first);
    final plain = lines.length > 1 || blocks.length > 1;
    final isHeading = marked != null ||
        (plain && first.length <= 70 && !RegExp(r'[.!؟?،,;:]$').hasMatch(first) && !_bullet.hasMatch(first));
    var rest = block.trim();
    if (isHeading) {
      flush();
      heading = marked?.group(1)!.trim() ?? first;
      part = 1;
      rest = lines.skip(1).join('\n').trim();
    }
    for (final piece in _pieces(rest, maxChars)) {
      if (body.isNotEmpty && body.length + piece.length > maxChars) flush();
      if (body.isNotEmpty) body.write('\n\n');
      body.write(piece);
    }
  }
  flush();
  return cards;
}

String _firstWords(String t) {
  final w = t.replaceAll(RegExp(r'[*=#]'), '').split(RegExp(r'\s+'));
  return w.length <= 6 ? w.join(' ') : '${w.take(6).join(' ')}…';
}

Iterable<String> _pieces(String t, int max) sync* {
  if (t.isEmpty) return;
  if (t.length <= max) {
    yield t;
    return;
  }
  final b = StringBuffer();
  for (final s in t.split(RegExp(r'(?<=[.!?؟])\s+|\n'))) {
    if (b.isNotEmpty && b.length + s.length > max) {
      yield b.toString().trim();
      b.clear();
    }
    b.write('$s ');
  }
  if (b.isNotEmpty) yield b.toString().trim();
}

/// Turns notes into question cards on the phone, without AI:
/// "question? answer", "term: definition", "term - definition" and `{{blanks}}`.
List<Flash> cardsFromNotes(String text) {
  final out = <Flash>[];
  final lines = text.replaceAll('\r', '').split('\n').map((l) => l.replaceFirst(_bullet, '').trim()).toList();
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.isEmpty) continue;
    if (l.contains('{{') && l.contains('}}')) {
      out.add(Flash(type: CardType.cloze, front: l));
      continue;
    }
    final q = RegExp(r'^(.{3,}?[?؟])\s*(.*)$').firstMatch(l);
    if (q != null) {
      var answer = q.group(2)!.trim();
      if (answer.isEmpty && i + 1 < lines.length && !RegExp('[?؟]').hasMatch(lines[i + 1])) answer = lines[++i];
      if (answer.isNotEmpty) out.add(Flash(front: q.group(1)!, back: answer));
      continue;
    }
    final d = RegExp(r'^(.{1,80}?)\s*(?::|=|\s[-–—]|→)\s+(.{1,})$').firstMatch(l);
    if (d != null) out.add(Flash(front: d.group(1)!.trim(), back: d.group(2)!.trim()));
  }
  return out;
}
