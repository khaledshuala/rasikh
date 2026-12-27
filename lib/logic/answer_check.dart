import 'dart:math' as math;

/// Lower-cases, strips accents, Arabic vowel marks and punctuation, unifies letter variants.
String normalizeAnswer(String s) {
  const from = 'àáâãåāèéêëēìíîïīòóôõōùúûūçñýÿ';
  const to = 'aaaaaaeeeeeiiiiiooooouuuucnyy';
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final i = from.indexOf(c);
    if (i >= 0) {
      b.write(to[i]);
    } else if ((r >= 0x064B && r <= 0x0652) || r == 0x0670 || r == 0x0640) {
      continue;
    } else if (r >= 0x0660 && r <= 0x0669) {
      b.write(r - 0x0660);
    } else {
      b.write(switch (c) {
        'ä' => 'ae',
        'ö' => 'oe',
        'ü' => 'ue',
        'ß' => 'ss',
        'أ' || 'إ' || 'آ' || 'ٱ' => 'ا',
        'ى' => 'ي',
        'ة' => 'ه',
        _ => c,
      });
    }
  }
  return b
      .toString()
      .replaceAll(RegExp(r'\{\{|\}\}|\*|=='), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();
}

int editDistance(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, i);
    for (var j = 1; j <= b.length; j++) {
      cur[j] = math.min(math.min(cur[j - 1], prev[j]) + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
    }
    prev = cur;
  }
  return prev[b.length];
}

enum Verdict { correct, close, wrong }

const _articles = {'der', 'die', 'das', 'ein', 'eine', 'the', 'a', 'an', 'to'};

/// Compares a typed or spoken answer with the expected one. Alternatives are separated by `/`, `;` or a new line.
Verdict checkAnswer(String given, String expected) {
  String strip(String s) {
    final w = normalizeAnswer(s).split(' ');
    return w.length > 1 && _articles.contains(w.first) ? w.skip(1).join(' ') : w.join(' ');
  }

  final g = strip(given);
  if (g.isEmpty) return Verdict.wrong;
  var best = Verdict.wrong;
  for (final option in [expected, ...expected.split(RegExp(r'[/;؛\n]')), expected.replaceAll(RegExp(r'\([^)]*\)'), '')]) {
    final e = strip(option);
    if (e.isEmpty) continue;
    if (e == g) return Verdict.correct;
    // A changed digit is a different answer, never a typing slip.
    final digits = RegExp(r'\d+');
    if (digits.allMatches(e).map((m) => m[0]).join(',') != digits.allMatches(g).map((m) => m[0]).join(',')) continue;
    if (e.length >= 4 && editDistance(e, g) <= math.max(1, e.length ~/ 6)) best = Verdict.close;
  }
  return best;
}
