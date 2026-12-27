import 'dart:convert';

/// [reading] cards show a heading and a text to read; they are never flipped.
enum CardType { basic, cloze, occlusion, reading }

enum StudyDirection { frontFirst, backFirst, mixed }

enum Phase { fresh, learning, review, relearning }

DateTime? _time(Object? v) => v is int ? DateTime.fromMillisecondsSinceEpoch(v, isUtc: true) : null;

T _enum<T>(List<T> values, Object? i) => i is int && i >= 0 && i < values.length ? values[i] : values.first;

List<String> _strings(Object? v) {
  if (v is! String || v.isEmpty) return const [];
  final d = jsonDecode(v);
  return d is List ? d.whereType<String>().toList() : const [];
}

class Subject {
  const Subject({this.id = 0, required this.name, this.color = 0, this.position = 0});
  final int id;
  final String name;

  /// Index into the subject palette.
  final int color;
  final int position;

  factory Subject.fromRow(Map<String, Object?> r) => Subject(
      id: r['id'] as int, name: r['name'] as String, color: r['color'] as int, position: r['position'] as int);

  Map<String, Object?> toRow() => {if (id != 0) 'id': id, 'name': name, 'color': color, 'position': position};
}

class Deck {
  const Deck({
    this.id = 0,
    required this.subjectId,
    required this.name,
    this.frontLang = '',
    this.backLang = '',
    this.direction = StudyDirection.frontFirst,
    this.newPerDay = 15,
    this.examAt,
    this.position = 0,
  });
  final int id;
  final int subjectId;
  final String name;

  /// BCP-47 tag for reading aloud; empty means "detect from the text".
  final String frontLang;
  final String backLang;
  final StudyDirection direction;
  final int newPerDay;
  final DateTime? examAt;
  final int position;

  factory Deck.fromRow(Map<String, Object?> r) => Deck(
        id: r['id'] as int,
        subjectId: r['subject_id'] as int,
        name: r['name'] as String,
        frontLang: r['front_lang'] as String,
        backLang: r['back_lang'] as String,
        direction: _enum(StudyDirection.values, r['direction']),
        newPerDay: r['new_per_day'] as int,
        examAt: _time(r['exam_at']),
        position: r['position'] as int,
      );

  Map<String, Object?> toRow() => {
        if (id != 0) 'id': id,
        'subject_id': subjectId,
        'name': name,
        'front_lang': frontLang,
        'back_lang': backLang,
        'direction': direction.index,
        'new_per_day': newPerDay,
        'exam_at': examAt?.millisecondsSinceEpoch,
        'position': position,
      };

  Deck copyWith({
    int? id,
    int? subjectId,
    String? name,
    String? frontLang,
    String? backLang,
    StudyDirection? direction,
    int? newPerDay,
    DateTime? Function()? examAt,
    int? position,
  }) =>
      Deck(
        id: id ?? this.id,
        subjectId: subjectId ?? this.subjectId,
        name: name ?? this.name,
        frontLang: frontLang ?? this.frontLang,
        backLang: backLang ?? this.backLang,
        direction: direction ?? this.direction,
        newPerDay: newPerDay ?? this.newPerDay,
        examAt: examAt == null ? this.examAt : examAt(),
        position: position ?? this.position,
      );
}

/// Rectangle in fractions (0..1) of the image size.
class Mask {
  const Mask(this.x, this.y, this.w, this.h);
  final double x, y, w, h;

  List<double> toJson() => [x, y, w, h];

  static Mask? tryParse(Object? v) {
    if (v is! List || v.length != 4 || v.any((e) => e is! num)) return null;
    final n = v.map((e) => (e as num).toDouble()).toList();
    if (n.any((e) => !e.isFinite || e < 0 || e > 1)) return null;
    return Mask(n[0], n[1], n[2], n[3]);
  }
}

/// Passage of a book that proves a card.
class Passage {
  const Passage(this.page, this.quote);

  /// Counted from 1, as the PDF viewer counts.
  final int page;
  final String quote;
}

/// Where a card made from a book comes from.
class Source {
  const Source({
    required this.book,
    required this.title,
    required this.chapter,
    required this.passages,
    this.important = false,
    this.asked = false,
  });

  /// Id of the book file; [title] still names it on a phone without the file.
  final String book;
  final String title;
  final int chapter;
  final List<Passage> passages;

