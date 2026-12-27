import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Text reduced to bare letters and digits, with the place of each one in the original.
///
/// Line breaks, hyphenation, accents, Arabic vowel signs and letter forms differ between
/// a PDF and a quotation of it; comparing the reduced texts ignores all of that.
class Compact {
  Compact._(this.text, this.at);
  final String text;
  final List<int> at;

  /// Pages are compared with many quotations, so their reduced texts are kept for a while.
  static final _pages = <String, Compact>{};

  factory Compact(String s) {
    if (s.length < 400) return Compact._of(s);
    final known = _pages.remove(s) ?? Compact._of(s);
    if (_pages.length >= 120) _pages.remove(_pages.keys.first);
    return _pages[s] = known;
  }

  /// What is left of a character that is not plain ASCII.
  static final _folded = <int, String>{};
  static String _fold(String char) {
    final out = StringBuffer();
    final folded = unorm.nfkd(char).toLowerCase().replaceAll('ß', 'ss').replaceAll('ى', 'ي').replaceAll('ة', 'ه');
    for (final r in folded.runes) {
      final c = String.fromCharCode(_digit(r));
      if (_letter.hasMatch(c) && r != 0x640) out.write(c);
    }
    return '$out';
  }

  factory Compact._of(String s) {
    final out = StringBuffer();
    final at = <int>[];
    for (var i = 0; i < s.length; i++) {
      final u = s.codeUnitAt(i);
      if (u < 0x80) {
        final lower = u >= 0x41 && u <= 0x5A ? u + 32 : u;
        if (lower >= 0x61 && lower <= 0x7A || u >= 0x30 && u <= 0x39) {
          out.writeCharCode(lower);
          at.add(i);
        }
        continue;
      }
      final c = _folded[u] ??= _fold(s[i]);
      out.write(c);
      for (var k = 0; k < c.length; k++) {
        at.add(i);
      }
    }
    return Compact._(out.toString(), at);
  }

  static final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);
}

int _digit(int r) => r >= 0x660 && r <= 0x669
    ? r - 0x660 + 0x30
    : r >= 0x6F0 && r <= 0x6F9
        ? r - 0x6F0 + 0x30
        : r;

/// Page text as it is sent and compared: Arabic letter forms become normal letters.
String cleanPage(String raw) {
  var s = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceAll(RegExp('[\u00AD\uFFFE]\\n?'), '').replaceAll('\u0000', '');
  if (RegExp('[\uFB00-\uFB06\uFB50-\uFDFF\uFE70-\uFEFC]').hasMatch(s)) {
    s = s.replaceAllMapped(RegExp('[\uFB00-\uFB06\uFB50-\uFDFF\uFE70-\uFEFC]+'), (m) => unorm.nfkc(m[0]!));
  }
  return s.trim();
}

/// False for scanned pages and for fonts whose letters cannot be read out.
bool isReadable(String page) {
  final letters = Compact(page).text.length;
  if (letters < 30) return false;
  final broken = RegExp('[\uFFFD\uE000-\uF8FF\u0001-\u0008]').allMatches(page).length;
  return broken * 10 < letters;
}

/// PDF files store Arabic in the order it is painted, so numbers and signs often end up in the
/// wrong place of the line. Such pages are read from their picture instead.
bool isArabic(String page) {
  final arabic = RegExp('[\u0600-\u06FF]').allMatches(page).length;
  return arabic > 30 && arabic * 2 > Compact(page).text.length;
}

/// Numbers of [card] that appear nowhere in [layer], the text stored in the PDF file.
List<String> numbersMissing(String card, String layer) {
  final have = {for (final a in amounts(layer)) a.value};
  return [
    for (final a in amounts(card))
      if (!have.contains(a.value) && !((int.tryParse(a.value) ?? 99) <= 12)) a.value
  ];
}

final _refs = RegExp(r'\[\s*\d+(?:\s*[,;–-]\s*\d+)*\s*\]');

/// Places of [quote] in [page] as (start, end) in the original text; empty when it is not
/// there word for word. A quotation may leave out a part with "…".
List<(int, int)> findQuote(String page, String quote) {
  List<(int, int)> search(String page, String quote) {
    final p = Compact(page);
    final parts = [for (final x in quote.split(RegExp(r'…|\.{3}|\[\.\.\.\]'))) Compact(x).text]
      ..removeWhere((x) => x.isEmpty);
    if (parts.fold(0, (s, x) => s + x.length) < 15) return const [];
    final out = <(int, int)>[];
    var from = 0;
    for (final x in parts) {
      if (x.length < 8) return const [];
      final i = p.text.indexOf(x, from);
      if (i < 0) return const [];
      from = i + x.length;
      out.add((p.at[i], p.at[from - 1] + 1));
    }
    return out;
  }

  final exact = search(page, quote);
  if (exact.isNotEmpty) return exact;
  // Reference numbers such as [12] may be missing in the quotation; blanks keep the places right.
  String blank(String s) => s.replaceAllMapped(_refs, (m) => ' ' * m[0]!.length);
  return search(blank(page), blank(quote));
}

