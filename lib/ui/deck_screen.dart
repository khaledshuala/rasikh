import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../app/app.dart';
import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../io/package.dart';
import '../io/table.dart';
import '../l10n/tr.dart';
import 'browse_screen.dart';
import 'common.dart';
import 'create_screen.dart';
import 'deck_settings.dart';
import 'editor_screen.dart';
import 'markup.dart';
import 'practice_screens.dart';
import 'reader_screen.dart';
import 'reorder_screen.dart';
import 'study_screen.dart';
import 'theme.dart';

String safeFileName(String s) {
  final n = s.replaceAll(RegExp(r'[\\/:*?"<>|\n]'), ' ').trim();
  return n.isEmpty ? 'Rasikh' : (n.length > 60 ? n.substring(0, 60).trim() : n);
}

typedef _DeckData = ({DeckInfo? info, List<Flash> cards, List<String> tags});

class DeckScreen extends StatefulWidget {
  const DeckScreen({super.key, required this.deckId});
  final int deckId;
  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> {
  final _live = GlobalKey<LiveState<_DeckData>>();
  final _search = TextEditingController();
  String? _tag;
  var _starred = false, _weak = false;
  final _selected = <int>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Store get _store => App.I.store;

  Future<_DeckData> _load() async {
    final info = (await _store.deckInfos(DateTime.now(), deckId: widget.deckId)).firstOrNull;
    final cards = await _store.cards(CardFilter(
        deckIds: {widget.deckId}, text: _search.text, tag: _tag, starred: _starred, weak: _weak));
    return (info: info, cards: cards, tags: await _store.tags(widget.deckId));
  }

  void _filter(VoidCallback f) {
    setState(() {
      f();
      _selected.clear();
    });
    _live.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) => Live<_DeckData>(
        key: _live,
        load: _load,
        builder: (context, d) {
          final info = d.info;
          if (info == null) return Scaffold(appBar: AppBar(), body: EmptyState(icon: Icons.style, text: tr('حُذفت هذه المجموعة.')));
          return PopScope(
            canPop: _selected.isEmpty,
            onPopInvokedWithResult: (popped, _) {
              if (!popped) setState(_selected.clear);
            },
            child: Scaffold(
              appBar: _selected.isEmpty ? _bar(d, info) : _selectionBar(d),
              floatingActionButton: _selected.isEmpty
                  ? FloatingActionButton(
                      onPressed: () => push<Flash>(context, EditorScreen(deckId: widget.deckId)),
                      tooltip: tr('بطاقة جديدة'),
                      child: const Icon(Icons.add))
                  : null,
              body: SafeArea(
                bottom: false,
                child: Narrow(
                  child: CustomScrollView(slivers: [
                    SliverPadding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), sliver: SliverToBoxAdapter(child: _header(d, info))),
                    if (d.cards.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 30),
                          child: EmptyState(
                              icon: Icons.style_outlined,
                              text: info.total == 0 ? tr('أضف أول بطاقة بزر الإضافة.') : tr('لا بطاقات بهذه الشروط.')),
                        ),
                      ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                      sliver: SliverList.builder(itemCount: d.cards.length, itemBuilder: (_, i) => _row(d, i)),
                    ),
                  ]),
                ),
              ),
            ),
          );
        },
      );

  AppBar _bar(_DeckData d, DeckInfo info) => AppBar(
        title: Text(isolate(info.deck.name), overflow: TextOverflow.ellipsis),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) => _menu(v, info),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'settings', child: Text(tr('إعدادات المجموعة'))),
              PopupMenuItem(value: 'text', child: Text(tr('أضف من نص أو ملف'))),
              if (info.total > 1) PopupMenuItem(value: 'order', child: Text(tr('ترتيب البطاقات'))),
              PopupMenuItem(value: 'share', child: Text(tr('مشاركة المجموعة'))),
              PopupMenuItem(value: 'csv', child: Text(tr('حفظ كجدول CSV'))),
              PopupMenuItem(value: 'delete', child: Text(tr('حذف المجموعة'))),
            ],
          ),
        ],
      );

  Future<void> _menu(String v, DeckInfo info) async {
    final deck = info.deck;
    switch (v) {
      case 'settings':
        await push<void>(context, DeckSettings(deck: deck));
      case 'text':
        await push<void>(context, CreateScreen(deckId: deck.id));
      case 'order':
        final cards = await _store.cards(CardFilter(deckIds: {deck.id}));
        if (!mounted) return;
        await push<void>(
            context,
            ReorderScreen(
                title: tr('ترتيب البطاقات'),
                items: [for (final c in cards) (id: c.id, label: c.front.isEmpty ? tr('[صورة]') : plainText(c.front))],
                save: _store.reorderCards));
      case 'share':
        switch (await PackageCodec(_store).export(deckIds: {deck.id}, progress: false)) {
          case Ok(:final value):
            final f = File(p.join(App.I.temp.path, '${safeFileName(deck.name)}.rasikh'));
            await f.writeAsBytes(value, flush: true);
            await SharePlus.instance.share(ShareParams(
                files: [XFile(f.path, mimeType: 'application/octet-stream')],
                text: tr('مجموعة «{n}» لتطبيق راسخ', {'n': deck.name})));
          case Err(:final error):
            if (mounted) showError(context, error);
        }
      case 'csv':
        final cards = await _store.cards(CardFilter(deckIds: {deck.id}));
        // The BOM makes Excel read Arabic and umlauts correctly.
        final uri = await FilePicker.saveFile(
            fileName: '${safeFileName(deck.name)}.csv', bytes: utf8.encode('\uFEFF${toCsv(cards)}'), mimeType: 'text/csv');
        if (uri != null && mounted) toast(context, tr('حُفظ الملف.'));
      case 'delete':
        if (await confirm(context, tr('حذف «{s}»؟', {'s': deck.name}),
                tr('ستُحذف {n} من البطاقات مع تقدمك فيها.', {'n': info.total}), tr('حذف')) &&
            mounted) {
          Navigator.pop(context);
          await _store.deleteDeck(deck.id);
        }
    }
  }

  Future<void> _practice(DeckInfo info, String mode) async {
    var cards = _selected.isEmpty
        ? await _store.cards(CardFilter(deckIds: {info.deck.id}, text: _search.text, tag: _tag, starred: _starred, weak: _weak))
        : [
            for (final c in await _store.cards(CardFilter(deckIds: {info.deck.id})))
              if (_selected.contains(c.id)) c
          ];
    cards = cards.where((c) => !c.suspended).toList();
    if (mode == 'quiz' || mode == 'write') {
      cards = cards
          .where((c) => c.type == CardType.basic && c.front.trim().isNotEmpty && c.back.trim().isNotEmpty)
          .toList();
    }
    if (!mounted) return;
    if (cards.isEmpty) return toast(context, tr('لا بطاقات مناسبة لهذا الوضع.'));
    await push<void>(
        context,
        switch (mode) {
          'quiz' => QuizScreen(cards: cards),
          'write' => WriteScreen(deck: info.deck, cards: cards),
          'listen' => ListenScreen(deck: info.deck, cards: cards),
          'cram' => StudyScreen(cards: cards, cram: true),
          _ => BrowseScreen(deck: info.deck, cards: cards),
        });
  }

  Widget _header(_DeckData d, DeckInfo info) {
    final t = Theme.of(context).textTheme;
    Widget mode(IconData i, String label, VoidCallback f) => ActionChip(
        avatar: Icon(i, size: 18),
        label: Text(label),
        onPressed: f,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Ring(
                  value: info.mastery,
                  size: 76,
                  color: subjectColor(info.subject.color),
                  child: Text('${(info.mastery * 100).round()}%', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              const SizedBox(width: 16),
              Expanded(
                child: Text([
                  tr('{n} بطاقة', {'n': info.total}),
                  tr('{a} للمراجعة و{b} جديدة اليوم', {'a': info.due, 'b': info.newToday}),
                  if (info.deck.examAt != null) tr('الامتحان: {d}', {'d': dateLabel(info.deck.examAt!)}),
                ].join('\n'), style: t.bodyMedium?.copyWith(height: 1.6)),
              ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              if (info.reading > 0) ...[
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () => ReaderScreen.open(context, info.deck),
                        icon: const Icon(Icons.menu_book_outlined),
                        label: Text(tr('اقرأ')))),
                const SizedBox(width: 10),
              ],
              Expanded(
                  child: FilledButton.icon(
                      onPressed: () => startToday(context, {info.deck.id}),
                      icon: const Icon(Icons.play_arrow),
                      label: Text(info.today > 0 ? tr('ذاكر ({n})', {'n': info.today}) : tr('ذاكر')))),
            ]),
          ]),
        ),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        mode(Icons.quiz_outlined, tr('اختبار اختيارات'), () => _practice(info, 'quiz')),
        mode(Icons.edit_outlined, tr('كتابة ونطق'), () => _practice(info, 'write')),
        mode(Icons.headphones_outlined, tr('استماع'), () => _practice(info, 'listen')),
        mode(Icons.view_carousel_outlined, tr('تصفح'), () => _practice(info, 'browse')),
        mode(Icons.bolt_outlined, tr('مراجعة حرة'), () => _practice(info, 'cram')),
      ]),
      const SizedBox(height: 14),
      TextField(
        controller: _search,
        onChanged: (_) => _filter(() {}),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: tr('بحث في المجموعة'),
          isDense: true,
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(onPressed: () => _filter(_search.clear), tooltip: tr('مسح'), icon: const Icon(Icons.close)),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 8, children: [
        FilterChip(label: Text(tr('المميزة')), selected: _starred, onSelected: (v) => _filter(() => _starred = v)),
        FilterChip(label: Text(tr('الضعيفة')), selected: _weak, onSelected: (v) => _filter(() => _weak = v)),
        for (final t in d.tags)
          FilterChip(label: Text(t), selected: _tag == t, onSelected: (v) => _filter(() => _tag = v ? t : null)),
      ]),
      const SizedBox(height: 8),
    ]);
  }

  Widget _row(_DeckData d, int i) {
    final c = d.cards[i];
    return CardRow(
      card: c,
      selected: _selected.contains(c.id),
      onTap: () => _selected.isEmpty
          ? push<Flash>(context, EditorScreen(deckId: c.deckId, card: c))
          : setState(() => _selected.contains(c.id) ? _selected.remove(c.id) : _selected.add(c.id)),
      onLongPress: () => setState(() => _selected.add(c.id)),
    );
  }

  AppBar _selectionBar(_DeckData d) {
    final ids = {..._selected};
    final chosen = d.cards.where((c) => ids.contains(c.id)).toList();
    Future<void> act(Future<void> Function() f) async {
      await f();
      if (mounted) setState(_selected.clear);
    }

    return AppBar(
      leading: IconButton(onPressed: () => setState(_selected.clear), tooltip: tr('إلغاء التحديد'), icon: const Icon(Icons.close)),
      title: Text('${ids.length}'),
      actions: [
        IconButton(
            onPressed: () => setState(() => _selected.addAll(d.cards.map((c) => c.id))),
            tooltip: tr('تحديد الكل'),
            icon: const Icon(Icons.select_all)),
        IconButton(
            onPressed: () => _practice(d.info!, 'cram'), tooltip: tr('ذاكر المحدد'), icon: const Icon(Icons.play_arrow)),
        PopupMenuButton<String>(
          itemBuilder: (_) => [
            PopupMenuItem(value: 'star', child: Text(chosen.every((c) => c.starred) ? tr('إزالة النجمة') : tr('تمييز بنجمة'))),
            PopupMenuItem(value: 'tag', child: Text(tr('إضافة وسم'))),
            PopupMenuItem(value: 'move', child: Text(tr('نقل إلى مجموعة أخرى'))),
            PopupMenuItem(value: 'pause', child: Text(chosen.every((c) => c.suspended) ? tr('إعادة تفعيل') : tr('إيقاف مؤقت'))),
            PopupMenuItem(value: 'reset', child: Text(tr('تصفير التقدم'))),
            PopupMenuItem(value: 'delete', child: Text(tr('حذف'))),
          ],
          onSelected: (v) async {
            switch (v) {
              case 'star':
                await act(() => _store.setStarred(ids, !chosen.every((c) => c.starred)));
              case 'pause':
                await act(() => _store.setSuspended(ids, !chosen.every((c) => c.suspended)));
              case 'tag':
                final t = await askText(context, tr('إضافة وسم'));
                if (t != null) {
                  for (final x in parseTags(t)) {
                    await _store.addTag(ids, x);
                  }
                  if (mounted) setState(_selected.clear);
                }
              case 'move':
                final to = await pickDeck(context, except: widget.deckId);
                if (to != null) await act(() => _store.moveCards(ids, to));
              case 'reset':
                if (await confirm(context, tr('تصفير التقدم؟'),
                    tr('ستعود {n} من البطاقات جديدة كأنك لم تذاكرها.', {'n': ids.length}), tr('تصفير'))) {
                  await act(() => _store.resetProgress(ids));
                }
              case 'delete':
                if (await confirm(context, tr('حذف البطاقات؟'), tr('ستُحذف {n} من البطاقات نهائياً.', {'n': ids.length}), tr('حذف'))) {
                  await act(() => _store.deleteCards(ids));
                }
            }
          },
        ),
      ],
    );
  }
}

