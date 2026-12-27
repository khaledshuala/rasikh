import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import 'card_face.dart';
import 'common.dart';
import 'recorder.dart';
import 'theme.dart';

/// Blank numbers used in a cloze text; `[0]` when blanks are not numbered.
List<int> clozeNumbers(String s) {
  final n = {
    for (final m in RegExp(r'\{\{(?:c(\d+)::)?.*?\}\}', dotAll: true).allMatches(s)) int.tryParse(m[1] ?? '') ?? 0
  }.toList()
    ..sort();
  return n.contains(0) ? const [0] : n;
}

/// Creates or edits a card. Pops with the saved card when editing.
class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.deckId, this.card});
  final int deckId;
  final Flash? card;
  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  late var _type = widget.card?.type ?? CardType.basic;
  late final _front = TextEditingController(text: widget.card?.front);
  late final _back = TextEditingController(text: widget.card?.back);
  late final _hint = TextEditingController(text: widget.card?.hint);
  late final _tags = TextEditingController(text: widget.card?.tags.join('، '));
  late var _frontImages = widget.card?.frontImages ?? const <String>[];
  late var _backImages = widget.card?.backImages ?? const <String>[];
  late var _frontAudio = widget.card?.frontAudio ?? '';
  late var _backAudio = widget.card?.backAudio ?? '';
  late var _masks = widget.card?.masks ?? const <Mask>[];
  final _frontFocus = FocusNode();
  var _busy = false, _dirty = false, _added = 0;

  bool get _isNew => widget.card == null;

  @override
  void initState() {
    super.initState();
    for (final c in [_front, _back, _hint, _tags]) {
      c.addListener(_touch);
    }
  }

  void _touch() {
    if (!_dirty) setState(() => _dirty = true);
  }

  @override
  void dispose() {
    for (final c in [_front, _back, _hint, _tags]) {
      c.dispose();
    }
    _frontFocus.dispose();
    super.dispose();
  }

  Future<void> _addImage(bool front, ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(source: source, maxWidth: 1800, maxHeight: 1800, imageQuality: 88);
      if (f == null) return;
      final ext = p.extension(f.name).replaceFirst('.', '').toLowerCase();
      final name = await App.I.store.addMedia(await f.readAsBytes(), ext.isEmpty ? 'jpg' : ext);
      if (!mounted) return;
      setState(() {
        _dirty = true;
        if (_type == CardType.occlusion) {
          _frontImages = [name];
          _masks = const [];
        } else if (front) {
          _frontImages = [..._frontImages, name];
        } else {
          _backImages = [..._backImages, name];
        }
      });
    } catch (e) {
      debugPrint('image: $e');
      if (mounted) toast(context, tr('تعذّر فتح الصورة.'));
    }
  }

  void _wrap(TextEditingController c, String open, String close) {
    final s = c.selection;
    if (!s.isValid || s.isCollapsed) return toast(context, tr('حدد الكلمة أولاً.'));
    final t = s.textInside(c.text);
    c.value = TextEditingValue(
      text: c.text.replaceRange(s.start, s.end, '$open$t$close'),
      selection: TextSelection.collapsed(offset: s.end + open.length + close.length),
    );
  }

  String? _problem() {
    final front = _front.text.trim(), back = _back.text.trim();
    return switch (_type) {
      CardType.basic when front.isEmpty && _frontImages.isEmpty && _frontAudio.isEmpty => tr('اكتب السؤال أو أضف صورة.'),
      CardType.basic when back.isEmpty && _backImages.isEmpty && _backAudio.isEmpty => tr('اكتب الجواب أو أضف صورة.'),
      CardType.reading when front.isEmpty || back.isEmpty => tr('اكتب عنوان الصفحة ونصها.'),
      CardType.cloze when clozeNumbers(front).isEmpty => tr('حدد كلمة ثم اضغط زر الفراغ لإخفائها.'),
      CardType.occlusion when _frontImages.isEmpty => tr('اختر صورة أولاً.'),
      CardType.occlusion when _masks.isEmpty => tr('ارسم مربعاً فوق كل جزء تريد إخفاءه.'),
      _ => null,
    };
  }

  Future<void> _save({required bool another}) async {
    if (_busy) return;
    final problem = _problem();
    if (problem != null) return toast(context, problem);
    _busy = true;
    try {
      final base = (widget.card ?? Flash(deckId: widget.deckId, front: '')).copyWith(
        type: _type,
        front: _front.text.trim(),
        back: _back.text.trim(),
        hint: _hint.text.trim(),
        tags: parseTags(_tags.text),
        frontImages: _frontImages,
        backImages: _backImages,
        frontAudio: _frontAudio,
        backAudio: _backAudio,
        masks: _type == CardType.occlusion ? _masks : const [],
      );
      final store = App.I.store;
      if (!_isNew) {
        // Numbers or masks may be gone after the edit.
        final numbers = clozeNumbers(base.front);
        final saved = await store.saveCard(base.copyWith(
          clozeIndex: _type == CardType.cloze && !numbers.contains(base.clozeIndex) ? numbers.first : base.clozeIndex,
          maskIndex: _type == CardType.occlusion ? base.maskIndex.clamp(0, _masks.length - 1) : 0,
        ));
        if (mounted) Navigator.pop(context, saved);
        return;
      }
      await store.insertCards(widget.deckId, switch (_type) {
        CardType.cloze => [for (final n in clozeNumbers(base.front)) base.copyWith(clozeIndex: n)],
        CardType.occlusion => [for (var i = 0; i < _masks.length; i++) base.copyWith(maskIndex: i)],
        _ => [base],
      });
      if (!mounted) return;
      if (!another) return Navigator.pop(context);
      setState(() {
        _front.clear();
        _back.clear();
        _hint.clear();
        _frontImages = _backImages = const [];
        _frontAudio = _backAudio = '';
        _masks = const [];
        _dirty = false;
        _added++;
      });
      _frontFocus.requestFocus();
      toast(context, tr('أضيفت البطاقة ({n})', {'n': _added}));
    } catch (e) {
      debugPrint('save: $e');
      if (mounted) toast(context, tr('تعذّر حفظ البطاقة.'));
    } finally {
      _busy = false;
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('حذف البطاقات؟'), tr('ستُحذف {n} من البطاقات نهائياً.', {'n': 1}), tr('حذف'))) return;
    await App.I.store.deleteCards([widget.card!.id]);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_dirty,
        onPopInvokedWithResult: (popped, _) async {
          if (popped) return;
          if (await confirm(context, tr('الخروج دون حفظ؟'), tr('ستضيع تعديلات هذه البطاقة.'), tr('خروج')) && context.mounted) {
            setState(() => _dirty = false);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) Navigator.pop(context);
            });
          }
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(_isNew ? tr('بطاقة جديدة') : tr('تعديل البطاقة')),
            actions: [
              if (!_isNew) IconButton(onPressed: _delete, tooltip: tr('حذف'), icon: const Icon(Icons.delete_outline)),
              TextButton(onPressed: () => _save(another: false), child: Text(tr('حفظ'))),
            ],
          ),
          body: SafeArea(
            child: Narrow(
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
                if (_isNew) ...[
                  Wrap(spacing: 8, runSpacing: 4, children: [
                    for (final (t, l) in [
                      (CardType.basic, tr('سؤال وجواب')),
                      (CardType.reading, tr('صفحة قراءة')),
                      (CardType.cloze, tr('فراغات')),
                      (CardType.occlusion, tr('إخفاء من صورة')),
                    ])
                      ChoiceChip(label: Text(l), selected: _type == t, onSelected: (_) => setState(() => _type = t)),
                  ]),
                  const SizedBox(height: 14),
                ],
                ..._fields(),
                const SizedBox(height: 14),
                if (_type != CardType.reading) ...[
                  TextField(controller: _hint, decoration: InputDecoration(labelText: tr('تلميح (اختياري)'))),
                  const SizedBox(height: 14),
                ],
                TextField(controller: _tags, decoration: InputDecoration(labelText: tr('وسوم مفصولة بفواصل (اختياري)'))),
                const SizedBox(height: 22),
                if (_isNew)
                  FilledButton(onPressed: () => _save(another: true), child: Text(tr('حفظ وإضافة أخرى')))
                else
                  FilledButton(onPressed: () => _save(another: false), child: Text(tr('حفظ'))),
              ]),
            ),
          ),
        ),
      );

  List<Widget> _fields() => switch (_type) {
        CardType.basic => [
            _side(true, tr('السؤال')),
            const SizedBox(height: 16),
            _side(false, tr('الجواب')),
          ],
        CardType.reading => [
            TextField(controller: _front, focusNode: _frontFocus, maxLines: null, decoration: InputDecoration(labelText: tr('العنوان'))),
            const SizedBox(height: 14),
            _side(false, tr('نص الصفحة'), minLines: 8),
          ],
        CardType.cloze => [
            _side(true, tr('النص'), cloze: true, minLines: 4),
            const SizedBox(height: 14),
            _side(false, tr('ملاحظة تظهر مع الجواب (اختياري)')),
          ],
        CardType.occlusion => [
            TextField(controller: _front, focusNode: _frontFocus, decoration: InputDecoration(labelText: tr('السؤال (اختياري)'))),
            const SizedBox(height: 14),
            if (_frontImages.isEmpty)
              Row(children: [
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () => _addImage(true, ImageSource.gallery),
                        icon: const Icon(Icons.image_outlined),
                        label: Text(tr('من الصور')))),
                const SizedBox(width: 10),
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () => _addImage(true, ImageSource.camera),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: Text(tr('الكاميرا')))),
              ])
            else ...[
              MaskEditor(
                  image: _frontImages.first,
                  masks: _masks,
                  onChanged: (m) => setState(() {
                        _masks = m;
                        _dirty = true;
                      })),
              const SizedBox(height: 6),
              Text(tr('اسحب بإصبعك لرسم مربع. المس المربع لحذفه. كل مربع يصبح بطاقة.'),
                  style: Theme.of(context).textTheme.bodySmall),
              Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(onPressed: () => _addImage(true, ImageSource.gallery), child: Text(tr('تغيير الصورة')))),
            ],
            const SizedBox(height: 8),
            TextField(controller: _back, maxLines: null, decoration: InputDecoration(labelText: tr('ملاحظة تظهر مع الجواب (اختياري)'))),
          ],
      };

  Widget _side(bool front, String label, {bool cloze = false, int minLines = 2}) {
    final c = front ? _front : _back;
    final images = front ? _frontImages : _backImages;
    final audio = front ? _frontAudio : _backAudio;
    void setImages(List<String> v) => setState(() {
          front ? _frontImages = v : _backImages = v;
          _dirty = true;
        });
    void setAudio(String v) => setState(() {
          front ? _frontAudio = v : _backAudio = v;
          _dirty = true;
        });
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: c,
        focusNode: front ? _frontFocus : null,
        minLines: minLines,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        decoration: InputDecoration(labelText: label, alignLabelWithHint: true),
      ),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (cloze)
          TextButton.icon(
              onPressed: () {
                final next = clozeNumbers(c.text).fold(0, (a, b) => a > b ? a : b) + 1;
                _wrap(c, '{{c$next::', '}}');
              },
              icon: const Icon(Icons.space_bar),
              label: Text(tr('فراغ'))),
        IconButton(onPressed: () => _wrap(c, '**', '**'), tooltip: tr('عريض'), icon: const Icon(Icons.format_bold)),
        IconButton(onPressed: () => _wrap(c, '==', '=='), tooltip: tr('تظليل'), icon: const Icon(Icons.border_color_outlined)),
        IconButton(
            onPressed: () => _addImage(front, ImageSource.gallery), tooltip: tr('من الصور'), icon: const Icon(Icons.image_outlined)),
        IconButton(
            onPressed: () => _addImage(front, ImageSource.camera),
            tooltip: tr('الكاميرا'),
            icon: const Icon(Icons.photo_camera_outlined)),
        if (audio.isEmpty)
          RecordButton(
              label: tr('تسجيل'),
              onDone: (f) async {
                final name = await App.I.store.addMedia(await f.readAsBytes(), 'm4a');
                if (mounted) setAudio(name);
              })
        else ...[
          AudioButton(App.I.store.mediaFile(audio)),
          IconButton(onPressed: () => setAudio(''), tooltip: tr('حذف الصوت'), icon: const Icon(Icons.close)),
        ],
      ]),
      if (images.isNotEmpty)
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final n in images)
            InputChip(
              avatar: SizedBox.square(dimension: 24, child: mediaImage(App.I.store.mediaFile(n), height: 48, fit: BoxFit.cover)),
              label: Text(tr('صورة')),
              onPressed: () => openImage(context, App.I.store.mediaFile(n)),
              onDeleted: () => setImages([for (final x in images) if (x != n) x]),
            ),
        ]),
    ]);
  }
}

