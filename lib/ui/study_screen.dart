import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../core/day.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import '../logic/session.dart';
import 'card_face.dart';
import 'common.dart';
import 'voice_screen.dart';
import 'editor_screen.dart';
import 'markup.dart';
import 'rating_bar.dart';
import 'theme.dart';

/// Opens today's session for [deckIds]; offers extra practice when nothing is due.
Future<void> startToday(BuildContext context, Set<int> deckIds) async {
  final cards = await App.I.store.todayQueue(deckIds, DateTime.now());
  if (!context.mounted) return;
  if (cards.isEmpty) {
    toast(context, tr('لا شيء مستحق الآن. يمكنك المراجعة الحرة من صفحة البطاقات.'));
    return;
  }
  await push<void>(context, StudyScreen(cards: cards));
}

class StudyScreen extends StatefulWidget {
  const StudyScreen({super.key, required this.cards, this.cram = false});
  final List<Flash> cards;

  /// Free practice: progress is not rescheduled.
  final bool cram;
  @override
  State<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends State<StudyScreen> {
  late final _session = StudySession(widget.cards, cram: widget.cram, dayEnd: endOfStudyDay(DateTime.now()));
  Map<int, Deck> _decks = const {};
  Flash? _card;
  var _revealed = false, _busy = false, _showHint = false;
  final _watch = Stopwatch();
  final _started = DateTime.now();
  final _planner = App.I.planner;

  Store get _store => App.I.store;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final infos = await _store.deckInfos(DateTime.now());
    if (!mounted) return;
    _decks = {for (final i in infos) i.deck.id: i.deck};
    _next();
  }

  @override
  void dispose() {
    App.I.speech.stop();
    _store.sessionEnded();
    super.dispose();
  }

  void _next() {
    setState(() {
      _card = _session.current(DateTime.now());
      _revealed = _card?.type == CardType.reading;
      _showHint = false;
      _busy = false;
    });
    _watch
      ..reset()
      ..start();
    if (App.I.settings.autoSpeak && _card != null && _card!.type != CardType.reading) {
      _speak(false);
    } else if (_card != null) {
      final (text, lang) = _spoken(false);
      App.I.speech.prepare(text, lang: lang);
    }
  }

  bool get _backFirst => asksBackFirst(_card!, _decks[_card!.deckId]?.direction ?? StudyDirection.frontFirst);

  Future<void> _speak(bool answer) async {
    final (text, lang) = _spoken(answer);
    await App.I.speech.speak(text, lang: lang, rate: App.I.settings.speechRate);
  }

  /// The text of one side and its language.
  (String, String) _spoken(bool answer) {
    final c = _card!, d = _decks[c.deckId];
    final front = c.type != CardType.basic || answer == _backFirst;
    return (sideText(c, answer: answer, backFirst: _backFirst), (front ? d?.frontLang : d?.backLang) ?? '');
  }

  void _reveal() {
    if (_revealed) return;
    setState(() => _revealed = true);
    if (App.I.settings.autoSpeak) {
      _speak(true);
    } else {
      final (text, lang) = _spoken(true);
      App.I.speech.prepare(text, lang: lang);
    }
  }

  Future<void> _rate(int confidence) async {
    // A double tap must not rate the next card.
    if (_busy || !_revealed || _card == null) return;
    _busy = true;
    unawaited(App.I.speech.stop());
    final before = _card!;
    final now = DateTime.now();
    if (widget.cram) {
      _session.answer(before, before, confidence);
      _next();
      return;
    }
    final after = before.copyWith(
        memory: _planner.answer(before.memory, confidence, now, examAt: _decks[before.deckId]?.examAt));
    try {
      final id = await _store.record(
          after,
          Review(
            at: now.toUtc(),
            confidence: confidence,
            // Leaving the phone on the table is not study time.
            durationMs: _watch.elapsedMilliseconds.clamp(0, before.type == CardType.reading ? 300000 : 90000),
            wasNew: before.memory.isNew,
            wasMature: before.memory.phase == Phase.review,
            deckId: before.deckId,
            cardId: before.id,
          ));
      _session.answer(before, after, confidence, reviewId: id);
    } catch (e) {
      debugPrint('record: $e');
      if (mounted) toast(context, tr('لم يُحفظ التقييم. حاول مرة أخرى.'));
      _busy = false;
      return;
    }
    if (mounted) _next();
  }

  Future<void> _undo() async {
    if (_busy) return;
    final u = _session.undo();
    if (u == null) return;
    if (!widget.cram) await _store.undo(u.card, u.reviewId);
    if (!mounted) return;
    setState(() {
      _card = u.card;
      _revealed = true;
      _showHint = false;
    });
  }

  Future<void> _edit() async {
    final saved = await push<Flash>(context, EditorScreen(deckId: _card!.deckId, card: _card));
    if (saved == null || !mounted) return;
    _session.replace(saved);
    setState(() => _card = saved.copyWith(memory: _card!.memory));
  }

  Future<void> _star() async {
    final c = _card!.copyWith(starred: !_card!.starred);
    await _store.setStarred([c.id], c.starred);
    _session.replace(c);
    if (mounted) setState(() => _card = c);
  }

