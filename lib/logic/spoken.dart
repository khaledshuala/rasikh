/// Turns written text into sentences the way a person reads them aloud:
/// numbers, units, signs and abbreviations become words.
library;

import '../ui/markup.dart' show plainText;
import 'number_words.dart';

/// One stretch of speech in one language, followed by [pause].
class SpokenPart {
  const SpokenPart(this.text, this.lang, this.pause);
  final String text;
  final String lang;
  final Duration pause;

  @override
  String toString() => '[$lang ${pause.inMilliseconds}] $text';
}

final _arabicLetter = RegExp('[\u0620-\u064A]');
final _latinLetter = RegExp('[A-Za-zÀ-ɏ]');

/// Best guess of the language of [text].
String guessLanguage(String text) {
  final arabic = _arabicLetter.allMatches(text).length, latin = _latinLetter.allMatches(text).length;
  if (arabic >= latin && arabic > 0) return 'ar';
  final n = ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-zäöüß]+'), ' ')} ';
  final de = RegExp(r'[äöüß]| (?:der|die|das|und|nicht|ist|mit|bei|von|ein|eine|wie|welche|was|nach|oder|im|zu)(?= )')
      .allMatches(n)
      .length;
  final en = RegExp(r' (?:the|and|is|with|for|you|of|what|which|how|to|in|a|an)(?= )').allMatches(n).length;
  return de > en ? 'de-DE' : 'en-US';
}

/// Splits [text] into parts of at most [longest] characters, and at commas and colons already when longer than [good]:
/// the shorter a part, the surer the voice reads it. [lang] is the language of the deck, or empty.
List<SpokenPart> spokenParts(String text, {String lang = '', int longest = 120, int good = 75}) {
  final deck = lang.split('-').first;
  final out = <SpokenPart>[];
  for (final raw in plainText(text).split('\n')) {
    final line = _clean(raw);
    if (!_says(line)) continue;
    final sentences = _sentences(line);
    for (final (i, s) in sentences.indexed) {
      final end = Duration(milliseconds: i == sentences.length - 1 ? 550 : 350);
      final runs = _runs(s, deck);
      for (final (j, (run, l)) in runs.indexed) {
        final pieces = _pieces(speakable(run, l), good, longest);
        for (final (k, p) in pieces.indexed) {
          final last = k == pieces.length - 1;
          out.add(SpokenPart(last && !RegExp(r'[.!?؟:،,;؛]$').hasMatch(p) ? '$p.' : p, l,
              !last ? const Duration(milliseconds: 140) : (j == runs.length - 1 ? end : const Duration(milliseconds: 60))));
        }
      }
    }
  }
  return out;
}

bool _says(String s) => RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(s);

