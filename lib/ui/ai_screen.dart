import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/native.dart';
import '../core/result.dart';
import '../io/ai.dart';
import '../io/open_ai.dart';
import '../l10n/tr.dart';
import 'common.dart';
import 'markup.dart' show isolate;

String aiName(AiService s) => s == AiService.other ? tr('خدمة أخرى') : s.label;

String _about(AiService s) => switch (s) {
      AiService.gemini => tr('مجاني بحساب Google، وله حد يومي. قد تستخدم Google ما ترسله لتحسين خدماتها في الخطة المجانية.'),
      AiService.openRouter => tr('نماذج مجانية متعددة بحد يومي (50 طلباً)، ونماذج مدفوعة إن أردت. بعض النماذج المجانية قد تحفظ ما ترسله.'),
      AiService.claude => tr('مدفوع حسب الاستخدام من حسابك في منصة Claude للمطورين. اشتراك Claude Pro لا يشمل هذا المفتاح.'),
      AiService.openAi => tr('مدفوع حسب الاستخدام من حسابك في منصة OpenAI للمطورين. اشتراك ChatGPT Plus لا يشمل هذا المفتاح.'),
      AiService.other => tr('أي خدمة متوافقة مع واجهة OpenAI، مثل Groq أو Mistral أو DeepSeek. اكتب عنوانها ومفتاحك فيها.'),
    };

/// The services to work with. Asks for a key and for consent where they are missing;
/// null when the user does not want to go on.
Future<AiTeam?> aiTeam(BuildContext context) async {
  final s = App.I.settings;
  var accounts = await s.aiTeam();
  if (accounts.isEmpty && context.mounted) {
    await push<void>(context, const AiScreen());
    accounts = await s.aiTeam();
  }
  if (accounts.isEmpty || !context.mounted) return null;
  final asked = [for (final a in accounts) if (!s.aiConsent(a.service)) a.service];
  if (asked.isNotEmpty) {
    final yes = await confirm(
        context,
        tr('قبل أن نبدأ'),
        [
          tr('يُرسل النص الذي تختاره من هاتفك مباشرة إلى {ai} بمفتاحك أنت. لا ترسل بيانات مرضى.', {'ai': asked.map(aiName).join(tr(' و'))}),
          for (final a in asked) '${aiName(a)}: ${_about(a)}',
          if (asked.any((a) => !a.free)) tr('التكلفة على حسابك أنت: جرّب فصلاً واحداً أولاً لتعرف مقدارها.'),
        ].join('\n\n'),
        tr('موافق، ابدأ'));
    if (!yes) return null;
    asked.forEach(s.agreeTo);
  }
  final clients = [for (final a in accounts) App.I.aiClient(a)];
  return AiTeam(clients.first, checker: clients.length > 1 ? clients.last : null);
}

/// Shows which AI is in use and opens the choice.
class AiTile extends StatelessWidget {
  const AiTile({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: App.I.settings,
        builder: (context, _) => FutureBuilder(
          future: App.I.settings.aiTeam(),
          builder: (context, d) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.auto_awesome_outlined),
            title: Text(tr('اختر الذكاء الاصطناعي')),
            subtitle: Text(switch (d.data) {
              null => '',
              [] => tr('أضف حسابك: مجاني أو مدفوع'),
              final team => team.map((a) => aiName(a.service)).join(' + '),
            }),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => push<void>(context, const AiScreen()),
          ),
        ),
      );
}

