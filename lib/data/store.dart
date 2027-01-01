import 'package:flutter/foundation.dart';

import '../logic/days.dart';
import '../logic/levels.dart';
import '../logic/stats.dart';
import '../logic/streak.dart';
import 'database.dart';
import 'models.dart';

/// Навык получил новый уровень.
class LevelUp {
  const LevelUp(this.skill, this.progress);

  final Skill skill;
  final LevelProgress progress;

  bool get isNewRank => progress.level == progress.rank.level;
}

enum TimerAction { pause, resume, stop }

/// Нажатие кнопки в уведомлении. Программу к этому времени могли выгрузить,
/// поэтому момент нажатия запоминается отдельно.
typedef TimerTap = ({TimerAction action, DateTime at});

/// Состояние приложения. Всё держится в памяти и сразу пишется в базу.
///
/// Слушатели самого [AppStore] узнают об изменениях данных. То, что меняется
/// каждую секунду, следит за [ticks], чтобы не перерисовывать весь экран.
class AppStore extends ChangeNotifier {
  /// [taps] это нажатия, сделанные, пока программа не работала.
  AppStore(
    this._db, {
    DateTime Function()? now,
    this.gapThreshold = const Duration(minutes: 3),
    List<TimerTap> taps = const [],
  }) : _now = now ?? DateTime.now {
    _skills = _db.loadSkills();
    _entries = _db.loadEntries();
    _goals = _db.loadGoals();
    _timer = _db.loadTimer();
    _gap = _db.loadGap();
    _today = dayOf(_now());
    _lastSaved = _now();
    // Уровни считаются на момент, когда программу видели последний раз:
    // дальше таймер мог идти без неё, и новый уровень надо показать.
    _updateLevels(announce: false, at: _timer?.lastSeen);
    levelUps
      ..value = _loadLevelUps()
      ..addListener(_saveLevelUps);
    applyTaps(taps);
    _updateLevels();
  }

  /// Если приложение не видело идущий таймер дольше этого, спрашиваем, что
  /// делать с пропущенным временем. Замечает это [tick], то есть только при
  /// открытом экране: в фоне спрашивать некого, и таймер просто идёт дальше.
  final Duration gapThreshold;
  static const _heartbeat = Duration(seconds: 15);

  final AppDatabase _db;
  final DateTime Function() _now;
  final ticks = ValueNotifier<int>(0);

  /// Уровни, полученные только что. Тот, кто их показал, очищает список.
  final levelUps = ValueNotifier<List<LevelUp>>(const []);

  late List<Skill> _skills;
  late List<TimeEntry> _entries;
  late List<Goal> _goals;
  late DateTime _today;
  late DateTime _lastSaved;
  RunningTimer? _timer;
  TimeGap? _gap;
  DayTotals? _dayTotalsCache;
  final _xpCache = <DateTime?, Map<String, Duration>>{};
  final _levels = <String, int>{};

  DateTime get now => _now();
  DateTime get today => _today;
  RunningTimer? get timer => _timer;
  TimeGap? get gap => _gap;

  /// Действующие навыки верхнего уровня.
  List<Skill> get skills =>
      _skills.where((s) => s.parentId == null && !s.archived).toList();

  /// Архив. Поднавыки архивного навыка отдельно не показываются.
  List<Skill> get archivedSkills => _skills
      .where((s) => s.archived && !(parentOf(s)?.archived ?? false))
      .toList();

  /// Все навыки, включая архивные: за каждым сразу идут его поднавыки.
  List<Skill> get allSkills => [
    for (final s in _skills)
      if (s.parentId == null) ...[
        s,
        ...subskillsOf(s.id, withArchived: true),
      ],
  ];

  List<Skill> subskillsOf(String id, {bool withArchived = false}) => _skills
      .where((s) => s.parentId == id && (withArchived || !s.archived))
      .toList();

