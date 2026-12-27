import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app.dart';
import '../app/books.dart';
import '../app/native.dart';
import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../io/book_ai.dart';
import '../l10n/tr.dart';
import '../logic/book_text.dart';
import 'common.dart';
import 'create_screen.dart' show showGeminiKeyDialog;
import 'deck_screen.dart';
import 'exam_screens.dart' show OralSetup;
import 'library_tab.dart' show DeckTile;
import 'markup.dart';
import 'reader_screen.dart';
import 'source_view.dart';
import 'study_screen.dart';

/// Lets the user pick a PDF, finds its chapters and opens it.
Future<void> addBook(BuildContext context) async {
  final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf']);
  if (f != null && context.mounted) await takeBook(context, f);
}

/// Books of any size: the file is copied and read page by page, never loaded as a whole.
Future<void> takeBook(BuildContext context, PlatformFile f) async {
  var file = File(f.xFile.path);
  File? copy;
  if (!await file.exists()) {
    // Only an address inside another app, for example in a cloud folder.
    file = copy = File(p.join(App.I.temp.path, 'book.pdf'));
    try {
      await f.xFile.openRead().cast<List<int>>().pipe(copy.openWrite());
    } catch (e) {
      debugPrint('book: $e');
      if (context.mounted) toast(context, tr('تعذّرت قراءة الملف.'));
      return;
    }
  }
  if (context.mounted) await openBookFile(context, file, p.basenameWithoutExtension(f.name), copy: copy);
}

/// [copy] is a temporary file that is deleted once the book has been taken over.
Future<void> openBookFile(BuildContext context, File file, String name, {File? copy}) async {
  final at = ValueNotifier<(int, int)?>(null);
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 18),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: at,
              builder: (_, x, _) => Text([
                tr('يقرأ الكتاب ويبحث عن فصوله…'),
                if (x != null) isolate('${x.$1} / ${x.$2}'),
              ].join('\n')),
            ),
          ),
        ]),
      ),
    ),
  ));
  final r = await App.I.books.add(file, name.replaceAll('_', ' ').trim(),
      partName: (a, b) => tr('صفحات {a}–{b}', {'a': a, 'b': b}), frontName: tr('الصفحات الأولى'), onPage: (i, n) => at.value = (i, n));
  if (copy != null) await copy.delete();
  if (!context.mounted) return;
  Navigator.pop(context);
  switch (r) {
    case Ok(:final value):
      await push<void>(context, BookScreen(value));
    case Err(:final error):
      showError(context, error);
  }
}

typedef _Shelf = ({List<DeckInfo> loose, int today, Set<int> ids});

/// The books, kept apart from the library, today's plan and the exam.
class BooksTab extends StatelessWidget {
  const BooksTab({super.key});

  static Future<_Shelf> _load() async {
    final decks = await App.I.store.deckInfos(DateTime.now(), books: true);
    final known = <int>{};
    for (final b in App.I.books.list) {
      known.addAll((await App.I.books.decks(b.id)).values);
    }
    return (
      loose: decks.where((d) => !known.contains(d.deck.id)).toList(),
      today: decks.fold(0, (s, d) => s + d.today),
      ids: {for (final d in decks) d.deck.id},
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
            heroTag: 'books',
            onPressed: () => addBook(context), icon: const Icon(Icons.add), label: Text(tr('أضف كتاب PDF'))),
        body: ListenableBuilder(
          listenable: App.I.books,
          builder: (context, _) => Live<_Shelf>(
            // Books without decks must appear too, so the list is read again with every change.
            key: ValueKey(App.I.books.list.length),
            load: _load,
            builder: (context, d) => Narrow(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 96), children: [
                Text(tr('الكتب'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                if (App.I.books.list.isEmpty && d.loose.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 40),
                    child: EmptyState(
                        icon: Icons.menu_book_outlined,
                        text: tr('أضف كتاباً بصيغة PDF: ملخص للمواضيع المهمة وأسئلة شائعة لكل فصل، من نص الكتاب فقط، ومع كل جواب صفحته.')),
                  ),
                if (d.today > 0) ...[
                  FilledButton(
                      onPressed: () => startToday(context, d.ids),
                      child: Text(tr('خطة اليوم: {n} بطاقة', {'n': d.today}))),
                  const SizedBox(height: 14),
                ],
                for (final b in App.I.books.list) Padding(padding: const EdgeInsets.only(bottom: 10), child: BookCard(b)),
                // Shared by a friend or restored from a backup: cards without the PDF file.
                for (final (i, x) in d.loose.indexed) ...[
                  if (i == 0 || d.loose[i - 1].subject.id != x.subject.id) heading(context, isolate(x.subject.name)),
                  DeckTile(x),
                ],
              ]),
            ),
          ),
        ),
      );
}

