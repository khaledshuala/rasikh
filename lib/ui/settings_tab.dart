import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../app/app.dart';
import '../app/native.dart';
import '../core/result.dart';
import '../io/package.dart';
import '../io/update_service.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'create_screen.dart';
import 'import_screen.dart';

const updateRepo = 'khaledshuala/rasikh';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  Future<void> _backup() async {
    switch (await PackageCodec(App.I.store, exam: App.I.exam).export(progress: true)) {
      case Ok(:final value):
        final d = DateTime.now().toIso8601String().substring(0, 10);
        final uri = await FilePicker.saveFile(fileName: 'Rasikh-$d.rasikh', bytes: value, mimeType: 'application/octet-stream');
        if (uri != null && mounted) toast(context, tr('حُفظت النسخة الاحتياطية.'));
      case Err(:final error):
        if (mounted) showError(context, error);
    }
  }

  Future<void> _restore() async {
    final dir = App.I.backupDir;
    final files = await dir.exists()
        ? (await dir.list().where((f) => f is File && f.path.endsWith('.rasikh')).cast<File>().toList())
        : <File>[];
    files.sort((a, b) => b.path.compareTo(a.path));
    if (!mounted) return;
    final pick = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      builder: (s) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(tr('تُضاف محتويات النسخة إلى مكتبتك ولا تحذف ما فيها.'))),
          ListTile(
              leading: const Icon(Icons.file_open_outlined), title: Text(tr('اختر ملفاً')), onTap: () => Navigator.pop(s, true)),
          for (final f in files)
            ListTile(
                leading: const Icon(Icons.history),
                title: Text(p.basenameWithoutExtension(f.path)),
                subtitle: Text(tr('نسخة تلقائية')),
                onTap: () => Navigator.pop(s, f)),
        ]),
      ),
    );
    if (!mounted) return;
    if (pick == true) return startImport(context);
    if (pick is! File) return;
    final bytes = await pick.readAsBytes();
    if (mounted) await openImport(context, pick.path, bytes);
  }

  Future<void> _reminder(bool on) async {
    final s = App.I.settings;
    if (on && !await App.I.reminders.askPermission()) {
      if (mounted) toast(context, tr('اسمح بالإشعارات من إعدادات الهاتف أولاً.'));
      return;
    }
    s.reminder = on;
    await App.I.reminders.apply(s);
  }

  Future<void> _time() async {
    final s = App.I.settings;
    final t = await showTimePicker(context: context, initialTime: s.reminderTime);
    if (t == null) return;
    s.reminderTime = t;
    await App.I.reminders.apply(s);
  }

  @override
  Widget build(BuildContext context) {
    final s = App.I.settings;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Narrow(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
          Text(tr('الإعدادات'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
          heading(context, tr('العرض')),
          DropdownButtonFormField<String>(
            initialValue: s.language,
            decoration: InputDecoration(labelText: tr('لغة التطبيق')),
            items: [
              DropdownMenuItem(value: 'system', child: Text(tr('لغة الهاتف'))),
              const DropdownMenuItem(value: 'ar', child: Text('العربية')),
              const DropdownMenuItem(value: 'de', child: Text('Deutsch')),
              const DropdownMenuItem(value: 'en', child: Text('English')),
            ],
            onChanged: (v) => s.language = v ?? 'system',
          ),
          const SizedBox(height: 12),
          SegmentedButton<ThemeMode>(
            segments: [
              ButtonSegment(value: ThemeMode.system, label: Text(tr('تلقائي'))),
              ButtonSegment(value: ThemeMode.light, label: Text(tr('فاتح'))),
              ButtonSegment(value: ThemeMode.dark, label: Text(tr('داكن'))),
            ],
            selected: {s.theme},
            onSelectionChanged: (v) => s.theme = v.first,
          ),
          const SizedBox(height: 12),
          Text(tr('حجم الخط: {n}%', {'n': (s.textScale * 100).round()})),
          Slider(value: s.textScale.clamp(.8, 1.6), min: .8, max: 1.6, divisions: 8, onChanged: (v) => s.textScale = v),
          heading(context, tr('المذاكرة')),
          Text(tr('الهدف اليومي: {n} إجابة', {'n': s.dailyGoal})),
          Slider(
              value: s.dailyGoal.toDouble().clamp(10, 200),
              min: 10,
              max: 200,
              divisions: 19,
              onChanged: (v) => s.dailyGoal = v.round()),
          Text(tr('نسبة التذكر المطلوبة: {n}%', {'n': (s.retention * 100).round()})),
          Slider(value: s.retention.clamp(.8, .97), min: .8, max: .97, divisions: 17, onChanged: (v) => s.retention = v),
          Text(tr('كلما ارتفعت النسبة زادت المراجعات اليومية.'), style: Theme.of(context).textTheme.bodySmall),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.reminder,
              onChanged: _reminder,
              title: Text(tr('تذكير يومي')),
              subtitle: s.reminder ? Text(s.reminderTime.format(context)) : null),
          if (s.reminder)
            Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: _time, child: Text(tr('تغيير وقت التذكير')))),
          heading(context, tr('الصوت')),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: s.autoSpeak,
              onChanged: (v) => s.autoSpeak = v,
              title: Text(tr('قراءة البطاقات تلقائياً'))),
          Text(tr('سرعة القراءة')),
          Slider(value: s.speechRate.clamp(.2, .9), min: .2, max: .9, divisions: 7, onChanged: (v) => s.speechRate = v),
          heading(context, tr('بياناتك')),
          _tile(Icons.save_alt, tr('حفظ نسخة احتياطية'), tr('كل البطاقات والصور والتقدم في ملف واحد'), _backup),
          _tile(Icons.restore, tr('استعادة نسخة'), tr('من ملف أو من النسخ اليومية التلقائية'), _restore),
          _tile(Icons.key_outlined, tr('مفتاح Gemini الخاص بك'), tr('لإنشاء البطاقات بالذكاء الاصطناعي'),
              () => showGeminiKeyDialog(context)),
          const Divider(height: 30),
          _tile(Icons.info_outline, tr('عن التطبيق والتحديثات'), null, () => push<void>(context, const AboutScreen())),
        ]),
      ),
    );
  }

  Widget _tile(IconData i, String t, String? sub, VoidCallback f) => ListTile(
      contentPadding: EdgeInsets.zero, leading: Icon(i), title: Text(t), subtitle: sub == null ? null : Text(sub), onTap: f);
}

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});
  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  var _version = '';
  double? _progress;
  var _busy = false;
  late final _updates = UpdateService(repo: updateRepo, cacheDir: App.I.temp);

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((i) {
      if (mounted) setState(() => _version = i.version);
    });
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    final r = await _updates.check(_version);
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case Err(:final error):
        showError(context, error);
      case Ok(value: null):
        toast(context, tr('لديك أحدث نسخة.'));
      case Ok(value: final info?):
        final go = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(tr('نسخة جديدة {v}', {'v': info.version})),
            content: SingleChildScrollView(child: Text(info.notes)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('لاحقاً'))),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('تنزيل وتثبيت'))),
            ],
          ),
        );
        if (go == true) await _install(info);
    }
  }

  Future<void> _install(UpdateInfo info) async {
    if (!await Native.canInstall()) {
      if (mounted) toast(context, tr('اسمح لراسخ بتثبيت التحديثات ثم أعد المحاولة.'));
      await Native.openInstallPermission();
      return;
    }
    if (!mounted) return;
    setState(() => _progress = 0);
    final r = await _updates.download(info, (v) {
      if (mounted) setState(() => _progress = v);
    });
    if (!mounted) return;
    setState(() => _progress = null);
    switch (r) {
      case Ok(:final value):
        await Native.installApk(value.path);
      case Err(:final error):
        showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('عن التطبيق'))),
        body: SafeArea(
          child: Narrow(
            child: ListView(padding: const EdgeInsets.all(20), children: [
              Center(
                  child: ClipRRect(
                      borderRadius: BorderRadius.circular(26), child: Image.asset('assets/icon.png', width: 104, height: 104))),
              const SizedBox(height: 14),
              Center(child: Text(tr('راسخ'), style: Theme.of(context).textTheme.headlineSmall)),
              Center(child: Text(tr('الإصدار {v}', {'v': _version}))),
              const SizedBox(height: 6),
              Center(child: Text(tr('المطوّر: خالد أحمد'))),
              const SizedBox(height: 22),
              if (_progress != null)
                LinearProgressIndicator(value: _progress)
              else
                FilledButton(onPressed: _busy || _version.isEmpty ? null : _check, child: Text(tr('البحث عن تحديث'))),
              const SizedBox(height: 22),
              Text(tr('تطبيق مجاني مفتوح المصدر برخصة MIT. لا حساب ولا إعلانات ولا تتبع، وبياناتك تبقى على هاتفك.')),
              const SizedBox(height: 10),
              Text(tr('يعتمد توقيت المراجعات على خوارزمية FSRS-6 المفتوحة.')),
              const SizedBox(height: 14),
              OutlinedButton(
                  onPressed: () => showLicensePage(context: context, applicationName: 'Rasikh', applicationVersion: _version),
                  child: Text(tr('تراخيص المكتبات'))),
            ]),
          ),
        ),
      );
}
