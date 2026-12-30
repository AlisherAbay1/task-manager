/// Опыт и уровни. Одна минута занятий это один опыт, без бонусов и штрафов.
///
/// Опыт нигде не хранится, он всегда считается из записей времени. Поэтому его
/// нельзя рассинхронизировать между устройствами, а старые записи тоже в счёт.
library;

import 'dart:math';

/// Сколько опыта нужно, чтобы с [level] перейти на следующий.
///
/// Первые уровни быстрые, дальше каждый на 30 минут дольше. После 20-го рост
/// останавливается на 10 часах: если награды становятся всё реже, они
/// перестают ощущаться.
int levelCost(int level) => min(30 * level, 600);

/// Весь опыт, с которого начинается [level].
int xpForLevel(int level) {
  var xp = 0;
  for (var l = 1; l < level; l++) {
    xp += levelCost(l);
  }
  return xp;
}

enum Rank {
  novice(1, 'Новичок'),
  student(5, 'Ученик'),
  practitioner(10, 'Практик'),
  skilled(20, 'Умелец'),
  expert(30, 'Знаток'),
  master(50, 'Мастер'),
  virtuoso(100, 'Виртуоз');

  const Rank(this.level, this.label);

  /// Уровень, с которого действует звание.
  final int level;
  final String label;

  static Rank of(int level) => values.lastWhere((r) => r.level <= level);
}

class LevelProgress {
  const LevelProgress._(this.xp, this.level, this.gained);

  factory LevelProgress.of(Duration spent) {
    final xp = spent.inMinutes;
    var level = 1;
    var rest = xp;
    while (rest >= levelCost(level)) {
      rest -= levelCost(level);
      level++;
    }
    return LevelProgress._(xp, level, rest);
  }

  final int xp;
  final int level;

  /// Опыт, набранный внутри текущего уровня.
  final int gained;

  int get cost => levelCost(level);
  Duration get left => Duration(minutes: cost - gained);
  double get fraction => gained / cost;
  Rank get rank => Rank.of(level);

  Rank? get nextRank =>
      rank == Rank.values.last ? null : Rank.values[rank.index + 1];
}

/// Доля времени навыка, которая достаётся каждому из его поднавыков.
///
/// Время делится на все поднавыки и ещё одну часть: в занятии всегда есть
/// что-то, чего нет в списке. Прицельная тренировка поднавыка поэтому всегда
/// выгоднее общей.
Duration shareOf(Duration spent, int subskills) => spent ~/ (subskills + 1);
