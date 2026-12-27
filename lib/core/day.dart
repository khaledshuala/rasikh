/// The study day starts at 03:00 local time, so late-night study counts for the day before.
const dayStartHour = 3;

/// Local midnight-based label of the study day that contains [t].
DateTime studyDay(DateTime t) {
  final l = t.toLocal();
  final d = DateTime(l.year, l.month, l.day);
  return l.hour < dayStartHour ? DateTime(d.year, d.month, d.day - 1) : d;
}

DateTime addDays(DateTime day, int n) => DateTime(day.year, day.month, day.day + n);

/// First instant of study day [day].
DateTime startOf(DateTime day) => DateTime(day.year, day.month, day.day, dayStartHour);

/// First instant after the study day that contains [now].
DateTime endOfStudyDay(DateTime now) => startOf(addDays(studyDay(now), 1));

/// Whole days between two study days, safe across daylight-saving changes.
int daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

int dayKey(DateTime day) => day.year * 10000 + day.month * 100 + day.day;

/// Calendar days left until [at]; the 3 o'clock study day does not apply to appointments.
int daysUntil(DateTime at, DateTime now) {
  final a = at.toLocal(), n = now.toLocal();
  return daysBetween(DateTime(n.year, n.month, n.day), DateTime(a.year, a.month, a.day));
}
