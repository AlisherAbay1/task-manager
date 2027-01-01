part of 'database.dart';

/// Файл обмена в определённом состоянии. [mark] меняется вместе с содержимым.
typedef SyncMark = ({String id, String mark});

/// Снимок сделан более новой версией программы.
class NewerSnapshotException implements Exception {
  const NewerSnapshotException();
}

/// Общие данные этого устройства целиком, вместе с отметками об удалении.
class SyncSnapshot {
  const SyncSnapshot._(this.data, this._unsent);

  final Map<String, Object?> data;

  /// Какие строки и в каком состоянии уходят впервые.
  final List<({String table, String id, int updatedAt})> _unsent;
}

/// Столбцы общих таблиц: `i` число, `s` строка, `?` может отсутствовать.
const _syncTables = {
  'skills': {
    'id': 's',
    'parent_id': 's?',
    'name': 's',
    'color': 'i',
    'icon': 's',
    'position': 'i',
    'archived': 'i',
    'created_at': 'i',
    'merged_into': 's?',
    'updated_at': 'i',
    'deleted': 'i',
  },
  'entries': {
    'id': 's',
    'skill_id': 's',
    'start_at': 'i',
    'end_at': 'i',
    'shared_with': 's',
    'manual': 'i',
    'updated_at': 'i',
    'deleted': 'i',
  },
  'goals': {
    'id': 's',
    'skill_id': 's?',
    'kind': 's',
    'day': 's',
    'minutes': 'i',
    'updated_at': 'i',
    'deleted': 'i',
  },
};

typedef _Row = Map<String, Object?>;

/// Обмен данными между устройствами.
///
/// Правила сведения не зависят от порядка обмена, поэтому все устройства
/// приходят к одному и тому же.
extension DatabaseSync on AppDatabase {
  static const _format = 1;