  Future<void> _suspend() async {
    final c = _card!;
    await _store.setSuspended([c.id], true);
    _session.remove(c.id);
    if (!mounted) return;
    _next();
    toast(context, tr('أوقفت البطاقة. تجدها في قائمة البطاقات.'),
        onUndo: () => _store.setSuspended([c.id], false));
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || _card == null) return KeyEventResult.ignored;
    final n = int.tryParse(e.character ?? '');
    if (!_revealed && (e.logicalKey == LogicalKeyboardKey.space || e.logicalKey == LogicalKeyboardKey.enter)) {
      _reveal();
      return KeyEventResult.handled;
    }
    if (_revealed && n != null && n >= 1 && n <= 5) {
      _rate(n);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = _card;
    if (_decks.isEmpty) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (c == null) return _Summary(session: _session, started: _started, onUndo: _session.canUndo ? _undo : null);
    final deck = _decks[c.deckId];
    final reading = c.type == CardType.reading;
    final total = _session.done + _session.remaining;
    return Focus(
      autofocus: true,
      onKeyEvent: _key,
      child: Scaffold(
        appBar: AppBar(
          title: Text(isolate(deck?.name ?? ''), style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(onPressed: _session.canUndo ? _undo : null, tooltip: tr('تراجع عن آخر تقييم'), icon: const Icon(Icons.undo)),
            IconButton(
                onPressed: _star,
                tooltip: tr('تمييز بنجمة'),
                icon: Icon(c.starred ? Icons.star : Icons.star_border, color: c.starred ? RasikhColors.of(context).accent : null)),
            PopupMenuButton<VoidCallback>(
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                PopupMenuItem(value: _edit, child: Text(tr('تعديل البطاقة'))),
                PopupMenuItem(value: _suspend, child: Text(tr('إيقاف هذه البطاقة'))),
              ],
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(22),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(children: [
                Expanded(
                  child: LinearProgressIndicator(
                      value: total == 0 ? 0 : _session.done / total, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(width: 10),
                Text(tr('بقي {n}', {'n': _session.remaining}), style: Theme.of(context).textTheme.labelMedium),
              ]),
            ),
          ),
        ),
        body: SafeArea(
          child: Narrow(
            child: Column(children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _reveal,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Card(
                      child: LayoutBuilder(
                        builder: (context, box) => SingleChildScrollView(
                          key: ValueKey('${c.id}-${_session.answers.length}'),
                          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(minHeight: box.maxHeight - 32),
                            child: Column(
                              mainAxisAlignment: reading ? MainAxisAlignment.start : MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: ReadAloudButton(() => _speak(_revealed && !reading)),
                                ),
                                if (!_revealed || c.type == CardType.basic || reading)
                                  CardFace(c, answer: false, backFirst: _backFirst),
                                if (_showHint && !_revealed) ...[
                                  const SizedBox(height: 12),
                                  Text(c.hint,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: RasikhColors.of(context).accent, fontSize: 16)),
                                ],
                                if (_revealed && !reading) ...[
                                  if (c.type == CardType.basic)
                                    const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider()),
                                  CardFace(c, answer: true, backFirst: _backFirst),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 4, 13, 14),
                child: _revealed
                    ? RatingBar(
                        onRate: _rate,
                        reading: reading,
                        waits: widget.cram ? null : _planner.preview(c.memory, DateTime.now(), examAt: deck?.examAt))
                    : Row(children: [
                        if (c.hint.isNotEmpty && !_showHint) ...[
                          OutlinedButton(onPressed: () => setState(() => _showHint = true), child: Text(tr('تلميح'))),
                          const SizedBox(width: 10),
                        ],
                        Expanded(child: FilledButton(onPressed: _reveal, child: Text(tr('أظهر الجواب')))),
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.session, required this.started, this.onUndo});
  final StudySession session;
  final DateTime started;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final a = session.answers;
    final colors = RasikhColors.of(context).confidence;
    final good = a.where((x) => x >= 3).length;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
          actions: [IconButton(onPressed: onUndo, tooltip: tr('تراجع عن آخر تقييم'), icon: const Icon(Icons.undo))]),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Ring(
                value: a.isEmpty ? 1 : good / a.length,
                size: 150,
                stroke: 12,
                child: Text(a.isEmpty ? '✓' : '${(good * 100 / a.length).round()}%', style: t.headlineMedium),
              ),
              const SizedBox(height: 22),
              Text(tr('انتهت الجلسة'), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(tr('{n} بطاقة، {a} إجابة، {t}', {
                'n': session.done,
                'a': a.length,
                't': timeSpent(DateTime.now().difference(started).inMilliseconds),
              })),
              const SizedBox(height: 22),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (var i = 1; i <= 5; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Column(children: [
                        Text('${a.where((x) => x == i).length}'),
                        const SizedBox(height: 4),
                        Container(
                          width: 34,
                          height: 4 + 70 * (a.isEmpty ? 0 : a.where((x) => x == i).length / a.length),
                          decoration: BoxDecoration(color: colors[i - 1], borderRadius: BorderRadius.circular(6)),
                        ),
                        const SizedBox(height: 4),
                        Text('$i'),
                      ]),
                    ),
                ]),
              ),
              const SizedBox(height: 28),
              FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('تم'))),
            ]),
          ),
        ),
      ),
    );
  }
}
