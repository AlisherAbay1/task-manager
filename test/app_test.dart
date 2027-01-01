import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:skill_timer/data/database.dart';
import 'package:skill_timer/data/models.dart';
import 'package:skill_timer/data/store.dart';
import 'package:skill_timer/logic/stats.dart';
import 'package:skill_timer/sync/sync_service.dart';
import 'package:skill_timer/ui/app.dart';
import 'package:skill_timer/ui/bar_chart.dart';
import 'package:skill_timer/ui/dialogs.dart';
import 'package:skill_timer/ui/widgets.dart';

import 'fake_google.dart';

/// Тестовый шрифт заметно шире настоящего, поэтому переполнение вёрстки здесь
/// проявляется раньше, чем у пользователя.
const sizes = {
  'компьютер': Size(1080, 780),
  'телефон': Size(390, 844),
};

const minute = Duration(minutes: 1);

void main() {
  late DateTime now;
  late AppStore store;

  setUpAll(() => initializeDateFormatting('ru'));

  setUp(() {
    now = DateTime(2026, 12, 30, 12);
    store = AppStore(AppDatabase.inMemory(), now: () => now);
  });

  Future<void> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(SkillTimerApp(store: store));
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('$name: от создания навыка до статистики', (tester) async {
      await open(tester, size);

      await tapText(tester, 'Создать навык');
      await tester.enterText(find.byType(TextField), 'Английский');
      await tester.pumpAndSettle();
      await tapText(tester, 'Создать');
      expect(store.skills.single.name, 'Английский');

      await tester.tap(find.byTooltip('Действия: Английский'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Цель на день');
      await tapText(tester, '30 мин');
      await tapText(tester, 'Сохранить');
      expect(find.text('0 мин из 30 мин'), findsOneWidget);
      expect(find.text('Осталось 30 мин'), findsOneWidget);

      await tester.tap(find.byTooltip('Начать: Английский'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 31; i++) {
        now = now.add(const Duration(minutes: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('0:31:00'), findsOneWidget);
      expect(find.text('Цель на сегодня выполнена'), findsOneWidget);
      expect(find.text('Новый уровень'), findsOneWidget);
      expect(find.text('2 уровень'), findsOneWidget);

      await tapText(tester, 'Завершить');
      expect(find.text('0:31:00'), findsNothing);
      expect(store.todayTotal, const Duration(minutes: 31));

      await tapText(tester, 'Статистика');
      for (final period in Period.values) {
        await tester.ensureVisible(find.text(period.label));
        await tester.pumpAndSettle();
        await tapText(tester, period.label);
        expect(find.byType(TimeBarChart), findsOneWidget);
        expect(find.text('1 из 1'), findsOneWidget);
      }
    });
  }

  for (final MapEntry(key: name, value: size) in sizes.entries) {
    testWidgets('$name: поднавык и вкладка развития', (tester) async {
      store.addSkill(name: 'Музыка', color: 0, icon: 'music');
      await open(tester, size);

      await tester.tap(find.byTooltip('Действия: Музыка'));
      await tester.pumpAndSettle();
      await tapText(tester, 'Добавить поднавык');
      await tester.enterText(find.byType(TextField), 'Ритм');
      await tester.pumpAndSettle();
      await tapText(tester, 'Создать');

      await tester.tap(find.byTooltip('Начать: Ритм'));
      await tester.pumpAndSettle();
      expect(find.text('Музыка · Ритм'), findsOneWidget);
      for (var i = 0; i < 30; i++) {
        now = now.add(const Duration(minutes: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Новые уровни'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Новые уровни'), findsNothing);

      await tapText(tester, 'Развитие');
      expect(find.text('1 день'), findsOneWidget);
      expect(find.text('2 уровень'), findsOneWidget);
      expect(find.text('2 уровень, Новичок. Ученик с 5-го'), findsOneWidget);
      await tapText(tester, 'Как это работает');
      await tapText(tester, 'Понятно');

      await tapText(tester, 'Статистика');
      expect(find.text('По навыкам'), findsOneWidget);
      await tester.ensureVisible(find.text('100%'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('100%'));
      await tester.pumpAndSettle();
      expect(find.text('По поднавыкам'), findsOneWidget);
    });
  }

  testWidgets('подключение синхронизации объясняет, чего не хватает', (
    tester,
  ) async {
    final device = Device(FakeGoogle(), clock: () => now, secrets: const {});
    final opened = <Uri>[];
    // Самое маленькое окно, до которого даёт сжать Windows.
    tester.view.physicalSize = const Size(400, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      SkillTimerApp(
        store: device.store,
        sync: device.sync,
        openPage: opened.add,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Синхронизация: не подключена'));
    await tester.pumpAndSettle();
    for (final button in [
      'Открыть страницу ключа',
      'Открыть страницу Drive API',
      'Если что-то не получилось',
      'Открыть список ключей',
    ]) {
      await tester.ensureVisible(find.text(button));
      await tester.pumpAndSettle();
      await tapText(tester, button);
    }
    expect(opened.map((u) => '$u'), [
      'https://console.cloud.google.com/auth/overview/personal',
      'https://console.cloud.google.com/apis/library/drive.googleapis.com',
      'https://console.cloud.google.com/auth/clients',
    ]);

    // Ошибку видно, куда бы ни была прокручена инструкция.
    await tapText(tester, 'Подключить');
    expect(find.textContaining('Не нашёл ключ').hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text('Открыть страницу ключа'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Не нашёл ключ').hitTestable(), findsOneWidget);
  });

  testWidgets('без сети видно, сколько правок ждёт отправки', (tester) async {
    final google = FakeGoogle();
    final device = Device(google, clock: () => now);
    tester.view.physicalSize = sizes['компьютер']!;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      SkillTimerApp(store: device.store, sync: device.sync),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Синхронизация: всё сохранено'), findsOneWidget);

    google.online = false;
    final skill = device.store.addSkill(name: 'Музыка', color: 0, icon: 'music');
    device.store.addManualTime(skill.id, device.store.today, minute * 30);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip(
        'Синхронизация: нет связи, 2 изменения ждут отправки',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('уйдёт само, когда появится сеть'), findsOneWidget);

    // Сеть вернулась: программа замечает это сама.
    google.online = true;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.text('Всё сохранено на Диске'), findsOneWidget);
    expect(google.files, hasLength(1));
    await tapText(tester, 'Отключить');
    expect(find.text('Подключить'), findsOneWidget);
  });

  testWidgets('запрос без ответа не держит обмен вечно', (tester) async {
    final google = FakeGoogle();
    final Device(:store, :sync, :dispose) = Device(google, clock: () => now);
    unawaited(sync.syncNow());
    await tester.pump();
    expect(sync.state, SyncState.done);

    google.silent = true;
    store.addSkill(name: 'Музыка', color: 0, icon: 'music');
    unawaited(sync.syncNow());
    await tester.pump(minute);
    expect(sync.state, SyncState.syncing);
    await tester.pump(minute);
    expect(sync.state, SyncState.offline);

    // Дальше программа пробует сама.
    google.silent = false;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(sync.state, SyncState.done);
    expect(sync.unsentCount, 0);
    dispose();
  });

  testWidgets('полоса дня не считает поднавыки дважды', (tester) async {
    final music = store.addSkill(name: 'Музыка', color: 0, icon: 'music');
    final rhythm = store.addSkill(
      name: 'Ритм',
      color: 1,
      icon: 'music',
      parentId: music.id,
    );
    store.setGoal(music.id, 120, GoalKind.day);
    store.addManualTime(rhythm.id, store.today, const Duration(hours: 1));
    await open(tester, sizes['компьютер']!);
    for (final bar in tester.widgetList<SegmentedProgress>(
      find.byType(SegmentedProgress),
    )) {
      expect(bar.goal, const Duration(hours: 2));
      expect(sumOf(bar.parts.map((p) => p.$2)), const Duration(hours: 1));
    }
  });

  testWidgets('уровень, полученный в свёрнутом окне, дожидается', (
    tester,
  ) async {
    final skill = store.addSkill(name: 'Гитара', color: 1, icon: 'music');
    await open(tester, sizes['компьютер']!);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    store.addManualTime(skill.id, store.today, const Duration(minutes: 30));
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('Новый уровень'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Новый уровень'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Новый уровень'), findsNothing);
  });

  testWidgets('много навыков с длинными названиями помещаются', (tester) async {
    for (var i = 0; i < 10; i++) {
      final skill = store.addSkill(
        name: 'Очень длинное название навыка номер $i',
        color: i % 8,
        icon: 'star',
      );
      store.setGoal(skill.id, 95, GoalKind.daily);
      store.addSkill(
        name: 'Поднавык с очень длинным названием номер $i',
        color: (i + 1) % 8,
        icon: 'star',
        parentId: skill.id,
      );
      for (var d = 0; d < 200; d += i + 1) {
        store.addManualTime(
          skill.id,
          DateTime(2026, 12, 30 - d),
          Duration(minutes: 20 + 7 * i),
        );
      }
    }
    store.levelUps.value = const []; // карточка закрыла бы кнопки
    for (final size in sizes.values) {
      await open(tester, size);
      await tapText(tester, 'Развитие');
      await tapText(tester, 'Статистика');
      for (final period in Period.values) {
        await tester.ensureVisible(find.text(period.label));
        await tester.pumpAndSettle();
        await tapText(tester, period.label);
      }
      expect(find.text('Другие'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Показать таблицей'));
      await tester.tap(find.byTooltip('Показать таблицей'));
      await tester.pumpAndSettle();
      expect(find.text('Декабрь 2026'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('подсказка на графике показывает день и время', (tester) async {
    final skill = store.addSkill(name: 'Гитара', color: 1, icon: 'music');
    store.addManualTime(skill.id, store.today, const Duration(minutes: 50));
    await open(tester, sizes['компьютер']!);
    await tapText(tester, 'Статистика');
    final chart = tester.getRect(find.byType(TimeBarChart));
    final lastBar = Offset(chart.right - 10, chart.center.dy);
    await tester.tapAt(lastBar);
    await tester.pumpAndSettle();
    expect(find.text('Среда, 30 декабря'), findsOneWidget);

    await tester.tapAt(lastBar);
    await tester.pumpAndSettle();
    expect(find.text('Среда, 30 декабря'), findsNothing);

    await tester.tapAt(lastBar);
    await tapText(tester, 'Месяц');
    expect(find.text('Среда, 30 декабря'), findsNothing);
  });

  testWidgets('после сна компьютера спрашивает про время', (tester) async {
    final skill = store.addSkill(name: 'Гитара', color: 1, icon: 'music');
    await open(tester, sizes['телефон']!);
    store.startTimer(skill.id);
    now = now.add(const Duration(hours: 2));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Засчитать 2 ч?'), findsOneWidget);
    await tapText(tester, 'Засчитать');
    expect(store.timer!.isPaused, isFalse);
    expect(store.todayTotal, const Duration(hours: 2));
  });

  testWidgets('диалог говорит, что навык уже удалили', (tester) async {
    await open(tester, sizes['телефон']!);
    final shell = tester.element(find.byType(HomeShell));
    for (final (show, button) in [
      ((Skill s) => showAddTimeDialog(shell, store, s), 'Добавить'),
      ((Skill s) => showGoalDialog(shell, store, skill: s), 'Сохранить'),
      ((Skill s) => showSkillDialog(shell, store, skill: s), 'Сохранить'),
    ]) {
      final skill = store.addSkill(name: 'Гитара', color: 1, icon: 'music');
      show(skill);
      await tester.pumpAndSettle();
      store.deleteSkill(skill); // это сделало другое устройство
      await tapText(tester, button);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.text('Навык «Гитара» удалили на другом устройстве.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }
    expect(store.statsTotals(null), isEmpty);
  });

  testWidgets('тема переключается и запоминается', (tester) async {
    await open(tester, sizes['компьютер']!);
    await tester.tap(find.byTooltip('Тема: как в системе'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Тема: светлая'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Тема: тёмная'), findsOneWidget);
    expect(store.setting('theme'), 'dark');
  });
}