class AiScreen extends StatelessWidget {
  const AiScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = App.I.settings, t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('الذكاء الاصطناعي'))),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: s,
          builder: (context, _) => FutureBuilder(
            future: Future.wait([s.aiAccounts(), s.aiTeam()]),
            builder: (context, d) {
              final all = d.data?.first ?? const <AiAccount>[], team = d.data?.last ?? const <AiAccount>[];
              final has = {for (final a in all) a.service};
              return Narrow(
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Text(tr('استخدم حسابك أنت في الخدمة التي تناسبك. يُحفظ المفتاح مشفراً على هاتفك فقط، ولا يراه أحد غيرك.')),
                  const SizedBox(height: 12),
                  for (final a in AiService.values)
                    Card(
                      child: ListTile(
                        title: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          Text(aiName(a), style: t.titleMedium),
                          Text(a.free ? tr('مجاني') : a == AiService.other ? tr('حسب الخدمة') : tr('مدفوع'),
                              style: t.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary)),
                        ]),
                        subtitle: Text(has.contains(a)
                            ? s.aiModel(a).isEmpty ? tr('مضاف، والنموذج يُختار تلقائياً') : tr('مضاف: {m}', {'m': isolate(s.aiModel(a))})
                            : tr('غير مضاف')),
                        trailing: Icon(has.contains(a) ? Icons.check_circle : Icons.add_circle_outline,
                            color: has.contains(a) ? Theme.of(context).colorScheme.primary : null),
                        onTap: () => push<void>(context, AiServiceScreen(service: a)),
                      ),
                    ),
                  if (team.isNotEmpty) ...[
                    heading(context, tr('من يعمل؟')),
                    DropdownButtonFormField<AiService>(
                      key: ValueKey(('w', team.first.service, all.length)),
                      isExpanded: true,
                      initialValue: team.first.service,
                      decoration: InputDecoration(labelText: tr('يكتب البطاقات')),
                      items: [for (final a in all) DropdownMenuItem(value: a.service, child: Text(aiName(a.service)))],
                      onChanged: (v) => s.aiWriter = v,
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<AiService?>(
                      key: ValueKey(('c', team.first.service, team.last.service, all.length)),
                      isExpanded: true,
                      initialValue: team.length > 1 ? team.last.service : null,
                      decoration: InputDecoration(labelText: tr('يراجع بطاقات الكتب')),
                      items: [
                        DropdownMenuItem(child: Text(tr('الخدمة نفسها بنموذج آخر'), overflow: TextOverflow.ellipsis)),
                        for (final a in all)
                          if (a.service != team.first.service) DropdownMenuItem(value: a.service, child: Text(aiName(a.service))),
                      ],
                      onChanged: (v) => s.aiChecker = v,
                    ),
                    const SizedBox(height: 8),
                    Text(tr('أضف خدمتين لتكتب إحداهما وتراجعها الأخرى: هذا أدق.'), style: t.bodySmall),
                  ],
                ]),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Key, address and model of one service.
class AiServiceScreen extends StatefulWidget {
  const AiServiceScreen({super.key, required this.service});
  final AiService service;
  @override
  State<AiServiceScreen> createState() => _AiServiceScreenState();
}

class _AiServiceScreenState extends State<AiServiceScreen> {
  AiService get _s => widget.service;
  final _key = TextEditingController();
  late final _base = TextEditingController(text: App.I.settings.aiBase);
  late var _model = App.I.settings.aiModel(_s);
  List<String>? _models;
  String? _error;
  var _busy = false, _saved = false, _hidden = true;

  @override
  void initState() {
    super.initState();
    App.I.settings.aiKey(_s).then((k) {
      if (!mounted || k.isEmpty) return;
      _key.text = k;
      setState(() => _saved = true);
      _check();
    });
  }

  @override
  void dispose() {
    _key.dispose();
    _base.dispose();
    super.dispose();
  }

  /// Asks the service for its models: this proves the key without costing anything.
  Future<void> _check({bool save = false}) async {
    final key = _key.text.trim(), base = _s == AiService.other ? OpenAiClient.address(_base.text) : '';
    if (key.isEmpty) return toast(context, tr('الصق المفتاح أولاً.'));
    if (base == null) return toast(context, tr('العنوان غير صالح. يجب أن يبدأ بـ https.'));
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await guard(ErrorCode.network, 'تعذّر الاتصال بخدمة الذكاء الاصطناعي. تأكد من الإنترنت.',
        () => App.I.aiClient(AiAccount(_s, key, base: base)).choices());
    if (!mounted) return;
    setState(() => _busy = false);
    switch (r) {
      case Err(:final error):
        setState(() => _error = errorText(error));
      case Ok(:final value):
        setState(() => _models = value);
        if (!save) return;
        final s = App.I.settings;
        if (_s == AiService.other && base != s.aiBase) s.newAiBase(base);
        if (!value.contains(_model)) s.setAiModel(_s, _model = '');
        await s.setAiKey(_s, key);
        if (!mounted) return;
        setState(() => _saved = true);
        toast(context, tr('المفتاح يعمل وقد حُفظ.'));
    }
  }

