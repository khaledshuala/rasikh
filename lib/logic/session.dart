import '../data/models.dart';

/// Queue logic of a study session, free of storage and UI.
///
/// Cards that are still being learned come back inside the session; in cram
/// mode weak answers come back a few cards later and nothing is rescheduled.
class StudySession {
  StudySession(List<Flash> cards, {this.cram = false, required this.dayEnd})
      : _queue = List.of(cards),
        total = cards.length;

  final bool cram;
  final DateTime dayEnd;
  final int total;
  List<Flash> _queue;
  List<Flash> _waiting = [];
  final _history = <_Step>[];
  final List<int> answers = [];

  int get remaining => _queue.length + _waiting.length;
  int get done => _finished.length;
  Set<int> _finished = {};
  bool get canUndo => _history.isNotEmpty;

  Flash? current(DateTime now) {
    if (_waiting.isNotEmpty && !_waiting.first.memory.due!.isAfter(now)) return _waiting.first;
    if (_queue.isNotEmpty) return _queue.first;
    return _waiting.isEmpty ? null : _waiting.first;
  }

  /// Records the answer to [before]; [after] is the card with its new memory.
  void answer(Flash before, Flash after, int confidence, {int reviewId = 0}) {
    _history.add(_Step(before, reviewId, List.of(_queue), List.of(_waiting), Set.of(_finished)));
    answers.add(confidence);
    _drop(before.id);
    if (cram) {
      if (confidence <= 2) {
        final at = confidence == 1 ? 3 : 6;
        _queue.insert(at > _queue.length ? _queue.length : at, after);
      } else {
        _finished.add(after.id);
      }
      return;
    }
    final m = after.memory;
    if (m.phase != Phase.review && m.due != null && m.due!.isBefore(dayEnd)) {
      _waiting.add(after);
      _waiting.sort((a, b) => a.memory.due!.compareTo(b.memory.due!));
    } else {
      _finished.add(after.id);
    }
  }

  /// Takes back the last answer. Returns the card as it was and its review row.
  ({Flash card, int reviewId})? undo() {
    if (_history.isEmpty) return null;
    final s = _history.removeLast();
    _queue = s.queue;
    _waiting = s.waiting;
    _finished = s.finished;
    answers.removeLast();
    // Show the restored card first even if a waiting card has become due.
    _waiting.removeWhere((c) => c.id == s.card.id);
    _queue
      ..removeWhere((c) => c.id == s.card.id)
      ..insert(0, s.card);
    return (card: s.card, reviewId: s.reviewId);
  }

  /// Content edited during the session; keeps the queue position.
  void replace(Flash card) {
    Flash swap(Flash c) => c.id == card.id ? card.copyWith(memory: c.memory) : c;
    _queue = _queue.map(swap).toList();
    _waiting = _waiting.map(swap).toList();
    for (final s in _history) {
      s.card = swap(s.card);
      s.queue = s.queue.map(swap).toList();
      s.waiting = s.waiting.map(swap).toList();
    }
  }

  /// Card suspended or deleted during the session.
  void remove(int id) {
    _drop(id);
    _history.removeWhere((s) => s.card.id == id);
    for (final s in _history) {
      s.queue.removeWhere((c) => c.id == id);
      s.waiting.removeWhere((c) => c.id == id);
    }
  }

  void _drop(int id) {
    _queue.removeWhere((c) => c.id == id);
    _waiting.removeWhere((c) => c.id == id);
  }
}

class _Step {
  _Step(this.card, this.reviewId, this.queue, this.waiting, this.finished);
  Flash card;
  final int reviewId;
  List<Flash> queue;
  List<Flash> waiting;
  final Set<int> finished;
}

/// Which side is asked first for this card.
bool asksBackFirst(Flash c, StudyDirection d) {
  if (c.type != CardType.basic || (c.back.isEmpty && c.backImages.isEmpty)) return false;
  return switch (d) {
    StudyDirection.frontFirst => false,
    StudyDirection.backFirst => true,
    StudyDirection.mixed => c.memory.reps.isOdd,
  };
}
