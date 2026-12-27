import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/native.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import '../logic/answer_check.dart';
import '../logic/quiz.dart';
import '../logic/session.dart';
import 'card_face.dart';
import 'common.dart';
import 'markup.dart';
import 'theme.dart';

class _Result extends StatelessWidget {
  const _Result({required this.right, required this.total, required this.wrong, required this.onRetry});
  final int right, total;
  final List<Flash> wrong;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(20), children: [
        const SizedBox(height: 20),
        Center(
          child: Ring(
              value: total == 0 ? 0 : right / total,
              size: 140,
              stroke: 12,
              child: Text('$right / $total', textDirection: TextDirection.ltr, style: Theme.of(context).textTheme.headlineSmall)),
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: onRetry, child: Text(tr('أعد المحاولة'))),
        if (wrong.isNotEmpty) heading(context, tr('للمراجعة')),
        for (final c in wrong)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Markup(c.front, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Markup(c.back, style: const TextStyle(fontSize: 15)),
                ]),
              ),
            ),
          ),
      ]);
}

/// Multiple choice from the cards of a deck.
class QuizScreen extends StatefulWidget {
  const QuizScreen({super.key, required this.cards});
  final List<Flash> cards;
  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  late List<QuizQuestion> _q = buildQuiz(widget.cards, Random());
  var _i = 0, _right = 0;
  int? _picked;
  final _wrong = <Flash>[];

  void _pick(int o) {
    if (_picked != null) return;
    setState(() {
      _picked = o;
      o == _q[_i].correct ? _right++ : _wrong.add(_q[_i].card);
    });
  }

  @override
  Widget build(BuildContext context) {
    final done = _i >= _q.length;
    final c = RasikhColors.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(done ? tr('النتيجة') : '${_i + 1} / ${_q.length}')),
      body: SafeArea(
        child: Narrow(
          child: _q.isEmpty
              ? EmptyState(icon: Icons.quiz_outlined, text: tr('يحتاج الاختبار إلى بطاقتين مختلفتين على الأقل.'))
              : done
                  ? _Result(
                      right: _right,
                      total: _q.length,
                      wrong: _wrong,
                      onRetry: () => setState(() {
                            _q = buildQuiz(widget.cards, Random());
                            _i = _right = 0;
                            _picked = null;
                            _wrong.clear();
                          }))
                  : ListView(padding: const EdgeInsets.all(18), children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: CardFace(_q[_i].card, answer: false),
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final (o, text) in _q[_i].options.indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Card(
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: BorderSide(
                                width: _picked != null && (o == _q[_i].correct || o == _picked) ? 2.5 : 1,
                                color: _picked == null
                                    ? Theme.of(context).colorScheme.outlineVariant
                                    : o == _q[_i].correct
                                        ? c.confidence[3]
                                        : o == _picked
                                            ? c.confidence[0]
                                            : Theme.of(context).colorScheme.outlineVariant,
                              ),
                            ),
                            child: InkWell(
                              onTap: () => _pick(o),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(children: [
                                  Expanded(child: Markup(text, style: Theme.of(context).textTheme.bodyLarge)),
                                  if (_picked != null && o == _q[_i].correct) Icon(Icons.check_circle, color: c.confidence[3]),
                                  if (_picked == o && o != _q[_i].correct) Icon(Icons.cancel, color: c.confidence[0]),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      if (_picked != null)
                        FilledButton(
                            onPressed: () => setState(() {
                                  _i++;
                                  _picked = null;
                                }),
                            child: Text(tr('التالي'))),
                    ]),
        ),
      ),
    );
  }
}

/// Type or speak the answer.
class WriteScreen extends StatefulWidget {
  const WriteScreen({super.key, required this.deck, required this.cards});
  final Deck deck;
  final List<Flash> cards;
  @override
  State<WriteScreen> createState() => _WriteScreenState();
}

class _WriteScreenState extends State<WriteScreen> {
  late List<Flash> _cards = [...widget.cards]..shuffle();
  final _text = TextEditingController();
  var _i = 0, _right = 0, _listening = false;
  Verdict? _verdict;
  final _wrong = <Flash>[];

