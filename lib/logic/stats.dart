import '../core/day.dart';
import '../data/models.dart';

class Stats {
  const Stats({
    required this.perDay,
    required this.streak,
    required this.bestStreak,
    required this.today,
    required this.todayMs,
    required this.totalMs,
    required this.total,
    required this.retention,
    required this.forecast,
  });

  /// Study day (yyyymmdd) -> number of answers.
  final Map<int, int> perDay;
  final int streak;
  final int bestStreak;
  final int today;
  final int todayMs;
  final int totalMs;
  final int total;

  /// Share of long-term reviews that were remembered in the last 30 days; null without data.
  final double? retention;

  /// Reviews due today and on the next 13 days; overdue ones count for today.
  final List<int> forecast;
}

Stats computeStats(List<Review> reviews, List<DateTime> due, DateTime now) {
  final perDay = <int, int>{};
  final today = studyDay(now);
  var todayMs = 0, totalMs = 0, mature = 0, kept = 0;
  final monthAgo = addDays(today, -30);
  final days = <DateTime>{};
  for (final r in reviews) {
    final d = studyDay(r.at);
    perDay.update(dayKey(d), (v) => v + 1, ifAbsent: () => 1);
    days.add(d);
    totalMs += r.durationMs;
    if (d == today) todayMs += r.durationMs;
    if (r.wasMature && !d.isBefore(monthAgo)) {
      mature++;
      if (r.confidence > 1) kept++;
    }
  }
  var streak = 0;
  // Not having studied yet today does not break the streak.
  var day = days.contains(today) ? today : addDays(today, -1);
  while (days.contains(day)) {
    streak++;
    day = addDays(day, -1);
  }
  var best = 0, run = 0;
  DateTime? prev;
  for (final d in days.toList()..sort()) {
    run = prev != null && daysBetween(prev, d) == 1 ? run + 1 : 1;
    if (run > best) best = run;
    prev = d;
  }
  final forecast = List.filled(14, 0);
  for (final t in due) {
    final n = daysBetween(today, studyDay(t));
    if (n < 14) forecast[n < 0 ? 0 : n]++;
  }
  return Stats(
    perDay: perDay,
    streak: streak,
    bestStreak: best,
    today: perDay[dayKey(today)] ?? 0,
    todayMs: todayMs,
    totalMs: totalMs,
    total: reviews.length,
    retention: mature == 0 ? null : kept / mature,
    forecast: forecast,
  );
}
