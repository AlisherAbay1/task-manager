import 'dart:convert';
import 'dart:math';

import 'package:sqlite3/sqlite3.dart';

import '../logic/days.dart';
import 'models.dart';

part 'database_sync.dart';

/// Локальная база SQLite.
///
/// Таблицы `skills`, `entries` и `goals` общие для всех устройств: у строк
/// глобально уникальные id, у каждой есть `updated_at` (UTC, мс), а удаление
/// только ставит отметку `deleted`. Поэтому две копии базы сводятся построчно:
/// остаётся версия с большим `updated_at`. Любая правка на этом устройстве
/// ставит строке `unsent`, отметка снимается после отправки. Сведение баз в
/// `database_sync.dart`.
///
/// `timer`, `settings` и `sync_files` относятся к конкретному устройству.
class AppDatabase {
  AppDatabase._(this._db) {
    _migrate();
  }

  factory AppDatabase.open(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode = WAL');
    return AppDatabase._(db);
  }

  factory AppDatabase.inMemory() => AppDatabase._(sqlite3.openInMemory());

  final Database _db;

  static const _schemaVersion = 3;

  void _migrate() {
    final version = _db.select('PRAGMA user_version').first.values.first as int;
    if (version > _schemaVersion) {
      throw StateError('База создана более новой версией приложения');
    }
    if (version < 1) {
      _transaction(() {
        _db.execute('''
          CREATE TABLE skills (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            color INTEGER NOT NULL,
            icon TEXT NOT NULL,
            position INTEGER NOT NULL,
            archived INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE entries (
            id TEXT PRIMARY KEY,
            skill_id TEXT NOT NULL,
            start_at INTEGER NOT NULL,
            end_at INTEGER NOT NULL,
            manual INTEGER NOT NULL DEFAULT 0,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0,
            CHECK (end_at > start_at)
          );
          CREATE INDEX entries_by_skill ON entries (skill_id, start_at);
          CREATE TABLE goals (
            id TEXT PRIMARY KEY,
            skill_id TEXT,
            kind TEXT NOT NULL,
            day TEXT NOT NULL,
            minutes INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE timer (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            skill_id TEXT NOT NULL,
            segment_start INTEGER,
            accumulated_ms INTEGER NOT NULL,
            last_seen INTEGER NOT NULL
          );
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          );
          PRAGMA user_version = 1;
        ''');
      });
    }
    if (version < 2) {
      _transaction(() {
        _db.execute('''
          ALTER TABLE skills ADD COLUMN parent_id TEXT;
          ALTER TABLE entries ADD COLUMN shared_with TEXT NOT NULL DEFAULT '';
          PRAGMA user_version = 2;
        ''');
      });
    }
    if (version < 3) {
      _transaction(() {
        // Всё, что накопилось до синхронизации, ещё не отправлено.
        _db.execute('''
          ALTER TABLE skills ADD COLUMN merged_into TEXT;
          ALTER TABLE skills ADD COLUMN unsent INTEGER NOT NULL DEFAULT 1;
          ALTER TABLE entries ADD COLUMN unsent INTEGER NOT NULL DEFAULT 1;
          ALTER TABLE goals ADD COLUMN unsent INTEGER NOT NULL DEFAULT 1;
          CREATE TABLE sync_files (
            id TEXT PRIMARY KEY,
            mark TEXT NOT NULL
          );
          PRAGMA user_version = 3;
        ''');
      });
    }
  }

