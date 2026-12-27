import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../app/exam_pack.dart';
import '../app/native.dart';
import '../core/day.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import '../logic/stats.dart';
import 'book_screens.dart';
import 'common.dart';
import 'create_screen.dart';
import 'deck_screen.dart';
import 'exam_screens.dart';
import 'import_screen.dart';
import 'library_tab.dart';
import 'settings_tab.dart';
import 'stats_tab.dart';
import 'study_screen.dart';
import 'theme.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  var _tab = 0;

  @override
  void initState() {
    super.initState();
    Native.listen(sharedText: _openShared, stopReading: App.I.speech.stop, stopBook: App.I.books.stop);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openShared());
  }

  Future<void> _openShared() async {
    final text = await Native.takeSharedText();
    if (text == null || text.trim().isEmpty || !mounted) return;
    await push<void>(context, CreateScreen(initialText: text));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _tab == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _tab = 0);
        },
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: IndexedStack(index: _tab, children: [
              TodayTab(openLibrary: () => setState(() => _tab = 1), openBooks: () => setState(() => _tab = 2)),
              const LibraryTab(),
              const BooksTab(),
              // Statistics are only computed while they are visible.
              if (_tab == 3) const StatsTab() else const SizedBox.shrink(),
              const SettingsTab(),
            ]),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              NavigationDestination(
                  icon: const Icon(Icons.today_outlined), selectedIcon: const Icon(Icons.today), label: tr('اليوم')),
              NavigationDestination(
                  icon: const Icon(Icons.style_outlined), selectedIcon: const Icon(Icons.style), label: tr('المكتبة')),
              NavigationDestination(
                  icon: const Icon(Icons.menu_book_outlined), selectedIcon: const Icon(Icons.menu_book), label: tr('الكتب')),
              NavigationDestination(
                  icon: const Icon(Icons.insights_outlined), selectedIcon: const Icon(Icons.insights), label: tr('التقدم')),
              NavigationDestination(
                  icon: const Icon(Icons.settings_outlined), selectedIcon: const Icon(Icons.settings), label: tr('الإعدادات')),
            ],
          ),
        ),
      );
}

typedef _TodayData = ({List<DeckInfo> decks, Stats stats});

class TodayTab extends StatelessWidget {
  const TodayTab({super.key, required this.openLibrary, required this.openBooks});
  final VoidCallback openLibrary, openBooks;

  static Future<_TodayData> _load() async {
    final now = DateTime.now();
    final store = App.I.store;
    final (decks, reviews) = await (store.deckInfos(now, books: false), store.reviews()).wait;
    return (decks: decks, stats: computeStats(reviews, const [], now));
  }

  @override
  Widget build(BuildContext context) => Live<_TodayData>(
        load: _load,
        builder: (context, d) => d.decks.isEmpty ? _Welcome(openBooks) : _content(context, d),
      );