  @override
  void dispose() {
    App.I.speech.stopListening();
    _text.dispose();
    super.dispose();
  }

  bool get _backFirst => asksBackFirst(_cards[_i], widget.deck.direction);
  String get _expected => _backFirst ? _cards[_i].front : _cards[_i].back;

  void _check() {
    if (_text.text.trim().isEmpty || _verdict != null) return;
    final v = checkAnswer(_text.text, _expected);
    setState(() {
      _verdict = v;
      v == Verdict.wrong ? _wrong.add(_cards[_i]) : _right++;
    });
  }

  void _skip() => setState(() {
        _verdict = Verdict.wrong;
        _wrong.add(_cards[_i]);
      });

  void _accept() => setState(() {
        _verdict = Verdict.correct;
        _wrong.removeLast();
        _right++;
      });

  Future<void> _speak() async {
    if (_listening) {
      await App.I.speech.stopListening();
      if (mounted) setState(() => _listening = false);
      return;
    }
    setState(() => _listening = true);
    final set = _backFirst ? widget.deck.frontLang : widget.deck.backLang;
    final ok = await App.I.speech.listen(
      lang: set.isEmpty ? _guess(_expected) : set,
      onText: (t, done) {
        if (!mounted) return;
        setState(() {
          if (t.isNotEmpty && _verdict == null) _text.text = t;
          if (done) _listening = false;
        });
      },
    );
    if (!ok && mounted) {
      setState(() => _listening = false);
      toast(context, tr('خدمة التعرف على الصوت غير متاحة على هذا الهاتف.'));
    }
  }

  static String _guess(String s) => directionOf(s) == TextDirection.rtl ? 'ar' : 'de-DE';

  void _next() => setState(() {
        _i++;
        _verdict = null;
        _text.clear();
      });

  @override
  Widget build(BuildContext context) {
    final done = _i >= _cards.length;
    final colors = RasikhColors.of(context).confidence;
    return Scaffold(
      appBar: AppBar(title: Text(done ? tr('النتيجة') : '${_i + 1} / ${_cards.length}')),
      body: SafeArea(
        child: Narrow(
          child: done
              ? _Result(
                  right: _right,
                  total: _cards.length,
                  wrong: _wrong,
                  onRetry: () => setState(() {
                        _cards = [...widget.cards]..shuffle();
                        _i = _right = 0;
                        _wrong.clear();
                      }))
              : ListView(padding: const EdgeInsets.all(18), children: [
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: CardFace(_cards[_i], answer: false, backFirst: _backFirst))),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _text,
                    enabled: _verdict == null,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _check(),
                    decoration: InputDecoration(
                      labelText: tr('اكتب الجواب أو انطقه'),
                      suffixIcon: IconButton(
                          onPressed: _verdict == null ? _speak : null,
                          tooltip: tr('انطق الجواب'),
                          icon: Icon(_listening ? Icons.stop_circle_outlined : Icons.mic_none)),
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_verdict == null)
                    Row(children: [
                      OutlinedButton(onPressed: _skip, child: Text(tr('لا أعرف'))),
                      const SizedBox(width: 10),
                      Expanded(child: FilledButton(onPressed: _check, child: Text(tr('تحقق')))),
                    ])
                  else ...[
                    Row(children: [
                      Icon(_verdict == Verdict.wrong ? Icons.cancel : Icons.check_circle,
                          color: _verdict == Verdict.wrong ? colors[0] : colors[3]),
                      const SizedBox(width: 8),
                      Text(
                          switch (_verdict!) {
                            Verdict.correct => tr('صحيح'),
                            Verdict.close => tr('صحيح مع خطأ إملائي بسيط'),
                            Verdict.wrong => tr('غير مطابق'),
                          },
                          style: Theme.of(context).textTheme.titleMedium),
                    ]),
                    const SizedBox(height: 10),
                    Card(
                        child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Markup(_expected, style: Theme.of(context).textTheme.bodyLarge))),
                    const SizedBox(height: 14),
                    Row(children: [
                      if (_verdict == Verdict.wrong && _text.text.isNotEmpty) ...[
                        OutlinedButton(onPressed: _accept, child: Text(tr('إجابتي صحيحة'))),
                        const SizedBox(width: 10),
                      ],
                      Expanded(child: FilledButton(onPressed: _next, child: Text(tr('التالي')))),
                    ]),
                  ],
                ]),
        ),
      ),
    );
  }
}

