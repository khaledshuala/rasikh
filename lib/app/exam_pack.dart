import '../l10n/tr.dart';

/// Text in the three interface languages.
typedef Localized = Map<String, String>;

typedef ExamPeriod = ({DateTime start, DateTime end, DateTime deadline});

/// Description of an exam that a `.rasikh` file can carry next to its decks.
/// The app itself contains no exam: the exam section exists only on phones where such a file was opened.
class ExamPack {
  const ExamPack({
    required this.subject,
    required this.title,
    this.heading = const {},
    this.facts = const {},
    this.note = const {},
    this.linkLabel = const {},
    this.linkUrl = '',
    this.periodsNote = const {},
    this.periods = const [],
  });

  /// Subject that holds the decks; also what ties the section to the library.
  final String subject;
  final Localized title, heading, facts, note, linkLabel, periodsNote;
  final String linkUrl;
  final List<ExamPeriod> periods;

  /// Text for the current interface language.
  static String of(Localized t) => t[Tr.lang] ?? t['en'] ?? t.values.firstOrNull ?? '';

  /// Throws a [FormatException] or [TypeError] when the data is not a valid description.
  factory ExamPack.fromJson(Map<String, Object?> j) {
    Localized text(String k) => {
          for (final e in ((j[k] ?? const <String, Object?>{}) as Map<String, Object?>).entries) e.key: e.value as String
        };
    final subject = j['subject'] as String, title = text('title');
    if (subject.trim().isEmpty || title.isEmpty) throw const FormatException('exam: subject and title are required');
    final url = (j['linkUrl'] ?? '') as String;
    if (url.isNotEmpty && !url.startsWith('https://')) throw const FormatException('exam: link must be https');
    return ExamPack(
      subject: subject,
      title: title,
      heading: text('heading'),
      facts: text('facts'),
      note: text('note'),
      linkLabel: text('linkLabel'),
      linkUrl: url,
      periodsNote: text('periodsNote'),
      periods: [
        for (final p in ((j['periods'] ?? const <Object?>[]) as List).cast<Map<String, Object?>>())
          (
            start: DateTime.parse(p['start'] as String),
            end: DateTime.parse(p['end'] as String),
            deadline: DateTime.parse(p['deadline'] as String)
          )
      ],
    );
  }

  Map<String, Object?> toJson() {
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    return {
      'subject': subject,
      'title': title,
      'heading': heading,
      'facts': facts,
      'note': note,
      'linkLabel': linkLabel,
      'linkUrl': linkUrl,
      'periodsNote': periodsNote,
      'periods': [for (final p in periods) {'start': day(p.start), 'end': day(p.end), 'deadline': day(p.deadline)}],
    };
  }
}
