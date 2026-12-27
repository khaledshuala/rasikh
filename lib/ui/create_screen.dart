import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/native.dart';
import '../core/result.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../io/gemini.dart';
import '../io/table.dart';
import '../l10n/tr.dart';
import '../logic/generator.dart';
import 'book_screens.dart' show takeBook;
import 'common.dart';
import 'import_screen.dart';

/// Turns text or a photo into reading pages and questions.
class CreateScreen extends StatefulWidget {
  const CreateScreen({super.key, this.initialText = '', this.deckId});
  final String initialText;
  final int? deckId;
  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  late final _text = TextEditingController(text: widget.initialText);
  ({String name, List<int> bytes, String mime})? _file;
  var _kind = AiKind.both, _count = 15, _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['pdf', 'txt', 'md', 'jpg', 'jpeg', 'png', 'webp']);
    if (f == null || !mounted) return;
    final ext = (f.extension ?? f.name.split('.').last).toLowerCase();
    // A PDF becomes a book: no size limit, and every card is checked against its page.
    if (ext == 'pdf') return takeBook(context, f);
    final bytes = await f.xFile.readAsBytes();
    if (!mounted) return;
    setState(() {
      if (ext == 'txt' || ext == 'md') {
        _text.text = decodeText(bytes);
      } else {
        _file = (name: f.name, bytes: bytes, mime: 'image/${ext == 'jpg' ? 'jpeg' : ext}');
      }
    });
  }

  Future<void> _photo() async {
    try {
      final f = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2200, maxHeight: 2200, imageQuality: 85);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => _file = (name: tr('صورة'), bytes: bytes, mime: 'image/jpeg'));
    } catch (_) {
      if (mounted) toast(context, tr('تعذّر فتح الصورة.'));
    }
  }

  Future<void> _preview(List<Flash> cards) async {
    if (cards.isEmpty) return toast(context, tr('لم أجد ما يصلح بطاقات في هذا النص.'));
    final done = await push<bool>(
        context,
        PreviewScreen(
            deckId: widget.deckId, bundles: [DeckBundle(deck: Deck(subjectId: 0, name: tr('مجموعة جديدة')), cards: cards)]));
    if (done == true && mounted) Navigator.pop(context);
  }

  bool _hasText() {
    if (_text.text.trim().isNotEmpty) return true;
    toast(context, _file == null ? tr('الصق نصاً أولاً.') : tr('الصور تحتاج الذكاء الاصطناعي.'));
    return false;
  }

  Future<void> _ai() async {
    if (_text.text.trim().isEmpty && _file == null) return toast(context, tr('الصق نصاً أو اختر ملفاً أولاً.'));
    var key = await App.I.settings.geminiKey();
    if (!mounted) return;
    if (key.isEmpty) {
      await showGeminiKeyDialog(context);
      key = await App.I.settings.geminiKey();
      if (key.isEmpty) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final r = await GeminiClient(apiKey: key).createCards(
        text: _text.text,
        file: _file?.bytes,
        mimeType: _file?.mime,
        kind: _kind,
        count: _count,
        language: App.I.settings.aiLanguage);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case Ok(:final value):
        await _preview(value);
      case Err(:final error):
        showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('حوّل نصاً إلى بطاقات'))),
      body: SafeArea(
        child: Narrow(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextField(
                controller: _text,
                minLines: 7,
                maxLines: 14,
                decoration: InputDecoration(hintText: tr('الصق هنا نص الدرس أو ملاحظاتك'), alignLabelWithHint: true)),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                  child: OutlinedButton.icon(
                      onPressed: _pick, icon: const Icon(Icons.attach_file), label: Text(tr('ملف أو صورة')))),
              const SizedBox(width: 10),
              Expanded(
                  child: OutlinedButton.icon(
                      onPressed: _photo, icon: const Icon(Icons.photo_camera_outlined), label: Text(tr('صوّر صفحة')))),
            ]),
            if (_file != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: InputChip(label: Text(_file!.name), onDeleted: () => setState(() => _file = null)),
              ),
            heading(context, tr('على هاتفك، دون إنترنت')),
            OutlinedButton.icon(
                onPressed: () {
                  if (_hasText()) _preview(readingFromText(_text.text));
                },
                icon: const Icon(Icons.menu_book_outlined),
                label: Text(tr('قسّم النص إلى صفحات قراءة'))),
            const SizedBox(height: 10),
            OutlinedButton.icon(
                onPressed: () {
                  if (_hasText()) {
                    // Cells copied from a spreadsheet are separated by tabs.
                    final t = _text.text;
                    _preview(t.contains('\t') ? cardsFromRows(parseTable(t)) : cardsFromNotes(t));
                  }
                },
                icon: const Icon(Icons.style_outlined),
                label: Text(tr('استخرج أسئلة من الملاحظات'))),
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr('يتعرف على أسطر مثل «المصطلح: الشرح» وعلى سؤال يليه جوابه.'), style: t.bodySmall)),
            heading(context, tr('بالذكاء الاصطناعي (Gemini المجاني)')),
            SegmentedButton<AiKind>(
              segments: [
                ButtonSegment(value: AiKind.both, label: Text(tr('الاثنان'))),
                ButtonSegment(value: AiKind.reading, label: Text(tr('قراءة'))),
                ButtonSegment(value: AiKind.questions, label: Text(tr('أسئلة'))),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            const SizedBox(height: 10),
            Text(tr('عدد البطاقات: {n}', {'n': _count})),
            Slider(
                value: _count.toDouble(), min: 5, max: 40, divisions: 7, onChanged: (v) => setState(() => _count = v.round())),
            DropdownButtonFormField<String>(
              initialValue: App.I.settings.aiLanguage,
              decoration: InputDecoration(labelText: tr('لغة البطاقات')),
              items: const [
                DropdownMenuItem(value: 'العربية', child: Text('العربية')),
                DropdownMenuItem(value: 'Deutsch', child: Text('Deutsch')),
                DropdownMenuItem(value: 'English', child: Text('English')),
              ],
              onChanged: (v) => App.I.settings.aiLanguage = v ?? 'العربية',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
                onPressed: _busy ? null : _ai,
                icon: _busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.auto_awesome),
                label: Text(_busy ? tr('يجري الإنشاء…') : tr('أنشئ البطاقات'))),
            const SizedBox(height: 8),
            Text(tr('يُرسل النص أو الملف إلى Google بمفتاحك أنت، وقد تستخدمه Google لتحسين خدماتها في الخطة المجانية. لا ترسل بيانات مرضى. راجع البطاقات قبل حفظها.'),
                style: t.bodySmall),
          ]),
        ),
      ),
    );
  }
}

Future<void> showGeminiKeyDialog(BuildContext context) async {
  final c = TextEditingController(text: await App.I.settings.geminiKey());
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(tr('مفتاح Gemini الخاص بك')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('المفتاح مجاني من Google ويُحفظ مشفراً على هاتفك فقط.')),
          const SizedBox(height: 8),
          OutlinedButton.icon(
              onPressed: () => Native.openUrl('https://aistudio.google.com/apikey'),
              icon: const Icon(Icons.open_in_new),
              label: Text(tr('احصل على المفتاح'))),
          const SizedBox(height: 12),
          TextField(controller: c, autocorrect: false, enableSuggestions: false, decoration: InputDecoration(labelText: tr('الصق المفتاح هنا'))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('إلغاء'))),
        FilledButton(
            onPressed: () async {
              await App.I.settings.setGeminiKey(c.text);
              if (d.mounted) Navigator.pop(d);
            },
            child: Text(tr('حفظ'))),
      ],
    ),
  );
  // The dialog still shows the field while it fades out.
  Future<void>.delayed(const Duration(seconds: 1), c.dispose);
}