/// Hands-free: reads question, pause, answer, pause, next.
class ListenScreen extends StatefulWidget {
  const ListenScreen({super.key, required this.deck, required this.cards});
  final Deck deck;
  final List<Flash> cards;
  @override
  State<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends State<ListenScreen> {
  var _i = 0, _run = 0, _pause = 4;
  var _answer = false, _playing = false;

  @override
  void initState() {
    super.initState();
    Native.keepScreenOn(true);
    _play();
  }

  @override
  void dispose() {
    _run++;
    App.I.speech.stop();
    Native.keepScreenOn(false);
    super.dispose();
  }

  Future<void> _play() async {
    final run = ++_run;
    bool active() => mounted && run == _run;
    setState(() => _playing = true);
    try {
      while (active()) {
        final c = widget.cards[_i];
        final backFirst = asksBackFirst(c, widget.deck.direction);
        for (final answer in c.type == CardType.reading ? [false] : [false, true]) {
          setState(() => _answer = answer);
          final front = c.type != CardType.basic || answer == backFirst;
          final started = DateTime.now();
          final text = sideText(c, answer: answer, backFirst: backFirst);
          await App.I.speech.speak(text,
              lang: front ? widget.deck.frontLang : widget.deck.backLang, rate: App.I.settings.speechRate);
          if (!active()) return;
          if (text.length > 20 && DateTime.now().difference(started) < const Duration(milliseconds: 150)) {
            throw StateError('no voice');
          }
          await Future<void>.delayed(Duration(seconds: answer ? 2 : _pause));
          if (!active()) return;
        }
        if (_i + 1 >= widget.cards.length) {
          _run++;
          setState(() => _playing = false);
          return;
        }
        setState(() => _i++);
      }
    } catch (_) {
      if (!mounted || !active()) return;
      _run++;
      setState(() => _playing = false);
      toast(context, tr('لا يوجد صوت قراءة لهذه اللغة. ثبّته من إعدادات الهاتف: تحويل النص إلى كلام.'));
    }
  }

  void _stop() {
    _run++;
    App.I.speech.stop();
    setState(() => _playing = false);
  }

  void _jump(int d) {
    _run++;
    App.I.speech.stop();
    setState(() {
      _i = (_i + d).clamp(0, widget.cards.length - 1);
      _answer = false;
    });
    _play();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cards[_i];
    return Scaffold(
      appBar: AppBar(title: Text('${_i + 1} / ${widget.cards.length}')),
      body: SafeArea(
        child: Narrow(
          child: Column(children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(26),
                    child: CardFace(c, answer: _answer, backFirst: asksBackFirst(c, widget.deck.direction))),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton(iconSize: 36, onPressed: () => _jump(-1), tooltip: tr('السابق'), icon: const Icon(Icons.skip_previous)),
              const SizedBox(width: 14),
              IconButton.filled(
                  iconSize: 44,
                  onPressed: _playing ? _stop : _play,
                  tooltip: _playing ? tr('إيقاف') : tr('تشغيل'),
                  icon: Icon(_playing ? Icons.pause : Icons.play_arrow)),
              const SizedBox(width: 14),
              IconButton(iconSize: 36, onPressed: () => _jump(1), tooltip: tr('التالي'), icon: const Icon(Icons.skip_next)),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Row(children: [
                Text(tr('وقت التفكير: {n} ث', {'n': _pause})),
                Expanded(
                    child: Slider(
                        value: _pause.toDouble(), min: 1, max: 15, divisions: 14, onChanged: (v) => setState(() => _pause = v.round()))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
