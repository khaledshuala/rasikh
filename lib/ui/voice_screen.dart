import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/settings.dart';
import '../io/voice_pack.dart';
import '../l10n/tr.dart';
import 'common.dart';

/// One sentence in each language the voices are made for.
const _sample = 'مرحباً، سأقرأ لك بطاقاتك بصوت واضح. Die Narkose beginnt mit der Einleitung. The patient is asleep and breathing well.';

final _megabytes = '${App.I.voicePack.size ~/ 1000000}';

String voiceName(int id) {
  final i = naturalVoices.indexWhere((v) => v.id == id);
  if (i < 0) return tr('صوت الهاتف');
  final v = naturalVoices[i];
  final n = naturalVoices.take(i + 1).where((x) => x.female == v.female).length;
  return tr(v.female ? 'صوت نسائي {n}' : 'صوت رجالي {n}', {'n': '$n'});
}

/// Offers the natural voice the first time somebody asks for reading aloud.
/// True when the user went to get it, so that the phone does not start to read.
Future<bool> offerVoice(BuildContext context) async {
  final s = App.I.settings;
  if (s.voiceOffered || s.voice < 0 || App.I.voicePack.installed) return false;
  s.voiceOffered = true;
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('صوت طبيعي للقراءة')),
      content: Text(tr('هل تريد قارئاً بصوت بشري واضح بالعربية والألمانية والإنجليزية؟ يُنزَّل مرة واحدة ({mb} ميغابايت) ثم يعمل بلا إنترنت.', {'mb': _megabytes})),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('ليس الآن'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('تنزيل'))),
      ],
    ),
  );
  if (yes != true || !context.mounted) return false;
  App.I.voiceDownload.start();
  await push<void>(context, const VoiceScreen());
  return true;
}

/// Starts reading aloud with [read], and stops it while something is being read.
class ReadAloudButton extends StatelessWidget {
  const ReadAloudButton(this.read, {super.key});
  final Future<void> Function() read;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([App.I.speech.reading, App.I.speech.waiting]),
        builder: (context, _) {
          final on = App.I.speech.reading.value;
          return IconButton(
            tooltip: tr(on ? 'إيقاف القراءة' : 'قراءة بصوت'),
            icon: on && App.I.speech.waiting.value
                ? const Stack(alignment: Alignment.center, children: [
                    SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                    Icon(Icons.stop, size: 14),
                  ])
                : Icon(on ? Icons.stop_circle_outlined : Icons.volume_up_outlined),
            onPressed: () async {
              if (on) return App.I.speech.stop();
              if (await offerVoice(context) || !context.mounted) return;
              await read();
            },
          );
        },
      );
}

class VoiceTile extends StatelessWidget {
  const VoiceTile({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([App.I.settings, App.I.voiceDownload]),
        builder: (context, _) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.record_voice_over_outlined),
          title: Text(tr('صوت القارئ')),
          subtitle: Text(App.I.voicePack.installed
              ? voiceName(App.I.settings.voice)
              : App.I.voiceDownload.busy
                  ? tr('يجري التنزيل…')
                  : tr('صوت الهاتف. نزّل صوتاً طبيعياً مجاناً')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => push<void>(context, const VoiceScreen()),
        ),
      );
}

class VoiceScreen extends StatefulWidget {
  const VoiceScreen({super.key});
  @override
  State<VoiceScreen> createState() => _VoiceScreenState();
}

class _VoiceScreenState extends State<VoiceScreen> {
  int? _playing;

  @override
  void dispose() {
    App.I.speech.stop();
    super.dispose();
  }

  Future<void> _listen(int voice) async {
    if (_playing == voice) {
      setState(() => _playing = null);
      return App.I.speech.stop();
    }
    setState(() => _playing = voice);
    await App.I.speech.speak(_sample, rate: App.I.settings.speechRate, voice: voice);
    if (mounted && _playing == voice) setState(() => _playing = null);
  }

  Future<void> _remove() async {
    if (!await confirm(context, tr('حذف الأصوات الطبيعية؟'), tr('يعود القارئ إلى صوت الهاتف. يمكنك تنزيلها من جديد متى شئت.'), tr('حذف'))) return;
    await App.I.speech.stop();
    App.I.speech.releaseVoice();
    await App.I.voiceDownload.remove();
  }

  @override
  Widget build(BuildContext context) {
    final s = App.I.settings, d = App.I.voiceDownload, t = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([s, d]),
      builder: (context, _) {
        final installed = App.I.voicePack.installed;
        return Scaffold(
          appBar: AppBar(title: Text(tr('صوت القارئ')), actions: [
            if (installed) IconButton(tooltip: tr('حذف الأصوات الطبيعية'), icon: const Icon(Icons.delete_outline), onPressed: _remove),
          ]),
          body: SafeArea(
            child: Narrow(
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Text(tr('أصوات طبيعية تقرأ العربية بتشكيل صحيح، وتنطق الأرقام والوحدات والاختصارات كما يقولها الإنسان. تعمل على هاتفك بلا إنترنت ولا يغادره أي نص.')),
                const SizedBox(height: 16),
                if (!installed && !d.busy) ...[
                  FilledButton.icon(
                      onPressed: d.start, icon: const Icon(Icons.download), label: Text(tr('تنزيل الأصوات ({mb} ميغابايت)', {'mb': _megabytes}))),
                  const SizedBox(height: 6),
                  Text(tr('مجاناً ومرة واحدة. تحتاج أثناء التثبيت إلى نحو {mb} ميغابايت من المساحة.', {'mb': '${VoicePack.spaceMb}'}), style: t.bodySmall),
                ],
                if (d.busy) ...[
                  LinearProgressIndicator(value: d.progress),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                        child: Text(d.progress == null
                            ? tr('يجري التثبيت. قد يستغرق دقيقة أو أكثر…')
                            : tr('يجري التنزيل… {p}%', {'p': '${(d.progress! * 100).floor()}'}))),
                    if (d.progress != null) TextButton(onPressed: d.cancel, child: Text(tr('إيقاف'))),
                  ]),
                ],
                if (d.error case final e?) ...[
                  const SizedBox(height: 8),
                  Text(errorText(e), style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
                ],
                if (installed)
                  RadioGroup<int>(
                    groupValue: s.voice,
                    onChanged: (v) => s.voice = v ?? s.voice,
                    child: Column(children: [
                      for (final v in naturalVoices)
                        RadioListTile(
                          contentPadding: EdgeInsets.zero,
                          value: v.id,
                          title: Text(voiceName(v.id)),
                          secondary: IconButton(
                              tooltip: tr('استمع'),
                              icon: Icon(_playing == v.id ? Icons.stop_circle_outlined : Icons.play_circle_outline),
                              onPressed: () => _listen(v.id)),
                        ),
                      RadioListTile(contentPadding: EdgeInsets.zero, value: -1, title: Text(tr('صوت الهاتف'))),
                    ]),
                  ),
                if (App.I.speech.load case final load? when installed) ...[
                  const SizedBox(height: 16),
                  Text(tr('سرعة تجهيز الصوت على هاتفك: {x} ثانية لكل ثانية كلام.', {'x': load.toStringAsFixed(2)}), style: t.bodySmall),
                ],
                const SizedBox(height: 16),
                Text(tr('الأصوات: Supertonic 3 (رخصة MIT). التشكيل: text2tashkeel (رخصة Apache 2.0).'), style: t.bodySmall),
              ]),
            ),
          ),
        );
      },
    );
  }
}
