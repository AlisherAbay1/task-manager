import 'package:flutter_test/flutter_test.dart';
import 'package:skill_timer/logic/levels.dart';
import 'package:skill_timer/logic/streak.dart';

void main() {
  LevelProgress at(int minutes) =>
      LevelProgress.of(Duration(minutes: minutes));

  group('уровни', () {
    test('границы первых уровней', () {
      final expected = {0: 1, 29: 1, 30: 2, 89: 2, 90: 3, 180: 4, 300: 5};
      expected.forEach((minutes, level) {
        expect(at(minutes).level, level, reason: '$minutes мин');
      });
    });

    test('уровень начинается ровно с xpForLevel', () {
      for (var level = 2; level <= 150; level++) {
        final xp = xpForLevel(level);
        expect(at(xp).level, level);
        expect(at(xp).gained, 0);
        expect(at(xp - 1).level, level - 1);
        expect(at(xp - 1).left, const Duration(minutes: 1));
      }
    });

    test('следующий уровень не дороже 10 часов и не дешевле прежнего', () {
      for (var level = 1; level < 200; level++) {
        expect(levelCost(level), lessThanOrEqualTo(600));
        expect(levelCost(level + 1), greaterThanOrEqualTo(levelCost(level)));
      }
    });

    test('звания', () {
      expect(at(0).rank, Rank.novice);
      expect(at(xpForLevel(5)).rank, Rank.student);
      expect(at(xpForLevel(10) - 1).nextRank, Rank.practitioner);
      expect(at(xpForLevel(100)).rank, Rank.virtuoso);
      expect(at(xpForLevel(100)).nextRank, isNull);
    });
  });

  test('доли поднавыков', () {
    const twenty = Duration(minutes: 20);
    expect(shareOf(twenty, 1).inMinutes, 10);
    expect(shareOf(twenty, 4).inMinutes, 4);
    // Прицельное занятие всегда выгоднее общего.
    for (var n = 1; n < 20; n++) {
      expect(shareOf(twenty, n) * n, lessThan(twenty));
    }
  });

  group('серия', () {
    final today = DateTime(2026, 12, 30);
    Streak of(List<int> daysAgo) => buildStreak([
      for (final d in daysAgo) DateTime(2026, 12, 30 - d),
    ], today);

    test('без занятий', () {
      expect(of([]).current, 0);
      expect(of([]).state, StreakState.none);
    });

    test('один пропуск прощается, два подряд нет', () {
      expect(of([0, 1, 3, 4]).current, 4);
      expect(of([0, 1, 4, 5, 6]).current, 2);
      expect(of([0, 1, 4, 5, 6]).best, 3);
    });

    test('состояние зависит от последнего занятия', () {
      expect(of([0, 1]).state, StreakState.doneToday);
      expect(of([1, 2]).state, StreakState.waiting);
      expect(of([2, 3]).state, StreakState.atRisk);
      expect(of([2, 3]).current, 2);
      expect(of([3, 4]).state, StreakState.none);
      expect(of([3, 4]).current, 0);
      expect(of([3, 4]).best, 2);
    });
  });
}
