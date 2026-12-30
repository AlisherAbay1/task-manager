import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../logic/format.dart';
import '../logic/streak.dart';
import 'dialogs.dart';
import 'growth_page.dart';
import 'theme.dart';
import 'widgets.dart';

class TodayPage extends StatelessWidget {
  const TodayPage({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final skills = store.skills;
    final timer = store.timer;
    final timerSkill = timer == null ? null : store.skillById(timer.skillId);

    return PageBody(
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageTitle(formatFullDay(store.today)),
                  _StreakLine(streak: store.streak),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (skills.isNotEmpty)
              FilledButton.icon(
                onPressed: () => showSkillDialog(context, store),
                icon: const Icon(Icons.add_rounded, size: 20),
                label: const Text('Навык'),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (timer != null && timerSkill != null) ...[
          _TimerPanel(store: store, skill: timerSkill, timer: timer),
          const SizedBox(height: 14),
        ],
        if (skills.isEmpty)
          _EmptyState(store: store)
        else ...[
          _DayPanel(store: store),
          const SizedBox(height: 14),
          _SkillGrid(store: store, skills: skills),
        ],
        if (store.archivedSkills.isNotEmpty) ...[
          const SizedBox(height: 14),
          _ArchivePanel(store: store),
        ],
      ],
    );
  }
}

class _StreakLine extends StatelessWidget {
  const _StreakLine({required this.streak});

  final Streak streak;

