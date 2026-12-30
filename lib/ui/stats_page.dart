import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../logic/days.dart';
import '../logic/format.dart';
import '../logic/stats.dart';
import 'bar_chart.dart';
import 'theme.dart';
import 'widgets.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.store});

  final AppStore store;

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  Period _period = Period.week;
  String? _skillId;
  bool _asTable = false;

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final skill = _skillId == null ? null : store.skillById(_skillId!);
    final report = buildReport(
      period: _period,
      today: store.today,
      totals: store.statsTotals(skill?.id),
      goalFor: (day) => skill == null
          ? store.totalGoalFor(day)
          : store.goalFor(skill.id, day),
    );

    return PageBody(
      children: [
        const PageTitle('Статистика'),
        const SizedBox(height: 20),
        _Filters(
          store: store,
          period: _period,
          skill: skill,
          onPeriod: (p) => setState(() => _period = p),
          onSkill: (id) => setState(() => _skillId = id),
        ),
        const SizedBox(height: 14),
        _Numbers(
          report: report,
          allTime: store.allTimeFor(skill?.id),
        ),
        const SizedBox(height: 14),
        _ChartPanel(
          store: store,
          report: report,
          skill: skill,
          asTable: _asTable,
          onToggle: () => setState(() => _asTable = !_asTable),
        ),
        if (report.total > Duration.zero &&
            (skill == null || store.subskillsOf(skill.id).isNotEmpty)) ...[
          const SizedBox(height: 14),
          _BreakdownPanel(
            store: store,
            report: report,
            skill: skill,
            onSkill: (id) => setState(() => _skillId = id),
          ),
        ],
      ],
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.store,
    required this.period,
    required this.skill,
    required this.onPeriod,
    required this.onSkill,
  });

  final AppStore store;
  final Period period;
  final Skill? skill;
  final ValueChanged<Period> onPeriod;
  final ValueChanged<String?> onSkill;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Wrap(
      spacing: 14,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<Period>(
            showSelectedIcon: false,
            segments: [
              for (final v in Period.values)
                ButtonSegment(value: v, label: Text(v.label)),
            ],
            selected: {period},
            onSelectionChanged: (s) => onPeriod(s.first),
          ),
        ),
        Container(
          height: 42,
          padding: const EdgeInsets.only(left: 14, right: 8),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.line),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String?>(
              value: skill?.id,
              borderRadius: BorderRadius.circular(12),
              dropdownColor: p.surface,
              items: [
                const DropdownMenuItem(value: null, child: Text('Все навыки')),
                for (final s in store.allSkills)
                  DropdownMenuItem(
                    value: s.id,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s.parentId != null) const SizedBox(width: 20),
                        Icon(iconOf(s), size: 18, color: p.of(s)),
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(s.name, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                  ),
              ],
              onChanged: onSkill,
            ),
          ),
        ),
      ],
    );
  }
}

class _Numbers extends StatelessWidget {
  const _Numbers({
    required this.report,
    required this.allTime,
  });

  final StatsReport report;
  final Duration allTime;

  String get _comparison {
    if (report.previousTotal == Duration.zero) {
      return 'За всё время ${formatDuration(allTime)}';
    }
    final days = daysBetween(report.from, report.to) + 1;
    final before = 'за $days ${plural(days, 'день', 'дня', 'дней')} до этого';
    final diff = report.total - report.previousTotal;
    if (diff.inMinutes == 0) return 'Столько же, сколько $before';
    return 'На ${formatDuration(diff.abs())} '
        '${diff.isNegative ? 'меньше' : 'больше'}, чем $before';
  }

  @override
  Widget build(BuildContext context) {
    final days = report.countedDays;
    final tiles = [
      StatTile(
        label: 'Всего',
        value: formatDuration(report.total),
        note: _comparison,
      ),
      StatTile(
        label: 'В среднем за день',
        value: formatDuration(report.averagePerDay),
        note: days == 0
            ? 'Пока нет записей'
            : 'За $days ${plural(days, 'день', 'дня', 'дней')}',
      ),
      StatTile(
        label: 'Дней с занятиями',
        value: '${report.activeDays}',
        note: days == 0 ? 'Пока нет записей' : 'Из $days',
      ),
      StatTile(
        label: 'Цель выполнена',
        value: report.goalDays == 0
            ? '—'
            : '${report.goalMetDays} из ${report.goalDays}',
        note: report.goalDays == 0 ? 'Целей не было' : 'Дни, когда была цель',
      ),
    ];
    return TileRow(tiles: tiles, columnsWhenWide: 4, columnsWhenNarrow: 2);
  }
}

class _ChartPanel extends StatelessWidget {
  const _ChartPanel({
    required this.store,
    required this.report,
    required this.skill,
    required this.asTable,
    required this.onToggle,
  });

  /// Больше стольких навыков в одном столбике не различить, остальные
  /// складываются в «Другие».
  static const _maxSeries = 7;

