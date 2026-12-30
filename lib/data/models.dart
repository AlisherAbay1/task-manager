/// Навык или поднавык, на который тратится время.
class Skill {
  const Skill({
    required this.id,
    required this.name,
    required this.color,
    required this.icon,
    required this.position,
    required this.createdAt,
    this.parentId,
    this.archived = false,
  });

  final String id;

  /// Навык, частью которого является этот. Вложенность только одна: у
  /// поднавыка своих поднавыков нет.
  final String? parentId;
  final String name;

  /// Номер цвета в палитре темы (0..7), а не сам цвет: у светлой и тёмной темы
  /// оттенки разные.
  final int color;

  /// Ключ из `skillIcons`.
  final String icon;
  final int position;
  final DateTime createdAt;
  final bool archived;

  Skill copyWith({String? name, int? color, String? icon, bool? archived}) =>
      Skill(
        id: id,
        parentId: parentId,
        name: name ?? this.name,
        color: color ?? this.color,
        icon: icon ?? this.icon,
        position: position,
        createdAt: createdAt,
        archived: archived ?? this.archived,
      );
}

/// Непрерывный отрезок занятия. Пауза завершает отрезок, продолжение начинает
/// новый, поэтому длительность всегда равна `end - start`.
class TimeEntry {
  const TimeEntry({
    required this.id,
    required this.skillId,
    required this.start,
    required this.end,
    this.sharedWith = const [],
    this.manual = false,
  });

  final String id;
  final String skillId;
  final DateTime start;
  final DateTime end;

  /// Поднавыки, между которыми поделён опыт этой записи. Список запоминается
  /// в записи: иначе новый поднавык отнимал бы опыт у старых задним числом.
  final List<String> sharedWith;

  /// Время добавлено руками: известны день и длительность, но не часы.
  final bool manual;

  Duration get duration => end.difference(start);
}

enum GoalKind {
  /// Цель ровно на один день.
  day,

  /// Цель на каждый день, начиная с указанного.
  daily,
}

class Goal {
  const Goal({
    required this.skillId,
    required this.kind,
    required this.day,
    required this.minutes,
  });

  /// `null` означает общую цель на день по всем навыкам.
  final String? skillId;
  final GoalKind kind;
  final DateTime day;

  /// 0 означает «цели нет».
  final int minutes;
}

/// Запущенный или поставленный на паузу таймер.
class RunningTimer {
  const RunningTimer({
    required this.skillId,
    required this.segmentStart,
    required this.accumulated,
    required this.lastSeen,
  });

  final String skillId;

  /// Начало текущего отрезка, `null` на паузе.
  final DateTime? segmentStart;

  /// Сколько набралось в уже записанных отрезках этого занятия.
  final Duration accumulated;

  /// Когда приложение последний раз видело таймер идущим.
  final DateTime lastSeen;

  bool get isPaused => segmentStart == null;

  Duration elapsed(DateTime now) {
    final start = segmentStart;
    if (start == null || now.isBefore(start)) return accumulated;
    return accumulated + now.difference(start);
  }
}

/// Промежуток, когда таймер шёл, а приложение было закрыто или компьютер спал.
class TimeGap {
  const TimeGap({required this.skillId, required this.from, required this.to});

  final String skillId;
  final DateTime from;
  final DateTime to;

  Duration get duration => to.difference(from);
}