/// The words of the book at the places [at] of [page], on one line.
String passage(String page, List<(int, int)> at) => [
      for (final (a, b) in at)
        page
            .substring(a, b)
            .replaceAllMapped(RegExp(r'(\p{L})-\n(\p{Ll})', unicode: true), (m) => '${m[1]}${m[2]}')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim()
    ].join(' … ');

/// Reference numbers such as [12] are no facts.
String withoutReferences(String s) => s.replaceAll(_refs, ' ');

/// A number as written in a card, with the unit directly after it.
typedef Amount = ({String value, String unit});

const _units = <String, (String, String)>{
  // spelling: (dimension, unit)
  'kg': ('mass', 'kg'), 'كغ': ('mass', 'kg'), 'كجم': ('mass', 'kg'), 'كيلوغرام': ('mass', 'kg'),
  'g': ('mass', 'g'), 'غ': ('mass', 'g'), 'غم': ('mass', 'g'), 'غرام': ('mass', 'g'), 'جرام': ('mass', 'g'),
  'mg': ('mass', 'mg'), 'ملغ': ('mass', 'mg'), 'مغ': ('mass', 'mg'), 'ملغم': ('mass', 'mg'), 'مجم': ('mass', 'mg'),
  'ملليغرام': ('mass', 'mg'), 'مليغرام': ('mass', 'mg'),
  'µg': ('mass', 'ug'), 'μg': ('mass', 'ug'), 'ug': ('mass', 'ug'), 'mcg': ('mass', 'ug'), 'مكغ': ('mass', 'ug'),
  'مكغم': ('mass', 'ug'), 'ميكروغرام': ('mass', 'ug'),
  'ng': ('mass', 'ng'),
  'l': ('volume', 'l'), 'لتر': ('volume', 'l'), 'liter': ('volume', 'l'), 'dl': ('volume', 'dl'),
  'ml': ('volume', 'ml'), 'مل': ('volume', 'ml'), 'µl': ('volume', 'ul'), 'μl': ('volume', 'ul'),
  's': ('time', 's'), 'sek': ('time', 's'), 'sekunden': ('time', 's'), 'seconds': ('time', 's'), 'ثانية': ('time', 's'),
  'min': ('time', 'min'), 'minuten': ('time', 'min'), 'minutes': ('time', 'min'), 'دقيقة': ('time', 'min'),
  'دقائق': ('time', 'min'),
  'h': ('time', 'h'), 'std': ('time', 'h'), 'stunden': ('time', 'h'), 'hours': ('time', 'h'), 'ساعة': ('time', 'h'),
  'ساعات': ('time', 'h'),
  'tage': ('time', 'd'), 'tagen': ('time', 'd'), 'days': ('time', 'd'), 'يوم': ('time', 'd'), 'أيام': ('time', 'd'),
  'يوما': ('time', 'd'), 'يوماً': ('time', 'd'),
  'wochen': ('time', 'w'), 'weeks': ('time', 'w'), 'أسابيع': ('time', 'w'), 'أسبوع': ('time', 'w'), 'أسبوعا': ('time', 'w'),
  'monate': ('time', 'm'), 'monaten': ('time', 'm'), 'months': ('time', 'm'), 'أشهر': ('time', 'm'), 'شهر': ('time', 'm'),
  'jahre': ('time', 'y'), 'jahren': ('time', 'y'), 'years': ('time', 'y'), 'سنة': ('time', 'y'),
  'sekunde': ('time', 's'), 'second': ('time', 's'), 'minute': ('time', 'min'), 'stunde': ('time', 'h'), 'hour': ('time', 'h'),
  'tag': ('time', 'd'), 'day': ('time', 'd'), 'woche': ('time', 'w'), 'week': ('time', 'w'), 'monat': ('time', 'm'),
  'month': ('time', 'm'), 'jahr': ('time', 'y'), 'year': ('time', 'y'), 'عام': ('time', 'y'), 'سنوات': ('time', 'y'),
  'mm': ('length', 'mm'), 'cm': ('length', 'cm'), 'm': ('length', 'm'), 'سم': ('length', 'cm'), 'ملم': ('length', 'mm'),
  '%': ('share', '%'), '‰': ('share', '‰'), '°': ('angle', '°'),
  'mol': ('amount', 'mol'), 'mmol': ('amount', 'mmol'), 'µmol': ('amount', 'umol'), 'μmol': ('amount', 'umol'),
  'mmhg': ('pressure', 'mmhg'), 'kpa': ('pressure', 'kpa'), 'cmh2o': ('pressure', 'cmh2o'), 'mbar': ('pressure', 'mbar'),
};