  int get unsentCount =>
      _db.select(
            'SELECT ${_syncTables.keys.map((t) => '(SELECT count(*) FROM $t '
                'WHERE unsent = 1)').join(' + ')}',
          ).first.values.first
          as int;

  SyncSnapshot takeSnapshot() => SyncSnapshot._(
    {
      'format': _format,
      for (final MapEntry(key: table, value: columns) in _syncTables.entries)
        table: [
          for (final row in _db.select(
            'SELECT ${columns.keys.join(', ')} FROM $table ORDER BY id',
          ))
            {for (final c in columns.keys) c: row[c]},
        ],
    },
    [
      for (final table in _syncTables.keys)
        for (final row in _db.select(
          'SELECT id, updated_at FROM $table WHERE unsent = 1',
        ))
          (
            table: table,
            id: row['id'] as String,
            updatedAt: row['updated_at'] as int,
          ),
    ],
  );

  /// Снимок дошёл. Строки, которые успели измениться за время отправки,
  /// остаются неотправленными.
  void markSent(SyncSnapshot snapshot, {required SyncMark file}) =>
      _transaction(() {
        for (final row in snapshot._unsent) {
          _db.execute(
            'UPDATE ${row.table} SET unsent = 0 WHERE id = ? AND updated_at = ?',
            [row.id, row.updatedAt],
          );
        }
        _remember(file);
      });

  bool hasSeen(SyncMark file) => _db.select(
    'SELECT 1 FROM sync_files WHERE id = ? AND mark = ?',
    [file.id, file.mark],
  ).isNotEmpty;

  void _remember(SyncMark file) => _db.execute(
    'INSERT OR REPLACE INTO sync_files (id, mark) VALUES (?, ?)',
    [file.id, file.mark],
  );

  /// Есть ли в снимке навыки новее здешних.
  bool bringsSkills(Map<String, Object?> data) =>
      _newerRows('skills', _parse(data)['skills']!).isNotEmpty;

  /// Сводит базу со снимком другого устройства. Всё происходит в одной
  /// транзакции: прерванное сведение не оставит следов и повторится.
  /// Возвращает `false`, если нового не нашлось.
  bool merge(Map<String, Object?> data, {required SyncMark file}) {
    final tables = _parse(data);
    var changed = false;
    _transaction(() {
      final known = {
        for (final row in _db.select('SELECT id FROM skills')) row['id'],
      };
      tables.forEach((table, rows) {
        final columns = _syncTables[table]!.keys;
        for (final row in _newerRows(table, rows)) {
          changed = true;
          _db.execute(
            'INSERT OR REPLACE INTO $table (${columns.join(', ')}, unsent) '
            'VALUES (${List.filled(columns.length, '?').join(', ')}, 0)',
            [for (final c in columns) row[c]],
          );
        }
      });
      if (changed) {
        _followMerged();
        _reviveUsed();
        _dropOrphans();
        _joinNamesakes({
          for (final row in tables['skills']!)
            if (!known.contains(row['id'])) row['id']! as String,
        });
      }
      _remember(file);
    });
    return changed;
  }

  static Map<String, List<_Row>> _parse(Map<String, Object?> data) {
    final format = data['format'];
    if (format is! int) throw const FormatException('Нет версии снимка');
    if (format > _format) throw const NewerSnapshotException();
    return {
      for (final MapEntry(key: table, value: columns) in _syncTables.entries)
        table: [
          if (data[table] case final List<Object?> rows)
            for (final row in rows) _parseRow(table, columns, row)
          else
            throw FormatException('В снимке нет таблицы $table'),
        ],
    };
  }

  static _Row _parseRow(
    String table,
    Map<String, String> columns,
    Object? row,
  ) {
    if (row is! Map<String, Object?>) {
      throw FormatException('Строка $table не читается');
    }
    columns.forEach((column, type) {
      final value = row[column];
      final ok = switch (type) {
        'i' => value is int,
        's' => value is String,
        _ => value is String?,
      };
      if (!ok) throw FormatException('$table.$column: $value');
    });
    if (table == 'entries' &&
        (row['end_at']! as int) <= (row['start_at']! as int)) {
      throw const FormatException('Запись кончается раньше, чем началась');
    }
    return row;
  }

  /// Строки, которые новее здешних. При одинаковом времени правки выбор
  /// произвольный, но на всех устройствах один и тот же.
  List<_Row> _newerRows(String table, List<_Row> rows) {
    final columns = _syncTables[table]!.keys;
    final own = {
      for (final row in _db.select(
        'SELECT ${columns.join(', ')} FROM $table',
      ))
        row['id']: row,
    };
    String content(_Row row) => jsonEncode([for (final c in columns) row[c]]);
    return [
      for (final row in rows)
        if (own[row['id']] case final mine?)
          if (row['updated_at']! as int case final theirs
              when theirs > (mine['updated_at'] as int) ||
                  theirs == mine['updated_at'] &&
                      content(row).compareTo(content(mine)) > 0)
            row
          else
            ...const <_Row>[]
        else
          row,
    ];
  }

  Map<String, _Row> _skillRows() => {
    for (final row in _db.select('SELECT * FROM skills'))
      row['id'] as String: row,
  };

  /// Навык, в который влит удалённый [skill], через сколько бы шагов это ни
  /// произошло.
  static String? _mergeTarget(_Row skill, Map<String, _Row> skills) {
    final seen = {skill['id']};
    _Row? current = skill;
    while (current != null &&
        current['deleted'] == 1 &&
        current['merged_into'] != null) {
      final next = current['merged_into']! as String;
      if (!seen.add(next)) return null;
      current = skills[next];
    }
    return current?['id'] as String?;
  }

  /// Навык, в который влили удалённый [id]. `null`, если его просто удалили.
  String? mergedInto(String id) {
    final skills = _skillRows();
    final skill = skills[id];
    return skill == null ? null : _mergeTarget(skill, skills);
  }

  /// Переписывает на новый навык то, что другое устройство успело отнести к
  /// влитому в него.
  void _followMerged() {
    final skills = _skillRows();
    for (final skill in skills.values) {
      if (skill['deleted'] == 0 || skill['merged_into'] == null) continue;
      final from = skill['id']! as String;
      final to = _mergeTarget(skill, skills);
      if (to == null) continue;
      _change('entries', 'skill_id = ?', 'skill_id = ? AND deleted = 0', [
        to,
        from,
      ]);
      _change('skills', 'parent_id = ?', 'parent_id = ?', [to, from]);
      if (skills[to]!['parent_id'] != null) {
        _change(
          'entries',
          'shared_with = replace(shared_with, ?, ?)',
          'instr(shared_with, ?) > 0 AND deleted = 0',
          [from, to, from],
        );
      }
      _db.execute('UPDATE timer SET skill_id = ? WHERE skill_id = ?', [
        to,
        from,
      ]);
    }
  }

  /// Возвращает удалённые навыки, которыми занимались на устройстве, ещё не
  /// знавшем об удалении. Прежнее время остаётся удалённым, а новое не
  /// пропадает.
  void _reviveUsed() {
    final skills = _skillRows();
    final used = {
      for (final row in _db.select(
        'SELECT skill_id FROM entries WHERE deleted = 0 '
        'UNION SELECT skill_id FROM timer',
      ))
        row['skill_id'] as String,
    };
    final needed = {
      for (final id in used) ...[id, skills[id]?['parent_id'] as String?],
    };
    for (final id in needed) {
      if (skills[id]?['deleted'] != 1) continue;
      _change('skills', 'deleted = 0, merged_into = NULL', 'id = ?', [id]);
    }
  }

  /// Поднавык без времени, созданный в навыке, который уже удалили.
  void _dropOrphans() => _change(
    'skills',
    'deleted = 1',
    'deleted = 0 AND '
        'parent_id IN (SELECT id FROM skills WHERE deleted = 1)',
    const [],
  );

  /// Один и тот же навык могли завести на двух устройствах, пока они не
  /// видели друг друга. Одинаковые названия сливаются в навык, созданный
  /// раньше. [fresh] это навыки, о которых здесь узнали только что: тёзок,
  /// заведённых на одном устройстве, не трогаем.
  void _joinNamesakes(Set<String> fresh) {
    String key(_Row s) => (s['name']! as String).trim().toLowerCase();

    (_Row, _Row)? findPair() {
      final live = _db.select(
        'SELECT * FROM skills WHERE deleted = 0 AND archived = 0 '
        'ORDER BY created_at, id',
      );
      for (var i = 0; i < live.length; i++) {
        for (var j = i + 1; j < live.length; j++) {
          final (a, b) = (live[i], live[j]);
          if (a['parent_id'] == b['parent_id'] &&
              key(a) == key(b) &&
              fresh.contains(a['id']) != fresh.contains(b['id'])) {
            return (a, b);
          }
        }
      }
      return null;
    }

    for (var pair = findPair(); pair != null; pair = findPair()) {
      final (kept, merged) = pair;
      final (to, from) = (kept['id']! as String, merged['id']! as String);
      for (final goal in _db.select(
        'SELECT * FROM goals WHERE skill_id = ? AND deleted = 0',
        [from],
      )) {
        final id = _goalId(
          to,
          GoalKind.values.byName(goal['kind'] as String),
          parseDayKey(goal['day'] as String),
        );
        final taken = _db.select(
          'SELECT 1 FROM goals WHERE id = ? AND deleted = 0',
          [id],
        ).isNotEmpty;
        if (taken) continue;
        _save('goals', {
          'id': id,
          'skill_id': to,
          'kind': goal['kind'],
          'day': goal['day'],
          'minutes': goal['minutes'],
        }, AppDatabase._time((goal['updated_at'] as int) + 1));
      }
      _change('goals', 'deleted = 1', 'skill_id = ? AND deleted = 0', [from]);
      _change('skills', 'deleted = 1, merged_into = ?', 'id = ?', [to, from]);
      _followMerged();
      fresh.removeAll([to, from]);
    }
  }
}