  final AppStore store;
  final StatsReport report;
  final Skill? skill;
  final bool asTable;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final used = store.allSkills
        .where((s) => (report.bySkill[s.id] ?? Duration.zero) > Duration.zero)
        .toList();
    final ranked = [...used]
      ..sort((a, b) => report.bySkill[b.id]!.compareTo(report.bySkill[a.id]!));
    final shownIds = {for (final s in ranked.take(_maxSeries)) s.id};
    // Порядок в столбике постоянный, а не по величине: так навык не прыгает.
    final shown = used.where((s) => shownIds.contains(s.id)).toList();
    final others = used.where((s) => !shownIds.contains(s.id)).toList();

    final bars = [
      for (final b in report.buckets)
        ChartBar(
          label: _label(b),
          title: _title(b),
          segments: [
            for (final s in shown)
              ChartSegment(
                _nameIn(skill, s),
                p.of(s),
                b.bySkill[s.id] ?? Duration.zero,
              ),
            if (others.isNotEmpty)
              ChartSegment(
                'Другие',
                p.muted,
                sumOf(others.map((s) => b.bySkill[s.id] ?? Duration.zero)),
              ),
          ],
        ),
    ];

    return Panel(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      switch (report.bucketSize) {
                        BucketSize.day => 'Время по дням',
                        BucketSize.week => 'Время по неделям',
                        BucketSize.month => 'Время по месяцам',
                      },
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      [
                        if (skill != null) store.fullNameOf(skill!),
                        formatRange(report.from, report.to),
                      ].join(', '),
                      style: TextStyle(fontSize: 13, color: p.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: asTable ? 'Показать графиком' : 'Показать таблицей',
                onPressed: onToggle,
                icon: Icon(
                  asTable ? Icons.bar_chart_rounded : Icons.table_rows_rounded,
                  color: p.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (report.total == Duration.zero)
            SizedBox(
              height: 200,
              child: Center(
                child: Text(
                  'За этот период занятий не было',
                  style: TextStyle(color: p.muted),
                ),
              ),
            )
          else if (asTable)
            _BarsTable(bars: bars)
          else ...[
            TimeBarChart(bars: bars),
            if (used.length > 1) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  for (final s in shown)
                    ColorKey(color: p.of(s), label: _nameIn(skill, s)),
                  if (others.isNotEmpty)
                    ColorKey(color: p.muted, label: 'Другие'),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  String _label(Bucket b) => switch (report.period) {
    Period.week => formatWeekday(b.start),
    Period.year => formatShortMonth(b.start),
    _ => formatShortDay(b.start),
  };

  String _title(Bucket b) => switch (report.bucketSize) {
    BucketSize.day => formatFullDay(b.start),
    BucketSize.week => formatRange(b.start, b.end),
    BucketSize.month => formatMonth(b.start),
  };
}

/// Те же данные, что на графике, числами.
class _BarsTable extends StatelessWidget {
  const _BarsTable({required this.bars});

  final List<ChartBar> bars;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      children: [
        for (final bar in bars.reversed) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(bar.title),
                      if (bar.segments.length > 1 && bar.total > Duration.zero)
                        Text(
                          [
                            for (final s in bar.segments)
                              if (s.value > Duration.zero)
                                '${s.name} ${formatDuration(s.value)}',
                          ].join(', '),
                          style: TextStyle(fontSize: 13, color: p.muted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Text(
                  formatDuration(bar.total),
                  style: TextStyle(
                    fontFeatures: tabularFigures,
                    fontWeight: FontWeight.w600,
                    color: bar.total == Duration.zero ? p.muted : p.ink,
                  ),
                ),
              ],
            ),
          ),
          if (bar != bars.first) const Divider(),
        ],
      ],
    );
  }
}

/// Название строки внутри выбранного навыка: его собственное время, без
/// поднавыков, это общие занятия.
String _nameIn(Skill? scope, Skill skill) =>
    scope?.id == skill.id && skill.parentId == null
    ? 'Общие занятия'
    : skill.name;

/// Навыки или поднавыки по убыванию времени. Нажатие открывает статистику.
class _BreakdownPanel extends StatelessWidget {
  const _BreakdownPanel({
    required this.store,
    required this.report,
    required this.skill,
    required this.onSkill,
  });

  final AppStore store;
  final StatsReport report;
  final Skill? skill;
  final ValueChanged<String> onSkill;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rows = [
      for (final s in store.allSkills)
        if ((report.bySkill[s.id] ?? Duration.zero) > Duration.zero)
          (s, report.bySkill[s.id]!),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final total = report.total.inSeconds;

    return Panel(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              skill == null ? 'По навыкам' : 'По поднавыкам',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final (s, spent) in rows)
            InkWell(
              onTap: s.id == skill?.id ? null : () => onSkill(s.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    SkillBadge(s, size: 36),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _nameIn(skill, s),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                formatDuration(spent),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              SizedBox(
                                width: 52,
                                child: Text(
                                  total == 0
                                      ? ''
                                      : '${(spent.inSeconds * 100 / total).round()}%',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    color: p.muted,
                                    fontFeatures: tabularFigures,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          SegmentedProgress(
                            height: 6,
                            goal: rows.first.$2,
                            parts: [(p.of(s), spent)],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
