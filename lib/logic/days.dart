/// Работа с календарными днями в местном времени.
///
/// Дни сдвигаются через конструктор `DateTime(y, m, d + n)`, а не прибавлением
/// 24 часов: при переводе часов сутки длятся 23 или 25 часов.
library;

DateTime dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

DateTime addDays(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

/// Число календарных дней от [a] до [b].
int daysBetween(DateTime a, DateTime b) => DateTime.utc(b.year, b.month, b.day)
    .difference(DateTime.utc(a.year, a.month, a.day))
    .inDays;

DateTime mondayOf(DateTime day) => addDays(day, 1 - day.weekday);

String dayKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

DateTime parseDayKey(String key) {
  final parts = key.split('-').map(int.parse).toList();
  return DateTime(parts[0], parts[1], parts[2]);
}

/// Делит отрезок по местным полуночам, чтобы ночное занятие попало в оба дня.
Iterable<(DateTime, Duration)> splitByDay(DateTime start, DateTime end) sync* {
  var from = start;
  while (from.isBefore(end)) {
    final day = dayOf(from);
    final midnight = addDays(day, 1);
    final to = end.isBefore(midnight) ? end : midnight;
    yield (day, to.difference(from));
    from = to;
  }
}