String _clean(String s) {
  // ignore: valid_regexps, the check does not know this Unicode property
  final emoji = RegExp(r'\p{Extended_Pictographic}|\uFE0F', unicode: true);
  var t = s
      .replaceAll(RegExp(r'https?://\S+|www\.\S+'), ' ')
      .replaceAll(RegExp('[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF\u0640]'), '')
      .replaceAll(RegExp('[\u00A0\u2009\u202F]'), ' ')
      .replaceAll(emoji, ' ')
      .replaceAll('٫', '.')
      .replaceAll('٬', '')
      .replaceAll('٪', '%')
      .replaceAll('μ', 'µ')
      .replaceAll('…', '.');
  t = t.replaceAllMapped(RegExp('[٠-٩۰-۹₀-₉]'), (m) {
    final c = m[0]!.codeUnitAt(0);
    return '${c - (c >= 0x2080 ? 0x2080 : c >= 0x06F0 ? 0x06F0 : 0x0660)}';
  });
  return t.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Abbreviations whose dot does not end a sentence.
final _dotted = RegExp(
    r'(?:^|[\s(])(?:z\. ?B|d\. ?h|u\. ?a|v\. ?a|o\. ?g|u\. ?U|i\. ?[vmo]|s\. ?c|p\. ?o|e\. ?g|i\. ?e|bzw|ca|ggf|evtl|max|min|inkl|exkl|sog|Std|Sek|Min|Nr|Abb|Tab|Dr|Prof|vs|approx|Fig|Pat|[a-z]|د|أ)\.$');

List<String> _sentences(String line) {
  final out = <String>[];
  var from = 0;
  for (final m in RegExp(r'[.!?؟]+["»”)]*(?=\s)').allMatches(line)) {
    final s = line.substring(from, m.end);
    if (_dotted.hasMatch(s)) continue;
    // "am 3. Tag": an ordinal, and "1." that opens a list item.
    if (RegExp(r'(?:^|\s)\d{1,2}\.$').hasMatch(s) && (_ordinalNoun.matchAsPrefix(line, m.end + 1) != null || s.trim().length <= 3)) {
      continue;
    }
    if (_says(s)) out.add(s.trim());
    from = m.end;
  }
  final rest = line.substring(from).trim();
  if (_says(rest)) out.add(rest);
  return out;
}

/// The stretches of [s] by language. A few foreign words stay in the sentence around them.
List<(String, String)> _runs(String s, String deck) {
  final latinLang = deck.isEmpty || deck == 'ar' ? guessLanguage(s.replaceAll(_arabicLetter, ' ')).split('-').first : deck;
  final arabic = RegExp('[\u0620-\u065F]+').allMatches(s).length;
  // Units belong to the sentence around them, whatever its language.
  final latin = RegExp('[A-Za-zÀ-ɏ]+').allMatches(s).where((m) => !_unitWord.hasMatch(m[0]!)).length;
  if (arabic == 0) return [(s, latin == 0 && deck.isNotEmpty ? deck : latinLang)];
  final wide = RegExp(r'[A-Za-zÀ-ɏ][A-Za-zÀ-ɏ’-]*(?:[ ,/]+(?:\d+[ ,/]+)?[A-Za-zÀ-ɏ][A-Za-zÀ-ɏ’-]*){3,}');
  final cut = arabic >= latin ? wide : RegExp('[^\u0620-\u065F]*[A-Za-zÀ-ɏ][^\u0620-\u065F]*');
  final out = <(String, String)>[];
  void add(String t, String l) {
    if (_says(t)) out.add((t.trim(), l));
  }

  var from = 0;
  for (final m in cut.allMatches(s)) {
    add(s.substring(from, m.start), 'ar');
    add(m[0]!, latinLang);
    from = m.end;
  }
  add(s.substring(from), 'ar');
  return out;
}

/// Cuts a long sentence where a reader would breathe.
List<String> _pieces(String s, int good, int longest) {
  final out = <String>[];
  var rest = s.trim();
  while (rest.length > good) {
    var at = -1;
    for (final marks in [RegExp('[;؛:] '), RegExp('[,،] '), if (rest.length > longest) ...[RegExp(r' (?=(?:und|oder|weil|dass|and|or|because|that|و|أو|لأن|حيث)\b)'), RegExp(' ')]]) {
      final all = marks.allMatches(rest).where((m) => m.end <= longest && m.end >= good ~/ 4 && m.end <= rest.length - good ~/ 4);
      if (all.isEmpty) continue;
      at = all.last.end;
      break;
    }
    if (at < 0 && rest.length <= longest) break;
    if (at < 0) at = longest;
    out.add(rest.substring(0, at).trim());
    rest = rest.substring(at).trim();
  }
  if (rest.isNotEmpty) out.add(rest);
  return out;
}

// ---- words for signs, units and abbreviations

/// Arabic: singular, dual, plural, feminine. German and English: singular, plural.
class _Unit {
  const _Unit(this.keys, this.ar, this.de, this.en, {this.feminine = false, this.time = false, this.short = false});
  final String keys;
  final (String, String, String) ar;
  final (String, String) de;
  final (String, String) en;
  final bool feminine;

  /// "in the hour" instead of "for each hour".
  final bool time;

  /// A single letter that means a unit only right after a number.
  final bool short;
}

const _units = [
  _Unit('mg|ملغم|ملغ|مغ|ملجم', ('مِلِّيغْرَام', 'مِلِّيغْرَامَيْنِ', 'مِلِّيغْرَامَات'), ('Milligramm', 'Milligramm'), ('milligram', 'milligrams')),
  _Unit('µg|ug|mcg|مكغ|مكغم|ميكروغ', ('مَيْكْرُوغْرَام', 'مَيْكْرُوغْرَامَيْنِ', 'مَيْكْرُوغْرَامَات'), ('Mikrogramm', 'Mikrogramm'),
      ('microgram', 'micrograms')),
  _Unit('ng', ('نَانُوغْرَام', 'نَانُوغْرَامَيْنِ', 'نَانُوغْرَامَات'), ('Nanogramm', 'Nanogramm'), ('nanogram', 'nanograms')),
  _Unit('kg|كغم|كغ|كجم', ('كِيلُوغْرَام', 'كِيلُوغْرَامَيْنِ', 'كِيلُوغْرَامَات'), ('Kilogramm', 'Kilogramm'), ('kilogram', 'kilograms')),
  _Unit('g|غم|غ', ('غِرَام', 'غِرَامَيْنِ', 'غِرَامَات'), ('Gramm', 'Gramm'), ('gram', 'grams'), short: true),
  _Unit('ml|mL|مل', ('مِلِّيلِتْر', 'مِلِّيلِتْرَيْنِ', 'مِلِّيلِتْرَات'), ('Milliliter', 'Milliliter'), ('milliliter', 'milliliters')),
  _Unit('µl|µL', ('مَيْكْرُولِتْر', 'مَيْكْرُولِتْرَيْنِ', 'مَيْكْرُولِتْرَات'), ('Mikroliter', 'Mikroliter'), ('microliter', 'microliters')),
  _Unit('dl|dL|دل', ('دِيسِيلِتْر', 'دِيسِيلِتْرَيْنِ', 'دِيسِيلِتْرَات'), ('Deziliter', 'Deziliter'), ('deciliter', 'deciliters')),
  _Unit('l|L|ل', ('لِتْر', 'لِتْرَيْنِ', 'لِتْرَات'), ('Liter', 'Liter'), ('liter', 'liters'), short: true),
  _Unit('mmHg|mm Hg|ملم زئبقي|مم زئبق|ملم زئبق', ('مِلِّيمِتْر زِئْبَق', 'مِلِّيمِتْرَيْ زِئْبَق', 'مِلِّيمِتْرَات زِئْبَق'),
      ('Millimeter Quecksilbersäule', 'Millimeter Quecksilbersäule'), ('millimeter of mercury', 'millimeters of mercury')),
  _Unit('cmH2O|cm H2O|mbar', ('سَنْتِيمِتْر مَاء', 'سَنْتِيمِتْرَيْ مَاء', 'سَنْتِيمِتْرَات مَاء'), ('Zentimeter Wassersäule', 'Zentimeter Wassersäule'),
      ('centimeter of water', 'centimeters of water')),
  _Unit('kPa', ('كِيلُوبَاسْكَال', 'كِيلُوبَاسْكَال', 'كِيلُوبَاسْكَال'), ('Kilopascal', 'Kilopascal'), ('kilopascal', 'kilopascals')),
  _Unit('mmol', ('مِلِّيمُول', 'مِلِّيمُولَيْنِ', 'مِلِّيمُولَات'), ('Millimol', 'Millimol'), ('millimole', 'millimoles')),
  _Unit('µmol', ('مَيْكْرُومُول', 'مَيْكْرُومُولَيْنِ', 'مَيْكْرُومُولَات'), ('Mikromol', 'Mikromol'), ('micromole', 'micromoles')),
  _Unit('mosmol|mosm', ('مِلِّي أُوسْمُول', 'مِلِّي أُوسْمُول', 'مِلِّي أُوسْمُول'), ('Milliosmol', 'Milliosmol'), ('milliosmole', 'milliosmoles')),
  _Unit('mval|mEq', ('مِلِّي مُكَافِئ', 'مِلِّي مُكَافِئ', 'مِلِّي مُكَافِئ'), ('Millival', 'Millival'), ('milliequivalent', 'milliequivalents')),
  _Unit('I\\.E\\.|I\\. E\\.|IE|IU', ('وَحْدَة دُوَلِيَّة', 'وَحْدَتَيْنِ دُوَلِيَّتَيْنِ', 'وَحَدَات دُوَلِيَّة'),
      ('internationale Einheit', 'internationale Einheiten'), ('international unit', 'international units'),
      feminine: true),
  _Unit('mm|ملم|مم', ('مِلِّيمِتْر', 'مِلِّيمِتْرَيْنِ', 'مِلِّيمِتْرَات'), ('Millimeter', 'Millimeter'), ('millimeter', 'millimeters')),
  _Unit('cm|سم', ('سَنْتِيمِتْر', 'سَنْتِيمِتْرَيْنِ', 'سَنْتِيمِتْرَات'), ('Zentimeter', 'Zentimeter'), ('centimeter', 'centimeters')),
  _Unit('µm', ('مَيْكْرُومِتْر', 'مَيْكْرُومِتْرَيْنِ', 'مَيْكْرُومِتْرَات'), ('Mikrometer', 'Mikrometer'), ('micrometer', 'micrometers')),
  _Unit('km|كم', ('كِيلُومِتْر', 'كِيلُومِتْرَيْنِ', 'كِيلُومِتْرَات'), ('Kilometer', 'Kilometer'), ('kilometer', 'kilometers')),
  _Unit('m²|m2|م²|م2', ('مِتْر مُرَبَّع', 'مِتْرَيْنِ مُرَبَّعَيْنِ', 'أَمْتَار مُرَبَّعَة'), ('Quadratmeter', 'Quadratmeter'),
      ('square meter', 'square meters')),
  _Unit('m|م', ('مِتْر', 'مِتْرَيْنِ', 'أَمْتَار'), ('Meter', 'Meter'), ('meter', 'meters'), short: true),
  _Unit('msec|ms', ('مِلِّي ثَانِيَة', 'مِلِّي ثَانِيَة', 'مِلِّي ثَانِيَة'), ('Millisekunde', 'Millisekunden'), ('millisecond', 'milliseconds'),
      feminine: true),
  _Unit('sec|sek|Sek\\.|Sek|s|ث', ('ثَانِيَة', 'ثَانِيَتَيْنِ', 'ثَوَانٍ'), ('Sekunde', 'Sekunden'), ('second', 'seconds'),
      feminine: true, time: true, short: true),
  _Unit('min|Min\\.|Min|د', ('دَقِيقَة', 'دَقِيقَتَيْنِ', 'دَقَائِق'), ('Minute', 'Minuten'), ('minute', 'minutes'),
      feminine: true, time: true, short: true),
  _Unit('Std\\.|Std|hrs|hr|h|سا', ('سَاعَة', 'سَاعَتَيْنِ', 'سَاعَات'), ('Stunde', 'Stunden'), ('hour', 'hours'),
      feminine: true, time: true, short: true),
  _Unit('d', ('يَوْم', 'يَوْمَيْنِ', 'أَيَّام'), ('Tag', 'Tage'), ('day', 'days'), time: true, short: true),
  _Unit('°C|°', ('دَرَجَة مِئَوِيَّة', 'دَرَجَتَيْنِ مِئَوِيَّتَيْنِ', 'دَرَجَات مِئَوِيَّة'), ('Grad', 'Grad'), ('degree', 'degrees'),
      feminine: true),
  _Unit('bpm', ('نَبْضَة فِي الدَّقِيقَة', 'نَبْضَتَيْنِ فِي الدَّقِيقَة', 'نَبَضَات فِي الدَّقِيقَة'), ('Schlag pro Minute', 'Schläge pro Minute'),
      ('beat per minute', 'beats per minute'),
      feminine: true),
  _Unit('kcal', ('كِيلُو كَالُورِي', 'كِيلُو كَالُورِي', 'كِيلُو كَالُورِي'), ('Kilokalorie', 'Kilokalorien'), ('kilocalorie', 'kilocalories')),
  _Unit('Hz', ('هِرْتْز', 'هِرْتْز', 'هِرْتْز'), ('Hertz', 'Hertz'), ('hertz', 'hertz')),
  _Unit('mA', ('مِلِّي أَمْبِير', 'مِلِّي أَمْبِير', 'مِلِّي أَمْبِير'), ('Milliampere', 'Milliampere'), ('milliampere', 'milliamperes')),
  _Unit('mV', ('مِلِّي فُولْت', 'مِلِّي فُولْت', 'مِلِّي فُولْت'), ('Millivolt', 'Millivolt'), ('millivolt', 'millivolts')),
  _Unit('J', ('جُول', 'جُول', 'جُول'), ('Joule', 'Joule'), ('joule', 'joules'), short: true),
];

final _unitAlternatives = () {
  final keys = [for (final u in _units) ...u.keys.split('|')]..sort((a, b) => b.length - a.length);
  return keys.join('|');
}();

const _wordChar = 'A-Za-zÀ-ɏ\u0620-\u065F0-9';
final _unitWord = RegExp('^(?:$_unitAlternatives)\$');
final _afterNumber = RegExp('^ ?($_unitAlternatives)((?: ?/ ?(?:$_unitAlternatives|KG|Kg)(?![$_wordChar]))*)(?![$_wordChar])');
final _unitPair = RegExp('(?<![$_wordChar/])($_unitAlternatives)((?: ?/ ?(?:$_unitAlternatives)(?![$_wordChar]))+)(?![$_wordChar])');

_Unit _unitOf(String key) =>
    _units.firstWhere((u) => u.keys.replaceAll('\\', '').split('|').contains(key), orElse: () => _units.firstWhere((u) => u.keys.startsWith('kg')));

String _per(String chain, String lang) => [
      for (final k in chain.split('/').map((k) => k.trim()).where((k) => k.isNotEmpty))
        switch (lang) {
          'de' => ' pro ${_unitOf(k).de.$1}',
          'en' => ' per ${_unitOf(k).en.$1}',
          _ => _unitOf(k).time ? ' فِي ال${_unitOf(k).ar.$1}' : ' لِكُلِّ ${_unitOf(k).ar.$1}',
        }
    ].join();

/// [whole] is null for a decimal number.
String _withUnit(String number, int? whole, _Unit u, String lang) {
  if (lang == 'de') {
    final n = whole == 1 ? (u.de.$1.endsWith('e') || u.de.$1.endsWith('t') && u.feminine ? 'eine' : 'ein') : number;
    return '$n ${whole == 1 ? u.de.$1 : u.de.$2}';
  }
  if (lang == 'en') return '$number ${whole == 1 ? u.en.$1 : u.en.$2}';
  final (one, two, few) = u.ar;
  if (whole == null) return '$number $one';
  final n = integerWords(whole, 'ar', feminine: u.feminine);
  return switch (arabicCount(whole)) {
    ArabicCount.one => '$one $n',
    ArabicCount.two => two,
    ArabicCount.few => '$n $few',
    // The first word of the unit takes the accusative: عشرين ملّيغرامًا.
    ArabicCount.many => '$n ${one.replaceFirstMapped(RegExp(r'^\S+'), (m) => m[0]!.endsWith('ة') ? '${m[0]}ً' : '${m[0]}ًا')}',
    ArabicCount.plain => '$n $one',
  };
}

final _ordinalNoun = RegExp(
    '(?:Tag|Woche|Monat|Jahr|Lebens|Stunde|Grad|Stadium|Rippe|ICR|Interkostal|Wahl|Schritt|Generation|Trimenon|Hirnnerv|Hals|Lenden|Brust|Januar|Februar|März|April|Mai|Juni|Juli|August|September|Oktober|November|Dezember)');

String _germanOrdinal(int n, bool inflected) {
  final stem = switch (n) { 1 => 'ers', 3 => 'drit', 7 => 'sieb', 8 => 'ach', < 20 => integerWords(n, 'de'), _ => '${integerWords(n, 'de')}s' };
  return '${stem}te${inflected ? 'n' : ''}';
}

const _englishOrdinals = {
  '1st': 'first', '2nd': 'second', '3rd': 'third', '4th': 'fourth', '5th': 'fifth', '6th': 'sixth', '7th': 'seventh', //
  '8th': 'eighth', '9th': 'ninth', '10th': 'tenth', '11th': 'eleventh', '12th': 'twelfth', '20th': 'twentieth',
};

/// Arabic plurals after 3 to 10 whose singular is feminine, and those in "-āt" whose singular is not.
const _feminine = {'دقائق', 'ثوان', 'ثواني', 'مراحل', 'نقاط', 'طرق', 'سنين', 'ليال', 'ليالي', 'شرائح', 'عيون', 'غرف', 'جرع', 'مناطق', 'حجر', 'فئات'};
const _masculine = {
  'اختبارات', 'قياسات', 'إجراءات', 'علاجات', 'احتمالات', 'مستويات', 'تفاعلات', 'لترات', 'غرامات', 'مليغرامات', //
  'ملليغرامات', 'كيلوغرامات', 'سنتيمترات', 'مليمترات', 'أنواع', 'أسابيع', 'أيام', 'أشهر', 'اضطرابات', 'التهابات', 'مضادات', 'امتحانات',
};

bool _isFeminine(String next) {
  final w = next.replaceAll(RegExp('[\u064B-\u0652]'), '').replaceFirst(RegExp('^ال'), '');
  return _feminine.contains(w) || w.endsWith('ة') || (w.endsWith('ات') && !_masculine.contains(w));
}

const _signs = {
  '≥': ('größer oder gleich', 'greater than or equal to', 'أَكْبَر مِنْ أَوْ يُسَاوِي'),
  '≤': ('kleiner oder gleich', 'less than or equal to', 'أَصْغَر مِنْ أَوْ يُسَاوِي'),
  '>': ('größer als', 'greater than', 'أَكْبَر مِنْ'),
  '<': ('kleiner als', 'less than', 'أَصْغَر مِنْ'),
  '±': ('plus minus', 'plus or minus', 'زَائِد أَوْ نَاقِص'),
  '≈': ('ungefähr', 'approximately', 'حَوَالَيْ'),
  '~': ('ungefähr', 'approximately', 'حَوَالَيْ'),
  '=': ('gleich', 'equals', 'يُسَاوِي'),
  '×': ('mal', 'times', 'ضَرْب'),
  '+': ('plus', 'plus', 'زَائِد'),
  '&': ('und', 'and', 'وَ'),
  '%': ('Prozent', 'percent', 'بِالْمِئَة'),
  '‰': ('Promille', 'per mille', 'بِالْأَلْف'),
  '↑': ('erhöht', 'increased', 'مُرْتَفِع'),
  '↓': ('erniedrigt', 'decreased', 'مُنْخَفِض'),
  'α': ('Alpha', 'alpha', 'أَلْفَا'),
  'β': ('Beta', 'beta', 'بِيتَا'),
  'γ': ('Gamma', 'gamma', 'غَامَا'),
  'δ': ('Delta', 'delta', 'دِلْتَا'),
  'κ': ('Kappa', 'kappa', 'كَابَا'),
};

String _sign(String s, String lang) => switch (lang) { 'de' => _signs[s]!.$1, 'en' => _signs[s]!.$2, _ => _signs[s]!.$3 };

final _abbreviations = {
  'de': [
    (r'z\. ?B\.', 'zum Beispiel'), (r'd\. ?h\.', 'das heißt'), (r'u\. ?a\.', 'unter anderem'), (r'v\. ?a\.', 'vor allem'), //
    (r'o\. ?g\.', 'oben genannt'), (r'u\. ?U\.', 'unter Umständen'), (r'bzw\.', 'beziehungsweise'), (r'ca\.', 'circa'),
    (r'ggf\.', 'gegebenenfalls'), (r'evtl\.', 'eventuell'), (r'inkl\.', 'inklusive'), (r'exkl\.', 'exklusive'), (r'sog\.', 'sogenannt'),
    (r'max\.', 'maximal'), (r'min\.', 'minimal'), (r'usw\.', 'und so weiter'), (r'etc\.', 'et cetera'), (r'vs\.?', 'versus'),
    (r'Pat\.', 'Patient'), (r'Nr\.', 'Nummer'), (r'Abb\.', 'Abbildung'), (r'Tab\.', 'Tabelle'), (r'Dr\.', 'Doktor'), (r'Prof\.', 'Professor'),
    (r'i\. ?v\.', 'intravenös'), (r'i\. ?m\.', 'intramuskulär'), (r'i\. ?o\.', 'intraossär'), (r's\. ?c\.', 'subkutan'), (r'p\. ?o\.', 'per os'),
  ],
  'en': [
    (r'e\. ?g\.', 'for example'), (r'i\. ?e\.', 'that is'), (r'etc\.', 'et cetera'), (r'vs\.?', 'versus'), (r'approx\.', 'approximately'), //
    (r'Dr\.', 'Doctor'), (r'Fig\.', 'figure'), (r'max\.', 'maximum'), (r'min\.', 'minimum'),
    (r'i\. ?v\.|IV(?! ?\d)', 'intravenous'), (r'i\. ?m\.', 'intramuscular'), (r's\. ?c\.', 'subcutaneous'), (r'p\. ?o\.', 'by mouth'),
  ],
  'ar': [
    (r'i\. ?v\.|IV', 'وَرِيدِيًّا'), (r'i\. ?m\.', 'عَضَلِيًّا'), (r's\. ?c\.', 'تَحْتَ الْجِلْد'), (r'p\. ?o\.', 'عَنْ طَرِيقِ الْفَم'), //
    (r'z\. ?B\.|e\. ?g\.', 'مَثَلًا'), (r'إلخ\.?', 'إِلَى آخِرِه'), (r'د\.(?= )', 'الدُّكْتُور'), (r'vs\.?', 'مُقَابِل'),
  ],
};

const _roman = {
  'I': 1, 'II': 2, 'III': 3, 'IV': 4, 'V': 5, 'VI': 6, 'VII': 7, 'VIII': 8, 'IX': 9, 'X': 10, 'XI': 11, 'XII': 12, 'XIII': 13, //
};
final _romanAfter = RegExp(
    '(ASA|NYHA|CCS|Typ|Typs|Type|Grad|Grades|Grade|Klasse|Class|Stadium|Stage|Phase|Faktor|Factor|Mallampati|Hirnnerv|النمط|نمط|الدرجة|درجة|الصنف|صنف|الفئة|فئة|المرحلة|مرحلة|العامل|عامل|النوع|نوع)'
    '((?: |-)(?:X{0,1}(?:IX|IV|V?I{0,3})))(?![A-Za-z])');

/// Capital-letter words that are read as words, not letter by letter.
const _asWords = {'AIDS', 'COVID', 'NATO', 'SIRS', 'DOAK', 'NOAK', 'DOAC', 'NOAC', 'BIPAP', 'PEEP', 'TIVA', 'TRALI', 'HELLP', 'APGAR', 'SARS'};

/// [s] with everything written out as words of [lang]. Languages without rules here stay as they are.
String speakable(String s, String lang) {
  var t = s;
  if (!spokenLanguages.contains(lang)) return t;
  for (final (from, to) in _abbreviations[lang]!) {
    t = t.replaceAllMapped(RegExp('(?<![$_wordChar])(?<!\\d )(?:$from)(?![$_wordChar])'), (m) {
      // The dot also ended the sentence.
      final last = m.end == t.length && m[0]!.endsWith('.');
      return last ? '$to.' : to;
    });
  }
  t = t.replaceAllMapped(_romanAfter, (m) {
    final n = _roman[m[2]!.substring(1)];
    return n == null ? m[0]! : '${m[1]} $n';
  });
  t = _capitals(t, lang);
  t = _numbers(t, lang);
  t = t.replaceAllMapped(_unitPair, (m) {
    final u = _unitOf(m[1]!);
    return '${switch (lang) { 'de' => u.de.$2, 'en' => u.en.$2, _ => u.ar.$1 }}${_per(m[2]!, lang)}';
  });
  t = t.replaceAllMapped(RegExp('[${_signs.keys.join()}]'), (m) => ' ${_sign(m[0]!, lang)} ');
  final comma = lang == 'ar' ? '،' : ',';
  return t
      .replaceAll(RegExp(r'\s*[()\[\]{}«»„“”"]\s*(?=[.,،;؛:!?؟]|$)'), '')
      .replaceAll(RegExp(r'^\s*[()\[\]{}«»„“”"]\s*'), '')
      .replaceAll(RegExp(r'\s*[(){}\[\]]\s*'), '$comma ')
      .replaceAll(RegExp('[«»„“”"]'), '')
      .replaceAll(RegExp(r'\s*(?:→|⇒|–|—| - |/|\|)\s*'), '$comma ')
      .replaceAll(RegExp(r'[*_#^\\•·]'), ' ')
      .replaceAllMapped(RegExp(r'\s+([.,،;؛:!?؟])'), (m) => m[1]!)
      .replaceAllMapped(RegExp(r'([,،;؛:])(?:\s*[,،])+'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// EKG becomes "E K G", SpO2 "S P O 2". A heading in capitals stays a sentence.
String _capitals(String t, String lang) {
  final letters = t.replaceAll(RegExp('[^A-Za-zÄÖÜäöüß]'), '');
  if (letters.length > 6 && letters == letters.toUpperCase() && !_arabicLetter.hasMatch(t) && t.contains(' ')) return t.toLowerCase();
  // The unit after a number is not an abbreviation.
  return t.replaceAllMapped(RegExp('(?<![$_wordChar])([A-Za-zÄÖÜ]*[A-ZÄÖÜ][A-Za-zÄÖÜ]*)(\\d{0,2})([a-z]?)(?![$_wordChar])'), (m) {
    final word = m[1]!, digits = m[2]!, tail = m[3]!;
    final before = t.substring(0, m.start);
    if (RegExp('\\d ?\$').hasMatch(before) && RegExp('^(?:$_unitAlternatives)\$').hasMatch(m[0]!)) return m[0]!;
    final plural = digits.isEmpty && RegExp(r'^[A-ZÄÖÜ]{2,5}s$').hasMatch(word);
    final caps = RegExp(r'^[A-ZÄÖÜ]{2,5}$').hasMatch(word) || plural;
    final formula = digits.isNotEmpty && word.length <= 5 && RegExp(r'^(?:[A-Z]|[A-Za-z]*[A-Z][A-Za-z]*[A-Z]|[A-Z][a-z]?[A-Z]?|[a-z]{1,2}[A-Z]+)$').hasMatch(word);
    if (!caps && !formula || _asWords.contains(word)) return m[0]!;
    final core = plural ? word.substring(0, word.length - 1) : word;
    return [
      ...core.toUpperCase().split(''),
      if (digits.isNotEmpty) digits,
      if (tail.isNotEmpty) tail.toUpperCase(),
    ].join(' ') + (plural ? 's' : '');
  });
}

final _number = RegExp(r'\d+(?:[.,]\d+)*');

/// The value of a written number: whole part and decimals.
(int, String)? _parse(String s, String lang) {
  final parts = s.split(RegExp('[.,]'));
  if (parts.length == 1) return s.length > 15 ? null : (int.parse(s), '');
  final sign = s[parts[0].length];
  final grouped = parts.skip(1).every((p) => p.length == 3) && parts[0].length <= 3 && parts[0] != '0';
  if (parts.length > 2) return grouped ? (int.parse(parts.join()), '') : null;
  final groupSign = switch (lang) { 'de' => sign == '.', 'en' => sign == ',', _ => sign == ',' || parts[1] == '000' };
  if (grouped && groupSign) return (int.parse(parts.join()), '');
  return (int.parse(parts[0]), parts[1]);
}

String _numbers(String text, String lang) {
  final to = switch (lang) { 'de' => 'bis', 'en' => 'to', _ => 'إِلَى' };
  var t = text;
  if (lang == 'en') t = t.replaceAllMapped(RegExp(r'\b\d{1,2}(?:st|nd|rd|th)\b'), (m) => _englishOrdinals[m[0]] ?? m[0]!);
  if (lang == 'de') {
    t = t.replaceAllMapped(RegExp('(?:(\\S+) )?(?<!\\d)(\\d{1,2})\\. (?=${_ordinalNoun.pattern})'), (m) {
      final before = m[1];
      final inflected = before != null && RegExp(r'^(?:am|dem|der|des|zum|beim|im|vom|den|ab|zur|vor|bis|nach|ins)$', caseSensitive: false).hasMatch(before);
      return '${before == null ? '' : '$before '}${_germanOrdinal(int.parse(m[2]!), inflected)} ';
    });
    t = t.replaceAllMapped(RegExp(r'\b(\d{1,2}):(\d{2})(?= Uhr)'), (m) => m[1]!).replaceAllMapped(RegExp(r'(\d) Uhr'), (m) => '${m[1]} Uhr');
  }
  t = t
      .replaceAllMapped(RegExp(r'(?<![\d-])(\d[\d.,]*)( ?%)?\s*[–—-]\s*(?=\d[\d.,]*(?![\d-]))'), (m) => '${m[1]} $to ')
      .replaceAllMapped(RegExp(r'(\d) ?: ?(?=\d)'), (m) => '${m[1]} ${switch (lang) { 'de' => 'zu', 'en' => 'to', _ => 'إِلَى' }} ')
      .replaceAllMapped(RegExp(r'(?<=\d)[x×](?=\d)| x (?=\d)'), (_) => ' × ')
      .replaceAllMapped(RegExp(r'(^|[\s(])[-−](?=\d)'), (m) => '${m[1]}${switch (lang) { 'de' => 'minus', 'en' => 'minus', _ => 'نَاقِص' }} ')
      .replaceAllMapped(RegExp(r'^(\d{1,2})[.)] '), (m) => '${m[1]}: ');
  final out = StringBuffer();
  var at = 0;
  for (final m in _number.allMatches(t)) {
    if (m.start < at) continue;
    out.write(t.substring(at, m.start));
    // Letters stuck to a number: "Q10", "5er".
    if (out.isNotEmpty && RegExp('[A-Za-zÀ-ɏ]\$').hasMatch(out.toString())) out.write(' ');
    at = m.end;
    final value = _parse(m[0]!, lang);
    if (value == null) {
      out.write([for (final d in m[0]!.replaceAll(RegExp(r'\D'), '').split('')) integerWords(int.parse(d), lang)].join(' '));
      continue;
    }
    final (whole, digits) = value;
    final rest = t.substring(at);
    final unit = _afterNumber.firstMatch(rest);
    if (unit != null) {
      final u = _unitOf(unit[1]!);
      final number = digits.isEmpty ? integerWords(whole, lang) : decimalWords(whole, digits, lang);
      out
        ..write(_withUnit(number, digits.isEmpty ? whole : null, u, lang))
        ..write(_per(unit[2]!, lang));
      at += unit.end;
      // "5 min." ends the abbreviation, not always the sentence.
      if (at < t.length - 1 && t[at] == '.' && RegExp('^\\. [a-zäöü,]').hasMatch(t.substring(at))) at++;
      continue;
    }
    if (digits.isNotEmpty) {
      out.write(decimalWords(whole, digits, lang));
    } else {
      final next = lang == 'ar' ? RegExp('^ ([\u0620-\u0652]+)').firstMatch(rest)?.group(1) : null;
      out.write(integerWords(whole, lang, feminine: next != null && _isFeminine(next)));
    }
    if (rest.isNotEmpty && RegExp('^[A-Za-zÀ-ɏ\u0620-\u064A]').hasMatch(rest)) out.write(' ');
  }
  out.write(t.substring(at));
  return out.toString();
}

/// Cuts [text] into pieces of at most [longest] characters, at the end of a sentence or line where there is one.
List<String> pieces(String text, int longest) {
  final out = <String>[];
  var rest = text.trim();
  while (rest.length > longest) {
    final head = rest.substring(0, longest);
    var at = head.lastIndexOf(RegExp(r'[.!?؟\n](?=\s)'));
    if (at < longest ~/ 4) at = head.lastIndexOf(RegExp(r'\s'));
    if (at < longest ~/ 4) at = longest - 1;
    out.add(rest.substring(0, at + 1).trim());
    rest = rest.substring(at + 1).trim();
  }
  if (rest.isNotEmpty) out.add(rest);
  return out;
}