  /// The book stresses this point.
  final bool important;

  /// The book itself asks this question.
  final bool asked;

  Map<String, Object?> toJson() => {
        'book': book,
        'title': title,
        'chapter': chapter,
        'at': [for (final x in passages) {'p': x.page, 'q': x.quote}],
        if (important) 'important': true,
        if (asked) 'asked': true,
      };

  static Source? tryParse(Object? v) {
    if (v is! Map || v['book'] is! String || v['title'] is! String || v['chapter'] is! int || v['at'] is! List) return null;
    return Source(
      book: v['book'] as String,
      title: v['title'] as String,
      chapter: v['chapter'] as int,
      passages: [
        for (final x in v['at'] as List)
          if (x is Map && x['p'] is int && x['q'] is String) Passage(x['p'] as int, x['q'] as String)
      ],
      important: v['important'] == true,
      asked: v['asked'] == true,
    );
  }
}

/// Memory state of one card.
class Memory {
  const Memory({
    this.phase = Phase.fresh,
    this.step,
    this.stability,
    this.difficulty,
    this.due,
    this.lastReview,
    this.reps = 0,
    this.lapses = 0,
    this.confidence = 0,
  });
  final Phase phase;
  final int? step;
  final double? stability;
  final double? difficulty;
  final DateTime? due;
  final DateTime? lastReview;
  final int reps;
  final int lapses;

  /// Last answer 1..5, 0 when never answered.
  final int confidence;

  bool get isNew => phase == Phase.fresh;

  factory Memory.fromRow(Map<String, Object?> r) => Memory(
        phase: _enum(Phase.values, r['phase']),
        step: r['step'] as int?,
        stability: (r['stability'] as num?)?.toDouble(),
        difficulty: (r['difficulty'] as num?)?.toDouble(),
        due: _time(r['due']),
        lastReview: _time(r['last_review']),
        reps: r['reps'] as int? ?? 0,
        lapses: r['lapses'] as int? ?? 0,
        confidence: r['confidence'] as int? ?? 0,
      );

  Map<String, Object?> toRow() => {
        'phase': phase.index,
        'step': step,
        'stability': stability,
        'difficulty': difficulty,
        'due': due?.millisecondsSinceEpoch,
        'last_review': lastReview?.millisecondsSinceEpoch,
        'reps': reps,
        'lapses': lapses,
        'confidence': confidence,
      };
}

class Flash {
  const Flash({
    this.id = 0,
    this.deckId = 0,
    this.type = CardType.basic,
    required this.front,
    this.back = '',
    this.hint = '',
    this.frontImages = const [],
    this.backImages = const [],
    this.frontAudio = '',
    this.backAudio = '',
    this.clozeIndex = 0,
    this.masks = const [],
    this.maskIndex = 0,
    this.source,
    this.tags = const [],
    this.starred = false,
    this.suspended = false,
    this.position = 0,
    this.memory = const Memory(),
  });

  final int id;
  final int deckId;
  final CardType type;
  final String front;
  final String back;
  final String hint;
  final List<String> frontImages;
  final List<String> backImages;
  final String frontAudio;
  final String backAudio;

  /// 0 hides every blank, n hides only the blanks numbered n.
  final int clozeIndex;
  final List<Mask> masks;
  final int maskIndex;
  final Source? source;
  final List<String> tags;
  final bool starred;
  final bool suspended;
  final int position;
  final Memory memory;

  Iterable<String> get media =>
      [...frontImages, ...backImages, frontAudio, backAudio].where((m) => m.isNotEmpty);

  factory Flash.fromRow(Map<String, Object?> r) {
    final raw = r['extra'] as String? ?? '';
    final extra = raw.isEmpty ? const <String, Object?>{} : jsonDecode(raw) as Map<String, Object?>;
    final masks = extra['masks'];
    return Flash(
      id: r['id'] as int? ?? 0,
      deckId: r['deck_id'] as int? ?? 0,
      type: _enum(CardType.values, r['type']),
      front: r['front'] as String,
      back: r['back'] as String? ?? '',
      hint: r['hint'] as String? ?? '',
      frontImages: _strings(r['front_images']),
      backImages: _strings(r['back_images']),
      frontAudio: r['front_audio'] as String? ?? '',
      backAudio: r['back_audio'] as String? ?? '',
      clozeIndex: extra['cloze'] is int ? extra['cloze'] as int : 0,
      masks: masks is List ? masks.map(Mask.tryParse).whereType<Mask>().toList() : const [],
      maskIndex: extra['mask'] is int ? extra['mask'] as int : 0,
      source: Source.tryParse(extra['source']),
      tags: (r['tags'] as String? ?? '').split(',').where((t) => t.isNotEmpty).toList(),
      starred: r['starred'] == 1,
      suspended: r['suspended'] == 1,
      position: r['position'] as int? ?? 0,
      memory: Memory.fromRow(r),
    );
  }

