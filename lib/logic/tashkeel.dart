/// Arabic vowel marks for reading aloud. The text on the cards is never changed.
library;

import 'package:unorm_dart/unorm_dart.dart' as unorm;

final _vowel = RegExp('[\u064B-\u0650\u0652\u0670]');
const _shadda = '\u0651';
final _hamza = RegExp('[\u0653-\u0655]');
final _mark = RegExp('[\u064B-\u0655\u0670]');
final _letter = RegExp('[\u0621-\u064A]');
final _defined = RegExp('(?<![\u0621-\u0652])([يت])عرف(?=[^.!؟]{1,80} بأن)');
const _sun = 'تثدذرزسشصضطظلن';

/// One letter and the marks written on it.
class _Letter {
  _Letter(this.base, this.marks);
  final String base;
  String marks;

  String? get vowel => _vowel.stringMatch(marks);
  bool get doubled => marks.contains(_shadda);
  String get hamza => _hamza.stringMatch(marks) ?? '';
}

List<_Letter> _split(String text) {
  final out = <_Letter>[];
  for (final c in unorm.nfd(text).split('')) {
    if (_mark.hasMatch(c)) {
      if (out.isNotEmpty) out.last.marks += c;
    } else {
      out.add(_Letter(c, ''));
    }
  }
  return out;
}

/// Adds the vowels a trained reader would say.
class Tashkeel {
  Tashkeel({required Map<String, int> letters, required Map<String, int> marks, required String words, required this.predict})
      : _ids = letters,
        _marks = {for (final e in marks.entries) e.value: e.key} {
    for (final line in words.split('\n')) {
      final w = line.trim();
      if (w.isEmpty || w.startsWith('#')) continue;
      _learn(w);
      if (w.endsWith('ي$_shadda')) _learn('$w\u064Eة');
    }
  }

  final Map<String, int> _ids;
  final Map<int, String> _marks;
  final _words = <String, List<_Letter>>{};

  /// The model: one class of marks for each letter.
  final List<int> Function(List<int> ids) predict;

  void _learn(String word) {
    final l = _split(word);
    _words[l.map((x) => x.base + x.hamza).join()] = l;
  }

  /// Marks written in [text] are kept; only missing ones are added.
  String add(String text) {
    // "X is defined as": the model takes it for "knows".
    final given = _split(text.replaceAllMapped(_defined, (m) => '${m[1]}\u064Fع\u064Eر\u064E$_shaddaف'));
    if (!given.any((l) => _letter.hasMatch(l.base))) return text;
    final classes = predict([for (final l in given) _ids[l.base] ?? _ids['<UNK>'] ?? 1]);
    final said = [
      for (final (i, l) in given.indexed) _Letter(l.base, _letter.hasMatch(l.base) ? _marks[classes[i]] ?? '' : ''),
    ];
    for (var i = 0; i < said.length;) {
      if (!_letter.hasMatch(said[i].base)) {
        i++;
        continue;
      }
      var end = i;
      while (end < said.length && _letter.hasMatch(said[end].base)) {
        end++;
      }
      _correct(given.sublist(i, end), said.sublist(i, end));
      // Before a number, which comes with its vowels, no "n" is heard: بجرعةِ واحد.
      final next = given.indexWhere((l) => _letter.hasMatch(l.base), end), tail = said[end - 1];
      if (next == end + 1 && given[next].vowel != null) {
        tail.marks = tail.marks.replaceAll('\u064D', '\u0650').replaceAll('\u064C', '\u064F');
      }
      i = end;
    }
    final out = StringBuffer();
    for (final (i, l) in given.indexed) {
      out.write(l.base);
      if (!_letter.hasMatch(l.base)) continue;
      final p = said[i];
      final own = l.vowel != null || l.doubled;
      // The model may restore a hamza left out on an alef, nothing else.
      out.write(l.hamza.isNotEmpty ? l.hamza : (l.base == 'ا' && !own ? p.hamza : ''));
      if (l.doubled || (l.vowel == null && p.doubled)) out.write(_shadda);
      out.write(l.vowel ?? p.vowel ?? '');
    }
    return unorm.nfc(_pause(out.toString()));
  }

  /// Puts the vowels of a known word on [said], behind any of the prefixes و ف ب ك ل ال.
  void _correct(List<_Letter> given, List<_Letter> said) {
    final bare = given.map((l) => l.base + l.hamza).toList();
    for (final m in const ['', 'ال', 'و', 'ف', 'ب', 'ك', 'ل', 'وال', 'فال', 'بال', 'كال', 'لل', 'وب', 'ول', 'وبال', 'ولل', 'فلل']) {
      if (!bare.join().startsWith(m) || m.length >= bare.length) continue;
      final word = _words[bare.skip(m.length).join()];
      if (word == null) continue;
      for (final (j, w) in word.indexed) {
        final s = said[m.length + j];
        final last = j == word.length - 1;
        s.marks = '${s.hamza}${w.doubled ? _shadda : ''}${last ? s.vowel ?? '' : w.vowel ?? ''}';
      }
      if (m.endsWith('ال') || m.endsWith('لل')) {
        final first = said[m.length], sun = _sun.contains(first.base);
        if (sun && !first.doubled) first.marks += _shadda;
        // "al-istiqlāb": the lam takes the vowel of a silent alef.
        final silent = first.base == 'ا' && first.hamza.isEmpty && word.length > 1 && word[1].vowel == '\u0652';
        said[m.length - 1].marks = sun ? '' : (silent ? '\u0650' : '\u0652');
      }
      return;
    }
  }

  /// Before a pause a reader drops the short ending and the doubling: "النخاعي", not "النخاعيُّ".
  String _pause(String s) => s.replaceAllMapped(
      RegExp('([\u0621-\u064A][\u0653-\u0655]?)(?:$_shadda[\u064C-\u0650]?|[\u064C-\u0650])(?=\\s*(?:[.,،;؛:!?؟]|\$))'), (m) => m[1]!);
}
