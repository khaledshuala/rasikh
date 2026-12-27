/// Numbers as words, so that every voice reads them the same and right.
library;

const _de = [
  'null', 'eins', 'zwei', 'drei', 'vier', 'fünf', 'sechs', 'sieben', 'acht', 'neun', 'zehn', //
  'elf', 'zwölf', 'dreizehn', 'vierzehn', 'fünfzehn', 'sechzehn', 'siebzehn', 'achtzehn', 'neunzehn',
];
const _deTens = ['', '', 'zwanzig', 'dreißig', 'vierzig', 'fünfzig', 'sechzig', 'siebzig', 'achtzig', 'neunzig'];

const _en = [
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', //
  'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen',
];
const _enTens = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];

/// Forms used with a masculine noun, then with a feminine one.
const _ar = [
  ['صِفْر', 'وَاحِد', 'اثْنَيْنِ', 'ثَلَاثَة', 'أَرْبَعَة', 'خَمْسَة', 'سِتَّة', 'سَبْعَة', 'ثَمَانِيَة', 'تِسْعَة', 'عَشَرَة'],
  ['صِفْر', 'وَاحِدَة', 'اثْنَتَيْنِ', 'ثَلَاث', 'أَرْبَع', 'خَمْس', 'سِتّ', 'سَبْع', 'ثَمَانِي', 'تِسْع', 'عَشْر'],
];
const _arTens = ['', '', 'عِشْرِينَ', 'ثَلَاثِينَ', 'أَرْبَعِينَ', 'خَمْسِينَ', 'سِتِّينَ', 'سَبْعِينَ', 'ثَمَانِينَ', 'تِسْعِينَ'];

/// Languages whose numbers, units and abbreviations are written out here.
const spokenLanguages = {'ar', 'de', 'en'};

/// The largest number that is read as a whole; longer ones are read digit by digit.
const _largest = 999999999;

String integerWords(int n, String lang, {bool feminine = false}) => switch (lang) {
      _ when n > _largest => '$n'.split('').map((d) => integerWords(int.parse(d), lang)).join(' '),
      'de' => _german(n),
      'en' => _english(n),
      _ => _arabic(n, feminine),
    };

/// [whole] and the digits after the decimal sign, e.g. 1 and "25".
String decimalWords(int whole, String digits, String lang) {
  final sign = switch (lang) { 'de' => 'Komma', 'en' => 'point', _ => 'فَاصِلَة' };
  // Arabic reads 1.25 as "one, twenty-five"; German and English name each digit.
  final asNumber = lang == 'ar' && digits.length <= 2 && !digits.startsWith('0');
  final rest =
      asNumber ? integerWords(int.parse(digits), lang) : [for (final d in digits.split('')) integerWords(int.parse(d), lang)].join(' ');
  return '${integerWords(whole, lang)} $sign $rest';
}

String _german(int n, {bool one = false}) {
  // "ein" inside a longer word, "eins" at its end.
  if (n < 20) return n == 1 && one ? 'ein' : _de[n];
  if (n < 100) return '${n % 10 == 0 ? '' : '${_german(n % 10, one: true)}und'}${_deTens[n ~/ 10]}';
  if (n < 1000) return '${_german(n ~/ 100, one: true)}hundert${n % 100 == 0 ? '' : _german(n % 100)}';
  if (n < 1000000) return '${_german(n ~/ 1000, one: true)}tausend${n % 1000 == 0 ? '' : _german(n % 1000)}';
  final m = n ~/ 1000000, rest = n % 1000000;
  return '${m == 1 ? 'eine Million' : '${_german(m)} Millionen'}${rest == 0 ? '' : ' ${_german(rest)}'}';
}

String _english(int n) {
  String and(int rest) => rest == 0 ? '' : ' ${_english(rest)}';
  if (n < 20) return _en[n];
  if (n < 100) return '${_enTens[n ~/ 10]}${n % 10 == 0 ? '' : '-${_en[n % 10]}'}';
  if (n < 1000) return '${_en[n ~/ 100]} hundred${and(n % 100)}';
  if (n < 1000000) return '${_english(n ~/ 1000)} thousand${and(n % 1000)}';
  return '${_english(n ~/ 1000000)} million${and(n % 1000000)}';
}

String _arabic(int n, bool feminine) {
  final f = feminine ? 1 : 0;
  if (n <= 10) return _ar[f][n];
  if (n == 11) return feminine ? 'إِحْدَى عَشْرَةَ' : 'أَحَدَ عَشَرَ';
  if (n == 12) return feminine ? 'اثْنَتَيْ عَشْرَةَ' : 'اثْنَيْ عَشَرَ';
  if (n < 20) return '${_ar[f][n - 10]}${feminine && n == 18 ? '' : '\u064E'} ${feminine ? 'عَشْرَةَ' : 'عَشَرَ'}';
  if (n < 100) return '${n % 10 == 0 ? '' : '${_ar[f][n % 10]} وَ'}${_arTens[n ~/ 10]}';
  String big(int count, String one, String two, String few, String many) => switch (count) {
        1 => one,
        2 => two,
        _ when count % 100 >= 3 && count % 100 <= 10 => '${_arabic(count, false)} $few',
        _ when count % 100 >= 11 => '${_arabic(count, false)} $many',
        _ => '${_arabic(count, false)} $one',
      };
  final (part, step) = switch (n) {
    < 1000 => (
        switch (n ~/ 100) { 1 => 'مِئَة', 2 => 'مِئَتَيْنِ', 8 => 'ثَمَانِمِئَة', final h => '${_ar[1][h]}ُمِئَة' },
        100
      ),
    < 1000000 => (big(n ~/ 1000, 'أَلْف', 'أَلْفَيْنِ', 'آلَاف', 'أَلْفًا'), 1000),
    _ => (big(n ~/ 1000000, 'مِلْيُون', 'مِلْيُونَيْنِ', 'مَلَايِين', 'مِلْيُونًا'), 1000000),
  };
  return n % step == 0 ? part : '$part وَ${_arabic(n % step, feminine)}';
}

/// Which form an Arabic noun takes after [n].
enum ArabicCount { one, two, few, many, plain }

ArabicCount arabicCount(int n) => switch (n % 100) {
      _ when n == 1 => ArabicCount.one,
      _ when n == 2 => ArabicCount.two,
      >= 3 && <= 10 => ArabicCount.few,
      >= 11 => ArabicCount.many,
      _ => ArabicCount.plain,
    };