  Widget _content(BuildContext context, _TodayData d) {
    final t = Theme.of(context).textTheme;
    final settings = App.I.settings;
    final due = d.decks.where((x) => x.today > 0).toList()..sort((a, b) => b.today.compareTo(a.today));
    final sum = due.fold(0, (s, x) => s + x.today);
    final exam = App.I.exam;
    final examDeck = exam == null ? null : d.decks.where((x) => x.subject.name == exam.subject).firstOrNull;
    return Narrow(
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
        Row(children: [
          Expanded(child: Text(tr('راسخ'), style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
          IconButton(
              onPressed: () => push<void>(context, const SearchScreen()),
              tooltip: tr('بحث في كل البطاقات'),
              icon: const Icon(Icons.search)),
        ]),
        const SizedBox(height: 12),
        Card(
          color: Theme.of(context).colorScheme.primary,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              DefaultTextStyle.merge(
                style: TextStyle(color: Theme.of(context).colorScheme.onPrimary),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('$sum', style: const TextStyle(fontSize: 46, fontWeight: FontWeight.w700, height: 1.15)),
                      Text(sum == 0 ? tr('أنجزت مراجعة اليوم') : tr('بطاقة تنتظرك اليوم'), style: const TextStyle(fontSize: 16)),
                    ]),
                  ),
                  Ring(
                    value: d.stats.today / settings.dailyGoal,
                    size: 84,
                    color: const Color(0xFFF0B45B),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('${d.stats.today}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.2)),
                      Text(tr('من {n}', {'n': settings.dailyGoal}), style: const TextStyle(fontSize: 12)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.onPrimary,
                    foregroundColor: Theme.of(context).colorScheme.primary),
                onPressed: sum == 0 ? openLibrary : () => startToday(context, {for (final x in due) x.deck.id}),
                child: Text(sum == 0 ? tr('افتح المكتبة') : tr('ابدأ مراجعة اليوم')),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _Fact(value: '${d.stats.streak}', label: tr('أيام متتالية'))),
          const SizedBox(width: 10),
          Expanded(child: _Fact(value: timeSpent(d.stats.todayMs), label: tr('وقت المذاكرة اليوم'))),
        ]),
        if (exam != null && examDeck != null) ...[const SizedBox(height: 12), ExamCard(exam: exam, deck: examDeck)],
        if (due.isNotEmpty) heading(context, tr('مستحق اليوم')),
        for (final x in due.take(12)) DeckTile(x),
      ]),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.value, required this.label});
  final String value, label;
  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      );
}

/// Entry to the exam that was opened from a file, with its countdown.
class ExamCard extends StatelessWidget {
  const ExamCard({super.key, required this.exam, required this.deck});
  final ExamPack exam;
  final DeckInfo deck;
  @override
  Widget build(BuildContext context) {
    final at = deck.deck.examAt;
    final left = at == null ? null : daysUntil(at, DateTime.now());
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
            backgroundColor: subjectColor(3), foregroundColor: Colors.white, child: const Icon(Icons.school_outlined)),
        title: Text(ExamPack.of(exam.heading.isEmpty ? exam.title : exam.heading)),
        subtitle: Text(left == null
            ? tr('حدد موعد امتحانك لتُضبط الخطة')
            : left >= 0
                ? tr('بقي {n} يوماً على الامتحان', {'n': left})
                : tr('مضى موعد الامتحان')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => push<void>(context, const ExamScreen()),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome(this.openBooks);
  final VoidCallback openBooks;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    Widget option(IconData icon, String title, String sub, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
              title: Text(title),
              subtitle: Text(sub),
              onTap: onTap,
            ),
          ),
        );
    return Narrow(
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 24), children: [
        Text(tr('راسخ'), style: t.displaySmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(tr('اقرأ، اختبر نفسك، وقيّم كم تعرف. يعيد لك التطبيق كل بطاقة قبل أن تنساها.'), style: t.bodyLarge),
        const SizedBox(height: 22),
        for (final s in samples)
          option(Icons.translate, tr(s.title), tr(s.note), () async {
            await App.I.installSample(s.file, tr(s.subject));
          }),
        option(Icons.add_card, tr('أنشئ مجموعتك الأولى'), tr('اكتب بطاقاتك بنفسك'), () => createDeck(context)),
        option(Icons.menu_book_outlined, tr('أضف كتاب PDF'), tr('ملخص وأسئلة لكل فصل من نص الكتاب نفسه'), openBooks),
        option(Icons.auto_awesome_outlined, tr('حوّل نصاً أو صورة إلى بطاقات'), tr('مواضيع للقراءة وأسئلة'),
            () => push<void>(context, const CreateScreen())),
        option(Icons.file_open_outlined, tr('استيراد'), tr('من Anki أو Excel أو CSV أو ملف راسخ'), () => startImport(context)),
      ]),
    );
  }
}

const samples = [
  (file: 'medical_de_ar', title: 'مصطلحات طبية: ألماني–عربي', note: 'للحديث مع المرضى والزملاء', subject: 'الألمانية'),
  (file: 'german_a1_ar', title: 'الألمانية: كلمات أساسية', note: 'مع أداة التعريف والجمع', subject: 'الألمانية'),
  (file: 'english_ar', title: 'الإنجليزية: كلمات شائعة', note: 'مع جملة مثال', subject: 'الإنجليزية'),
];
