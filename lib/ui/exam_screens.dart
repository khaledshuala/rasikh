import 'dart:async';
import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/content.dart';
import '../app/exam_pack.dart';
import '../app/native.dart';
import '../core/day.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import '../logic/oral.dart';
import 'common.dart';
import 'library_tab.dart';
import 'markup.dart';
import 'rating_bar.dart';
import 'recorder.dart';
import 'source_view.dart';
import 'study_screen.dart';
import 'theme.dart';

typedef _Exam = ({Subject? subject, List<DeckInfo> decks});

/// Home of the exam that was opened from a file: date, plan, topics, oral simulation.
class ExamScreen extends StatelessWidget {
  const ExamScreen({super.key});

  static Future<_Exam> _load() async {
    final all = await App.I.store.deckInfos(DateTime.now(), books: false);
    final decks = all.where((d) => d.subject.name == App.I.exam?.subject).toList();
    return (subject: decks.firstOrNull?.subject, decks: decks);
  }

  Future<void> _pickDate(BuildContext context, ExamPack exam, Subject s) async {
    final now = DateTime.now();
    final pick = await showModalBottomSheet<DateTime>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final x in exam.periods)
              if (x.end.isAfter(now))
                ListTile(
                  leading: const Icon(Icons.event_outlined),
                  title: Text('${dateLabel(x.start)} – ${dateLabel(x.end)}'),
                  subtitle: Text(daysUntil(x.deadline, now) < 0
                      ? tr('انتهى التسجيل في {d}', {'d': dateLabel(x.deadline)})
                      : tr('آخر موعد للتسجيل {d}', {'d': dateLabel(x.deadline)})),
                  onTap: () => Navigator.pop(c, x.start),
                ),
            ListTile(
              leading: const Icon(Icons.edit_calendar_outlined),
              title: Text(tr('موعد آخر')),
              onTap: () async {
                final d = await showDatePicker(
                    context: c, firstDate: now, lastDate: DateTime(now.year + 4), initialDate: now.add(const Duration(days: 90)));
                if (d != null && c.mounted) Navigator.pop(c, d);
              },
            ),
            Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Text(ExamPack.of(exam.periodsNote),
                    style: Theme.of(c).textTheme.bodySmall)),
          ]),
        ),
      ),
    );
    if (pick != null) await App.I.store.setExam(s.id, DateTime(pick.year, pick.month, pick.day, 9).toUtc());
  }

  @override
  Widget build(BuildContext context) {
    final exam = App.I.exam;
    return Scaffold(
      appBar: AppBar(title: Text(exam == null ? '' : ExamPack.of(exam.title))),
      body: SafeArea(
        child: Live<_Exam>(
          load: _load,
          builder: (context, d) => exam == null || d.subject == null
              ? const SizedBox.shrink()
              : Narrow(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: _plan(context, exam, d),
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _plan(BuildContext context, ExamPack exam, _Exam d) {
    final at = d.decks.map((x) => x.deck.examAt).nonNulls.firstOrNull;
    final left = at == null ? null : daysUntil(at, DateTime.now());
    final total = d.decks.fold(0, (s, x) => s + x.total), fresh = d.decks.fold(0, (s, x) => s + x.fresh);
    final today = d.decks.fold(0, (s, x) => s + x.today);
    final mastery = total == 0 ? 0.0 : d.decks.fold(0.0, (s, x) => s + x.mastery * x.total) / total;
    final t = Theme.of(context).textTheme;
    final period = at == null
        ? null
        : exam.periods.where((p) => dayKey(p.start) == dayKey(at.toLocal())).firstOrNull;
    final toDeadline = period == null ? -1 : daysUntil(period.deadline, DateTime.now());
    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Ring(
                  value: mastery,
                  size: 88,
                  color: subjectColor(3),
                  child: Text('${(mastery * 100).round()}%', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      left == null
                          ? tr('لم تحدد موعد الامتحان')
                          : left < 0
                              ? tr('مضى موعد الامتحان')
                              : tr('بقي {n} يوماً', {'n': left}),
                      style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  Text(tr('بدأت {a} من {b} بطاقة', {'a': total - fresh, 'b': total})),
                  if (toDeadline >= 0) Text(tr('آخر موعد للتسجيل {d}', {'d': dateLabel(period!.deadline)})),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            FilledButton(
                onPressed: today == 0 ? null : () => startToday(context, {for (final x in d.decks) x.deck.id}),
                child: Text(today == 0 ? tr('أنجزت خطة اليوم') : tr('خطة اليوم: {n} بطاقة', {'n': today}))),
            const SizedBox(height: 10),
            OutlinedButton.icon(
                onPressed: () => push<void>(context, OralSetup(decks: d.decks)),
                icon: const Icon(Icons.record_voice_over_outlined),
                label: Text(tr('محاكاة الامتحان الشفوي'))),
            TextButton.icon(
                onPressed: () => _pickDate(context, exam, d.subject!),
                icon: const Icon(Icons.event_outlined),
                label: Text(at == null ? tr('حدد موعد الامتحان') : tr('تغيير الموعد: {d}', {'d': dateLabel(at)}))),
          ]),
        ),
      ),
      heading(context, tr('المواضيع')),
      for (final x in d.decks) DeckTile(x),
      const SizedBox(height: 10),
      _facts(context, exam),
      const SizedBox(height: 12),
      Text(ExamPack.of(exam.note), style: t.bodySmall?.copyWith(height: 1.6)),
    ];
  }

  Widget _facts(BuildContext context, ExamPack exam) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('كيف يجري الامتحان'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Markup(ExamPack.of(exam.facts)),
            if (exam.linkUrl.isNotEmpty) ...[
              const SizedBox(height: 4),
              TextButton.icon(
                  onPressed: () => Native.openUrl(exam.linkUrl),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(ExamPack.of(exam.linkLabel))),
            ],
          ]),
        ),
      );
}

