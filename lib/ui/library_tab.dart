import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'create_screen.dart';
import 'deck_screen.dart';
import 'deck_settings.dart';
import 'home_screen.dart' show samples;
import 'import_screen.dart';
import 'markup.dart';
import 'reorder_screen.dart';
import 'theme.dart';

/// Asks for a name and creates a deck; offers the first card right away.
Future<void> createDeck(BuildContext context, {int? subjectId}) async {
  final name = await askText(context, tr('مجموعة جديدة'), hint: tr('مثال: الفصل الأول'));
  if (name == null || !context.mounted) return;
  final store = App.I.store;
  final subjects = (await LibraryTab._load()).subjects;
  final sid = subjectId ??
      (subjects.isEmpty ? await store.saveSubject(Subject(name: tr('عام'))) : subjects.first.id);
  final id = await store.saveDeck(Deck(subjectId: sid, name: name));
  if (context.mounted) await push<void>(context, DeckScreen(deckId: id));
}

typedef _Lib = ({List<Subject> subjects, List<DeckInfo> decks});

class LibraryTab extends StatelessWidget {
  const LibraryTab({super.key});

  /// Subjects and decks without those of the books, which have their own tab.
  static Future<_Lib> _load() async {
    final all = await App.I.store.deckInfos(DateTime.now());
    final decks = all.where((d) => !d.ofBook).toList();
    final hidden = {for (final d in all) d.subject.id}.difference({for (final d in decks) d.subject.id});
    return (
      subjects: [for (final s in await App.I.store.subjects()) if (!hidden.contains(s.id)) s],
      decks: decks,
    );
  }