  Map<String, Object?> contentRow() => {
        'type': type.index,
        'front': front,
        'back': back,
        'hint': hint,
        'front_images': jsonEncode(frontImages),
        'back_images': jsonEncode(backImages),
        'front_audio': frontAudio,
        'back_audio': backAudio,
        'extra': source == null && (type == CardType.basic || type == CardType.reading)
            ? ''
            : jsonEncode({
                if (source != null) 'source': source!.toJson(),
                if (type == CardType.cloze) 'cloze': clozeIndex,
                if (type == CardType.occlusion) 'masks': [for (final m in masks) m.toJson()],
                if (type == CardType.occlusion) 'mask': maskIndex,
              }),
        // Leading and trailing commas let SQL match whole tags.
        'tags': tags.isEmpty ? '' : ',${tags.join(',')},',
        'starred': starred ? 1 : 0,
        'suspended': suspended ? 1 : 0,
      };

  Map<String, Object?> toRow() => {
        if (id != 0) 'id': id,
        'deck_id': deckId,
        'position': position,
        ...contentRow(),
        ...memory.toRow(),
      };

  Flash copyWith({
    int? id,
    int? deckId,
    CardType? type,
    String? front,
    String? back,
    String? hint,
    List<String>? frontImages,
    List<String>? backImages,
    String? frontAudio,
    String? backAudio,
    int? clozeIndex,
    List<Mask>? masks,
    int? maskIndex,
    Source? source,
    List<String>? tags,
    bool? starred,
    bool? suspended,
    int? position,
    Memory? memory,
  }) =>
      Flash(
        id: id ?? this.id,
        deckId: deckId ?? this.deckId,
        type: type ?? this.type,
        front: front ?? this.front,
        back: back ?? this.back,
        hint: hint ?? this.hint,
        frontImages: frontImages ?? this.frontImages,
        backImages: backImages ?? this.backImages,
        frontAudio: frontAudio ?? this.frontAudio,
        backAudio: backAudio ?? this.backAudio,
        clozeIndex: clozeIndex ?? this.clozeIndex,
        masks: masks ?? this.masks,
        maskIndex: maskIndex ?? this.maskIndex,
        source: source ?? this.source,
        tags: tags ?? this.tags,
        starred: starred ?? this.starred,
        suspended: suspended ?? this.suspended,
        position: position ?? this.position,
        memory: memory ?? this.memory,
      );
}

/// Tags are comma-separated in the database, so a tag may not contain one.
List<String> parseTags(String text) => text
    .split(RegExp(r'[,،;؛\n]'))
    .map((t) => t.trim().replaceFirst(RegExp('^#'), ''))
    .where((t) => t.isNotEmpty)
    .toSet()
    .toList();

class Review {
  const Review({
    required this.at,
    required this.confidence,
    required this.durationMs,
    required this.wasNew,
    required this.deckId,
    this.cardId = 0,
    this.wasMature = false,
  });
  final DateTime at;
  final int confidence;
  final int durationMs;
  final bool wasNew;

  /// The card was in long-term review, so the answer tells real retention.
  final bool wasMature;
  final int deckId;
  final int cardId;

  factory Review.fromRow(Map<String, Object?> r) => Review(
        at: _time(r['at'])!,
        confidence: r['confidence'] as int,
        durationMs: r['duration_ms'] as int,
        wasNew: r['was_new'] == 1,
        wasMature: r['was_mature'] == 1,
        deckId: r['deck_id'] as int,
        cardId: r['card_id'] as int,
      );

  Map<String, Object?> toRow() => {
        'card_id': cardId,
        'deck_id': deckId,
        'at': at.millisecondsSinceEpoch,
        'confidence': confidence,
        'duration_ms': durationMs,
        'was_new': wasNew ? 1 : 0,
        'was_mature': wasMature ? 1 : 0,
      };
}