/// Lets the user pick a deck.
Future<int?> pickDeck(BuildContext context, {int? except}) async {
  final decks = await App.I.store.deckInfos(DateTime.now(), books: false);
  if (!context.mounted) return null;
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (s) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        for (final d in decks)
          if (d.deck.id != except)
            ListTile(title: Text(isolate(d.deck.name)), subtitle: Text(isolate(d.subject.name)), onTap: () => Navigator.pop(s, d.deck.id)),
      ]),
    ),
  );
}

class CardRow extends StatelessWidget {
  const CardRow({super.key, required this.card, required this.onTap, this.onLongPress, this.selected = false});
  final Flash card;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = card;
    final colors = RasikhColors.of(context);
    final front = plainText(c.front), back = plainText(c.back).replaceAll('\n', ' ');
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: selected ? scheme.primaryContainer : null,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Icon(
                  switch (c.type) {
                    CardType.reading => Icons.menu_book_outlined,
                    CardType.occlusion => Icons.image_outlined,
                    CardType.cloze => Icons.space_bar,
                    CardType.basic => Icons.style_outlined,
                  },
                  size: 20,
                  color: c.memory.confidence == 0 ? scheme.outline : colors.confidence[(c.memory.confidence - 1).clamp(0, 4)]),
              const SizedBox(width: 12),
              Expanded(
                child: Opacity(
                  opacity: c.suspended ? .5 : 1,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(front.isEmpty ? tr('[صورة]') : front,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textDirection: front.isEmpty ? null : directionOf(front),
                        style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 15.5)),
                    if (back.isNotEmpty)
                      Text(back,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: directionOf(back),
                          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14)),
                  ]),
                ),
              ),
              if (c.suspended) Icon(Icons.pause_circle_outline, size: 18, color: scheme.outline),
              if (c.starred) Icon(Icons.star, size: 18, color: colors.accent),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Search over every deck. The text stays when returning from a card.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  static var _last = '';
  final _text = TextEditingController(text: _last);
  final _live = GlobalKey<LiveState<List<Flash>>>();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed() {
    _last = _text.text;
    setState(() {});
    _live.currentState?.reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: _text,
            autofocus: _last.isEmpty,
            onChanged: (_) => _changed(),
            decoration: InputDecoration(
              hintText: tr('بحث في كل البطاقات'),
              isDense: true,
              suffixIcon: _text.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _text.clear();
                        _changed();
                      },
                      tooltip: tr('مسح'),
                      icon: const Icon(Icons.close)),
            ),
          ),
        ),
        body: SafeArea(
          child: Live<List<Flash>>(
            key: _live,
            load: () async =>
                _text.text.trim().isEmpty ? const [] : App.I.store.cards(CardFilter(text: _text.text), limit: 200),
            builder: (context, cards) => cards.isEmpty
                ? EmptyState(
                    icon: Icons.search, text: _text.text.trim().isEmpty ? tr('اكتب كلمة من السؤال أو الجواب.') : tr('لا نتائج.'))
                : Narrow(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: cards.length,
                      itemBuilder: (_, i) => CardRow(
                          card: cards[i],
                          onTap: () => push<Flash>(context, EditorScreen(deckId: cards[i].deckId, card: cards[i]))),
                    ),
                  ),
          ),
        ),
      );
}