  void _add(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (s) {
          Widget row(IconData i, String t, VoidCallback f) => ListTile(
              leading: Icon(i),
              title: Text(t),
              onTap: () {
                Navigator.pop(s);
                f();
              });
          return SafeArea(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                row(Icons.add_card, tr('مجموعة جديدة'), () => createDeck(context)),
                row(Icons.create_new_folder_outlined, tr('مادة جديدة'), () => _editSubject(context, null)),
                row(Icons.auto_awesome_outlined, tr('حوّل نصاً أو صورة إلى بطاقات'),
                    () => push<void>(context, const CreateScreen())),
                row(Icons.file_open_outlined, tr('استيراد من Anki أو Excel أو CSV'), () => startImport(context)),
                for (final x in samples)
                  row(Icons.translate, tr(x.title), () => App.I.installSample(x.file, tr(x.subject))),
              ]),
            ),
          );
        },
      );

  static Future<void> _editSubject(BuildContext context, Subject? s) async {
    final name = await askText(context, s == null ? tr('مادة جديدة') : tr('اسم المادة'), initial: s?.name ?? '');
    if (name == null) return;
    final color = s?.color ?? (await App.I.store.subjects()).length;
    await App.I.store.saveSubject(Subject(id: s?.id ?? 0, name: name, color: color, position: s?.position ?? 0));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
            heroTag: 'library',
            onPressed: () => _add(context), icon: const Icon(Icons.add), label: Text(tr('إضافة'))),
        body: Live<_Lib>(
          load: _load,
          builder: (context, d) => Narrow(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 96), children: [
              TextField(
                readOnly: true,
                onTap: () => push<void>(context, const SearchScreen()),
                decoration:
                    InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('بحث في كل البطاقات')),
              ),
              if (d.subjects.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 60),
                  child: EmptyState(icon: Icons.style_outlined, text: tr('مكتبتك فارغة. أضف مجموعة أو استورد ملفاً.')),
                ),
              for (final (i, s) in d.subjects.indexed) ...[
                _subjectHeader(context, d, s, i),
                for (final x in d.decks.where((x) => x.subject.id == s.id)) DeckTile(x),
                if (!d.decks.any((x) => x.subject.id == s.id))
                  TextButton.icon(
                      onPressed: () => createDeck(context, subjectId: s.id),
                      icon: const Icon(Icons.add),
                      label: Text(tr('أضف مجموعة إلى هذه المادة'))),
              ],
            ]),
          ),
        ),
      );

  Widget _subjectHeader(BuildContext context, _Lib d, Subject s, int i) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 6),
        child: Row(children: [
          Container(
              width: 6,
              height: 24,
              decoration: BoxDecoration(color: subjectColor(s.color), borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 10),
          Expanded(
              child: Text(isolate(s.name), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          PopupMenuButton<String>(
            onSelected: (v) => _subjectAction(context, d, s, i, v),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'deck', child: Text(tr('مجموعة جديدة'))),
              PopupMenuItem(value: 'rename', child: Text(tr('إعادة التسمية'))),
              PopupMenuItem(value: 'color', child: Text(tr('تغيير اللون'))),
              if (d.decks.where((x) => x.subject.id == s.id).length > 1)
                PopupMenuItem(value: 'order', child: Text(tr('ترتيب المجموعات'))),
              if (i > 0) PopupMenuItem(value: 'up', child: Text(tr('نقل لأعلى'))),
              if (i < d.subjects.length - 1) PopupMenuItem(value: 'down', child: Text(tr('نقل لأسفل'))),
              PopupMenuItem(value: 'delete', child: Text(tr('حذف المادة'))),
            ],
          ),
        ]),
      );

  Future<void> _subjectAction(BuildContext context, _Lib d, Subject s, int i, String v) async {
    final store = App.I.store;
    switch (v) {
      case 'deck':
        await createDeck(context, subjectId: s.id);
      case 'order':
        await push<void>(
            context,
            ReorderScreen(
                title: tr('ترتيب المجموعات'),
                items: [for (final x in d.decks) if (x.subject.id == s.id) (id: x.deck.id, label: isolate(x.deck.name))],
                save: store.reorderDecks));
      case 'rename':
        await _editSubject(context, s);
      case 'color':
        final c = await showDialog<int>(
          context: context,
          builder: (x) => AlertDialog(
            title: Text(tr('تغيير اللون')),
            content: Wrap(spacing: 12, runSpacing: 12, children: [
              for (final (i, c) in subjectPalette.indexed)
                InkWell(
                  onTap: () => Navigator.pop(x, i),
                  customBorder: const CircleBorder(),
                  child: CircleAvatar(
                      radius: 24, backgroundColor: c, child: i == s.color ? const Icon(Icons.check, color: Colors.white) : null),
                ),
            ]),
          ),
        );
        if (c != null) await store.saveSubject(Subject(id: s.id, name: s.name, color: c, position: s.position));
      case 'up' || 'down':
        final ids = d.subjects.map((x) => x.id).toList();
        final j = v == 'up' ? i - 1 : i + 1;
        ids.insert(j, ids.removeAt(i));
        await store.reorderSubjects(ids);
      case 'delete':
        final n = d.decks.where((x) => x.subject.id == s.id).fold(0, (a, x) => a + x.total);
        if (await confirm(context, tr('حذف «{s}»؟', {'s': s.name}),
            tr('ستُحذف كل مجموعاتها وعدد {n} من البطاقات مع تقدمك فيها.', {'n': n}), tr('حذف'))) {
          await store.deleteSubject(s.id);
        }
    }
  }
}

class DeckTile extends StatelessWidget {
  const DeckTile(this.info, {super.key});
  final DeckInfo info;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.fromSTEB(14, 4, 14, 4),
            leading: Ring(
              value: info.mastery,
              size: 46,
              stroke: 5,
              color: subjectColor(info.subject.color),
              child: Text('${(info.mastery * 100).round()}', style: Theme.of(context).textTheme.labelMedium),
            ),
            title: Text(isolate(info.deck.name)),
            subtitle: Text([
              tr('{n} بطاقة', {'n': info.total}),
              if (info.reading > 0) tr('{n} للقراءة', {'n': info.reading}),
            ].join(' · ')),
            trailing: info.today == 0
                ? null
                : Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
                    child: Text('${info.today}',
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.onPrimaryContainer, fontWeight: FontWeight.w700)),
                  ),
            onTap: () => push<void>(context, DeckScreen(deckId: info.deck.id)),
            onLongPress: () => push<void>(context, DeckSettings(deck: info.deck)),
          ),
        ),
      );
}
