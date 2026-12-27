import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../app/app.dart';
import '../core/day.dart';
import '../data/store.dart';
import '../l10n/tr.dart';
import '../logic/stats.dart';
import 'common.dart';
import 'markup.dart';
import 'theme.dart';

typedef _Data = ({Stats stats, List<DeckInfo> decks});

class StatsTab extends StatelessWidget {
  const StatsTab({super.key});

  static Future<_Data> _load() async {
    final store = App.I.store, now = DateTime.now();
    final (reviews, due, decks) = await (store.reviews(), store.dueDates(), store.deckInfos(now)).wait;
    return (stats: computeStats(reviews, due, now), decks: decks);
  }

  @override
  Widget build(BuildContext context) => Live<_Data>(
        load: _load,
        builder: (context, d) {
          final s = d.stats;
          final weak = d.decks.where((x) => x.total > x.fresh).toList()..sort((a, b) => a.mastery.compareTo(b.mastery));
          return Narrow(
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 14, 16, 24), children: [
              Text(tr('التقدم'), style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              if (s.total == 0)
                Padding(
                    padding: const EdgeInsets.only(top: 50),
                    child: EmptyState(icon: Icons.insights, text: tr('تظهر إحصائياتك هنا بعد أول جلسة.')))
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: Column(children: [
                      _line(context, tr('أيام متتالية'), tr('{n} (الأفضل {b})', {'n': s.streak, 'b': s.bestStreak})),
                      _line(context, tr('إجابات اليوم'), '${s.today}'),
                      _line(context, tr('كل الإجابات'), '${s.total}'),
                      _line(context, tr('وقت المذاكرة الكلي'), timeSpent(s.totalMs)),
                      if (s.retention != null)
                        _line(context, tr('نسبة التذكر، آخر 30 يوماً'), '${(s.retention! * 100).round()}%', last: true),
                    ]),
                  ),
                ),
                heading(context, tr('آخر 18 أسبوعاً')),
                Card(child: Padding(padding: const EdgeInsets.all(14), child: Heatmap(s.perDay))),
                heading(context, tr('المراجعات القادمة، 14 يوماً')),
                Card(child: Padding(padding: const EdgeInsets.fromLTRB(12, 18, 12, 10), child: Forecast(s.forecast))),
                if (weak.isNotEmpty) heading(context, tr('الأضعف أولاً')),
                for (final x in weak.take(8))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(children: [
                      Expanded(flex: 3, child: Text(isolate(x.deck.name), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      Expanded(
                          flex: 2,
                          child: LinearProgressIndicator(
                              value: x.mastery,
                              minHeight: 8,
                              borderRadius: BorderRadius.circular(4),
                              color: subjectColor(x.subject.color))),
                      SizedBox(width: 46, child: Text('${(x.mastery * 100).round()}%', textAlign: TextAlign.end)),
                    ]),
                  ),
              ],
            ]),
          );
        },
      );

  Widget _line(BuildContext c, String label, String value, {bool last = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: last
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: Theme.of(c).colorScheme.outlineVariant.withValues(alpha: .4)))),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(value, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      );
}

/// Weeks as columns, oldest first in reading direction.
class Heatmap extends StatelessWidget {
  const Heatmap(this.perDay, {super.key});
  final Map<int, int> perDay;
  static const weeks = 18;

  @override
  Widget build(BuildContext context) {
    final today = studyDay(DateTime.now());
    // Weeks start on Monday.
    final start = addDays(today, -(today.weekday - 1) - 7 * (weeks - 1));
    final most = perDay.values.fold(1, max);
    final scheme = Theme.of(context).colorScheme;
    return Row(children: [
      for (var w = 0; w < weeks; w++)
        Expanded(
          child: Column(children: [
            for (var d = 0; d < 7; d++)
              () {
                final day = addDays(start, w * 7 + d);
                final n = perDay[dayKey(day)] ?? 0;
                return Tooltip(
                  message: '${dateLabel(day)}: $n',
                  triggerMode: TooltipTriggerMode.tap,
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: Container(
                      margin: const EdgeInsets.all(1.5),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        color: day.isAfter(today)
                            ? Colors.transparent
                            : n == 0
                                ? scheme.outlineVariant.withValues(alpha: .35)
                                : scheme.primary.withValues(alpha: .3 + .7 * n / most),
                      ),
                    ),
                  ),
                );
              }(),
          ]),
        ),
    ]);
  }
}

class Forecast extends StatelessWidget {
  const Forecast(this.days, {super.key});
  final List<int> days;
  @override
  Widget build(BuildContext context) {
    final most = days.fold(1, max);
    final today = studyDay(DateTime.now());
    final small = Theme.of(context).textTheme.labelSmall;
    return SizedBox(
      height: 130,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final (i, n) in days.indexed)
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
              FittedBox(child: Text(n == 0 ? '' : '$n', style: small)),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                height: n == 0 ? 2 : 6 + 74 * n / most,
                decoration: BoxDecoration(
                    color: n == 0 ? Theme.of(context).colorScheme.outlineVariant : Theme.of(context).colorScheme.primary,
                    borderRadius: BorderRadius.circular(3)),
              ),
              FittedBox(child: Text('${addDays(today, i).day}', style: small)),
            ]),
          ),
      ]),
    );
  }
}