/// Entry to a book in the list.
class BookCard extends StatelessWidget {
  const BookCard(this.book, {super.key});
  final Book book;
  @override
  Widget build(BuildContext context) => Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: CircleAvatar(
              backgroundColor: bookColor, foregroundColor: Colors.white, child: const Icon(Icons.menu_book_outlined)),
          title: Text(isolate(book.title), maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(App.I.books.job?.book == book.id
              ? tr('يجري التلخيص…')
              : tr('{a} من {b} فصل جاهز', {'a': book.state.values.where((s) => s.done).length, 'b': book.chapters.length})),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => push<void>(context, BookScreen(book)),
        ),
      );
}

typedef _BookData = ({Map<int, DeckInfo> decks, List<Flash> cards});

/// Home of a book: plan, important topics, common questions, oral simulation and chapters.
class BookScreen extends StatefulWidget {
  const BookScreen(this.book, {super.key});
  final Book book;
  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  Book get _book => widget.book;
  Books get _books => App.I.books;
  var _awake = false;

  @override
  void initState() {
    super.initState();
    _books.addListener(_keepAwake);
    _keepAwake();
  }

  @override
  void dispose() {
    _books.removeListener(_keepAwake);
    if (_awake) Native.keepScreenOn(false);
    super.dispose();
  }

  /// Android stops the work soon after the screen goes dark.
  void _keepAwake() {
    final on = _books.job != null;
    if (on == _awake) return;
    _awake = on;
    Native.keepScreenOn(on);
  }

  Future<_BookData> _load() async {
    final infos = {for (final d in await App.I.store.deckInfos(DateTime.now(), books: true)) d.deck.id: d};
    final decks = await _books.decks(_book.id);
    return (
      decks: {for (final e in decks.entries) e.key: ?infos[e.value]},
      cards: await App.I.store.bookCards(_book.id),
    );
  }

