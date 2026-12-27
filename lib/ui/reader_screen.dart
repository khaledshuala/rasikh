import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import 'card_face.dart';
import 'common.dart';
import 'voice_screen.dart';
import 'markup.dart';
import 'rating_bar.dart';
import 'study_screen.dart';
import 'theme.dart';

/// Reads the topics of a deck page by page. Rating a page puts it into the same
/// spaced repetition as question cards, so topics come back before they fade.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.deck, required this.pages, this.questions});
  final Deck deck;
  final List<Flash> pages;

  /// Asked after the last page; the questions of [deck] when null.
  final List<Flash>? questions;

  static Future<void> open(BuildContext context, Deck deck) async {
    final pages = await App.I.store.cards(CardFilter(deckIds: {deck.id}, types: {CardType.reading}));
    if (!context.mounted) return;
    if (pages.isEmpty) return toast(context, tr('لا توجد مواضيع قراءة هنا بعد.'));
    await push<void>(context, ReaderScreen(deck: deck, pages: pages));
  }

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late final List<Flash> _pages = List.of(widget.pages);
  late final int _first = () {
    final i = _pages.indexWhere((p) => p.memory.isNew);
    return i < 0 ? 0 : i;
  }();
  late final _pager = PageController(initialPage: _first);
  late int _index = _first;
  final _watch = Stopwatch()..start();
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  String _text(int i) => i < _pages.length ? sideText(_pages[i], answer: false, backFirst: false) : '';

  void _prepare() => App.I.speech.prepare(_text(_index), lang: widget.deck.backLang);

  @override
  void dispose() {
    App.I.speech.stop();
    App.I.store.sessionEnded();
    _pager.dispose();
    super.dispose();
  }

  Future<void> _rate(int confidence) async {
    if (_busy || _index >= _pages.length) return;
    _busy = true;
    final i = _index, before = _pages[i], now = DateTime.now();
    final due = before.memory.due;
    // Reading a page again before it is due is free practice and changes nothing.
    if (before.memory.isNew || (due != null && due.isBefore(now))) {
      final after = before.copyWith(
          memory: App.I.planner.answer(before.memory, confidence, now, examAt: widget.deck.examAt));
      await App.I.store.record(
          after,
          Review(
            at: now.toUtc(),
            confidence: confidence,
            durationMs: _watch.elapsedMilliseconds.clamp(0, 300000),
            wasNew: before.memory.isNew,
            wasMature: before.memory.phase == Phase.review,
            deckId: before.deckId,
            cardId: before.id,
          ));
      _pages[i] = after;
    }
    if (!mounted) return;
    setState(() {});
    await _pager.nextPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
    _busy = false;
  }

  void _changed(int i) {
    unawaited(App.I.speech.stop());
    _watch.reset();
    setState(() => _index = i);
    _prepare();
  }

  /// Reads this page and the following ones until the last, or until the user stops, turns the page or rates it.
  Future<void> _readOn() async {
    while (mounted && _index < _pages.length) {
      final i = _index, text = _text(i), watch = Stopwatch()..start();
      final done = await App.I.speech.speak(text,
          lang: widget.deck.backLang, rate: App.I.settings.speechRate, next: _text(i + 1));
      if (!done || !mounted || _index != i || _busy || i + 1 >= _pages.length) return;
      // The phone has no voice for this language: do not run through the pages in silence.
      if (text.length > 20 && watch.elapsedMilliseconds < 150) return;
      // With the screen off nothing is drawn, so an animation would never end.
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await _pager.nextPage(duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
      } else {
        _pager.jumpToPage(i + 1);
      }
      if (_index != i + 1) return;
    }
  }

  Future<void> _questions() async {
    final cards = widget.questions ?? (await App.I.store.cards(CardFilter(deckIds: {widget.deck.id})))
        .where((c) => c.type != CardType.reading && !c.suspended)
        .toList();
    if (!mounted) return;
    if (cards.isEmpty) return Navigator.pop(context);
    await Navigator.pushReplacement(
        context, MaterialPageRoute<void>(builder: (_) => StudyScreen(cards: cards, cram: true)));
  }

  @override
  Widget build(BuildContext context) {
    final c = RasikhColors.of(context), scheme = Theme.of(context).colorScheme;
    final last = _index >= _pages.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(isolate(widget.deck.name), style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
        actions: [
          if (!last)
            ReadAloudButton(_readOn),
          if (!last) Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('${_index + 1}/${_pages.length}'))),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: Row(children: [
              for (final (i, p) in _pages.indexed)
                Expanded(
                  child: Container(
                    height: 5,
                    margin: const EdgeInsets.symmetric(horizontal: 1.5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(3),
                      color: i == _index
                          ? c.accent
                          : p.memory.isNew
                              ? scheme.outlineVariant
                              : c.confidence[(p.memory.confidence - 1).clamp(0, 4)],
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
      body: SafeArea(
        child: Narrow(
          child: Column(children: [
            Expanded(
              child: PageView.builder(
                controller: _pager,
                onPageChanged: _changed,
                itemCount: _pages.length + 1,
                itemBuilder: (_, i) => i == _pages.length
                    ? EmptyState(
                        icon: Icons.task_alt,
                        text: tr('أنهيت قراءة هذا الموضوع. ستعود الصفحات إليك في موعدها.'),
                        action: Column(children: [
                          FilledButton(onPressed: _questions, child: Text(tr('اختبر نفسك في أسئلة الموضوع'))),
                          const SizedBox(height: 10),
                          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('رجوع'))),
                        ]),
                      )
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                        child: Card(
                          child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: ReadingBody(_pages[i])),
                        ),
                      ),
              ),
            ),
            if (!last)
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 2, 13, 14),
                child: Column(children: [
                  Text(tr('كم فهمت من هذه الصفحة؟'), style: Theme.of(context).textTheme.labelLarge),
                  const SizedBox(height: 6),
                  RatingBar(onRate: _rate, reading: true),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}
