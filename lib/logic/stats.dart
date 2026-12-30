import 'days.dart';

enum Period {
  week('Неделя'),
  month('Месяц'),
  quarter('3 месяца'),
  halfYear('6 месяцев'),
  year('Год');

  const Period(this.label);

  final String label;
}

enum BucketSize { day, week, month }

/// Время по дням: день -> навык -> сколько.
typedef DayTotals = Map<DateTime, Map<String, Duration>>;

/// Один столбик графика.
class Bucket {
  Bucket(this.start, this.end);

  final DateTime start;

  /// Последний день включительно.
  final DateTime end;
  final Map<String, Duration> bySkill = {};

  Duration get total => sumOf(bySkill.values);
}

class StatsReport {
  const StatsReport({
    required this.period,
    required this.bucketSize,
    required this.from,
    required this.to,
    required this.buckets,
    required this.bySkill,
    required this.previousTotal,
    required this.activeDays,
    required this.countedDays,
    required this.goalDays,
    required this.goalMetDays,
  });

  final Period period;
  final BucketSize bucketSize;
  final DateTime from;
  final DateTime to;
  final List<Bucket> buckets;
  final Map<String, Duration> bySkill;

  /// Сумма за столько же дней перед этим периодом.
  final Duration previousTotal;
  final int activeDays;

  /// Дни периода с момента первой записи: у нового пользователя среднее за год
  /// не должно делиться на 365.
  final int countedDays;
  final int goalDays;
  final int goalMetDays;

  Duration get total => sumOf(bySkill.values);

  Duration get averagePerDay => countedDays == 0
      ? Duration.zero
      : Duration(microseconds: total.inMicroseconds ~/ countedDays);
}

Duration sumOf(Iterable<Duration> values) =>
    values.fold(Duration.zero, (a, b) => a + b);

/// Начало периода. Недельные и месячные столбики выровнены по календарю, чтобы
/// первый не оказался обрезанным.
DateTime periodStart(Period period, DateTime today) => switch (period) {
  Period.week => addDays(today, -6),
  Period.month => addDays(today, -29),
  Period.quarter => addDays(mondayOf(today), -7 * 12),
  Period.halfYear => addDays(mondayOf(today), -7 * 25),
  Period.year => DateTime(today.year, today.month - 11),
};

BucketSize bucketSizeOf(Period period) => switch (period) {
  Period.week || Period.month => BucketSize.day,
  Period.quarter || Period.halfYear => BucketSize.week,
  Period.year => BucketSize.month,
};

/// Считает статистику по уже отобранным [totals].
StatsReport buildReport({
  required Period period,
  required DateTime today,
  required DayTotals totals,
  required Duration Function(DateTime day) goalFor,
}) {
  final from = periodStart(period, today);
  final size = bucketSizeOf(period);
  final length = daysBetween(from, today) + 1;

  Map<String, Duration> onDay(DateTime day) => totals[day] ?? const {};

  final firstDay = totals.keys.fold<DateTime?>(
    null,
    (a, b) => a == null || b.isBefore(a) ? b : a,
  );

  final buckets = <Bucket>[];
  final bySkill = <String, Duration>{};
  var activeDays = 0;
  var goalDays = 0;
  var goalMetDays = 0;

  for (var i = 0; i < length; i++) {
    final day = addDays(from, i);
    final startsBucket = switch (size) {
      BucketSize.day => true,
      BucketSize.week => day.weekday == DateTime.monday,
      BucketSize.month => day.day == 1,
    };
    if (startsBucket) buckets.add(Bucket(day, _bucketEnd(day, size, today)));

    final spent = onDay(day);
    spent.forEach((id, d) {
      buckets.last.bySkill.update(id, (v) => v + d, ifAbsent: () => d);
      bySkill.update(id, (v) => v + d, ifAbsent: () => d);
    });

    final dayTotal = sumOf(spent.values);
    if (dayTotal > Duration.zero) activeDays++;

    final goal = goalFor(day);
    if (goal > Duration.zero) {
      goalDays++;
      if (dayTotal >= goal) goalMetDays++;
    }
  }

  var previousTotal = Duration.zero;
  for (var i = 1; i <= length; i++) {
    previousTotal += sumOf(onDay(addDays(from, -i)).values);
  }

  final countedFrom = firstDay == null
      ? null
      : (firstDay.isAfter(from) ? firstDay : from);

  return StatsReport(
    period: period,
    bucketSize: size,
    from: from,
    to: today,
    buckets: buckets,
    bySkill: bySkill,
    previousTotal: previousTotal,
    activeDays: activeDays,
    countedDays: countedFrom == null || countedFrom.isAfter(today)
        ? 0
        : daysBetween(countedFrom, today) + 1,
    goalDays: goalDays,
    goalMetDays: goalMetDays,
  );
}

DateTime _bucketEnd(DateTime start, BucketSize size, DateTime today) {
  final end = switch (size) {
    BucketSize.day => start,
    BucketSize.week => addDays(start, 6),
    BucketSize.month => DateTime(start.year, start.month + 1, 0),
  };
  return end.isAfter(today) ? today : end;
}