  Future<void> _make(List<int> chapters) async {
    if (chapters.isEmpty) return;
    final s = App.I.settings;
    var key = await s.geminiKey();
    if (key.isEmpty && mounted) {
      await showGeminiKeyDialog(context);
      key = await s.geminiKey();
    }
    if (key.isEmpty || !mounted) return;
    if (!s.bookConsent) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('قبل أن نبدأ')),
          content: Text(tr('يُرسل نص الفصول التي تختارها إلى Google بمفتاحك أنت، وقد تستخدمه Google لتحسين خدماتها في الخطة المجانية. لا تضف كتباً فيها بيانات مرضى.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('موافق، ابدأ'))),
          ],
        ),
      );
      if (yes != true) return;
      s.bookConsent = true;
    }
    final lang = s.bookLanguage;
    unawaited(_books.make(_book, chapters,
        ai: BookAi(_books.client(key)), language: lang.isEmpty ? 'the same language as the book text' : lang));
  }

  Future<void> _remove() async {
    final cards = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('حذف الكتاب؟')),
        content: Text(tr('يمكنك حذف الملف فقط وإبقاء البطاقات وتقدمك فيها، لكن لن تُفتح صفحات الكتاب منها.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('إلغاء'))),
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('الملف فقط'))),
          TextButton(
              style: TextButton.styleFrom(foregroundColor: Theme.of(c).colorScheme.error),
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('الملف والبطاقات'))),
        ],
      ),
    );
    if (cards == null || !mounted) return;
    Navigator.pop(context);
    await _books.remove(_book, cards: cards);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(isolate(_book.title), style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
                tooltip: tr('صفحات الكتاب'),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                onPressed: () => push<void>(context, BookPages(id: _book.id, title: _book.title))),
            IconButton(tooltip: tr('حذف الكتاب'), icon: const Icon(Icons.delete_outline), onPressed: _remove),
          ],
        ),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: _books,
            builder: (context, _) => Live<_BookData>(
              load: _load,
              builder: (context, d) => Narrow(
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: _body(context, d)),
              ),
            ),
          ),
        ),
      );

  List<Widget> _body(BuildContext context, _BookData d) {
    final t = Theme.of(context).textTheme;
    final decks = d.decks.values.toList();
    final total = decks.fold(0, (s, x) => s + x.total), today = decks.fold(0, (s, x) => s + x.today);
    final mastery = total == 0 ? 0.0 : decks.fold(0.0, (s, x) => s + x.mastery * x.total) / total;
    final active = d.cards.where((c) => !c.suspended);
    final topics = active.where((c) => c.type == CardType.reading && c.source!.important).toList();
    final questions = active.where((c) => c.type != CardType.reading && (c.source!.important || c.source!.asked)).toList();
    final open = [
      for (var i = 0; i < _book.chapters.length; i++)
        if (_book.state[i]?.done != true) i
    ];
    final left = _book.state.values.fold(0, (s, x) => s + x.left);
    final running = _books.job != null;
    return [
      if (decks.isNotEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Ring(
                    value: mastery,
                    size: 80,
                    color: bookColor,
                    child: Text('${(mastery * 100).round()}%', style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('{n} بطاقة', {'n': total}), style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text(tr('كل بطاقة مثبتة باقتباس من صفحتها.')),
                    if (left > 0) Text(tr('استُبعدت {n} لأنها لم تثبت من النص.', {'n': left}), style: t.bodySmall),
                  ]),
                ),
              ]),
              const SizedBox(height: 14),
              FilledButton(
                  onPressed: today == 0 ? null : () => startToday(context, {for (final x in decks) x.deck.id}),
                  child: Text(today == 0 ? tr('أنجزت خطة اليوم') : tr('خطة اليوم: {n} بطاقة', {'n': today}))),
              const SizedBox(height: 10),
              if (topics.isNotEmpty)
                OutlinedButton.icon(
                    onPressed: () => push<void>(
                        context,
                        ReaderScreen(
                            deck: decks.first.deck.copyWith(name: tr('المواضيع المهمة')), pages: topics, questions: questions)),
                    icon: const Icon(Icons.star_outline),
                    label: Text(tr('المواضيع المهمة ({n})', {'n': topics.length}))),
              if (questions.isNotEmpty) ...[
                const SizedBox(height: 10),
                OutlinedButton.icon(
                    onPressed: () => push<void>(context, StudyScreen(cards: questions, cram: true)),
                    icon: const Icon(Icons.help_outline),
                    label: Text(tr('الأسئلة الشائعة ({n})', {'n': questions.length}))),
              ],
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  onPressed: () => push<void>(context, OralSetup(decks: decks)),
                  icon: const Icon(Icons.record_voice_over_outlined),
                  label: Text(tr('محاكاة الامتحان الشفوي'))),
            ]),
          ),
        ),
      const SizedBox(height: 10),
      _work(context, open, running),
      heading(context, tr('الفصول')),
      for (final (i, c) in _book.chapters.indexed) _chapter(context, i, c, d.decks[i], running),
      const SizedBox(height: 10),
      Text(tr('أرقام الصفحات هي ترتيبها في ملف PDF. الصفحات المصوّرة والعربية يقرأها الذكاء الاصطناعي أولاً، فراجع أرقامها في الصفحة الأصلية.'),
          style: t.bodySmall?.copyWith(height: 1.6)),
    ];
  }

  Widget _work(BuildContext context, List<int> open, bool running) {
    final job = _books.job, t = Theme.of(context).textTheme;
    if (job != null && job.book != _book.id) {
      return Text(tr('يجري تلخيص كتاب آخر الآن.'), style: t.bodyMedium);
    }
    final c = job == null ? null : _book.chapters[job.chapter];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (job != null && c != null) ...[
            Text(isolate(c.title), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(switch (job.step) {
              BookStep.reading => tr('يقرأ الصفحات…'),
              BookStep.scanning => tr('يقرأ الصفحات المصوّرة {a}–{b}…', {'a': job.from, 'b': job.to}),
              BookStep.writing => tr('يلخّص الصفحات {a}–{b}…', {'a': job.from, 'b': job.to}),
              BookStep.checking => tr('يطابق كل معلومة مع الصفحات {a}–{b}…', {'a': job.from, 'b': job.to}),
            }),
            const SizedBox(height: 10),
            LinearProgressIndicator(
                value: job.from == 0 ? null : ((job.from - c.from) / c.pages).clamp(0.0, 1.0),
                minHeight: 7,
                borderRadius: BorderRadius.circular(4)),
            const SizedBox(height: 8),
            Text(
                [
                  if (_books.waiting > 0) tr('ينتظر بعده {n} فصل.', {'n': _books.waiting}),
                  tr('أبقِ التطبيق مفتوحاً. ما انتهى محفوظ.'),
                ].join(' '),
                style: t.bodySmall),
            TextButton.icon(onPressed: _books.stop, icon: const Icon(Icons.stop_circle_outlined), label: Text(tr('إيقاف'))),
          ] else ...[
            if (_books.failedBook == _book.id && _books.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(tr(_books.error!.message), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (open.isEmpty)
              Text(tr('اكتمل تلخيص الكتاب.'), style: t.titleMedium)
            else ...[
              Text(tr('اختر فصلاً، أو لخّص الكتاب كله. التلخيص والأسئلة والأجوبة من نص الكتاب فقط.')),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: App.I.settings.bookLanguage,
                decoration: InputDecoration(labelText: tr('لغة البطاقات')),
                items: [
                  DropdownMenuItem(value: '', child: Text(tr('لغة الكتاب نفسها (الأدق)'))),
                  const DropdownMenuItem(value: 'العربية', child: Text('العربية')),
                  const DropdownMenuItem(value: 'Deutsch', child: Text('Deutsch')),
                  const DropdownMenuItem(value: 'English', child: Text('English')),
                ],
                onChanged: (v) => App.I.settings.bookLanguage = v ?? '',
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                  onPressed: () => _make(open),
                  icon: const Icon(Icons.auto_awesome),
                  label: Text(_book.state.isEmpty ? tr('لخّص الكتاب كله') : tr('أكمل الفصول الباقية ({n})', {'n': open.length}))),
            ],
          ],
        ]),
      ),
    );
  }

  Widget _chapter(BuildContext context, int i, Chapter c, DeckInfo? deck, bool running) {
    final s = _book.state[i];
    final state = s == null
        ? ''
        : !s.done
            ? tr('لم يكتمل')
            : deck == null
                ? tr('لا مواضيع للتلخيص')
                : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 8, 4),
          leading: Ring(
              value: deck?.mastery ?? 0,
              size: 42,
              stroke: 4,
              color: bookColor,
              child: Text('${i + 1}', style: Theme.of(context).textTheme.labelMedium)),
          title: Text(isolate(c.title), maxLines: 3, overflow: TextOverflow.ellipsis),
          subtitle: Text([
            tr('صفحات {a}–{b}', {'a': c.from, 'b': c.to}),
            if (deck != null) tr('{n} بطاقة', {'n': deck.total}),
            if (state.isNotEmpty) state,
            if (s case ChapterState(:final skipped) when skipped.isNotEmpty) tr('لم تُقرأ صفحات: {p}', {'p': isolate(skipped.join(', '))}),
          ].join(' · ')),
          trailing: s?.done == true
              ? const Icon(Icons.chevron_right)
              : IconButton(
                  tooltip: tr('لخّص هذا الفصل'),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  onPressed: running && _books.job?.book != _book.id ? null : () => _make([i])),
          onTap: deck != null
              ? () => push<void>(context, DeckScreen(deckId: deck.deck.id))
              : () => push<void>(context, BookPages(id: _book.id, title: _book.title, page: c.from)),
        ),
      ),
    );
  }
}