  @override
  Widget build(BuildContext context) {
    if (streak.current == 0) return const SizedBox();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(
            Icons.local_fire_department_rounded,
            size: 18,
            color: streak.state == StreakState.doneToday
                ? p.series[1]
                : p.muted,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              streak.state == StreakState.doneToday
                  ? 'Серия ${formatDays(streak.current)}'
                  : 'Серия ${formatDays(streak.current)}. '
                        '${describeStreak(streak)}',
              style: TextStyle(color: p.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
    child: Column(
      children: [
        const Text(
          'Чем хочешь заниматься?',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          'Создай навык, поставь цель на день и запусти таймер.',
          textAlign: TextAlign.center,
          style: TextStyle(color: context.palette.muted),
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => showSkillDialog(context, store),
          icon: const Icon(Icons.add_rounded, size: 20),
          label: const Text('Создать навык'),
        ),
      ],
    ),
  );
}

/// Идущий таймер, окрашенный в цвет навыка.
class _TimerPanel extends StatelessWidget {
  const _TimerPanel({
    required this.store,
    required this.skill,
    required this.timer,
  });

  final AppStore store;
  final Skill skill;
  final RunningTimer timer;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = p.of(skill);
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(iconOf(skill), color: color, size: 20),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                timer.isPaused
                    ? '${store.fullNameOf(skill)} · пауза'
                    : store.fullNameOf(skill),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ValueListenableBuilder(
          valueListenable: store.ticks,
          builder: (_, _, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                child: Text(
                  formatClock((store.timer ?? timer).elapsed(store.now)),
                  style: const TextStyle(
                    fontSize: 60,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                    fontFeatures: tabularFigures,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: LevelBar(
                  color: color,
                  progress: store.progressOf(skill.id),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.icon(
          onPressed: timer.isPaused ? store.resumeTimer : store.pauseTimer,
          icon: Icon(
            timer.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
          ),
          label: Text(timer.isPaused ? 'Продолжить' : 'Пауза'),
        ),
        const SizedBox(width: 10),
        OutlinedButton.icon(
          onPressed: store.stopTimer,
          icon: const Icon(Icons.stop_rounded),
          label: const Text('Завершить'),
        ),
      ],
    );

    return Panel(
      padding: const EdgeInsets.all(24),
      color: Color.alphaBlend(color.withValues(alpha: 0.10), p.surface),
      child: LayoutBuilder(
        builder: (_, constraints) => constraints.maxWidth < 600
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  info,
                  const SizedBox(height: 14),
                  FittedBox(child: buttons),
                ],
              )
            : Row(
                children: [
                  Expanded(child: info),
                  buttons,
                ],
              ),
      ),
    );
  }
}

/// Итог дня: сколько сделано и сколько осталось до цели.
class _DayPanel extends StatelessWidget {
  const _DayPanel({required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      padding: const EdgeInsets.all(24),
      child: ValueListenableBuilder(
        valueListenable: store.ticks,
        builder: (_, _, _) {
          final done = store.todayTotal;
          final goal = store.totalGoalFor(store.today);
          final hasGoal = goal > Duration.zero;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Сегодня',
                      style: TextStyle(fontSize: 14, color: p.muted),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => showGoalDialog(context, store),
                    icon: const Icon(Icons.flag_rounded, size: 18),
                    label: Text(hasGoal ? 'Изменить цель' : 'Поставить цель'),
                  ),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 10,
                children: [
                  Text(
                    formatDuration(done),
                    style: const TextStyle(
                      fontSize: 48,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (hasGoal)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'из ${formatDuration(goal)}',
                        style: TextStyle(fontSize: 20, color: p.muted),
                      ),
                    ),
                ],
              ),
              if (hasGoal || done > Duration.zero) ...[
                const SizedBox(height: 16),
                SegmentedProgress(
                  height: 12,
                  goal: goal,
                  parts: [
                    // Время поднавыков уже входит во время навыка.
                    for (final s in store.allSkills)
                      if (s.parentId == null &&
                          store.todayFor(s.id) > Duration.zero)
                        (p.of(s), store.todayFor(s.id)),
                  ],
                ),
              ],
              if (hasGoal) ...[
                const SizedBox(height: 12),
                _GoalStatus(done: done, goal: goal),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _GoalStatus extends StatelessWidget {
  const _GoalStatus({required this.done, required this.goal});

  final Duration done;
  final Duration goal;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (done >= goal) {
      return Row(
        children: [
          Icon(Icons.check_circle_rounded, size: 18, color: p.series[5]),
          const SizedBox(width: 6),
          const Flexible(child: Text('Цель на сегодня выполнена')),
        ],
      );
    }
    // Остаток округляется вверх: «0 мин» при невыполненной цели сбивает с толку.
    final left = Duration(minutes: ((goal - done).inSeconds / 60).ceil());
    return Text(
      'Осталось ${formatDuration(left)}',
      style: TextStyle(color: p.muted),
    );
  }
}

/// Карточки в одну или две колонки. Высота у них разная, поэтому колонки
/// заполняются независимо, без пустот между рядами.
class _SkillGrid extends StatelessWidget {
  const _SkillGrid({required this.store, required this.skills});

  final AppStore store;
  final List<Skill> skills;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      const gap = 14.0;
      final columns = constraints.maxWidth >= 680 ? 2 : 1;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var column = 0; column < columns; column++) ...[
            if (column > 0) const SizedBox(width: gap),
            Expanded(
              child: Column(
                children: [
                  for (var i = column; i < skills.length; i += columns) ...[
                    if (i > column) const SizedBox(height: gap),
                    _SkillCard(
                      key: ValueKey(skills[i].id),
                      store: store,
                      skill: skills[i],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({super.key, required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final subskills = store.subskillsOf(skill.id);
    return Panel(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
      child: ValueListenableBuilder(
        valueListenable: store.ticks,
        builder: (_, _, _) {
          final done = store.todayFor(skill.id);
          final goal = store.goalFor(skill.id, store.today);
          final hasGoal = goal > Duration.zero;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  LevelBadge(skill: skill, progress: store.progressOf(skill.id)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          skill.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                hasGoal
                                    ? '${formatDuration(done)} из ${formatDuration(goal)}'
                                    : '${formatDuration(done)} сегодня',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14, color: p.muted),
                              ),
                            ),
                            if (hasGoal && done >= goal) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.check_circle_rounded,
                                size: 16,
                                color: p.series[5],
                                semanticLabel: 'Цель выполнена',
                              ),
                            ],
                          ],
                        ),
                        if (hasGoal) ...[
                          const SizedBox(height: 8),
                          SegmentedProgress(
                            height: 6,
                            goal: goal,
                            parts: [(p.of(skill), done)],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _PlayButton(store: store, skill: skill),
                  _SkillMenu(store: store, skill: skill),
                ],
              ),
              if (subskills.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 14, right: 8, bottom: 4),
                  child: Divider(),
                ),
                for (final s in subskills) _SubskillRow(store: store, skill: s),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _SubskillRow extends StatelessWidget {
  const _SubskillRow({required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  @override
  Widget build(BuildContext context) {
    final done = store.todayFor(skill.id);
    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 8),
      child: Row(
        children: [
          LevelBadge(
            skill: skill,
            progress: store.progressOf(skill.id),
            size: 32,
          ),
          const SizedBox(width: 16),
          Expanded(child: Text(skill.name, overflow: TextOverflow.ellipsis)),
          if (done > Duration.zero) ...[
            const SizedBox(width: 8),
            Text(
              formatDuration(done),
              style: TextStyle(fontSize: 13, color: context.palette.muted),
            ),
          ],
          const SizedBox(width: 6),
          _PlayButton(store: store, skill: skill, small: true),
          _SkillMenu(store: store, skill: skill),
        ],
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.store,
    required this.skill,
    this.small = false,
  });

  final AppStore store;
  final Skill skill;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final timer = store.timer;
    final running = timer?.skillId == skill.id && !timer!.isPaused;
    final icon = Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded);
    final tooltip = running ? 'Пауза' : 'Начать: ${skill.name}';
    void onPressed() =>
        running ? store.pauseTimer() : store.startTimer(skill.id);

    return small
        ? IconButton(tooltip: tooltip, onPressed: onPressed, icon: icon)
        : IconButton.filled(tooltip: tooltip, onPressed: onPressed, icon: icon);
  }
}

enum _SkillAction {
  goal('Цель на день'),
  subskill('Добавить поднавык'),
  addTime('Добавить время'),
  entries('Записи'),
  edit('Изменить'),
  archive('В архив');

  const _SkillAction(this.label);

  final String label;

  /// Цели и свои поднавыки есть только у навыков верхнего уровня.
  bool get forSubskills => this != goal && this != subskill;
}

class _SkillMenu extends StatelessWidget {
  const _SkillMenu({required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  void _run(BuildContext context, _SkillAction action) {
    switch (action) {
      case _SkillAction.goal:
        showGoalDialog(context, store, skill: skill);
      case _SkillAction.subskill:
        showSkillDialog(context, store, parent: skill);
      case _SkillAction.addTime:
        showAddTimeDialog(context, store, skill);
      case _SkillAction.entries:
        showEntriesDialog(context, store, skill);
      case _SkillAction.edit:
        showSkillDialog(context, store, skill: skill);
      case _SkillAction.archive:
        store.archiveSkill(skill);
    }
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<_SkillAction>(
    tooltip: 'Действия: ${skill.name}',
    icon: Icon(Icons.more_vert_rounded, color: context.palette.muted),
    onSelected: (action) => _run(context, action),
    itemBuilder: (_) => [
      for (final action in _SkillAction.values)
        if (skill.parentId == null || action.forSubskills)
          PopupMenuItem(value: action, child: Text(action.label)),
    ],
  );
}

class _ArchivePanel extends StatelessWidget {
  const _ArchivePanel({required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final skills = store.archivedSkills;
    return Panel(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        shape: const Border(),
        title: Text(
          'Архив: ${skills.length}',
          style: TextStyle(fontSize: 14, color: p.muted),
        ),
        children: [
          for (final s in skills)
            ListTile(
              leading: SkillBadge(s, size: 36),
              title: Text(store.fullNameOf(s)),
              subtitle: Text(
                'Всего ${formatDuration(store.allTimeFor(s.id))}',
                style: TextStyle(color: p.muted),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => store.restoreSkill(s),
                    child: const Text('Вернуть'),
                  ),
                  IconButton(
                    tooltip: 'Удалить навсегда',
                    onPressed: () => confirmDeleteSkill(context, store, s),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
