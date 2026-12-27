import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../data/models.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'markup.dart';

const _langs = {'': 'تلقائي', 'ar': 'العربية', 'de-DE': 'الألمانية', 'en-US': 'الإنجليزية', 'fr-FR': 'الفرنسية', 'tr-TR': 'التركية', 'es-ES': 'الإسبانية', 'it-IT': 'الإيطالية'};

class DeckSettings extends StatefulWidget {
  const DeckSettings({super.key, required this.deck});
  final Deck deck;
  @override
  State<DeckSettings> createState() => _DeckSettingsState();
}

class _DeckSettingsState extends State<DeckSettings> {
  late var _d = widget.deck;
  late final _name = TextEditingController(text: _d.name);
  List<Subject> _subjects = const [];

  @override
  void initState() {
    super.initState();
    App.I.store.subjects().then((s) {
      if (mounted) setState(() => _subjects = s);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return toast(context, tr('اكتب اسماً للمجموعة.'));
    await App.I.store.saveDeck(_d.copyWith(name: name));
    if (mounted) Navigator.pop(context);
  }

  Future<void> _date() async {
    final now = DateTime.now();
    final old = _d.examAt?.toLocal();
    final p = await showDatePicker(
        context: context,
        firstDate: now,
        lastDate: DateTime(now.year + 5),
        initialDate: old != null && old.isAfter(now) ? old : now.add(const Duration(days: 30)));
    if (p != null) setState(() => _d = _d.copyWith(examAt: () => DateTime(p.year, p.month, p.day, 9).toUtc()));
  }

  Widget _lang(String label, String value, void Function(String) set) => DropdownButtonFormField<String>(
        initialValue: _langs.containsKey(value) ? value : '',
        decoration: InputDecoration(labelText: label),
        items: [for (final e in _langs.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
        onChanged: (v) => set(v ?? ''),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('إعدادات المجموعة'))),
        body: SafeArea(
          child: Narrow(
            child: ListView(padding: const EdgeInsets.all(18), children: [
              TextField(controller: _name, decoration: InputDecoration(labelText: tr('الاسم'))),
              const SizedBox(height: 14),
              if (_subjects.isNotEmpty)
                DropdownButtonFormField<int>(
                  initialValue: _d.subjectId,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: tr('المادة')),
                  items: [for (final s in _subjects) DropdownMenuItem(value: s.id, child: Text(isolate(s.name), overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setState(() => _d = _d.copyWith(subjectId: v)),
                ),
              const SizedBox(height: 14),
              DropdownButtonFormField<StudyDirection>(
                initialValue: _d.direction,
                decoration: InputDecoration(labelText: tr('اتجاه السؤال')),
                items: [
                  DropdownMenuItem(value: StudyDirection.frontFirst, child: Text(tr('من السؤال إلى الجواب'))),
                  DropdownMenuItem(value: StudyDirection.backFirst, child: Text(tr('من الجواب إلى السؤال'))),
                  DropdownMenuItem(value: StudyDirection.mixed, child: Text(tr('الاثنان بالتناوب'))),
                ],
                onChanged: (v) => setState(() => _d = _d.copyWith(direction: v)),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(child: _lang(tr('لغة السؤال للقراءة بصوت'), _d.frontLang, (v) => setState(() => _d = _d.copyWith(frontLang: v)))),
                const SizedBox(width: 10),
                Expanded(child: _lang(tr('لغة الجواب للقراءة بصوت'), _d.backLang, (v) => setState(() => _d = _d.copyWith(backLang: v)))),
              ]),
              const SizedBox(height: 20),
              Text(tr('بطاقات جديدة كل يوم: {n}', {'n': _d.newPerDay})),
              Slider(
                  value: _d.newPerDay.toDouble().clamp(0, 100),
                  max: 100,
                  divisions: 100,
                  label: '${_d.newPerDay}',
                  onChanged: (v) => setState(() => _d = _d.copyWith(newPerDay: v.round()))),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_outlined),
                title: Text(tr('موعد الامتحان')),
                subtitle: Text(_d.examAt == null
                    ? tr('عند تحديده تُوزع البطاقات الجديدة لتنتهي قبله')
                    : dateLabel(_d.examAt!)),
                trailing: _d.examAt == null
                    ? null
                    : IconButton(
                        onPressed: () => setState(() => _d = _d.copyWith(examAt: () => null)),
                        tooltip: tr('إزالة الموعد'),
                        icon: const Icon(Icons.close)),
                onTap: _date,
              ),
              const SizedBox(height: 18),
              FilledButton(onPressed: _save, child: Text(tr('حفظ'))),
            ]),
          ),
        ),
      );
}
