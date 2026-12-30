import 'days.dart';

enum StreakState {
  /// Серии нет.
  none,

  /// Сегодня уже было занятие.
  doneToday,

  /// Занятие было вчера, сегодня ещё нет.
  waiting,

  /// Вчера был пропуск: ещё один день, и серия прервётся.
  atRisk,
}

/// Серия дней с занятиями, которая прощает один пропуск. Рвут её только два
/// пропущенных дня подряд.
class Streak {
  const Streak({
    required this.current,
    required this.best,
    required this.state,
  });

  /// Дни с занятиями, пропуски не считаются.
  final int current;
  final int best;
  final StreakState state;
}

Streak buildStreak(Iterable<DateTime> activeDays, DateTime today) {
  final days = activeDays.where((d) => !d.isAfter(today)).toSet().toList()
    ..sort();
  if (days.isEmpty) {
    return const Streak(current: 0, best: 0, state: StreakState.none);
  }

  var length = 1;
  var best = 1;
  for (var i = 1; i < days.length; i++) {
    length = daysBetween(days[i - 1], days[i]) <= 2 ? length + 1 : 1;
    if (length > best) best = length;
  }

  final state = switch (daysBetween(days.last, today)) {
    0 => StreakState.doneToday,
    1 => StreakState.waiting,
    2 => StreakState.atRisk,
    _ => StreakState.none,
  };
  return Streak(
    current: state == StreakState.none ? 0 : length,
    best: best,
    state: state,
  );
}
