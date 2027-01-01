import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skill_timer/data/database.dart';
import 'package:skill_timer/data/models.dart';
import 'package:skill_timer/data/store.dart';
import 'package:skill_timer/phone/phone.dart';
import 'package:skill_timer/sync/google_auth.dart';
import 'package:skill_timer/sync/join_code.dart';
import 'package:skill_timer/sync/sync_error.dart';
import 'package:skill_timer/sync/sync_service.dart';
import 'package:skill_timer/ui/app.dart';
import 'package:skill_timer/ui/join_dialogs.dart';

import 'fake_google.dart';

const minute = Duration(minutes: 1);
const hour = Duration(hours: 1);
const channel = MethodChannel('skill_timer/phone');

/// Android в памяти: помнит уведомление, нажатия и просьбы о синхронизации.
class FakeAndroid {
  FakeAndroid() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, _answer);
  }

  Map<Object?, Object?>? notification;
  int notificationUpdates = 0;
  List<String> taps = [];
  String? secret;
  String? scanned;
  String? scannerError;
  bool syncRequested = false;

  Future<Object?> _answer(MethodCall call) async {
    switch (call.method) {
      case 'takeTaps':
        final result = taps;
        taps = [];
        return result;
      case 'showTimer':
        notificationUpdates++;
        notification = call.arguments as Map;
      case 'hideTimer':
        notification = null;
      case 'syncLater':
        syncRequested = true;
      case 'readSecret':
        return secret;
      case 'writeSecret':
        secret = call.arguments as String;
      case 'scan':
        if (scannerError case final code?) throw PlatformException(code: code);
        return scanned;
    }
    return null;
  }

  /// Нажимает кнопку уведомления и будит программу.
  Future<bool> tap(String action, DateTime at) async {
    taps.add('$action ${at.millisecondsSinceEpoch}');
    return wake();
  }

  Future<bool> wake() async {
    const codec = StandardMethodCodec();
    late bool sent;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('wake')),
          (reply) => sent = codec.decodeEnvelope(reply!) as bool,
        );
    return sent;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DateTime now;
  late FakeAndroid android;
  late FakeGoogle google;
  late AppStore store;
  late SyncService sync;

  setUpAll(() => initializeDateFormatting('ru'));

  Future<SyncService> syncFor(AppStore store) async => SyncService.phone(
    store: store,
    secrets: await PhoneSecrets.load(const Phone()),
    endpoints: GoogleEndpoints.google(),
    scan: const Phone().scan,
    client: google.client(),
  );

  setUp(() async {
    now = DateTime(2026, 12, 30, 12);
    android = FakeAndroid();
    google = FakeGoogle();
    store = AppStore(
      AppDatabase.inMemory(),
      now: () => now,
      gapThreshold: hour * 2,
    );
    sync = await syncFor(store);
  });

  Skill music([AppStore? to]) =>
      (to ?? store).addSkill(name: 'Музыка', color: 0, icon: 'music');

  const code = 'skills1|id|secret|refresh';

  group('уведомление', () {
    test('показывает таймер и не обновляется зря', () async {
      final skill = music();
      PhoneLink(const Phone(), store, sync);
      store.startTimer(skill.id);
      final start = now;
      expect(android.notification, {
        'title': 'Музыка',
        'text': 'Идёт занятие',
        'color': 0xFF257DE0,
        'startedAt': start.millisecondsSinceEpoch,
      });
      for (var i = 0; i < 10; i++) {
        now = now.add(minute);
        store.tick();
      }
      store.addManualTime(skill.id, store.today, minute);
      expect(android.notificationUpdates, 1);

      store.pauseTimer();
      expect(android.notification!['startedAt'], isNull);
      expect(android.notification!['text'], 'Пауза, прошло 0:10:00');

      // После паузы отсчёт продолжается с тех же десяти минут.
      now = now.add(hour);
      store.resumeTimer();
      expect(
        android.notification!['startedAt'],
        now.subtract(minute * 10).millisecondsSinceEpoch,
      );
      store.stopTimer();
      expect(android.notification, isNull);
    });

    test('кнопки действуют временем нажатия и сразу отправляются', () async {
      final skill = music();
      PhoneLink(const Phone(), store, sync);
      await sync.connectWith(code);
      store.startTimer(skill.id);
      final start = now;
      now = now.add(minute * 30);
      expect(await android.tap('pause', now), isTrue);
      expect(store.timer!.isPaused, isTrue);
      // Программа проснулась на минуту позже нажатия.
      now = now.add(minute * 11);
      await android.tap('resume', now.subtract(minute));
      now = now.add(minute * 9);
      expect(await android.tap('stop', now), isTrue);
      expect(store.timer, isNull);
      expect(store.allTimeFor(null), minute * 40);
      expect(store.entriesOf(skill.id).last.start, start);
      expect(store.unsentCount, 0);
      expect(google.files, hasLength(1));
    });

    test('без сети просит Android разбудить позже', () async {
      final skill = music();
      final link = PhoneLink(const Phone(), store, sync);
      await sync.connectWith(code);
      google.online = false;
      store.addManualTime(skill.id, store.today, minute);
      await link.onHidden();
      expect(android.syncRequested, isTrue);
      expect(await android.wake(), isFalse);

      google.online = true;
      expect(await android.wake(), isTrue);
      expect(store.unsentCount, 0);

      // Без входа ждать сети бессмысленно.
      google.accessRevoked = true;
      google.accessTokens.clear();
      store.addManualTime(skill.id, store.today, minute);
      expect(await android.wake(), isTrue);
      expect(sync.state, SyncState.signedOut);
    });
  });

  group('программу выгрузили', () {
    late Directory dir;
    late AppStore phone;

    AppStore open([List<TimerTap> taps = const []]) => AppStore(
      AppDatabase.open('${dir.path}/skills.db'),
      now: () => now,
      gapThreshold: hour * 2,
      taps: taps,
    );

    setUp(() {
      dir = Directory.systemTemp.createTempSync('skill_timer_phone');
      phone = open();
      addTearDown(() {
        phone.dispose();
        dir.deleteSync(recursive: true);
      });
    });

    test('«Завершить» засчитывает время до нажатия', () {
      final skill = music(phone);
      phone.startTimer(skill.id);
      phone.dispose();
      // Три часа это дольше порога, но нажатие уже ответило на вопрос.
      final tap = now.add(hour * 3);
      now = tap.add(minute * 20);
      phone = open([(action: TimerAction.stop, at: tap)]);
      expect(phone.timer, isNull);
      expect(phone.gap, isNull);
      expect(phone.allTimeFor(null), hour * 3);
    });

    test('таймер продолжает идти', () {
      final skill = music(phone);
      phone.startTimer(skill.id);
      phone.dispose();
      now = now.add(minute * 90);
      phone = open();
      expect(phone.gap, isNull);
      expect(phone.timer!.elapsed(now), minute * 90);
    });

    test('про забытый таймер спрашивает', () {
      final skill = music(phone);
      phone.startTimer(skill.id);
      phone.dispose();
      now = now.add(hour * 9);
      phone = open()..tick();
      expect(phone.gap!.duration, hour * 9);
      expect(phone.allTimeFor(null), Duration.zero);
      expect(noticeOf(phone), isNull);
    });

    test('отправка в фоне не останавливает долгое занятие', () {
      final skill = music(phone);
      phone.startTimer(skill.id);
      final start = now;
      phone.dispose();
      for (var i = 0; i < 2; i++) {
        now = now.add(hour * 3);
        phone = open();
        expect(phone.gap, isNull);
        expect(noticeOf(phone)!.startedAt, start);
        // Уровень за это время пока не показываем: его могут не засчитать.
        expect(phone.levelUps.value, isEmpty);
        phone.dispose();
      }
      // Спрашиваем, когда программу открыли.
      phone = open()..tick();
      expect(phone.gap!.duration, hour * 6);
      phone.acceptGap();
      expect(phone.allTimeFor(null), hour * 6);
      expect(phone.levelUps.value, hasLength(1));
    });

    test('новые поднавыки с компьютера не съедают вопрос', () async {
      await sync.connectWith(code);
      final skill = music();
      await sync.syncNow();
      store.startTimer(skill.id);
      now = now.add(hour * 5);
      final pc = Device(google, clock: () => now);
      addTearDown(pc.dispose);
      await pc.sync.syncNow();
      pc.store.addSkill(
        name: 'Ритм',
        color: 1,
        icon: 'music',
        parentId: skill.id,
      );
      await pc.sync.syncNow();
      await sync.syncNow();
      expect(store.subskillsOf(skill.id), hasLength(1));
      store.tick();
      expect(store.gap!.duration, hour * 5);
      expect(store.allTimeFor(null), Duration.zero);
    });

    test('новый уровень дождётся, пока его увидят', () {
      final skill = music(phone);
      phone.startTimer(skill.id);
      phone.dispose();
      now = now.add(minute * 45);
      phone = open([(action: TimerAction.stop, at: now)]);
      expect(phone.levelUps.value.single.progress.level, 2);
      phone.dispose();
      phone = open();
      expect(phone.levelUps.value.single.skill.id, skill.id);
      phone.levelUps.value = const [];
      phone.dispose();
      phone = open();
      expect(phone.levelUps.value, isEmpty);
    });
  });

  group('подключение по коду', () {
    test('телефон получает данные компьютера', () async {
      final pc = Device(google, clock: () => now);
      addTearDown(pc.dispose);
      pc.store.addManualTime(music(pc.store).id, pc.store.today, minute * 25);
      await pc.sync.syncNow();

      android.scanned = '${pc.sync.joinCode}';
      await sync.connect();
      expect(sync.state, SyncState.done);
      expect(store.allTimeFor(null), minute * 25);

      // После перезапуска вход на месте.
      expect((await syncFor(store)).isConnected, isTrue);
    });

    test('чужой код, закрытый и сломанный сканер', () async {
      android.scanned = 'https://example.com';
      await sync.connect();
      expect(sync.isConnected, isFalse);
      expect(sync.error!.message, contains('не тот код'));

      android.scanned = null;
      await sync.connect();
      expect(sync.isConnected, isFalse);

      android.scannerError = 'scan';
      await sync.connect();
      expect(sync.error!.message, contains('Сканер не открылся'));

      android.scannerError = 'downloading';
      await sync.connect();
      expect(sync.error!.message, contains('скачивает сканер'));
    });

    test('код переживает переносы строк, но не потерю частей', () {
      final parsed = JoinCode.parse(' skills1|id|sec\nret|1//re-f_resh \n');
      expect('$parsed', 'skills1|id|secret|1//re-f_resh');
      for (final bad in ['', 'skills1|id|secret', 'skills1|id||x', 'x|a|b|c']) {
        expect(() => JoinCode.parse(bad), throwsA(isA<SyncException>()));
      }
    });
  });

  group('экран', () {
    Future<void> openApp(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        SkillTimerApp(
          store: store,
          sync: sync,
          phone: PhoneLink(const Phone(), store, sync),
        ),
      );
      await tester.pumpAndSettle();
    }

    void state(WidgetTester tester, AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);

    testWidgets('подключение вводом кода', (tester) async {
      await openApp(tester, const Size(390, 844));
      await tester.tap(find.byTooltip('Синхронизация: не подключена'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ввести код вручную'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), code);
      await tester.tap(find.text('Подключить'));
      await tester.pumpAndSettle();
      expect(find.text('Всё сохранено на Диске'), findsOneWidget);
      // Код показывает только компьютер.
      expect(find.text('Подключить телефон'), findsNothing);
    });

    testWidgets('без экрана секунды не считаются', (tester) async {
      state(tester, AppLifecycleState.resumed);
      addTearDown(() => state(tester, AppLifecycleState.resumed));
      final skill = music();
      // Экран уже на месте, и второй раз Android об этом не скажет.
      await openApp(tester, const Size(390, 844));
      store.startTimer(skill.id);
      final before = store.ticks.value;
      await tester.pump(const Duration(seconds: 3));
      expect(store.ticks.value, greaterThan(before));

      state(tester, AppLifecycleState.inactive);
      state(tester, AppLifecycleState.hidden);
      final hidden = store.ticks.value;
      await tester.pump(const Duration(seconds: 30));
      expect(store.ticks.value, hidden);

      now = now.add(minute * 50);
      state(tester, AppLifecycleState.inactive);
      state(tester, AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('0:50:00'), findsOneWidget);
      expect(find.text('Новый уровень'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('повёрнутый телефон', (tester) async {
      final skill = music();
      store.startTimer(skill.id);
      await openApp(tester, const Size(844, 360));
      expect(find.byType(NavigationBar), findsOneWidget);
      for (final page in ['Развитие', 'Статистика']) {
        await tester.tap(find.text(page).last);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('компьютер показывает код для телефона', (tester) async {
      final pc = Device(google, clock: () => now);
      tester.view.physicalSize = const Size(1080, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(SkillTimerApp(store: pc.store, sync: pc.sync));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Синхронизация: всё сохранено'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Подключить телефон'));
      await tester.pumpAndSettle();
      expect(tester.widget<QrView>(find.byType(QrView)).data, code);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      expect(find.byType(QrView), findsNothing);
    });
  });
}