final _amount = RegExp(r'(\d+(?:[.,]\d+)*)(?:\s?([%‰°]|[A-Za-zµμ\u0600-\u06FF\u064B][A-Za-z0-9\u0600-\u06FF]*))?', unicode: true);

/// "0,50" and "0.5" are the same number, and so are "1.000" and "1000"; "1.5" and "15" are not.
String canonicalNumber(String s) {
  if (RegExp(r'^[1-9]\d{0,2}(?:[.,]\d{3})+$').hasMatch(s)) return s.replaceAll(RegExp('[.,]'), '');
  var v = s.replaceAll(',', '.');
  if (v.contains('.')) v = v.replaceFirst(RegExp(r'\.?0+$'), '');
  final t = v.replaceFirst(RegExp(r'^0+(?=\d)'), '');
  return t.isEmpty ? '0' : t;
}

List<Amount> amounts(String text) {
  final s = String.fromCharCodes(text.runes.map(_digit)).replaceAll('٫', '.').replaceAll('٬', '');
  final found = _amount.allMatches(s).toList();
  final out = <Amount>[];
  for (final m in found.reversed) {
    var unit = (m[2] ?? '').toLowerCase();
    // In "5–10 mg" and "5 bis 10 mg" the unit belongs to both numbers.
    if (out.isNotEmpty && _between.hasMatch(s.substring(m.start + m[1]!.length, found[found.length - out.length].start))) {
      unit = out.last.unit;
    }
    out.add((value: canonicalNumber(m[1]!), unit: unit));
  }
  return out.reversed.toList();
}

final _name = RegExp(r'\b([A-Za-z]+)\d+\b');
final _between = RegExp(r'^\s*(?:[-–—−]|bis|to|إلى|الى)\s*$');

/// Numbers of [card] that [source] does not contain, or contains only with another unit
/// (5 mg instead of 5 µg). Small counting numbers without a unit may stand as words in a book.
List<String> wrongNumbers(String card, String source) {
  final spaced = source.replaceAllMapped(RegExp(r'(\d)[ \u00A0\u2009\u202F](?=\d{3}(?!\d))'), (m) => m[1]!);
  final have = <String, Set<String>>{};
  for (final a in [...amounts(source), if (spaced != source) ...amounts(spaced)]) {
    (have[a.value] ??= {}).add(a.unit);
  }
  final wrong = <String>[];
  for (final a in amounts(card)) {
    final units = have[a.value];
    final mine = _units[a.unit];
    if (units == null) {
      final n = int.tryParse(a.value);
      if (n != null && n <= 12 && mine == null) continue;
      wrong.add('${a.value} ${a.unit}'.trim());
    } else if (mine != null && units.every(_units.containsKey) && !units.any((u) => _units[u]!.$2 == mine.$2)) {
      wrong.add('${a.value} ${a.unit}');
    }
  }
  // Names such as CO2 or T4: the letters are there, but with another number.
  final names = {for (final m in _name.allMatches(source)) m[0]!.toLowerCase()};
  for (final m in _name.allMatches(card)) {
    final letters = m[1]!.toLowerCase();
    if (!names.contains(m[0]!.toLowerCase()) && names.any((n) => _name.firstMatch(n)![1] == letters)) wrong.add(m[0]!);
  }
  return wrong;
}

class Outline {
  const Outline(this.title, this.page, [this.children = const []]);
  final String title;

  /// First page, counted from 1; 0 when the entry points nowhere.
  final int page;
  final List<Outline> children;
}

class Chapter {
  const Chapter(this.title, this.from, this.to);
  final String title;
  final int from, to;
  int get pages => to - from + 1;

  Map<String, Object?> toJson() => {'title': title, 'from': from, 'to': to};
  factory Chapter.fromJson(Map<String, Object?> j) => Chapter(j['title'] as String, j['from'] as int, j['to'] as int);
}

final _chapterStart = RegExp(
    r'^\s*((?:Kapitel|Chapter|Teil|Part|Abschnitt|CHAPTER|KAPITEL)\s+(?:\d+|[IVXL]+)\b.*|(?:الفصل|الباب|الوحدة|المحاضرة)\s+\S+.*)',
    multiLine: true);

