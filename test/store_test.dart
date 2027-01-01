import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skill_timer/data/database.dart';
import 'package:skill_timer/data/models.dart';
import 'package:skill_timer/data/store.dart';
import 'package:skill_timer/logic/stats.dart';
import 'package:skill_timer/logic/streak.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

void main() {
  late DateTime now;
  late AppStore store;
  late Skill english;
  late Skill guitar;

  void wait(Duration d, {Duration step = const Duration(seconds: 30)}) {
    final end = now.add(d);
    while (now.isBefore(end)) {
      now = now.add(step);
      store.tick();
    }
  }

  AppStore open(AppDatabase db) => AppStore(db, now: () => now);

  setUp(() {
    now = DateTime(2026, 12, 30, 12);
    store = open(AppDatabase.inMemory());
    english = store.addSkill(name: 'Английский', color: 0, icon: 'language');
    guitar = store.addSkill(name: 'Гитара', color: 1, icon: 'music');
  });

  tearDown(() => store.dispose());

  group('таймер', () {
    test('пауза не засчитывается', () {
      store.startTimer(english.id);
      wait(const Duration(minutes: 20));
      store.pauseTimer();
      wait(const Duration(minutes: 40));
      store.resumeTimer();
      wait(const Duration(minutes: 10));
      expect(store.timer!.elapsed(now), const Duration(minutes: 30));
      expect(store.todayFor(english.id), const Duration(minutes: 30));
      store.stopTimer();
      expect(store.timer, isNull);
      expect(store.todayFor(english.id), const Duration(minutes: 30));
      expect(store.entriesOf(english.id), hasLength(2));
    });

    test('запуск другого навыка сохраняет текущий', () {
      store.startTimer(english.id);
      wait(const Duration(minutes: 15));
      store.startTimer(guitar.id);
      wait(const Duration(minutes: 5));
      expect(store.timer!.skillId, guitar.id);
      expect(store.todayFor(english.id), const Duration(minutes: 15));
      expect(store.todayFor(guitar.id), const Duration(minutes: 5));
      expect(store.todayTotal, const Duration(minutes: 20));
    });

    test('случайное нажатие не создаёт запись', () {
      store.startTimer(english.id);
      now = now.add(const Duration(milliseconds: 400));
      store.stopTimer();
      expect(store.entriesOf(english.id), isEmpty);
    });

    test('занятие через полночь делится между днями', () {
      now = DateTime(2026, 12, 30, 23, 30);
      store.startTimer(english.id);
      wait(const Duration(hours: 1));
      expect(store.today, DateTime(2026, 12, 31));
      expect(store.todayFor(english.id), const Duration(minutes: 30));
      store.stopTimer();
      expect(store.todayFor(english.id), const Duration(minutes: 30));
      expect(store.allTimeFor(null), const Duration(hours: 1));
    });
  });

  group('пропущенное время', () {
    setUp(() {
      store.startTimer(english.id);
      wait(const Duration(minutes: 10));
      now = now.add(const Duration(hours: 8)); // компьютер спал
      store.tick();
    });

    test('таймер встаёт на паузу и спрашивает', () {
      expect(store.gap!.duration, const Duration(hours: 8));
      expect(store.timer!.isPaused, isTrue);
      expect(store.todayFor(english.id), const Duration(minutes: 10));
    });

    test('засчитать', () {
      store.acceptGap();
      expect(store.gap, isNull);
      expect(store.timer!.isPaused, isFalse);
      expect(
        store.timer!.elapsed(now),
        const Duration(hours: 8, minutes: 10),
      );
      store.stopTimer();
      expect(store.allTimeFor(null), const Duration(hours: 8, minutes: 10));
    });

    test('засчитывается ровно то, о чём спросили', () {
      now = now.add(const Duration(hours: 9)); // вопрос ждал ответа
      store.acceptGap();
      wait(const Duration(minutes: 5));
      expect(
        store.timer!.elapsed(now),
        const Duration(hours: 8, minutes: 15),
      );
      store.stopTimer();
      expect(store.allTimeFor(null), const Duration(hours: 8, minutes: 15));
    });

    test('продолжить без него', () {
      store.resumeTimer();
      wait(const Duration(minutes: 5));
      expect(store.gap, isNull);
      expect(store.timer!.elapsed(now), const Duration(minutes: 15));
    });

    test('завершить без него', () {
      store.stopTimer();
      expect(store.gap, isNull);
      expect(store.allTimeFor(null), const Duration(minutes: 10));
    });
  });

  group('цели', () {
    test('разовая действует один день, ежедневная дальше', () {
      store.setGoal(english.id, 60, GoalKind.daily);
      store.setGoal(english.id, 90, GoalKind.day);
      final today = store.today;
      expect(store.goalFor(english.id, today).inMinutes, 90);
      expect(
        store.goalFor(english.id, DateTime(2026, 12, 31)).inMinutes,
        60,
      );
      expect(
        store.goalFor(english.id, DateTime(2026, 12, 29)).inMinutes,
        0,
      );
    });

    test('новая ежедневная заменяет разовую', () {
      store.setGoal(english.id, 90, GoalKind.day);
      store.setGoal(english.id, 45, GoalKind.daily);
      expect(store.goalFor(english.id, store.today).inMinutes, 45);
    });

    test('новая цель не меняет прошлые дни', () {
      store.setGoal(english.id, 60, GoalKind.daily);
      now = DateTime(2027, 1, 5, 12);
      store.tick();
      store.setGoal(english.id, 30, GoalKind.daily);
      expect(store.goalFor(english.id, DateTime(2027, 1, 4)).inMinutes, 60);
      expect(store.goalFor(english.id, DateTime(2027, 1, 6)).inMinutes, 30);
    });

    test('общая цель важнее суммы по навыкам', () {
      store.setGoal(english.id, 60, GoalKind.daily);
      store.setGoal(guitar.id, 30, GoalKind.daily);
      expect(store.totalGoalFor(store.today).inMinutes, 90);
      store.setGoal(null, 120, GoalKind.day);
      expect(store.totalGoalFor(store.today).inMinutes, 120);
      store.setGoal(null, 0, GoalKind.day);
      expect(store.totalGoalFor(store.today).inMinutes, 90);
    });
  });

  group('навыки и записи', () {
    test('архив сохраняет время и снимает цель', () {
      store.setGoal(english.id, 60, GoalKind.daily);
      store.addManualTime(english.id, store.today, const Duration(hours: 1));
      store.archiveSkill(english);
      expect(store.skills.map((s) => s.id), [guitar.id]);
      expect(store.allTimeFor(null), const Duration(hours: 1));
      expect(store.totalGoalFor(store.today), Duration.zero);
      store.restoreSkill(store.archivedSkills.single);
      expect(store.skills, hasLength(2));
    });

    test('удаление убирает навык, время и таймер', () {
      store.addManualTime(english.id, store.today, const Duration(hours: 1));
      store.startTimer(english.id);
      store.deleteSkill(english);
      expect(store.timer, isNull);
      expect(store.allTimeFor(null), Duration.zero);
      expect(store.liveDayTotals()[store.today]?[english.id], isNull);
    });

    test('ручная запись попадает в свой день целиком', () {
      final day = DateTime(2026, 12, 25);
      store.addManualTime(english.id, day, const Duration(hours: 12));
      expect(store.liveDayTotals(), {
        day: {english.id: const Duration(hours: 12)},
      });
    });

    test('удалённую запись можно вернуть', () {
      store.addManualTime(english.id, store.today, const Duration(hours: 1));
      final entry = store.entriesOf(english.id).single;
      store.deleteEntry(entry);
      expect(store.todayTotal, Duration.zero);
      store.restoreEntry(entry);
      expect(store.todayTotal, const Duration(hours: 1));
    });
  });

  group('поднавыки', () {
    late Skill music;
    late Skill rhythm;
    late Skill pitch;

    const hour = Duration(hours: 1);
    int xp(Skill s) => store.progressOf(s.id).xp;
    Skill sub(String name) => store.addSkill(
      name: name,
      color: 2,
      icon: 'music',
      parentId: music.id,
    );

    setUp(() {
      music = store.addSkill(name: 'Музыка', color: 0, icon: 'music');
      rhythm = sub('Ритм');
      pitch = sub('Интонирование');
    });

    test('занятие поднавыком даёт полный опыт и навыку', () {
      store.startTimer(rhythm.id);
      wait(const Duration(minutes: 20));
      expect((xp(rhythm), xp(music), xp(pitch)), (20, 20, 0));
      store.stopTimer();
      expect((xp(rhythm), xp(music), xp(pitch)), (20, 20, 0));
    });

    test('занятие навыком делится между поднавыками', () {
      store.startTimer(music.id);
      wait(const Duration(minutes: 30));
      expect((xp(music), xp(rhythm), xp(pitch)), (30, 10, 10));
      store.stopTimer();
      expect((xp(music), xp(rhythm), xp(pitch)), (30, 10, 10));
    });

    test('новый поднавык не отнимает опыт у прежних', () {
      store.startTimer(music.id);
      wait(const Duration(minutes: 30));
      final artistry = sub('Артистизм'); // прямо во время занятия
      expect((xp(rhythm), xp(pitch), xp(artistry)), (10, 10, 0));
      wait(const Duration(minutes: 40));
      store.stopTimer();
      expect((xp(rhythm), xp(pitch), xp(artistry)), (20, 20, 10));
      expect(xp(music), 70);
    });

    test('архивный поднавык доли не получает, но опыт хранит', () {
      store.addManualTime(rhythm.id, store.today, hour);
      store.archiveSkill(rhythm);
      store.addManualTime(music.id, store.today, hour);
      expect((xp(rhythm), xp(pitch), xp(music)), (60, 30, 120));
      expect(store.archivedSkills.single.id, rhythm.id);
    });

    test('в статистике время считается один раз и без долей', () {
      store.addManualTime(rhythm.id, store.today, hour);
      store.addManualTime(music.id, store.today, hour * 2);
      final day = store.today;
      expect(store.statsTotals(null), {
        day: {music.id: hour * 3},
      });
      expect(store.statsTotals(music.id), {
        day: {rhythm.id: hour, music.id: hour * 2},
      });
      expect(store.statsTotals(rhythm.id), {
        day: {rhythm.id: hour},
      });
      expect(store.todayFor(music.id), hour * 3);
      expect(store.todayTotal, hour * 3);
      expect(store.allTimeFor(null), hour * 3);
    });

    test('удалённый поднавык оставляет время навыку', () {
      store.addManualTime(rhythm.id, store.today, hour);
      store.addManualTime(music.id, store.today, hour);
      final before = (xp(music), xp(pitch));
      store.deleteSkill(rhythm);
      expect((xp(music), xp(pitch)), before);
      expect(store.allTimeFor(music.id), hour * 2);
      expect(store.subskillsOf(music.id).single.id, pitch.id);
    });

    test('удалённый навык забирает поднавыки с собой', () {
      store.addManualTime(rhythm.id, store.today, hour);
      store.startTimer(pitch.id);
      store.deleteSkill(music);
      expect(store.timer, isNull);
      expect(store.allTimeFor(null), Duration.zero);
      expect(store.allSkills.map((s) => s.name), ['Английский', 'Гитара']);
    });

    test('архивный навык прячет поднавыки и останавливает их таймер', () {
      store.startTimer(rhythm.id);
      wait(const Duration(minutes: 5));
      store.archiveSkill(music);
      expect(store.timer, isNull);
      expect(store.archivedSkills.map((s) => s.id), [music.id]);
      expect(store.skills, hasLength(2));
    });
  });

  group('уровни и серия', () {
    test('о новом уровне сообщается один раз', () {
      final announced = <String>[];
      store.levelUps.addListener(() {
        final ups = store.levelUps.value;
        if (ups.isEmpty) return;
        announced.addAll(
          ups.map((up) => '${up.skill.name} ${up.progress.level}'),
        );
        store.levelUps.value = const [];
      });
      store.startTimer(english.id);
      wait(const Duration(minutes: 95));
      store.stopTimer();
      expect(announced, ['Английский 2', 'Английский 3']);

      final entry = store.entriesOf(english.id).single;
      store.deleteEntry(entry);
      expect(store.progressOf(english.id).level, 1);
      store.restoreEntry(entry);
      expect(store.progressOf(english.id).level, 3);
      expect(announced, hasLength(2));
    });

    test('опыт за неделю не включает старое', () {
      const hour = Duration(hours: 1);
      store.addManualTime(english.id, DateTime(2026, 12, 23), hour);
      store.addManualTime(english.id, DateTime(2026, 12, 24), hour);
      store.addManualTime(english.id, DateTime(2026, 12, 30), hour);
      expect(store.weekXpOf(english.id), 120);
      expect(store.progressOf(english.id).xp, 180);
    });

    test('серия складывается из занятий любыми навыками', () {
      const hour = Duration(hours: 1);
      store.addManualTime(english.id, DateTime(2026, 12, 27), hour);
      store.addManualTime(guitar.id, DateTime(2026, 12, 29), hour);
      expect(store.streak.current, 2);
      expect(store.streak.state, StreakState.waiting);
      store.startTimer(english.id);
      wait(const Duration(minutes: 1));
      expect(store.streak.current, 3);
      expect(store.streak.state, StreakState.doneToday);
    });
  });

  group('часы перевели назад', () {
    test('уже прошедшее время остаётся', () {
      store.startTimer(english.id);
      wait(const Duration(hours: 1));
      now = now.subtract(const Duration(hours: 3));
      wait(const Duration(minutes: 10));
      expect(store.timer!.elapsed(now), const Duration(minutes: 69, seconds: 30));
      store.stopTimer();
      expect(
        store.allTimeFor(english.id),
        const Duration(minutes: 69, seconds: 30),
      );
    });

    test('и когда таймер останавливают сразу после этого', () {
      for (final finish in [store.stopTimer, store.pauseTimer]) {
        store.startTimer(english.id);
        wait(const Duration(hours: 1));
        now = now.subtract(const Duration(hours: 3));
        finish();
      }
      expect(store.timer!.accumulated, const Duration(hours: 1));
      expect(store.allTimeFor(english.id), const Duration(hours: 2));
    });
  });

  group('перезапуск', () {
    late Directory dir;
    String path() => '${dir.path}${Platform.pathSeparator}skills.db';

    setUp(() {
      dir = Directory.systemTemp.createTempSync('skill_timer_test');
      store.dispose();
      store = open(AppDatabase.open(path()));
      english = store.addSkill(name: 'Английский', color: 0, icon: 'language');
    });

    void restart(Duration pause) {
      store.dispose();
      now = now.add(pause);
      store = open(AppDatabase.open(path()))..tick();
    }

    tearDown(() {
      store.dispose();
      dir.deleteSync(recursive: true);
      store = open(AppDatabase.inMemory());
    });

    test('всё остаётся на месте', () {
      store.setGoal(english.id, 60, GoalKind.daily);
      store.setGoal(null, 100, GoalKind.day);
      store.setSetting('theme', 'dark');
      store.startTimer(english.id);
      wait(const Duration(minutes: 25));
      store.stopTimer();
      restart(const Duration(hours: 1));
      expect(store.skills.single.name, 'Английский');
      expect(store.todayFor(english.id), const Duration(minutes: 25));
      expect(store.goalFor(english.id, store.today).inMinutes, 60);
      expect(store.totalGoalFor(store.today).inMinutes, 100);
      expect(store.setting('theme'), 'dark');
    });

    test('короткий перерыв: таймер просто идёт дальше', () {
      store.startTimer(english.id);
      wait(const Duration(minutes: 10));
      restart(const Duration(minutes: 1));
      expect(store.gap, isNull);
      expect(store.timer!.elapsed(now), const Duration(minutes: 11));
    });

    test('долгий перерыв: время до закрытия уже сохранено', () {
      store.startTimer(english.id);
      wait(const Duration(minutes: 10));
      restart(const Duration(hours: 3));
      expect(store.gap!.duration, const Duration(hours: 3));
      expect(store.todayFor(english.id), const Duration(minutes: 10));
      store.acceptGap();
      expect(
        store.timer!.elapsed(now),
        const Duration(hours: 3, minutes: 10),
      );
    });

    test('вопрос о пропущенном времени ждёт ответа', () {
      store.startTimer(english.id);
      wait(const Duration(minutes: 10));
      restart(const Duration(hours: 3));
      restart(const Duration(hours: 12));
      expect(store.gap!.duration, const Duration(hours: 3));
      expect(store.timer!.isPaused, isTrue);
      store.acceptGap();
      restart(Duration.zero);
      expect(store.gap, isNull);
      expect(store.timer!.isPaused, isFalse);
      expect(
        store.allTimeFor(null),
        const Duration(hours: 3, minutes: 10),
      );
    });

    test('ответ на вопрос второй раз не спрашивают', () {
      for (final answer in [
        () => store.resumeTimer(),
        () => store.stopTimer(),
        () => store.startTimer(
          store.addSkill(name: 'Гитара', color: 1, icon: 'music').id,
        ),
        () => store.deleteSkill(english),
      ]) {
        store.startTimer(english.id);
        wait(const Duration(minutes: 10));
        restart(const Duration(hours: 3));
        expect(store.gap, isNotNull);
        answer();
        store.pauseTimer();
        restart(Duration.zero);
        expect(store.gap, isNull);
      }
    });

    test('поднавыки и опыт переживают перезапуск', () {
      final grammar = store.addSkill(
        name: 'Грамматика',
        color: 1,
        icon: 'book',
        parentId: english.id,
      );
      store.addManualTime(english.id, store.today, const Duration(hours: 2));
      store.levelUps.value = const []; // уровни показали
      restart(Duration.zero);
      expect(store.subskillsOf(english.id).single.name, 'Грамматика');
      expect(store.progressOf(english.id).xp, 120);
      expect(store.progressOf(grammar.id).xp, 60);
      expect(store.levelUps.value, isEmpty);
    });

    test('база прошлой версии открывается без потерь', () {
      store.dispose();
      File(path()).deleteSync();
      final start = DateTime(2026, 12, 30, 9);
      final old = sqlite3.open(path())
        ..execute('''
          CREATE TABLE skills (id TEXT PRIMARY KEY, name TEXT NOT NULL,
            color INTEGER NOT NULL, icon TEXT NOT NULL,
            position INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE entries (id TEXT PRIMARY KEY, skill_id TEXT NOT NULL,
            start_at INTEGER NOT NULL, end_at INTEGER NOT NULL,
            manual INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL DEFAULT 0, CHECK (end_at > start_at));
          CREATE TABLE goals (id TEXT PRIMARY KEY, skill_id TEXT,
            kind TEXT NOT NULL, day TEXT NOT NULL, minutes INTEGER NOT NULL,
            updated_at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0);
          CREATE TABLE timer (id INTEGER PRIMARY KEY CHECK (id = 1),
            skill_id TEXT NOT NULL, segment_start INTEGER,
            accumulated_ms INTEGER NOT NULL, last_seen INTEGER NOT NULL);
          CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
          INSERT INTO skills VALUES ('s', 'Музыка', 3, 'music', 0, 0, 1, 1, 0);
          INSERT INTO goals VALUES
            ('s|daily|2026-12-30', 's', 'daily', '2026-12-30', 45, 1, 0);
          PRAGMA user_version = 1;
        ''')
        ..execute('INSERT INTO entries VALUES (?, ?, ?, ?, 0, 1, 0)', [
          'e',
          's',
          start.millisecondsSinceEpoch,
          start.add(const Duration(minutes: 95)).millisecondsSinceEpoch,
        ]);
      old.close();

      store = open(AppDatabase.open(path()));
      expect(store.skills.single.name, 'Музыка');
      expect(store.goalFor('s', store.today).inMinutes, 45);
      expect(sumOf([store.todayFor('s')]).inMinutes, 95);
      expect(store.progressOf('s').level, 3);
      expect(store.unsentCount, 3, reason: 'навык, запись и цель');
    });

    test('удалённое не возвращается', () {
      store.addManualTime(english.id, store.today, const Duration(hours: 1));
      store.deleteSkill(english);
      restart(Duration.zero);
      expect(store.allSkills, isEmpty);
      expect(store.allTimeFor(null), Duration.zero);
    });
  });
}