/// Draw rectangles over an image. Positions are stored relative to the image.
class MaskEditor extends StatefulWidget {
  const MaskEditor({super.key, required this.image, required this.masks, required this.onChanged});
  final String image;
  final List<Mask> masks;
  final void Function(List<Mask>) onChanged;
  @override
  State<MaskEditor> createState() => _MaskEditorState();
}

class _MaskEditorState extends State<MaskEditor> {
  final _box = GlobalKey();
  Offset? _from, _to;

  Size get _size => (_box.currentContext!.findRenderObject()! as RenderBox).size;

  Offset _rel(Offset o) => Offset((o.dx / _size.width).clamp(0, 1), (o.dy / _size.height).clamp(0, 1));

  Mask? get _draft {
    final a = _from, b = _to;
    if (a == null || b == null) return null;
    final r = Rect.fromPoints(a, b);
    return Mask(r.left, r.top, r.width, r.height);
  }

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .55),
          child: GestureDetector(
            key: _box,
            onTapUp: (d) {
              final o = _rel(d.localPosition);
              final hit = widget.masks.lastIndexWhere((m) => Rect.fromLTWH(m.x, m.y, m.w, m.h).contains(o));
              if (hit >= 0) widget.onChanged([...widget.masks]..removeAt(hit));
            },
            onPanStart: (d) => setState(() => _from = _to = _rel(d.localPosition)),
            onPanUpdate: (d) => setState(() => _to = _rel(d.localPosition)),
            onPanEnd: (_) {
              final m = _draft;
              setState(() => _from = _to = null);
              if (m != null && m.w > .015 && m.h > .015) widget.onChanged([...widget.masks, m]);
            },
            child: Stack(children: [
              mediaImage(App.I.store.mediaFile(widget.image)),
              Positioned.fill(
                child: CustomPaint(
                    painter: MaskPainter([...widget.masks, ?_draft],
                        active: _draft == null ? -1 : widget.masks.length, reveal: false, colors: RasikhColors.of(context))),
              ),
            ]),
          ),
        ),
      );
}
