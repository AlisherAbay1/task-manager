import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:skill_timer/data/database.dart';
import 'package:skill_timer/data/models.dart';
import 'package:skill_timer/sync/secrets.dart';
import 'package:skill_timer/sync/sync_error.dart';
import 'package:skill_timer/sync/sync_service.dart';

import 'fake_google.dart';

const minute = Duration(minutes: 1);

void main() {
  late FakeGoogle google;
  late DateTime now;
  late Device pc;
  late Device phone;
  final devices = <Device>[];

  Device device({
    Duration clockError = Duration.zero,
    AppDatabase? database,
    Map<String, String> secrets = signedIn,
    Future<Directory?> Function()? keyFolder,
    Future<void> Function(Uri)? openBrowser,
  }) {
    final d = Device(
      google,
      clock: () => now.add(clockError),
      database: database,
      secrets: secrets,
      keyFolder: keyFolder,
      openBrowser: openBrowser,
    );
    devices.add(d);
    return d;
  }

  void close(Device d) {
    devices.remove(d);
    d.dispose();
  }

  /// Удаляется после того, как устройства закроют свои базы.
  Directory tempDir() {
    final dir = Directory.systemTemp.createTempSync('skill_timer_test');
    addTearDown(() {
      for (final d in [...devices]) {
        close(d);
      }
      dir.deleteSync(recursive: true);
    });
    return dir;
  }

  Skill add(Device d, String name, {Skill? parent}) => d.store.addSkill(
    name: name,
    color: 0,
    icon: 'music',
    parentId: parent?.id,
  );

  void practise(Device d, Skill skill, int minutes) {
    d.store.startTimer(skill.id);
    for (var i = 0; i < minutes; i++) {
      now = now.add(minute);
      d.store.tick();
    }
    d.store.stopTimer();
  }

  int minutesOf(Device d, String name) => d.store.skills
      .where((s) => s.name == name)
      .map((s) => d.store.allTimeFor(s.id).inMinutes)
      .single;

  /// Обмен по кругу, пока все не узнают обо всём.
  Future<void> syncAll([List<Device>? all]) async {
    for (var round = 0; round < 3; round++) {
      for (final d in all ?? devices) {
        await d.sync.syncNow();
      }
    }
  }

  void expectSame() {
    for (final d in devices.skip(1)) {
      expect(d.content, devices.first.content);
    }
  }

  setUp(() {
    google = FakeGoogle();
    now = DateTime(2026, 12, 30, 12);
    pc = device();
    phone = device();
  });

  tearDown(() {
    for (final d in [...devices]) {
      close(d);
    }
  });

  group('без сети', () {
    test('занятия на обоих устройствах складываются', () async {
      final music = add(pc, 'Музыка');
      practise(pc, music, 10);
      await syncAll();
      expect(minutesOf(phone, 'Музыка'), 10);

      google.online = false;
      practise(pc, music, 20);
      practise(phone, music, 30);
      await syncAll();
      expect(pc.sync.state, SyncState.offline);
      expect((minutesOf(pc, 'Музыка'), minutesOf(phone, 'Музыка')), (30, 40));
      expect((pc.sync.unsentCount, phone.sync.unsentCount), (1, 1));

      google.online = true;
      await syncAll();
      expect(minutesOf(pc, 'Музыка'), 60);
      expect(minutesOf(phone, 'Музыка'), 60);
      expect(pc.store.progressOf(music.id).xp, 60);
      expect((pc.sync.unsentCount, phone.sync.unsentCount), (0, 0));
      expect(pc.sync.state, SyncState.done);
      expectSame();
    });

    test('неотправленное переживает перезапуск', () async {
      final dir = tempDir();
      final path = '${dir.path}/skills.db';

      var laptop = device(database: AppDatabase.open(path));
      final music = add(laptop, 'Музыка');
      await laptop.sync.syncNow();
      google.online = false;
      practise(laptop, music, 25);
      await laptop.sync.syncNow();
      close(laptop);

      laptop = device(database: AppDatabase.open(path));
      expect(laptop.sync.unsentCount, 1);
      google.online = true;
      await syncAll([laptop, phone]);
      expect(minutesOf(phone, 'Музыка'), 25);
      expect(google.files, hasLength(2), reason: 'по файлу на устройство');
    });

    test('связь оборвалась после отправки: ничего не задвоится', () async {
      final music = add(pc, 'Музыка');
      practise(pc, music, 10);
      google.loseNextReply = true;
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.offline);
      expect(pc.sync.unsentCount, 2);

      await syncAll();
      expect(minutesOf(phone, 'Музыка'), 10);
      expect(minutesOf(pc, 'Музыка'), 10);
      expect(google.files, hasLength(2));
    });

    test('правка во время отправки уйдёт следующим обменом', () async {
      final music = add(pc, 'Музыка');
      google.duringUpload = () =>
          pc.store.updateSkill(music.copyWith(name: 'Гитара'));
      await pc.sync.syncNow();
      expect(pc.sync.unsentCount, 1);
      await syncAll();
      expect(phone.store.skills.single.name, 'Гитара');
      expect(pc.sync.unsentCount, 0);
    });

    test('когда нового нет, ничего не отправляется', () async {
      add(pc, 'Музыка');
      await syncAll();
      final sent = google.uploads.length;
      await syncAll();
      expect(google.uploads, hasLength(sent));
    });
  });

  group('спорные случаи', () {
    test('остаётся более поздняя правка', () async {
      final music = add(pc, 'Музыка');
      await syncAll();
      now = now.add(minute);
      phone.store.updateSkill(
        phone.store.skillById(music.id)!.copyWith(name: 'Фортепиано'),
      );
      now = now.add(minute);
      pc.store.updateSkill(music.copyWith(name: 'Гитара'));
      await syncAll();
      expect(phone.store.skills.single.name, 'Гитара');
      expectSame();
    });

    test('отстающие часы не мешают исправить чужое', () async {
      final slow = device(clockError: const Duration(hours: -5));
      final music = add(pc, 'Музыка');
      practise(pc, music, 10);
      await syncAll();
      slow.store.updateSkill(
        slow.store.skillById(music.id)!.copyWith(name: 'Гитара'),
      );
      slow.store.deleteEntry(slow.store.entriesOf(music.id).single);
      await syncAll();
      expect(pc.store.skills.single.name, 'Гитара');
      expect(pc.store.entriesOf(music.id), isEmpty);
    });

    test('удалённое на одном устройстве исчезает и на другом', () async {
      final music = add(pc, 'Музыка');
      practise(pc, music, 10);
      await syncAll();
      pc.store.deleteSkill(music);
      await syncAll();
      expect(phone.store.allSkills, isEmpty);
      expect(phone.store.allTimeFor(null), Duration.zero);
      expectSame();
    });

    test('занятие удалённым навыком не пропадает', () async {
      final music = add(pc, 'Музыка');
      final rhythm = add(pc, 'Ритм', parent: music);
      practise(pc, rhythm, 100);
      await syncAll();
      google.online = false;
      pc.store.deleteSkill(music);
      practise(phone, phone.store.skillById(rhythm.id)!, 15);
      google.online = true;
      await syncAll();
      expect(minutesOf(pc, 'Музыка'), 15);
      expect(pc.store.subskillsOf(music.id).single.name, 'Ритм');
      expectSame();
    });

    test('время удалённого поднавыка уходит навыку', () async {
      final music = add(pc, 'Музыка');
      final rhythm = add(pc, 'Ритм', parent: music);
      await syncAll();
      pc.store.deleteSkill(rhythm);
      // На телефоне таймер идёт прямо во время обмена.
      phone.store.startTimer(rhythm.id);
      now = now.add(minute);
      phone.store.tick();
      await syncAll();
      expect(phone.store.timer!.skillId, music.id);
      now = now.add(minute);
      phone.store.stopTimer();
      await syncAll();
      expect(minutesOf(pc, 'Музыка'), 2);
      expect(pc.store.subskillsOf(music.id), isEmpty);
      expectSame();
    });

    test('пустой поднавык удалённого навыка исчезает', () async {
      final music = add(pc, 'Музыка');
      await syncAll();
      pc.store.deleteSkill(music);
      add(phone, 'Ритм', parent: music);
      await syncAll();
      expect(phone.store.allSkills, isEmpty);
      expectSame();
    });

    test('новый поднавык с другого устройства не отнимает опыт', () async {
      final music = add(pc, 'Музыка');
      final rhythm = add(pc, 'Ритм', parent: music);
      await syncAll();
      phone.store.startTimer(music.id);
      for (var i = 0; i < 20; i++) {
        now = now.add(minute);
        phone.store.tick();
      }
      expect(phone.store.progressOf(rhythm.id).xp, 10);
      final pitch = add(pc, 'Слух', parent: music);
      await syncAll();
      expect(phone.store.timer!.elapsed(now), minute * 20);
      expect(phone.store.progressOf(rhythm.id).xp, 10);
      expect(phone.store.progressOf(pitch.id).xp, 0);
    });
  });

  group('одинаковые навыки', () {
    test('созданные порознь сливаются со временем и целями', () async {
      final onPc = add(pc, 'Музыка');
      now = now.add(minute);
      final onPhone = add(phone, ' музыка ');
      final rhythmPc = add(pc, 'Ритм', parent: onPc);
      now = now.add(minute);
      final rhythmPhone = add(phone, 'Ритм', parent: onPhone);
      practise(pc, rhythmPc, 10);
      practise(phone, rhythmPhone, 20);
      practise(phone, onPhone, 30);
      phone.store.setGoal(onPhone.id, 45, GoalKind.daily);

      await syncAll();
      expectSame();
      final music = pc.store.skills.single;
      final rhythm = pc.store.subskillsOf(music.id).single;
      expect((music.id, rhythm.id), (onPc.id, rhythmPc.id));
      expect(pc.store.allTimeFor(rhythm.id), minute * 30);
      expect(pc.store.allTimeFor(music.id), minute * 60);
      // 30 минут самим «Ритмом» и половина от 30 минут «Музыкой».
      expect(pc.store.progressOf(rhythm.id).xp, 45);
      expect(pc.store.goalFor(music.id, pc.store.today).inMinutes, 45);
    });

    test('занятие влитым навыком находит дорогу', () async {
      add(pc, 'Музыка');
      now = now.add(minute);
      final onPhone = add(phone, 'Музыка');
      await phone.sync.syncNow();
      await pc.sync.syncNow(); // здесь навыки слились, телефон не знает
      practise(phone, onPhone, 20);
      add(phone, 'Ритм', parent: onPhone);
      phone.store.startTimer(onPhone.id);
      now = now.add(minute);
      phone.store.tick();
      await syncAll();
      phone.store.stopTimer();
      await syncAll();
      expect(minutesOf(pc, 'Музыка'), 21);
      expect(pc.store.subskillsOf(pc.store.skills.single.id), hasLength(1));
      expectSame();
    });

    test('тёзки на одном устройстве остаются раздельными', () async {
      add(pc, 'Проект');
      add(pc, 'Проект');
      await syncAll();
      expect(pc.store.skills, hasLength(2));
      expect(phone.store.skills, hasLength(2));
    });
  });

  test('что бы ни делали три устройства, занятия не теряются', () async {
    for (var seed = 0; seed < 150; seed++) {
      final random = Random(seed);
      for (final d in [...devices]) {
        close(d);
      }
      google = FakeGoogle();
      for (final error in [0, -200, 45]) {
        device(clockError: minute * error);
      }
      final created = <String>{};
      final removed = <String>{};

      T pick<T>(List<T> list) => list[random.nextInt(list.length)];
      void remember(Device d) => created.addAll([
        for (final s in d.store.allSkills)
          for (final e in d.store.entriesOf(s.id)) e.id,
      ]);

      for (var step = 0; step < 60; step++) {
        now = now.add(Duration(seconds: random.nextInt(600)));
        final d = pick(devices);
        final store = d.store;
        final all = store.allSkills;
        final skill = all.isEmpty ? null : pick(all);
        google.online = random.nextInt(3) > 0;
        google.loseNextReply = random.nextInt(8) == 0;
        switch (random.nextInt(12)) {
          case 0 || 1:
            final root = store.skills.isEmpty ? null : pick(store.skills);
            add(
              d,
              pick(['А', 'Б', 'В', 'Г']),
              parent: random.nextBool() ? root : null,
            );
          case 2 || 3 || 4 when skill != null:
            store.startTimer(skill.id);
          case 5:
            store.stopTimer();
          case 6 when skill != null:
            final entries = store.entriesOf(skill.id);
            if (entries.isEmpty) break;
            removed.add(entries.first.id);
            store.deleteEntry(entries.first);
          case 7 when skill != null && random.nextBool():
            if (skill.parentId == null) {
              // Незаконченный отрезок таймера удаляют вместе с навыком.
              removed.addAll(store.entriesOf(skill.id).map((e) => e.id));
            }
            store.deleteSkill(skill);
          case 8 when skill != null:
            store.updateSkill(skill.copyWith(color: random.nextInt(8)));
          case 9 when skill != null:
            store.setGoal(skill.id, 30, pick(GoalKind.values));
          default:
            await d.sync.syncNow();
        }
        devices.forEach(remember);
      }

      google
        ..online = true
        ..loseNextReply = false;
      for (final d in devices) {
        d.store.stopTimer();
        remember(d);
      }
      await syncAll();
      final kept = {
        for (final s in devices.first.store.allSkills)
          for (final e in devices.first.store.entriesOf(s.id)) e.id,
      };
      expect(
        created.difference(removed).difference(kept),
        isEmpty,
        reason: 'потерялись занятия, seed $seed',
      );
      for (final d in devices) {
        expect(d.content, devices.first.content, reason: 'seed $seed');
        expect(d.sync.unsentCount, 0, reason: 'seed $seed');
        expect(
          d.store.allTimeFor(null).inSeconds,
          d.store.statsTotals(null).values
              .expand((day) => day.values)
              .fold(Duration.zero, (a, b) => a + b)
              .inSeconds,
          reason: 'время без навыка, seed $seed',
        );
      }
    }
  });

  group('Диск', () {
    test('новое устройство получает всё', () async {
      final music = add(pc, 'Музыка');
      practise(pc, music, 40);
      await pc.sync.syncNow();
      final tablet = device();
      await tablet.sync.syncNow();
      expect(minutesOf(tablet, 'Музыка'), 40);
      expect(tablet.store.levelUps.value, isEmpty);
    });

    test('пропавшие с Диска файлы отправляются заново', () async {
      practise(pc, add(pc, 'Музыка'), 5);
      await syncAll();
      google.files.clear();
      await syncAll();
      expect(google.files, hasLength(2));
      final tablet = device();
      await tablet.sync.syncNow();
      expect(minutesOf(tablet, 'Музыка'), 5);
    });

    test('копия папки с данными не затирает оригинал', () async {
      final dir = tempDir();
      final a = device(database: AppDatabase.open('${dir.path}/a.db'));
      final music = add(a, 'Музыка');
      await a.sync.syncNow();
      for (final end in ['', '-wal']) {
        File('${dir.path}/a.db$end').copySync('${dir.path}/b.db$end');
      }
      final b = device(database: AppDatabase.open('${dir.path}/b.db'));
      practise(a, music, 10);
      practise(b, music, 20);
      await syncAll([a, b]);
      expect(minutesOf(a, 'Музыка'), 30);
      expect(minutesOf(b, 'Музыка'), 30);
      expect(google.files, hasLength(1), reason: 'файл у копий общий');
    });

    test('непредвиденная ошибка не останавливает обмен навсегда', () async {
      add(pc, 'Музыка');
      google.duringUpload = () => throw StateError('сломалось');
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.failed);
      expect(pc.sync.error!.message, contains('сломалось'));
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.done);
    });

    test('навык удалили, пока здесь был открыт диалог', () async {
      final music = add(pc, 'Музыка');
      final rhythm = add(pc, 'Ритм', parent: music);
      practise(pc, music, 10);
      await syncAll();
      final entry = phone.store.entriesOf(music.id).single;
      phone.store.deleteEntry(entry);

      // Поднавык растворился в навыке: время достаётся ему.
      now = now.add(minute);
      pc.store.deleteSkill(rhythm);
      await syncAll();
      expect(phone.store.addManualTime(rhythm.id, now, minute * 30), isTrue);
      expect(minutesOf(phone, 'Музыка'), 30);
      await syncAll();
      expectSame();

      // Навыка больше нет: записать время некуда.
      now = now.add(minute);
      pc.store.deleteSkill(pc.store.skillById(music.id)!);
      await syncAll();
      expect(phone.store.livingId(music.id), isNull);
      expect(phone.store.addManualTime(music.id, now, minute), isFalse);
      expect(phone.store.restoreEntry(entry), isFalse);
      expect(phone.store.setGoal(music.id, 30, GoalKind.daily), isFalse);
      await syncAll();
      expect(pc.store.allSkills, isEmpty);
      expect(phone.store.statsTotals(null), isEmpty);
    });

    test('испорченный файл не мешает остальным', () async {
      add(pc, 'Музыка');
      await pc.sync.syncNow();
      google.files['bad'] = (name: 'device-bad.json.gz', content: [1, 2, 3]);
      google.files['new'] = (
        name: 'device-new.json.gz',
        content: gzip.encode(utf8.encode('{"format": 99}')),
      );
      google.files['alien'] = (name: 'notes.txt', content: [1]);
      add(phone, 'Английский');
      await phone.sync.syncNow();
      expect(phone.store.skills, hasLength(2));
      expect(phone.sync.unsentCount, 0);
      expect(phone.sync.state, SyncState.failed);
      expect(phone.sync.error!.message, contains('новее'));
    });

    test('выключенный Drive API называется прямо', () async {
      google.apiEnabled = false;
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.failed);
      expect(pc.sync.error, isA<DriveApiDisabled>());
    });
  });

  group('вход', () {
    test('просроченный короткий пропуск обновляется сам', () async {
      await pc.sync.syncNow();
      google.accessTokens.clear();
      add(pc, 'Музыка');
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.done);
    });

    test('после отзыва доступа правки копятся до нового входа', () async {
      pc.sync.start();
      await pc.sync.syncNow();
      google
        ..accessRevoked = true
        ..accessTokens.clear();
      final music = add(pc, 'Музыка');
      await pc.sync.syncNow();
      expect(pc.sync.state, SyncState.signedOut);

      final requests = google.requests;
      practise(pc, music, 10);
      pc.sync.onResumed();
      await pc.sync.flush();
      expect(google.requests, requests, reason: 'зря не стучимся');
      expect(pc.sync.unsentCount, 2);
    });

    const code = 'skills1|id|secret|refresh';

    test('возврат к прежнему аккаунту отправляет всё новое', () async {
      add(pc, 'Музыка');
      await pc.sync.syncNow();
      final first = Map.of(google.files);
      pc.sync.disconnect();

      google.files.clear(); // другой аккаунт
      await pc.sync.connectWith(code);
      add(pc, 'Английский');
      await pc.sync.syncNow();
      pc.sync.disconnect();

      google.files
        ..clear()
        ..addAll(first);
      google.online = false;
      await pc.sync.connectWith(code);
      expect(pc.sync.state, SyncState.offline);
      google.online = true;
      await pc.sync.syncNow();
      await phone.sync.syncNow();
      expect(phone.store.skills, hasLength(2));

      // Дальше отправляется только новое.
      final uploads = google.uploads.length;
      await pc.sync.syncNow();
      expect(google.uploads, hasLength(uploads));
    });

    test('прежний обмен не мешает новому подключению', () async {
      add(pc, 'Музыка');
      late Future<void> connected;
      google.duringUpload = () {
        pc.sync.disconnect();
        google.files.clear(); // другой аккаунт
        connected = pc.sync.connectWith(code);
      };
      await pc.sync.syncNow();
      await connected;
      expect(pc.sync.state, SyncState.done);
      expect(google.uploads, hasLength(2));
      expect(google.files, hasLength(1));
    });

    late Directory folder;
    setUp(() => folder = tempDir());
    void saveKey([String type = 'installed']) =>
        File('${folder.path}/client_secret_1.json').writeAsStringSync(
          jsonEncode({
            type: {'client_id': 'id', 'client_secret': 'secret'},
          }),
        );
    Future<String> visit(Uri url) async {
      final client = HttpClient();
      final response = await (await client.getUrl(url)).close();
      final text = await utf8.decodeStream(response);
      client.close();
      return text;
    }

    test('полный путь: ключ, браузер, первый обмен', () async {
      saveKey();
      final pages = <String>[];
      final fresh = device(
        secrets: const {},
        keyFolder: () async => folder,
        openBrowser: (url) async {
          final q = url.queryParameters;
          expect(url.host, 'accounts.google.com');
          expect(q['client_id'], 'id');
          expect(q['code_challenge_method'], 'S256');
          google.challenge = q['code_challenge'];
          final back = Uri.parse(q['redirect_uri']!);
          expect(back.host, '127.0.0.1');
          () async {
            // Чужой запрос вход не ломает.
            pages.add(await visit(back.replace(path: '/favicon.ico')));
            pages.add(
              await visit(
                back.replace(
                  queryParameters: {'code': 'evil', 'state': 'guess'},
                ),
              ),
            );
            pages.add(
              await visit(
                back.replace(
                  queryParameters: {'code': 'code', 'state': q['state']},
                ),
              ),
            );
          }();
        },
      );
      add(fresh, 'Музыка');
      await fresh.sync.connect();
      expect(fresh.sync.state, SyncState.done);
      expect(fresh.secrets.values['refresh_token'], 'refresh');
      expect(google.files, hasLength(1));
      await pumpEventQueue();
      expect(pages.last, contains('Готово'));

      fresh.sync.disconnect();
      expect(fresh.sync.state, SyncState.off);
      expect(fresh.secrets.values, isNot(contains('refresh_token')));
      expect(fresh.store.skills, hasLength(1));
    });

    test('отказ, отмена и неподходящий ключ', () async {
      late Uri opened;
      final fresh = device(
        secrets: const {},
        keyFolder: () async => folder,
        openBrowser: (url) async => opened = url,
      );
      await fresh.sync.connect();
      expect(fresh.sync.error!.message, contains(folder.path));

      saveKey('web');
      await fresh.sync.connect();
      expect(fresh.sync.error!.message, contains('Desktop app'));

      saveKey();
      Future<Uri> begin() async {
        while (fresh.sync.state != SyncState.signingIn) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return opened;
      }

      var done = fresh.sync.connect();
      await begin();
      fresh.sync.cancelConnect();
      await done;
      expect((fresh.sync.state, fresh.sync.error), (SyncState.off, null));

      done = fresh.sync.connect();
      final q = (await begin()).queryParameters;
      await visit(
        Uri.parse(q['redirect_uri']!).replace(
          queryParameters: {'error': 'access_denied', 'state': q['state']},
        ),
      );
      await done;
      expect(fresh.sync.state, SyncState.off);
      expect(fresh.sync.error!.message, contains('не дал доступ'));
    });

    test('обмен не сбивает повторный вход', () async {
      saveKey();
      final again = device(
        keyFolder: () async => folder,
        openBrowser: (_) async {},
      );
      google.accessRevoked = true;
      await again.sync.syncNow();
      expect(again.sync.state, SyncState.signedOut);

      final done = again.sync.connect();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(again.sync.state, SyncState.signingIn);
      final requests = google.requests;
      // Человек на секунду вернулся в окно.
      add(again, 'Музыка');
      again.sync.onResumed();
      await again.sync.syncNow();
      expect(again.sync.state, SyncState.signingIn);
      expect(google.requests, requests);

      again.sync.cancelConnect();
      await done;
      expect(again.sync.state, SyncState.signedOut);
    });

    test('после непредвиденной ошибки можно подключиться снова', () async {
      var broken = true;
      final fresh = device(
        secrets: const {},
        keyFolder: () async =>
            broken ? throw const FileSystemException('файл занят') : folder,
      );
      await fresh.sync.connect();
      expect(fresh.sync.state, SyncState.off);
      expect(fresh.sync.error!.message, contains('файл занят'));
      broken = false;
      await fresh.sync.connect();
      expect(fresh.sync.error!.message, contains('Не нашёл ключ'));
    });

    test('пропуск хранится зашифрованным', () {
      final file = File('${folder.path}/google.bin');
      final secrets = WindowsSecrets(file);
      expect(secrets.read(), isEmpty);
      secrets.write(signedIn);
      expect(secrets.read(), signedIn);
      expect(latin1.decode(file.readAsBytesSync()), isNot(contains('refresh')));
      file.writeAsBytesSync([1, 2, 3]);
      expect(secrets.read(), isEmpty);
    }, skip: !Platform.isWindows);
  });
}