  Future<void> _remove() async {
    await App.I.settings.setAiKey(_s, '');
    if (mounted) Navigator.pop(context);
  }

  Future<void> _choose() async {
    final all = _models!;
    final m = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ModelList(models: all, chosen: _model),
    );
    if (m == null || !mounted) return;
    App.I.settings.setAiModel(_s, m);
    setState(() => _model = m);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(aiName(_s)), actions: [
        if (_saved) IconButton(tooltip: tr('حذف المفتاح'), icon: const Icon(Icons.delete_outline), onPressed: _remove),
      ]),
      body: SafeArea(
        child: Narrow(
          child: ListView(padding: const EdgeInsets.all(16), children: [
            Text(_about(_s)),
            const SizedBox(height: 16),
            if (_s.keyUrl.isNotEmpty) ...[
              OutlinedButton.icon(
                  onPressed: () => Native.openUrl(_s.keyUrl), icon: const Icon(Icons.open_in_new), label: Text(tr('افتح صفحة المفتاح'))),
              const SizedBox(height: 6),
              Text(tr('سجّل الدخول بحسابك، وأنشئ مفتاحاً، وانسخه ثم الصقه هنا.'), style: t.bodySmall),
              const SizedBox(height: 16),
            ],
            if (_s == AiService.other) ...[
              TextField(
                  controller: _base,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: tr('عنوان الخدمة'), hintText: 'https://api.groq.com/openai/v1')),
              const SizedBox(height: 12),
            ],
            TextField(
                controller: _key,
                textDirection: TextDirection.ltr,
                obscureText: _hidden,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                    labelText: tr('الصق المفتاح هنا'),
                    errorText: _error,
                    errorMaxLines: 5,
                    suffixIcon: IconButton(
                        tooltip: tr('أظهر المفتاح'),
                        icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _hidden = !_hidden)))),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: _busy ? null : () => _check(save: true),
                child: _busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(tr('تحقق واحفظ'))),
            if (_saved && _models != null) ...[
              heading(context, tr('النموذج')),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(_model.isEmpty ? tr('تلقائي: الأنسب للبطاقات') : isolate(_model)),
                subtitle: _s.free && _model.isEmpty ? Text(tr('النماذج المجانية فقط')) : null,
                trailing: const Icon(Icons.expand_more),
                onTap: _choose,
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _ModelList extends StatefulWidget {
  const _ModelList({required this.models, required this.chosen});
  final List<String> models;
  final String chosen;
  @override
  State<_ModelList> createState() => _ModelListState();
}

class _ModelListState extends State<_ModelList> {
  var _find = '';

  @override
  Widget build(BuildContext context) {
    final some = [for (final m in widget.models) if (m.toLowerCase().contains(_find)) m];
    Widget tile(String m, String label) => ListTile(
        title: Text(label), trailing: m == widget.chosen ? const Icon(Icons.check) : null, onTap: () => Navigator.pop(context, m));
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(children: [
          if (widget.models.length > 12)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                  textDirection: TextDirection.ltr,
                  decoration: InputDecoration(hintText: tr('ابحث عن نموذج'), prefixIcon: const Icon(Icons.search)),
                  onChanged: (v) => setState(() => _find = v.trim().toLowerCase())),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: some.length + 1,
              itemBuilder: (_, i) => i == 0 ? tile('', tr('تلقائي: الأنسب للبطاقات')) : tile(some[i - 1], isolate(some[i - 1])),
            ),
          ),
        ]),
      ),
    );
  }
}
