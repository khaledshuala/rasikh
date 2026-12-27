import 'package:flutter_test/flutter_test.dart';
import 'package:rasikh/logic/number_words.dart';
import 'package:rasikh/logic/spoken.dart';

String bare(String s) => s.replaceAll(RegExp('[\u064B-\u0652]'), '');

void main() {
  test('spoken German numbers', () {
    expect({for (final n in [0, 1, 16, 21, 101, 1000, 1984, 21001, 2000000]) n: integerWords(n, 'de')}, {
      0: 'null', 1: 'eins', 16: 'sechzehn', 21: 'einundzwanzig', 101: 'einhunderteins', 1000: 'eintausend', //
      1984: 'eintausendneunhundertvierundachtzig', 21001: 'einundzwanzigtausendeins', 2000000: 'zwei Millionen',
    });
  });

  test('spoken German units, ranges and abbreviations', () {
    const cases = {
      'Rocuronium 1,2 mg/kg i.v.': 'Rocuronium eins Komma zwei Milligramm pro Kilogramm intravenös.',
      'Succinylcholin 1–1,5 mg/kg': 'Succinylcholin eins bis eins Komma fünf Milligramm pro Kilogramm',
      'Noradrenalin 0,05 µg/kg/min': 'Noradrenalin null Komma null fünf Mikrogramm pro Kilogramm pro Minute',
      'SpO2 ≥ 94%': 'S P O zwei größer oder gleich vierundneunzig Prozent',
      'EKG und COPD': 'E K G und C O P D',
      'ASA III, z. B. bei NYHA II': 'A S A drei, zum Beispiel bei N Y H A zwei',
      'Adrenalin 1:200.000': 'Adrenalin eins zu zweihunderttausend',
      'am 3. Tag': 'am dritten Tag',
      'nach 1 h': 'nach eine Stunde',
      'MAP > 65 mmHg': 'M A P größer als fünfundsechzig Millimeter Quecksilbersäule',
      'Sauerstoff (15 l/min) geben': 'Sauerstoff, fünfzehn Liter pro Minute, geben',
      '1. Hilfe rufen': 'eins: Hilfe rufen',
      'Dosis in mg/kg': 'Dosis in Milligramm pro Kilogramm',
      'HbA1c und L3': 'H B A eins C und L drei',
    };
    for (final c in cases.entries) {
      expect(speakable(c.key, 'de'), c.value, reason: c.key);
    }
  });

  test('spoken English', () {
    const cases = {
      'Give 0.5 µg/kg fentanyl': 'Give zero point five micrograms per kilogram fentanyl',
      '1,250 ml in 24 h': 'one thousand two hundred fifty milliliters in twenty-four hours',
      'the 2nd dose, e.g. 5 mg': 'the second dose, for example five milligrams',
      '36.5 °C': 'thirty-six point five degrees',
    };
    for (final c in cases.entries) {
      expect(speakable(c.key, 'en'), c.value, reason: c.key);
    }
  });

  test('spoken Arabic counts agree with their noun', () {
    const cases = {
      'الجرعة 1.2 ملغ/كغ': 'الجرعة واحد فاصلة اثنين مليغرام لكل كيلوغرام',
      'يعطى 5 mg وريدياً': 'يعطى خمسة مليغرامات وريديا',
      'بعد 20 دقيقة': 'بعد عشرين دقيقة',
      'صيام 6 ساعات': 'صيام ست ساعات',
      'خلال 3 أيام': 'خلال ثلاثة أيام',
      'كل 15 min': 'كل خمس عشرة دقيقة',
      'نحو 25 mg': 'نحو خمسة وعشرين مليغراما',
      'بجرعة 100 mg': 'بجرعة مئة مليغرام',
      'بجرعة ٢٫٥ ملغ': 'بجرعة اثنين فاصلة خمسة مليغرام',
      'التركيز 21%': 'التركيز واحد وعشرين بالمئة',
      '10 µg/kg/min': 'عشرة ميكروغرامات لكل كيلوغرام في الدقيقة',
      'عام 2026': 'عام ألفين وستة وعشرين',
      'من 300 إلى 1500': 'من ثلاثمئة إلى ألف وخمسمئة',
    };
    for (final c in cases.entries) {
      expect(bare(spokenParts(c.key, lang: 'ar').single.text), '${c.value}.', reason: c.key);
    }
  });

  test('spoken text is cut into sentences with their language', () {
    final p = spokenParts('**Maligne Hyperthermie**\n• Trigger: Sevofluran, z. B. bei Narkose. Dantrolen 2,5 mg/kg.\n\nهي حالة نادرة. خطيرة جداً!',
        lang: 'de-DE');
    expect([for (final x in p) x.lang], ['de', 'de', 'de', 'ar', 'ar']);
    expect(p[1].text, 'Trigger: Sevofluran, zum Beispiel bei Narkose.');
    expect(p[2].text, 'Dantrolen zwei Komma fünf Milligramm pro Kilogramm.');
    expect(p[0].pause > p[1].pause, isTrue);
  });

  test('spoken mixed sentences keep single foreign words and split longer ones', () {
    expect(spokenParts('يعطى Rocuronium قبل التنبيب', lang: 'ar').single.lang, 'ar');
    final long = spokenParts('السؤال هو: Welche Medikamente lösen eine maligne Hyperthermie aus؟ أجب بدقة شديدة وبالتفصيل عن هذا السؤال كله', lang: 'ar');
    expect([for (final x in long) x.lang], ['ar', 'de', 'ar']);
    final gloss = spokenParts('Die Narkose ist eine Vollnarkose = تخدير', lang: 'de');
    expect([for (final x in gloss) x.lang], ['de', 'ar']);
  });

  test('spoken long sentences are cut at a breath and nothing is lost', () {
    final s = List.filled(12, 'der Patient wird überwacht, beatmet und behandelt').join(', ');
    final p = spokenParts(s, lang: 'de');
    expect(p.every((x) => x.text.length <= 121), isTrue);
    expect(p.map((x) => x.text).join(' ').replaceAll(RegExp(r'\W'), ''), s.replaceAll(RegExp(r'\W'), ''));
  });

  test('spoken text ignores links, emoji and empty lines, and never fails on odd input', () {
    expect(spokenParts('https://a.example/x 😀\n—\n'), isEmpty);
    for (final s in ['1.2.3.4', '12345678901234567890', '1,2,3', '3-4-5', '%%%', '5', '٣', 'A', '0,0', '1.000.000', '(', '10⁻³', 'x/y/z', 'I.E.']) {
      for (final l in ['', 'ar', 'de', 'en', 'fr']) {
        spokenParts(s, lang: l);
      }
    }
  });

  test('a longish sentence is cut at a comma, never in the middle of a phrase', () {
    final cut = spokenParts('يتكون القلب من أربع حجرات: أذينان وبطينان، ويضخ الدم إلى الرئتين وسائر الجسم.', lang: 'ar');
    expect(cut.map((x) => x.text), ['يتكون القلب من أربع حجرات:', 'أذينان وبطينان، ويضخ الدم إلى الرئتين وسائر الجسم.']);
    const whole = 'احتشاء عضلة القلب هو موت جزء من عضلة القلب بسبب انسداد شريان تاجي كبير مفاجئ';
    expect(spokenParts(whole, lang: 'ar').single.text, '$whole.');
  });

  test('a long text for the voice of the phone is cut without losing a word', () {
    final text = [for (var i = 0; i < 900; i++) 'كلمة$i${i % 9 == 8 ? '.' : ''}'].join(' ');
    final cut = pieces(text, 600);
    expect(cut.every((p) => p.length <= 600), isTrue);
    expect(cut.join(' '), text);
    expect(cut.first.endsWith('.'), isTrue);
    expect(pieces('أ' * 1500, 600).join(), 'أ' * 1500);
  });
}