  void _transaction(void Function() body) {
    _db.execute('BEGIN');
    try {
      body();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Создаёт строку или заменяет прежнюю.
  ///
  /// Правка всегда получает `updated_at` больше прежнего. Иначе на устройстве
  /// с отстающими часами она проиграла бы версии, которую исправляет.
  void _save(String table, Map<String, Object?> row, DateTime now) {
    final columns = row.keys.toList();
    _db.execute(
      'INSERT INTO $table (${columns.join(', ')}, updated_at) '
      'VALUES (${List.filled(columns.length + 1, '?').join(', ')}) '
      'ON CONFLICT (id) DO UPDATE SET '
      '${columns.map((c) => '$c = excluded.$c').join(', ')}, '
      'updated_at = max(excluded.updated_at, updated_at + 1), '
      'deleted = 0, unsent = 1',
      [...row.values, _ms(now)],
    );
  }

  /// Меняет уже существующие строки. С [now] `null` время правки не
  /// берётся с часов, а сдвигается на 1: так правка выходит одинаковой на всех
  /// устройствах.
  void _change(
    String table,
    String set,
    String where,
    List<Object?> args, [
    DateTime? now,
  ]) => _db.execute(
    'UPDATE $table SET $set, updated_at = max(${now == null ? 0 : _ms(now)}, '
    'updated_at + 1), unsent = 1 WHERE $where',
    args,
  );

  // --- Навыки ---

  List<Skill> loadSkills() => [
    for (final row in _db.select(
      'SELECT * FROM skills WHERE deleted = 0 ORDER BY position, created_at',
    ))
      Skill(
        id: row['id'] as String,
        parentId: row['parent_id'] as String?,
        name: row['name'] as String,
        color: row['color'] as int,
        icon: row['icon'] as String,
        position: row['position'] as int,
        archived: row['archived'] == 1,
        createdAt: _time(row['created_at'] as int),
      ),
  ];

  void saveSkill(Skill s, DateTime now) => _save('skills', {
    'id': s.id,
    'parent_id': s.parentId,
    'name': s.name,
    'color': s.color,
    'icon': s.icon,
    'position': s.position,
    'archived': s.archived ? 1 : 0,
    'created_at': _ms(s.createdAt),
    'merged_into': null,
  }, now);

  /// Удаляет навыки вместе с их записями и целями.
  void deleteSkills(Iterable<String> ids, DateTime now) => _transaction(() {
    for (final id in ids) {
      _change('skills', 'deleted = 1', 'id = ?', [id], now);
      for (final table in ['entries', 'goals']) {
        _change(table, 'deleted = 1', 'skill_id = ? AND deleted = 0', [
          id,
        ], now);
      }
    }
  });

  /// Удаляет поднавык, а его время переписывает на сам навык. Туда же пойдёт
  /// время, которое другое устройство успело записать на этот поднавык.
  void dissolveSubskill(String id, String parentId, DateTime now) =>
      _transaction(() {
        _change('entries', 'skill_id = ?', 'skill_id = ? AND deleted = 0', [
          parentId,
          id,
        ], now);
        _change('skills', 'deleted = 1, merged_into = ?', 'id = ?', [
          parentId,
          id,
        ], now);
      });

  // --- Записи времени ---

  List<TimeEntry> loadEntries() => [
    for (final row in _db.select(
      'SELECT * FROM entries WHERE deleted = 0 ORDER BY start_at',
    ))
      TimeEntry(
        id: row['id'] as String,
        skillId: row['skill_id'] as String,
        start: _time(row['start_at'] as int),
        end: _time(row['end_at'] as int),
        sharedWith: _splitIds(row['shared_with'] as String),
        manual: row['manual'] == 1,
      ),
  ];

  void saveEntry(TimeEntry e, DateTime now) => _save('entries', {
    'id': e.id,
    'skill_id': e.skillId,
    'start_at': _ms(e.start),
    'end_at': _ms(e.end),
    'shared_with': e.sharedWith.join(','),
    'manual': e.manual ? 1 : 0,
  }, now);

  void deleteEntry(String id, DateTime now) =>
      _change('entries', 'deleted = 1', 'id = ?', [id], now);

  // --- Цели ---

  List<Goal> loadGoals() => [
    for (final row in _db.select(
      'SELECT * FROM goals WHERE deleted = 0 ORDER BY day',
    ))
      Goal(
        skillId: row['skill_id'] as String?,
        kind: GoalKind.values.byName(row['kind'] as String),
        day: parseDayKey(row['day'] as String),
        minutes: row['minutes'] as int,
      ),
  ];

  /// Id составной, а не случайный: цель на тот же день, поставленная на двух
  /// устройствах, должна оказаться одной строкой.
  String _goalId(String? skillId, GoalKind kind, DateTime day) =>
      '${skillId ?? '*'}|${kind.name}|${dayKey(day)}';

  void saveGoal(Goal g, DateTime now) => _save('goals', {
    'id': _goalId(g.skillId, g.kind, g.day),
    'skill_id': g.skillId,
    'kind': g.kind.name,
    'day': dayKey(g.day),
    'minutes': g.minutes,
  }, now);

  void deleteGoal(String? skillId, GoalKind kind, DateTime day, DateTime now) =>
      _change('goals', 'deleted = 1', 'id = ? AND deleted = 0', [
        _goalId(skillId, kind, day),
      ], now);

  // --- Таймер ---

  RunningTimer? loadTimer() {
    final rows = _db.select('SELECT * FROM timer');
    if (rows.isEmpty) return null;
    final row = rows.first;
    final start = row['segment_start'] as int?;
    return RunningTimer(
      skillId: row['skill_id'] as String,
      segmentStart: start == null ? null : _time(start),
      accumulated: Duration(milliseconds: row['accumulated_ms'] as int),
      lastSeen: _time(row['last_seen'] as int),
    );
  }

  static const _gapKey = 'timer_gap';

  /// Пропуск, про который человек ещё не ответил. Таймер при этом стоит на
  /// паузе с начала пропуска: иначе запись устарела.
  TimeGap? loadGap() {
    final timer = loadTimer();
    if (timer == null || !timer.isPaused) return null;
    final times = (setting(_gapKey) ?? '').split(' ').map(int.tryParse);
    if (times.toList() case [final from?, final to?]
        when from == _ms(timer.lastSeen) && to > from) {
      return TimeGap(skillId: timer.skillId, from: _time(from), to: _time(to));
    }
    return null;
  }

  /// Записывает таймер и вместе с ним вопрос о пропущенном времени [gap].
  void saveTimer(RunningTimer? t, TimeGap? gap) {
    if (gap == null) {
      _db.execute('DELETE FROM settings WHERE key = ?', [_gapKey]);
    } else {
      setSetting(_gapKey, '${_ms(gap.from)} ${_ms(gap.to)}');
    }
    if (t == null) {
      _db.execute('DELETE FROM timer');
      return;
    }
    final start = t.segmentStart;
    _db.execute(
      'INSERT OR REPLACE INTO timer '
      '(id, skill_id, segment_start, accumulated_ms, last_seen) '
      'VALUES (1, ?, ?, ?, ?)',
      [
        t.skillId,
        start == null ? null : _ms(start),
        t.accumulated.inMilliseconds,
        _ms(t.lastSeen),
      ],
    );
  }

  /// Записывает отрезок и новое состояние таймера вместе: сбой между ними
  /// потерял бы время или засчитал его дважды.
  void saveEntryAndTimer(
    TimeEntry? entry,
    RunningTimer? timer,
    TimeGap? gap,
    DateTime now,
  ) => _transaction(() {
    if (entry != null) saveEntry(entry, now);
    saveTimer(timer, gap);
  });

  // --- Настройки ---

  String? setting(String key) {
    final rows = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String;
  }

  void setSetting(String key, String value) => _db.execute(
    'INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)',
    [key, value],
  );

  void close() => _db.close();

  static List<String> _splitIds(String ids) =>
      ids.isEmpty ? const [] : ids.split(',');

  static int _ms(DateTime t) => t.millisecondsSinceEpoch;

  static DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
}

final _random = Random.secure();

/// UUID v4.
String newId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
