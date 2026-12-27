import 'package:material_ui/material_ui.dart';

import 'theme.dart';

final _clozeRe = RegExp(r'\{\{(?:c(\d+)::)?(.*?)(?:::(.*?))?\}\}', dotAll: true);

/// Text without markup, for reading aloud and previews.
String plainText(String s) => s
    .replaceAllMapped(_clozeRe, (m) => m[2]!)
    .replaceAll(RegExp(r'\*\*|=='), '')
    .replaceAllMapped(RegExp(r'\*(\S(?:[^*\n]*\S)?)\*'), (m) => m[1]!)
    .replaceAll(RegExp(r'^\s*•\s*', multiLine: true), '')
    .trim();

/// Cloze text with the blanks of [index] hidden (0 = all) or shown highlighted.
String clozeText(String s, int index, {required bool reveal}) => s.replaceAllMapped(_clozeRe, (m) {
      final n = int.tryParse(m[1] ?? '') ?? 0;
      if (index != 0 && n != index) return m[2]!;
      if (reveal) return '==${m[2]}==';
      return '==[${m[3]?.isNotEmpty == true ? m[3] : ' … '}]==';
    });

/// Isolates [s] so a German name such as "01 Prüfung" keeps its own order inside an Arabic line.
String isolate(String s) => '\u2068$s\u2069';

TextDirection directionOf(String s) {
  final m = RegExp('[A-Za-zÀ-ɏ\u0590-\u08FF]').firstMatch(s);
  if (m == null) return TextDirection.ltr;
  return m[0]!.codeUnitAt(0) >= 0x0590 ? TextDirection.rtl : TextDirection.ltr;
}

List<InlineSpan> markupSpans(String s, Color highlight, Color onHighlight) {
  final out = <InlineSpan>[];
  final re = RegExp(r'\*\*(.+?)\*\*|==(.+?)==|\*(\S(?:[^*\n]*?\S)?)\*');
  var at = 0;
  for (final m in re.allMatches(s)) {
    if (m.start > at) out.add(TextSpan(text: s.substring(at, m.start)));
    if (m[1] != null) {
      out.add(TextSpan(style: const TextStyle(fontWeight: FontWeight.w700), children: markupSpans(m[1]!, highlight, onHighlight)));
    } else if (m[2] != null) {
      out.add(TextSpan(
          style: TextStyle(backgroundColor: highlight, color: onHighlight),
          children: markupSpans(m[2]!, highlight, onHighlight)));
    } else {
      out.add(TextSpan(text: m[3], style: const TextStyle(fontStyle: FontStyle.italic)));
    }
    at = m.end;
  }
  if (at < s.length) out.add(TextSpan(text: s.substring(at)));
  return out;
}

/// Renders the light markup; every paragraph gets its own reading direction.
class Markup extends StatelessWidget {
  const Markup(this.text, {super.key, this.style, this.center = false});
  final String text;
  final TextStyle? style;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final c = RasikhColors.of(context);
    final base = style ?? Theme.of(context).textTheme.bodyLarge!;
    final whole = directionOf(plainText(text));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
      children: [
        for (final line in text.split('\n'))
          if (line.trim().isEmpty)
            SizedBox(height: base.fontSize! * 0.6)
          else
            Directionality(
              textDirection: RegExp('[A-Za-zÀ-ɏ\u0590-\u08FF]').hasMatch(line) ? directionOf(plainText(line)) : whole,
              child: _line(line, base, c),
            ),
      ],
    );
  }

  Widget _line(String line, TextStyle base, RasikhColors c) {
    final m = RegExp(r'^\s*(•|\d{1,2}\.)\s+(.*)$').firstMatch(line);
    Text rich(String s) => Text.rich(TextSpan(children: markupSpans(s, c.highlight, c.onHighlight)),
        style: base, textAlign: center && m == null ? TextAlign.center : TextAlign.start);
    if (m == null) return Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: rich(line));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: base.fontSize! * (m[1] == '•' ? 1.1 : 1.6),
            child: Text(m[1]!, style: base.copyWith(color: c.accent, fontWeight: FontWeight.w700))),
        Expanded(child: rich(m[2]!)),
      ]),
    );
  }
}