class OralSetup extends StatefulWidget {
  const OralSetup({super.key, required this.decks});
  final List<DeckInfo> decks;
  @override
  State<OralSetup> createState() => _OralSetupState();
}

class _OralSetupState extends State<OralSetup> {
  var _minutes = 30, _voice = true;
  final _off = <int>{};

  Future<void> _start() async {
    final names = {for (final d in widget.decks) if (!_off.contains(d.deck.id)) d.deck.id: isolate(d.deck.name)};
    final cards = await App.I.store.cards(CardFilter(deckIds: names.keys.toSet(), types: {CardType.basic}));
    final pool = [for (final c in cards) if (!c.suspended) OralItem(c, names[c.deckId]!)];
    final items = drawExam(pool, Random(),
        cases: _minutes ~/ 15, questions: _minutes ~/ 5, caseTag: caseTag);
    if (!mounted) return;
    if (items.isEmpty) return toast(context, tr('اختر موضوعاً واحداً على الأقل.'));
    await Navigator.pushReplacement(
        context, MaterialPageRoute<void>(builder: (_) => OralExam(items: items, minutes: _minutes, voice: _voice)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('محاكاة الامتحان الشفوي'))),
        body: SafeArea(
          child: Narrow(
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Text(tr('أجب بصوت عالٍ كأنك أمام اللجنة، ثم قارن بالجواب المرجعي وقيّم نفسك. تظهر المواضيع الضعيفة أكثر.')),
              const SizedBox(height: 16),
              SegmentedButton<int>(
                segments: [for (final m in [15, 30, 45]) ButtonSegment(value: m, label: Text(tr('{n} د', {'n': m})))],
                selected: {_minutes},
                onSelectionChanged: (v) => setState(() => _minutes = v.first),
              ),
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _voice,
                  onChanged: (v) => setState(() => _voice = v),
                  title: Text(tr('الممتحن يقرأ السؤال بصوت'))),
              const SizedBox(height: 6),
              FilledButton(onPressed: _start, child: Text(tr('ابدأ الامتحان'))),
              heading(context, tr('المواضيع')),
              Wrap(spacing: 8, runSpacing: 2, children: [
                for (final d in widget.decks)
                  FilterChip(
                      label: Text(isolate(d.deck.name)),
                      selected: !_off.contains(d.deck.id),
                      onSelected: (v) => setState(() => v ? _off.remove(d.deck.id) : _off.add(d.deck.id))),
              ]),
            ]),
          ),
        ),
      );
}