/// Divides a book: by its own table of contents, else by "Kapitel 3" / «الفصل الثالث» at the
/// top of a page, else into equal parts. [partName] names those, [frontName] the pages before chapter one.
List<Chapter> chaptersOf(List<Outline> outline, List<String> pages,
    {required String Function(int from, int to) partName, required String frontName}) {
  final count = pages.length;
  bool valid(Outline o) => o.page >= 1 && o.page <= count && o.title.trim().isNotEmpty;
  var items = outline.where(valid).toList();
  // A single entry for the whole book, or two parts, say little: go one level down.
  while (items.length < 3 && items.any((o) => o.children.where(valid).length > 1)) {
    items = [for (final o in items) ...o.children.where(valid).length > 1 ? o.children.where(valid) : [o]];
  }
  items = [
    for (final (i, o) in items.indexed)
      ...() {
        final end = i + 1 < items.length ? items[i + 1].page : count;
        final kids = o.children.where(valid).toList();
        if (end - o.page <= 60 || kids.length < 2) return [o];
        return [if (kids.first.page > o.page) Outline(o.title, o.page), ...kids];
      }()
  ];
  if (items.length < 2) {
    items = [
      for (final (i, t) in pages.indexed)
        if (_chapterStart.allMatches(t).length == 1)
          if (_chapterStart.firstMatch(t) case final m? when Compact(t.substring(0, m.start)).text.length < 60)
            Outline(m[1]!.trim().replaceAll(RegExp(r'\s+'), ' '), i + 1)
    ];
    if (items.length < 3) items = const [];
  }
  if (items.isEmpty) {
    const size = 15;
    return [
      for (var a = 1; a <= count; a += size)
        Chapter(partName(a, a + size - 1 > count ? count : a + size - 1), a, a + size - 1 > count ? count : a + size - 1)
    ];
  }
  items.sort((a, b) => a.page.compareTo(b.page));
  int endBefore(Outline next, int from) {
    // A chapter that starts in the middle of a page shares this page with the one before.
    final title = Compact(next.title.replaceFirst(RegExp(r'^[\d.\s]+'), '')).text;
    final at = title.isEmpty ? -1 : Compact(pages[next.page - 1]).text.indexOf(title);
    final end = at > 200 ? next.page : next.page - 1;
    return end < from ? from : end;
  }

  String short(String t) {
    final s = t.trim().replaceAll(RegExp(r'\s+'), ' ');
    return s.length > 90 ? '${s.substring(0, 88)}…' : s;
  }

  final all = [
    if (items.first.page > 1) Chapter(frontName, 1, endBefore(items.first, 1)),
    for (final (i, o) in items.indexed)
      Chapter(short(o.title), o.page, i + 1 < items.length ? endBefore(items[i + 1], o.page) : count),
  ];
  // Hundreds of tiny sections would use up the free allowance: join neighbours.
  if (all.length <= 8 || count / all.length >= 4) return all;
  final joined = <Chapter>[];
  for (final c in all) {
    final l = joined.lastOrNull;
    joined.isNotEmpty && l!.pages < 8 ? joined.last = Chapter(l.title, l.from, c.to) : joined.add(c);
  }
  return joined;
}

/// Page text with the lines of a paragraph joined, so that it can be used elsewhere. Lines are joined only when the
/// sentence plainly goes on; headings, lists and tables keep their lines.
String flowing(String page) {
  final lines = page.split('\n').map((l) => l.trim()).toList();
  final longest = lines.fold(0, (n, l) => l.length > n ? l.length : n);
  final out = StringBuffer();
  for (final (i, line) in lines.indexed) {
    out.write(line);
    if (i == lines.length - 1) break;
    final next = lines[i + 1];
    // A capital letter may open a heading, so then the line must be nearly full.
    final needed = RegExp(r'^\p{Lu}', unicode: true).hasMatch(next) ? 75 : 60;
    final full = line.length * 100 >= longest * needed && !RegExp(r'[.!?؟:;؛]$').hasMatch(line);
    if (RegExp(r'\p{Ll}-$', unicode: true).hasMatch(line) && RegExp(r'^\p{Ll}', unicode: true).hasMatch(next)) {
      // "Zwischen-" + "raum", but "Vor-" + "und Nachteile" keeps its hyphen.
      if (RegExp(r'^(?:und|oder|bzw|and|or)\b').hasMatch(next)) {
        out.write(' ');
      } else {
        final s = '$out';
        out
          ..clear()
          ..write(s.substring(0, s.length - 1));
      }
    } else {
      out.write(full && RegExp('^[\\p{Ll}\\p{Lu}\u0620-\u064A(]', unicode: true).hasMatch(next) ? ' ' : '\n');
    }
  }
  return '$out';
}
