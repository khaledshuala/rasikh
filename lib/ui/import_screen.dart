import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app.dart';
import '../app/exam_pack.dart';
import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../io/apkg.dart';
import '../io/package.dart';
import '../io/table.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'deck_screen.dart';
import 'exam_screens.dart';
import 'markup.dart';

/// Downloads sometimes rename unknown types (`.zip`, `.bin`), so a Rasikh file is recognised by its content.
String _extension(String fileName, List<int> bytes) {
  final ext = p.extension(fileName).toLowerCase();
  const known = ['.apkg', '.colpkg', '.csv', '.tsv', '.txt', '.xlsx'];
  return !known.contains(ext) && PackageCodec.isPackage(bytes) ? '.rasikh' : ext;
}

/// Reads any supported file completely; nothing is stored yet.
Future<Result<List<DeckBundle>>> readImport(String fileName, List<int> bytes) async {
  final ext = _extension(fileName, bytes);
  final name = p.basenameWithoutExtension(fileName);
  switch (ext) {
    case '.apkg' || '.colpkg':
      return ApkgImporter(factory: App.I.factory, tempDir: App.I.temp, addMedia: App.I.store.addMedia).read(bytes);
    case '.rasikh':
      return PackageCodec(App.I.store).read(bytes);
    case '.csv' || '.tsv' || '.txt' || '.xlsx':
      return guard(ErrorCode.importFormat, 'تعذّرت قراءة الملف.', () async {
        final cards = cardsFromRows(ext == '.xlsx' ? parseXlsx(bytes) : parseTable(decodeText(bytes)));
        return [DeckBundle(deck: Deck(subjectId: 0, name: name), cards: cards)];
      });
  }
  return const Err(AppError(ErrorCode.importFormat, 'نوع الملف غير مدعوم. المدعوم: apkg وcolpkg وxlsx وcsv وtsv وtxt وrasikh.'));
}

Future<void> startImport(BuildContext context) async {
  // Android does not know the type of .apkg files, so any file may be picked and is checked here.
  final f = await FilePicker.pickFile(type: FileType.any);
  if (f == null || !context.mounted) return;
  final bytes = await f.xFile.readAsBytes();
  if (context.mounted) await openImport(context, f.name, bytes);
}

/// Reads the file and shows the preview; an exam file goes straight into the library.
Future<void> openImport(BuildContext context, String name, List<int> bytes) async {
  showDialog<void>(
      context: context, barrierDismissible: false, builder: (_) => const Center(child: CircularProgressIndicator()));
  Result<List<DeckBundle>> r;
  ExamPack? exam;
  try {
    r = await readImport(name, bytes);
    if (r is Ok && _extension(name, bytes) == '.rasikh') {
      switch (await PackageCodec.readExam(bytes)) {
        case Ok(:final value):
          exam = value;
        case Err(:final error):
          r = Err(error);
      }
    }
    // A pure exam file has only new cards of its own subject; a backup also carries progress or other subjects.
    if (r case Ok(:final value) when exam != null && _isExamFile(exam, value)) {
      await App.I.installExam(exam, value);
      if (!context.mounted) return;
      Navigator.pop(context);
      await push<void>(context, const ExamScreen());
      return;
    }
  } catch (e) {
    r = Err(AppError(ErrorCode.importFormat, 'تعذّرت قراءة الملف.', {'cause': '$e'}));
  }
  if (!context.mounted) return;
  Navigator.pop(context);
  switch (r) {
    case Ok(:final value):
      if (value.every((b) => b.cards.isEmpty)) {
        toast(context, tr('لا توجد بطاقات في هذا الملف.'));
      } else {
        await push<void>(context, PreviewScreen(bundles: value, exam: exam));
      }
    case Err(:final error):
      showError(context, error);
  }
}

bool _isExamFile(ExamPack exam, List<DeckBundle> bundles) =>
    bundles.isNotEmpty &&
    bundles.every((b) => b.subject == exam.subject && b.deck.examAt == null && b.cards.every((c) => c.memory.isNew));

/// Shows what will be added, with the choice to leave cards out.
class PreviewScreen extends StatefulWidget {
  const PreviewScreen({super.key, required this.bundles, this.deckId, this.exam});
  final List<DeckBundle> bundles;

  /// Adds to this deck instead of creating new ones.
  final int? deckId;

  /// Exam section restored together with a backup.
  final ExamPack? exam;
  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  late final _items = [
    for (final (b, x) in widget.bundles.indexed)
      for (final (c, card) in x.cards.indexed) (bundle: b, index: c, card: card)
  ];
  final _off = <int>{};
  late final _name = TextEditingController(text: widget.bundles.length == 1 ? widget.bundles.first.deck.name : '');
  var _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final kept = [
      for (final (b, x) in widget.bundles.indexed)
        DeckBundle(
          subject: x.subject,
          deck: widget.bundles.length == 1 && _name.text.trim().isNotEmpty ? x.deck.copyWith(name: _name.text.trim()) : x.deck,
          cards: [for (final (i, it) in _items.indexed) if (it.bundle == b && !_off.contains(i)) it.card],
        )
    ].where((b) => b.cards.isNotEmpty).toList();
    try {
      final store = App.I.store;
      final into = widget.deckId;
      if (into != null) {
        await store.insertCards(into, [for (final b in kept) ...b.cards]);
        if (mounted) Navigator.pop(context, true);
      } else {
        final ids = await store.insertBundles(kept, fallbackSubject: tr('عام'));
        if (widget.exam case final e?) await App.I.saveExam(e);
        if (!mounted) return;
        if (ids.length == 1) {
          await Navigator.pushReplacement(context, MaterialPageRoute<void>(builder: (_) => DeckScreen(deckId: ids.first)));
        } else {
          Navigator.pop(context, true);
        }
      }
    } catch (e) {
      debugPrint('import: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, tr('تعذّر الحفظ. لم تُضف أي بطاقة.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final n = _items.length - _off.length;
    return Scaffold(
      appBar: AppBar(title: Text(tr('معاينة قبل الإضافة'))),
      body: SafeArea(
        child: Narrow(
          child: Column(children: [
            if (widget.bundles.length == 1 && widget.deckId == null)
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(controller: _name, decoration: InputDecoration(labelText: tr('اسم المجموعة')))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(widget.bundles.length == 1
                  ? tr('المس بطاقة لاستبعادها.')
                  : tr('{n} مجموعات في الملف. المس بطاقة لاستبعادها.', {'n': widget.bundles.length})),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _items.length,
                itemBuilder: (_, i) {
                  final it = _items[i];
                  final row = Opacity(
                      opacity: _off.contains(i) ? .35 : 1,
                      child: CardRow(
                          card: it.card, onTap: () => setState(() => _off.contains(i) ? _off.remove(i) : _off.add(i))));
                  return widget.bundles.length > 1 && it.index == 0
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [heading(context, isolate(widget.bundles[it.bundle].deck.name)), row])
                      : row;
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: n == 0 || _busy ? null : _save, child: Text(tr('أضف {n} بطاقة', {'n': n}))),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
