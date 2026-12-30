import 'package:flutter_test/flutter_test.dart';
import 'package:skill_timer/logic/days.dart';
import 'package:skill_timer/logic/format.dart';
import 'package:skill_timer/logic/stats.dart';
import 'package:skill_timer/ui/bar_chart.dart';

Duration h(num hours) => Duration(minutes: (hours * 60).round());

Duration noGoal(DateTime _) => Duration.zero;

void main() {
  final today = DateTime(2026, 12, 30); // среда

  group('splitByDay', () {
    test('делит ночное занятие по полуночи', () {
      final parts = splitByDay(
        DateTime(2026, 12, 29, 23, 30),
        DateTime(2026, 12, 30, 1),
      ).toList();
      expect(parts, [
        (DateTime(2026, 12, 29), const Duration(minutes: 30)),
        (DateTime(2026, 12, 30), const Duration(hours: 1)),
      ]);
    });

    test('не теряет время на длинном отрезке', () {
      final start = DateTime(2026, 12, 27, 22);
      final end = DateTime(2026, 12, 30, 2);
      final parts = splitByDay(start, end).toList();
      expect(parts, hasLength(4));
      expect(sumOf(parts.map((p) => p.$2)), end.difference(start));
    });

    test('пустой отрезок ничего не даёт', () {
      expect(splitByDay(today, today), isEmpty);
    });
  });

  group('периоды', () {
    StatsReport report(Period period) => buildReport(
      period: period,
      today: today,
      totals: {},
      goalFor: noGoal,
    );

    test('число столбиков и начало', () {
      final expected = {
        Period.week: (7, DateTime(2026, 12, 24)),
        Period.month: (30, DateTime(2026, 12, 1)),
        Period.quarter: (13, DateTime(2026, 10, 5)),
        Period.halfYear: (26, DateTime(2026, 7, 6)),
        Period.year: (12, DateTime(2026, 1, 1)),
      };
      for (final MapEntry(key: period, value: (count, from))
          in expected.entries) {
        final r = report(period);
        expect(r.buckets, hasLength(count), reason: period.name);
        expect(r.from, from, reason: period.name);
        expect(r.buckets.last.end, today, reason: period.name);
      }
    });

    test('столбики идут подряд без дыр', () {
      for (final period in Period.values) {
        final buckets = report(period).buckets;
        for (var i = 1; i < buckets.length; i++) {
          expect(buckets[i].start, addDays(buckets[i - 1].end, 1));
        }
      }
    });
  });

  group('buildReport', () {
    final totals = <DateTime, Map<String, Duration>>{
      DateTime(2026, 12, 20): {'a': h(4)},
      DateTime(2026, 12, 27): {'a': h(1), 'b': h(2)},
      DateTime(2026, 12, 30): {'a': h(3)},
    };

    test('все навыки', () {
      final r = buildReport(
        period: Period.week,
        today: today,
        totals: totals,
        goalFor: (_) => h(3),
      );
      expect(r.total, h(6));
      expect(r.bySkill, {'a': h(4), 'b': h(2)});
      expect(r.activeDays, 2);
      expect(r.countedDays, 7);
      expect(r.previousTotal, h(4));
      expect(r.goalDays, 7);
      expect(r.goalMetDays, 2);
      expect(r.buckets[3].total, h(3));
    });

    test('один навык', () {
      final r = buildReport(
        period: Period.week,
        today: today,
        totals: {
          DateTime(2026, 12, 27): {'b': h(2)},
        },
        goalFor: noGoal,
      );
      expect(r.total, h(2));
      expect(r.activeDays, 1);
      // Навык начат 27 декабря, среднее считается с этого дня.
      expect(r.countedDays, 4);
      expect(r.averagePerDay, const Duration(minutes: 30));
      expect(r.goalDays, 0);
    });

    test('сумма столбиков равна итогу в каждом периоде', () {
      for (final period in Period.values) {
        final r = buildReport(
          period: period,
          today: today,
          totals: totals,
          goalFor: noGoal,
        );
        expect(sumOf(r.buckets.map((b) => b.total)), r.total);
      }
    });

    test('без данных', () {
      final r = buildReport(
        period: Period.year,
        today: today,
        totals: {},
        goalFor: noGoal,
      );
      expect(r.total, Duration.zero);
      expect(r.averagePerDay, Duration.zero);
      expect(r.countedDays, 0);
    });
  });

  test('подписи', () {
    expect(formatDuration(const Duration(minutes: 85)), '1 ч 25 мин');
    expect(formatDuration(const Duration(hours: 2)), '2 ч');
    expect(formatDuration(const Duration(seconds: 59)), '0 мин');
    expect(formatClock(const Duration(hours: 1, seconds: 5)), '1:00:05');
    expect(formatRange(DateTime(2026, 12, 24), today), '24 – 30 дек');
    expect(formatRange(DateTime(2026, 11, 5), today), '5 ноя – 30 дек');
    expect(formatShortDay(DateTime(2026, 5, 9)), '9 мая');
    expect(formatShortMonth(DateTime(2026, 5)), 'май');
    expect(
      [1, 3, 11, 21, 25].map((n) => plural(n, 'день', 'дня', 'дней')),
      ['день', 'дня', 'дней', 'день', 'дней'],
    );
  });

  test('на оси не больше четырёх делений', () {
    for (var minutes = 1; minutes < 60000; minutes += 7) {
      final max = Duration(minutes: minutes);
      expect(max.inSeconds / axisStep(max).inSeconds, lessThanOrEqualTo(4));
    }
  });
}