class OralExam extends StatefulWidget {
  const OralExam({super.key, required this.items, required this.minutes, required this.voice});
  final List<OralItem> items;
  final int minutes;
  final bool voice;
  @override
  State<OralExam> createState() => _OralExamState();
}

class _OralExamState extends State<OralExam> {
  late final _end = DateTime.now().add(Duration(minutes: widget.minutes));
  late final Timer _tick;
  final _player = AudioPlayer();
  final _watch = Stopwatch()..start();
  var _i = 0, _revealed = false, _done = false, _busy = false;
  String? _recording;

  Duration get _left => _end.difference(DateTime.now());

  @override
  void initState() {
    super.initState();
    Native.keepScreenOn(true);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !_done) setState(() {});
    });
    _ask();
  }

  @override
  void dispose() {
    _tick.cancel();
    _player.dispose();
    App.I.speech.stop();
    Native.keepScreenOn(false);
    App.I.store.sessionEnded();
    super.dispose();
  }

  void _ask() {
    if (widget.voice) _say();
  }

  void _say() {
    final c = widget.items[_i].card;
    // The language of a book is recognised from the text.
    App.I.speech.speak(c.front, lang: c.source == null ? 'de-DE' : '', rate: App.I.settings.speechRate);
  }

  void _show() {
    App.I.speech.stop();
    setState(() => _revealed = true);
  }

  Future<void> _rate(int c) async {
    if (_busy) return;
    _busy = true;
    final item = widget.items[_i]..rating = c;
    final now = DateTime.now();
    final fresh = await App.I.store.card(item.card.id);
    if (fresh != null) {
      final exam = (await App.I.store.deckInfos(now, deckId: fresh.deckId)).firstOrNull?.deck.examAt;
      await App.I.store.record(
          fresh.copyWith(memory: App.I.planner.answer(fresh.memory, c, now, examAt: exam)),
          Review(
              at: now.toUtc(),
              confidence: c,
              durationMs: _watch.elapsedMilliseconds.clamp(0, 900000),
              wasNew: fresh.memory.isNew,
              wasMature: fresh.memory.phase == Phase.review,
              deckId: fresh.deckId,
              cardId: fresh.id));
    }
    _watch.reset();
    await _player.stop();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _recording = null;
      _revealed = false;
      if (_i + 1 >= widget.items.length || _left.isNegative) {
        _done = true;
      } else {
        _i++;
      }
    });
    if (!_done) _ask();
  }

  Future<void> _quit() async {
    if (await confirm(context, tr('إنهاء الامتحان؟'), tr('تُحسب الأسئلة التي أجبتها فقط.'), tr('إنهاء')) && mounted) {
      unawaited(App.I.speech.stop());
      setState(() => _done = true);
    }
  }

  @override
  Widget build(BuildContext context) => _done ? _OralResult(widget.items) : _question(context);

  Widget _question(BuildContext context) {
    final item = widget.items[_i], t = Theme.of(context).textTheme;
    final isCase = item.card.tags.contains(caseTag);
    final over = _left.isNegative, s = _left.inSeconds.abs();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _quit();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(onPressed: _quit, tooltip: tr('إنهاء'), icon: const Icon(Icons.close)),
          title: Text('${over ? '+' : ''}${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}',
              textDirection: TextDirection.ltr,
              style: t.titleLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()], color: over ? Theme.of(context).colorScheme.error : null)),
          actions: [Center(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text('${_i + 1} / ${widget.items.length}')))],
        ),
        body: SafeArea(
          child: Narrow(
            child: Column(children: [
              Expanded(
                child: ListView(key: ValueKey(_i), padding: const EdgeInsets.all(16), children: [
                  Text(isCase ? '${tr('حالة')} · ${item.topic}' : item.topic, style: t.labelLarge),
                  const SizedBox(height: 8),
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Markup(item.card.front, style: t.titleLarge?.copyWith(height: 1.45)))),
                  const SizedBox(height: 12),
                  if (!_revealed)
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      OutlinedButton.icon(
                          onPressed: _say,
                          icon: const Icon(Icons.volume_up_outlined),
                          label: Text(tr('أعد السؤال'))),
                      RecordButton(
                          key: ValueKey('r$_i'), label: tr('سجّل إجابتك'), onDone: (f) => setState(() => _recording = f.path)),
                    ]),
                  if (_revealed) ...[
                    if (_recording != null)
                      OutlinedButton.icon(
                          onPressed: () => _player.play(DeviceFileSource(_recording!)),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(tr('اسمع إجابتك'))),
                    heading(context, tr('الجواب المرجعي')),
                    Card(child: Padding(padding: const EdgeInsets.all(18), child: Markup(item.card.back))),
                    if (item.card.source != null) SourceChip(item.card.source!),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 4, 13, 14),
                child: _revealed
                    ? RatingBar(onRate: _rate)
                    : SizedBox(
                        width: double.infinity, child: FilledButton(onPressed: _show, child: Text(tr('أنهيت إجابتي')))),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _OralResult extends StatelessWidget {
  const _OralResult(this.items);
  final List<OralItem> items;
  @override
  Widget build(BuildContext context) {
    final done = items.where((i) => i.rating > 0).toList();
    final topics = <String, List<OralItem>>{};
    for (final i in done) {
      (topics[i.topic] ??= []).add(i);
    }
    final sorted = topics.entries.toList()..sort((a, b) => oralScore(a.value).compareTo(oralScore(b.value)));
    final weak = done.where((i) => i.rating <= 2).map((i) => i.card).toList();
    final score = oralScore(items);
    return Scaffold(
      appBar: AppBar(title: Text(tr('النتيجة'))),
      body: SafeArea(
        child: Narrow(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const SizedBox(height: 10),
            Center(
                child: Ring(
                    value: score,
                    size: 140,
                    stroke: 12,
                    child: Text('${(score * 100).round()}%', style: Theme.of(context).textTheme.headlineMedium))),
            const SizedBox(height: 12),
            Text(tr('أجبت {a} من {b}. النتيجة من تقييمك لنفسك.', {'a': done.length, 'b': items.length}), textAlign: TextAlign.center),
            if (sorted.isNotEmpty) heading(context, tr('حسب الموضوع، الأضعف أولاً')),
            for (final e in sorted)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 4),
                child: Row(children: [
                  Expanded(flex: 3, child: Text(e.key)),
                  Expanded(
                      flex: 2,
                      child: LinearProgressIndicator(
                          value: oralScore(e.value), minHeight: 8, borderRadius: BorderRadius.circular(4), color: subjectColor(3))),
                ]),
              ),
            const SizedBox(height: 20),
            if (weak.isNotEmpty) ...[
              FilledButton(
                  onPressed: () => Navigator.pushReplacement(
                      context, MaterialPageRoute<void>(builder: (_) => StudyScreen(cards: weak, cram: true))),
                  child: Text(tr('راجع نقاط الضعف الآن'))),
              const SizedBox(height: 10),
            ],
            OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(tr('تم'))),
          ]),
        ),
      ),
    );
  }
}