  Skill? skillById(String id) {
    for (final s in _skills) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Навык, которому достанется новое время [skillId]: он сам или тот, в
  /// который его влили. `null`, если навык удалили: это могло случиться на
  /// другом устройстве, пока здесь был открыт диалог.
  String? livingId(String skillId) {
    if (skillById(skillId) != null) return skillId;
    final target = _db.mergedInto(skillId);
    return target == null || skillById(target) == null ? null : target;
  }

  Skill? parentOf(Skill skill) {
    final id = skill.parentId;
    return id == null ? null : skillById(id);
  }

  /// «Музыка · Ритм» для поднавыка, просто «Музыка» для навыка.
  String fullNameOf(Skill skill) {
    final parent = parentOf(skill);
    return parent == null ? skill.name : '${parent.name} · ${skill.name}';
  }

  /// Id навыка вместе со всеми его поднавыками.
  Set<String> _family(String id) => {
    id,
    for (final s in _skills)
      if (s.parentId == id) s.id,
  };

  // --- Навыки ---

  Skill addSkill({
    required String name,
    required int color,
    required String icon,
    String? parentId,
  }) {
    _splitSegmentOf(parentId);
    final skill = Skill(
      id: newId(),
      parentId: parentId,
      name: name,
      color: color,
      icon: icon,
      position: _skills.fold(0, (m, s) => s.position >= m ? s.position + 1 : m),
      createdAt: _now(),
    );
    _db.saveSkill(skill, _now());
    _skills = [..._skills, skill];
    _updateLevels(announce: false);
    notifyListeners();
    return skill;
  }

  void updateSkill(Skill skill) {
    // Пока был открыт диалог, навык могли удалить на другом устройстве.
    if (skillById(skill.id) == null) return;
    _db.saveSkill(skill, _now());
    _skills = [for (final s in _skills) s.id == skill.id ? skill : s];
    notifyListeners();
  }

  /// Прячет навык с главного экрана, статистика остаётся.
  void archiveSkill(Skill skill) {
    if (_family(skill.id).contains(_timer?.skillId)) stopTimer();
    _splitSegmentOf(skill.parentId);
    // Цель снимается с сегодняшнего дня, а за прошлые дни сохраняется.
    if (goalFor(skill.id, _today) > Duration.zero) {
      setGoal(skill.id, 0, GoalKind.daily);
    }
    updateSkill(skill.copyWith(archived: true));
  }

  void restoreSkill(Skill skill) {
    _splitSegmentOf(skill.parentId);
    updateSkill(skill.copyWith(archived: false));
  }

  /// Удаляет навык с поднавыками и всем временем. У поднавыка время остаётся:
  /// оно переходит самому навыку.
  void deleteSkill(Skill skill) {
    final ids = _family(skill.id);
    final parentId = skill.parentId;
    if (parentId != null) {
      if (_timer?.skillId == skill.id) stopTimer();
      _splitSegmentOf(parentId);
      _db.dissolveSubskill(skill.id, parentId, _now());
      _entries = [
        for (final e in _entries)
          if (e.skillId == skill.id)
            TimeEntry(
              id: e.id,
              skillId: parentId,
              start: e.start,
              end: e.end,
              manual: e.manual,
            )
          else
            e,
      ];
    } else {
      if (ids.contains(_timer?.skillId)) {
        _timer = null;
        _gap = null;
        _db.saveTimer(null, null);
      }
      _db.deleteSkills(ids, _now());
      _entries = _entries.where((e) => !ids.contains(e.skillId)).toList();
      _goals = _goals.where((g) => !ids.contains(g.skillId)).toList();
    }
    _skills = _skills.where((s) => !ids.contains(s.id)).toList();
    _entriesChanged(announce: false);
  }

  /// Первый цвет палитры, который ещё не занят. У поднавыков сравниваются
  /// цвета внутри одного навыка: рядом на графике окажутся именно они.
  int nextColor(int paletteSize, {String? parentId}) {
    final near = _skills
        .where((s) => s.parentId == parentId || s.id == parentId)
        .toList();
    final used = {for (final s in near) s.color};
    for (var i = 0; i < paletteSize; i++) {
      if (!used.contains(i)) return i;
    }
    return near.length % paletteSize;
  }

  // --- Таймер ---

  /// Запускает таймер навыка. Если шёл другой, он сохраняется и завершается.
  void startTimer(String skillId) {
    final current = _timer;
    if (current != null && current.skillId == skillId) {
      if (current.isPaused) resumeTimer();
      return;
    }
    final now = _now();
    _gap = null;
    _replaceTimer(
      RunningTimer(
        skillId: skillId,
        segmentStart: now,
        accumulated: Duration.zero,
        lastSeen: now,
      ),
      now,
    );
  }

  void pauseTimer({DateTime? at}) {
    final t = _timer;
    if (t == null || t.isPaused) return;
    final end = _segmentEnd(t, at ?? _now());
    _replaceTimer(
      RunningTimer(
        skillId: t.skillId,
        segmentStart: null,
        accumulated: t.elapsed(end),
        lastSeen: end,
      ),
      end,
    );
  }

  void resumeTimer({DateTime? at}) {
    final t = _timer;
    if (t == null || !t.isPaused) return;
    final now = at ?? _now();
    _gap = null;
    _replaceTimer(
      RunningTimer(
        skillId: t.skillId,
        segmentStart: now,
        accumulated: t.accumulated,
        lastSeen: now,
      ),
      now,
    );
  }

  void stopTimer({DateTime? at}) {
    if (_timer == null) return;
    _gap = null;
    _replaceTimer(null, at ?? _now());
  }

  /// Выполняет нажатия в уведомлении тем временем, когда они были сделаны.
  void applyTaps(List<TimerTap> taps) {
    for (final (:action, :at) in taps) {
      switch (action) {
        case TimerAction.pause:
          pauseTimer(at: at);
        case TimerAction.resume:
          resumeTimer(at: at);
        case TimerAction.stop:
          stopTimer(at: at);
      }
    }
  }

  /// Засчитывает пропущенное время, и таймер идёт дальше. Засчитывается ровно
  /// то, о чём спросили, сколько бы человек ни думал над ответом.
  void acceptGap() {
    final gap = _gap;
    final t = _timer;
    if (gap == null || t == null) return;
    final now = _now();
    _gap = null;
    _timer = RunningTimer(
      skillId: t.skillId,
      segmentStart: gap.from,
      accumulated: t.accumulated,
      lastSeen: gap.to,
    );
    _replaceTimer(
      RunningTimer(
        skillId: t.skillId,
        segmentStart: now,
        accumulated: t.accumulated + gap.duration,
        lastSeen: now,
      ),
      gap.to,
    );
  }

  /// Часы могли перевести назад, за начало отрезка. Тогда верить можно только
  /// моменту, когда таймер видели последний раз.
  static DateTime _segmentEnd(RunningTimer t, DateTime at) {
    final start = t.segmentStart;
    return start != null && at.isBefore(start) ? t.lastSeen : at;
  }

  /// Сохраняет текущий отрезок до [end] и ставит на его место [next].
  void _replaceTimer(RunningTimer? next, DateTime end) {
    final t = _timer;
    final start = t?.segmentStart;
    final segmentEnd = t == null ? end : _segmentEnd(t, end);
    TimeEntry? entry;
    // Отрезки короче секунды это случайные нажатия.
    if (t != null &&
        start != null &&
        segmentEnd.difference(start) >= const Duration(seconds: 1)) {
      entry = TimeEntry(
        id: newId(),
        skillId: t.skillId,
        start: start,
        end: segmentEnd,
        sharedWith: _shareTargets(t.skillId),
      );
    }
    _db.saveEntryAndTimer(entry, next, _gap, _now());
    if (entry != null) _entries = [..._entries, entry];
    _timer = next;
    _lastSaved = _now();
    _entriesChanged();
  }

  /// Записи изменились: сбрасывает подсчитанное и обновляет экран.
  void _entriesChanged({bool announce = true}) {
    _dayTotalsCache = null;
    _xpCache.clear();
    _updateLevels(announce: announce);
    notifyListeners();
  }

  /// Если прямо сейчас идёт таймер навыка [skillId], начинает новый отрезок.
  /// Нужно перед изменением списка поднавыков: опыт до этого момента должен
  /// поделиться между прежними.
  void _splitSegmentOf(String? skillId) {
    final t = _timer;
    if (t == null || t.isPaused || t.skillId != skillId) return;
    final at = _knownUntil();
    _replaceTimer(
      RunningTimer(
        skillId: t.skillId,
        segmentStart: at,
        accumulated: t.elapsed(at),
        lastSeen: at,
      ),
      at,
    );
  }

  bool _isLongGap(RunningTimer t, DateTime now) =>
      !t.isPaused && now.difference(t.lastSeen) > gapThreshold;

  /// До какого момента время идущего таймера точно засчитано. Обычно это
  /// сейчас, но о долгом пропуске ещё предстоит спросить, а переведённым назад
  /// часам верить нельзя.
  DateTime _knownUntil() {
    final t = _timer;
    final now = _now();
    return t != null && (_isLongGap(t, now) || now.isBefore(t.lastSeen))
        ? t.lastSeen
        : now;
  }

  /// Вызывается раз в секунду.
  void tick() {
    final now = _now();
    final today = dayOf(now);
    if (today != _today) {
      _today = today;
      _xpCache.clear();
      notifyListeners();
    }
    final t = _timer;
    if (t == null || t.isPaused) return;
    if (_checkGap(now)) return;
    if (now.isBefore(t.lastSeen)) {
      // Часы перевели назад: то, что уже прошло, сохраняем, а дальше считаем
      // по новым.
      _replaceTimer(
        RunningTimer(
          skillId: t.skillId,
          segmentStart: now,
          accumulated: t.elapsed(t.lastSeen),
          lastSeen: now,
        ),
        t.lastSeen,
      );
      return;
    }

    _timer = RunningTimer(
      skillId: t.skillId,
      segmentStart: t.segmentStart,
      accumulated: t.accumulated,
      lastSeen: now,
    );
    if (now.difference(_lastSaved).abs() >= _heartbeat) saveHeartbeat();
    _updateLevels();
    ticks.value++;
  }

  /// Запоминает, что таймер ещё идёт. Нужно и перед закрытием окна.
  void saveHeartbeat() {
    if (_timer == null) return;
    _db.saveTimer(_timer, _gap);
    _lastSaved = _now();
  }

  /// Замечает сон компьютера или закрытое приложение: таймер ставится на паузу
  /// в момент, когда его видели последний раз.
  bool _checkGap(DateTime now) {
    final t = _timer;
    if (t == null || !_isLongGap(t, now)) return false;

    _gap = TimeGap(skillId: t.skillId, from: t.lastSeen, to: now);
    _replaceTimer(
      RunningTimer(
        skillId: t.skillId,
        segmentStart: null,
        accumulated: t.elapsed(t.lastSeen),
        lastSeen: t.lastSeen,
      ),
      t.lastSeen,
    );
    return true;
  }

  // --- Записи ---

  /// Записи навыка вместе с поднавыками, новые сверху.
  List<TimeEntry> entriesOf(String skillId) {
    final ids = _family(skillId);
    return _entries.where((e) => ids.contains(e.skillId)).toList()
      ..sort((a, b) => b.start.compareTo(a.start));
  }

  /// Добавляет время руками. Часы неизвестны, поэтому запись ставится на
  /// полдень: до 12 часов она не выйдет за границы дня. Возвращает `false`,
  /// если навыка больше нет.
  bool addManualTime(String skillId, DateTime day, Duration duration) {
    assert(duration > Duration.zero && duration <= const Duration(hours: 12));
    final id = livingId(skillId);
    if (id == null) return false;
    final start = DateTime(day.year, day.month, day.day, 12);
    _addEntry(
      TimeEntry(
        id: newId(),
        skillId: id,
        start: start,
        end: start.add(duration),
        sharedWith: _shareTargets(id),
        manual: true,
      ),
    );
    return true;
  }

  void deleteEntry(TimeEntry entry) {
    _db.deleteEntry(entry.id, _now());
    _entries = _entries.where((e) => e.id != entry.id).toList();
    _entriesChanged();
  }

  /// Возвращает удалённую запись. Прежний уровень заново не празднуем.
  /// Возвращает `false`, если навыка больше нет.
  bool restoreEntry(TimeEntry entry) {
    final id = livingId(entry.skillId);
    if (id == null) return false;
    _addEntry(
      id == entry.skillId
          ? entry
          : TimeEntry(
              id: entry.id,
              skillId: id,
              start: entry.start,
              end: entry.end,
              manual: entry.manual,
            ),
      announce: false,
    );
    return true;
  }

  void _addEntry(TimeEntry entry, {bool announce = true}) {
    _db.saveEntry(entry, _now());
    _entries = [..._entries, entry];
    _entriesChanged(announce: announce);
  }

  // --- Цели ---

  /// Ставит цель с сегодняшнего дня. [skillId] `null` это общая цель,
  /// 0 минут снимает цель. Возвращает `false`, если навыка больше нет.
  bool setGoal(String? skillId, int minutes, GoalKind kind) {
    if (skillId != null && skillById(skillId) == null) return false;
    final now = _now();
    if (kind == GoalKind.daily) {
      _db.deleteGoal(skillId, GoalKind.day, _today, now);
    }
    final goal = Goal(
      skillId: skillId,
      kind: kind,
      day: _today,
      minutes: minutes,
    );
    _db.saveGoal(goal, now);
    _goals = [
      for (final g in _goals)
        if (!(g.skillId == skillId &&
            g.day == _today &&
            (g.kind == kind || kind == GoalKind.daily)))
          g,
      goal,
    ];
    notifyListeners();
    return true;
  }

  /// Действующая цель: разовая на этот день важнее ежедневной.
  Goal? goalRowFor(String? skillId, DateTime day) {
    Goal? daily;
    for (final g in _goals) {
      if (g.skillId != skillId) continue;
      if (g.kind == GoalKind.day) {
        if (g.day == day) return g;
      } else if (!g.day.isAfter(day) &&
          (daily == null || g.day.isAfter(daily.day))) {
        daily = g;
      }
    }
    return daily;
  }

  Duration goalFor(String? skillId, DateTime day) =>
      Duration(minutes: goalRowFor(skillId, day)?.minutes ?? 0);

  /// Общая цель на день, а если её не ставили, сумма целей по навыкам.
  Duration totalGoalFor(DateTime day) {
    final own = goalFor(null, day);
    if (own > Duration.zero) return own;
    return sumOf(_skills.map((s) => goalFor(s.id, day)));
  }

  // --- Итоги ---

  DayTotals get _dayTotals {
    final cached = _dayTotalsCache;
    if (cached != null) return cached;
    final totals = <DateTime, Map<String, Duration>>{};
    for (final e in _entries) {
      _addTo(totals, e.skillId, e.start, e.end);
    }
    return _dayTotalsCache = totals;
  }

  /// Время по дням вместе с идущим сейчас отрезком.
  DayTotals liveDayTotals() {
    final t = _timer;
    final start = t?.segmentStart;
    final now = _now();
    if (t == null || start == null || !now.isAfter(start)) return _dayTotals;
    final totals = {
      for (final e in _dayTotals.entries) e.key: Map.of(e.value),
    };
    _addTo(totals, t.skillId, start, now);
    return totals;
  }

  static void _addTo(
    DayTotals totals,
    String skillId,
    DateTime start,
    DateTime end,
  ) {
    for (final (day, d) in splitByDay(start, end)) {
      totals
          .putIfAbsent(day, () => {})
          .update(skillId, (v) => v + d, ifAbsent: () => d);
    }
  }

  Duration _live(String skillId, {DateTime? onDay}) {
    final t = _timer;
    final start = t?.segmentStart;
    if (t == null || start == null || t.skillId != skillId) {
      return Duration.zero;
    }
    var live = Duration.zero;
    for (final (day, d) in splitByDay(start, _now())) {
      if (onDay == null || day == onDay) live += d;
    }
    return live;
  }

  /// Время за сегодня, у навыка вместе с поднавыками.
  Duration todayFor(String skillId) => sumOf([
    for (final id in _family(skillId)) ...[
      _dayTotals[_today]?[id] ?? Duration.zero,
      _live(id, onDay: _today),
    ],
  ]);

  Duration get todayTotal => sumOf([
    for (final s in _skills)
      if (s.parentId == null) todayFor(s.id),
  ]);

  /// Время за всё время, у навыка вместе с поднавыками.
  Duration allTimeFor(String? skillId) {
    final ids = skillId == null ? null : _family(skillId);
    return sumOf([
      for (final s in _skills)
        if (ids == null || ids.contains(s.id)) ...[
          for (final day in _dayTotals.values) day[s.id] ?? Duration.zero,
          _live(s.id),
        ],
    ]);
  }

  /// Время по дням для статистики. Без [skillId] поднавыки входят в свои
  /// навыки, а внутри навыка показываются по отдельности. Здесь только
  /// настоящее время: доли опыта сюда не попадают.
  DayTotals statsTotals(String? skillId) {
    final family = skillId == null ? null : _family(skillId);
    final parents = {for (final s in _skills) s.id: s.parentId};
    final result = <DateTime, Map<String, Duration>>{};
    liveDayTotals().forEach((day, spent) {
      spent.forEach((id, d) {
        if (family != null && !family.contains(id)) return;
        final key = family == null ? parents[id] ?? id : id;
        result
            .putIfAbsent(day, () => {})
            .update(key, (v) => v + d, ifAbsent: () => d);
      });
    });
    return result;
  }

  // --- Опыт ---

  /// Поднавыки, которым достаётся доля опыта от занятия самим навыком.
  List<String> _shareTargets(String skillId) => [
    for (final s in subskillsOf(skillId)) s.id,
  ];

  /// Раздаёт опыт за отрезок: поднавык полностью передаёт его и навыку, а
  /// навык делит своё время между поднавыками.
  void _credit(
    Map<String, Duration> xp,
    String skillId,
    List<String> sharedWith,
    Duration spent,
  ) {
    void add(String id, Duration d) =>
        xp.update(id, (v) => v + d, ifAbsent: () => d);

    add(skillId, spent);
    final parentId = skillById(skillId)?.parentId;
    if (parentId != null) add(parentId, spent);
    for (final id in sharedWith) {
      add(id, shareOf(spent, sharedWith.length));
    }
  }

  /// Опыт всех навыков, начиная с [since], вместе с идущим отрезком на
  /// момент [at].
  Map<String, Duration> _xp(DateTime? since, {DateTime? at}) {
    DateTime clip(DateTime t) =>
        since != null && t.isBefore(since) ? since : t;

    final saved = _xpCache.putIfAbsent(since, () {
      final xp = <String, Duration>{};
      for (final e in _entries) {
        final start = clip(e.start);
        if (!e.end.isAfter(start)) continue;
        _credit(xp, e.skillId, e.sharedWith, e.end.difference(start));
      }
      return xp;
    });

    final t = _timer;
    final segmentStart = t?.segmentStart;
    if (t == null || segmentStart == null) return saved;
    final live = (at ?? _now()).difference(clip(segmentStart));
    if (live <= Duration.zero) return saved;
    final xp = Map.of(saved);
    _credit(xp, t.skillId, _shareTargets(t.skillId), live);
    return xp;
  }

  LevelProgress progressOf(String skillId) =>
      LevelProgress.of(_xp(null)[skillId] ?? Duration.zero);

  /// Опыт навыка за последние семь дней.
  int weekXpOf(String skillId) =>
      (_xp(addDays(_today, -6))[skillId] ?? Duration.zero).inMinutes;

  Streak get streak => buildStreak([
    for (final MapEntry(key: day, value: spent) in liveDayTotals().entries)
      if (sumOf(spent.values) >= const Duration(minutes: 1)) day,
  ], _today);

  /// Пересчитывает уровни и сообщает о новых.
  void _updateLevels({bool announce = true, DateTime? at}) {
    final xp = _xp(null, at: at ?? _knownUntil());
    final ups = <LevelUp>[];
    for (final s in _skills) {
      final progress = LevelProgress.of(xp[s.id] ?? Duration.zero);
      final before = _levels[s.id];
      _levels[s.id] = progress.level;
      if (announce && before != null && progress.level > before) {
        ups.add(LevelUp(s, progress));
      }
    }
    if (ups.isEmpty) return;
    // Навык мог вырасти дважды, пока никто не смотрел: нужен последний уровень.
    final fresh = {for (final up in ups) up.skill.id};
    levelUps.value = [
      ...levelUps.value.where((up) => !fresh.contains(up.skill.id)),
      ...ups,
    ];
  }

  static const _levelUpsKey = 'level_ups';

  /// Телефон может выгрузить программу раньше, чем уровень увидят.
  void _saveLevelUps() => _db.setSetting(
    _levelUpsKey,
    levelUps.value.map((up) => up.skill.id).toSet().join(','),
  );

  List<LevelUp> _loadLevelUps() => [
    for (final id in (_db.setting(_levelUpsKey) ?? '').split(','))
      if (skillById(id) case final skill?) LevelUp(skill, progressOf(id)),
  ];

  // --- Синхронизация ---

  /// Сколько правок этого устройства ещё не ушло на другие.
  int get unsentCount => _db.unsentCount;

  SyncSnapshot takeSnapshot() => _db.takeSnapshot();

  void markSent(SyncSnapshot snapshot, {required SyncMark file}) =>
      _db.markSent(snapshot, file: file);

  bool hasSeen(SyncMark file) => _db.hasSeen(file);

  /// Добавляет к данным то, чего здесь не было, из снимка [file].
  void mergeSnapshot(Map<String, Object?> data, {required SyncMark file}) {
    // Набор поднавыков может измениться посреди занятия. То, что уже
    // прошло, должно поделиться между прежними.
    final running = _timer?.skillId;
    if (running != null && _db.bringsSkills(data)) _splitSegmentOf(running);
    if (!_db.merge(data, file: file)) return;

    _skills = _db.loadSkills();
    _entries = _db.loadEntries();
    _goals = _db.loadGoals();
    final t = _timer;
    final skillId = _db.loadTimer()?.skillId;
    if (t != null && skillId != null && skillId != t.skillId) {
      _timer = RunningTimer(
        skillId: skillId,
        segmentStart: t.segmentStart,
        accumulated: t.accumulated,
        lastSeen: t.lastSeen,
      );
      final gap = _gap;
      if (gap != null) {
        _gap = TimeGap(skillId: skillId, from: gap.from, to: gap.to);
      }
    }
    // Уровень, полученный на другом устройстве, там уже отпраздновали.
    _entriesChanged(announce: false);
  }

  // --- Настройки ---

  String? setting(String key) => _db.setting(key);

  void setSetting(String key, String value) {
    _db.setSetting(key, value);
    notifyListeners();
  }

  /// Для служебных значений, от которых не зависит интерфейс.
  void setSettingQuietly(String key, String value) =>
      _db.setSetting(key, value);

  @override
  void dispose() {
    saveHeartbeat();
    ticks.dispose();
    levelUps.dispose();
    _db.close();
    super.dispose();
  }
}
