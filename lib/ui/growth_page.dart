import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../logic/format.dart';
import '../logic/levels.dart';
import '../logic/streak.dart';
import 'dialogs.dart';
import 'theme.dart';
import 'widgets.dart';

/// Уровни навыков и поднавыков.
class GrowthPage extends StatelessWidget {
  const GrowthPage({super.key, required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: store.ticks,
    builder: (context, _, _) {
      final skills = store.skills;
      return PageBody(
        children: [
          Row(
            children: [
              const Expanded(child: PageTitle('Развитие')),
              TextButton.icon(
                onPressed: () => showXpRulesDialog(context),
                icon: const Icon(Icons.help_outline_rounded, size: 18),
                label: const Text('Как это работает'),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Summary(store: store, skills: skills),
          for (final s in skills) ...[
            const SizedBox(height: 14),
            _SkillTree(store: store, skill: s),
          ],
          if (skills.isEmpty) ...[
            const SizedBox(height: 14),
            Panel(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
              child: Text(
                'Создай навык на вкладке «Сегодня», и он начнёт расти.',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.palette.muted),
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _Summary extends StatelessWidget {
  const _Summary({required this.store, required this.skills});

  final AppStore store;
  final List<Skill> skills;

  @override
  Widget build(BuildContext context) {
    final streak = store.streak;
    final week = skills.fold(0, (sum, s) => sum + store.weekXpOf(s.id));
    final total = skills.fold(0, (sum, s) => sum + store.progressOf(s.id).xp);
    return TileRow(
      columnsWhenWide: 3,
      columnsWhenNarrow: 1,
      tiles: [
        StatTile(
          label: 'Серия',
          value: formatDays(streak.current),
          note: describeStreak(streak),
        ),
        StatTile(
          label: 'Опыт за 7 дней',
          value: '+${formatNumber(week)}',
          note: 'Минута занятий даёт 1 опыт',
        ),
        StatTile(
          label: 'Весь опыт',
          value: formatNumber(total),
          note: 'По всем навыкам',
        ),
      ],
    );
  }
}

/// Что сейчас с серией. О сгоревшей серии не напоминаем: это отбивает желание
/// начать заново.
String describeStreak(Streak streak) => switch (streak.state) {
  StreakState.doneToday => 'Лучшая: ${formatDays(streak.best)}',
  StreakState.waiting => 'Сегодня занятий ещё не было',
  StreakState.atRisk => 'Вчера был пропуск, занятие сегодня сохранит серию',
  StreakState.none =>
    streak.best == 0
        ? 'Начнётся с первого занятия'
        : 'Начнётся с занятия сегодня. Лучшая: ${formatDays(streak.best)}',
};

class _SkillTree extends StatelessWidget {
  const _SkillTree({required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final progress = store.progressOf(skill.id);
    final next = progress.nextRank;
    final subskills = store.subskillsOf(skill.id);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _LevelRow(
            skill: skill,
            progress: progress,
            week: store.weekXpOf(skill.id),
            badgeSize: 60,
            subtitle: next == null
                ? '${progress.level} уровень, ${progress.rank.label}'
                : '${progress.level} уровень, ${progress.rank.label}. '
                      '${next.label} с ${next.level}-го',
          ),
          for (final (i, s) in subskills.indexed)
            _Branch(
              isLast: i == subskills.length - 1,
              child: _LevelRow(
                skill: s,
                progress: store.progressOf(s.id),
                week: store.weekXpOf(s.id),
                badgeSize: 40,
                subtitle: '${store.progressOf(s.id).level} уровень',
              ),
            ),
          const SizedBox(height: 10),
          Padding(
            padding: EdgeInsets.only(left: subskills.isEmpty ? 0 : 44),
            child: TextButton.icon(
              onPressed: () => showSkillDialog(context, store, parent: skill),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Поднавык'),
              style: TextButton.styleFrom(foregroundColor: p.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _LevelRow extends StatelessWidget {
  const _LevelRow({
    required this.skill,
    required this.progress,
    required this.week,
    required this.badgeSize,
    required this.subtitle,
  });

  final Skill skill;
  final LevelProgress progress;
  final int week;
  final double badgeSize;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final muted = TextStyle(fontSize: 13, color: p.muted);
    return Row(
      children: [
        LevelBadge(skill: skill, progress: progress, size: badgeSize),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      skill.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (week > 0)
                    Text('+${formatNumber(week)} за неделю', style: muted),
                ],
              ),
              Text(subtitle, style: muted),
              const SizedBox(height: 8),
              LevelBar(color: p.of(skill), progress: progress),
            ],
          ),
        ),
      ],
    );
  }
}

/// Ветка дерева: линия от навыка к поднавыку.
class _Branch extends StatelessWidget {
  const _Branch({required this.isLast, required this.child});

  final bool isLast;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _BranchPainter(color: context.palette.axis, isLast: isLast),
    child: Padding(
      padding: const EdgeInsets.only(left: 52, top: 18),
      child: child,
    ),
  );
}

class _BranchPainter extends CustomPainter {
  _BranchPainter({required this.color, required this.isLast});

  final Color color;
  final bool isLast;

  @override
  void paint(Canvas canvas, Size size) {
    const x = 30.0;
    const radius = 10.0;
    final middle = 18 + (size.height - 18) / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawPath(
      Path()
        ..moveTo(x, 6)
        ..lineTo(x, middle - radius)
        ..quadraticBezierTo(x, middle, x + radius, middle)
        ..lineTo(46, middle),
      paint,
    );
    if (!isLast) {
      canvas.drawLine(
        Offset(x, middle - radius),
        Offset(x, size.height + 6),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BranchPainter old) =>
      old.color != color || old.isLast != isLast;
}
