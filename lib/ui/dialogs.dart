import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../logic/days.dart';
import '../logic/format.dart';
import 'theme.dart';

/// Создание навыка или правка существующего. С [parent] создаёт поднавык.
Future<void> showSkillDialog(
  BuildContext context,
  AppStore store, {
  Skill? skill,
  Skill? parent,
}) => showDialog(
  context: context,
  builder: (_) => _SkillDialog(store: store, skill: skill, parent: parent),
);

/// Цель на день: по навыку или общая, если [skill] не задан.
Future<void> showGoalDialog(
  BuildContext context,
  AppStore store, {
  Skill? skill,
}) => showDialog(
  context: context,
  builder: (_) => _GoalDialog(store: store, skill: skill),
);

Future<void> showAddTimeDialog(
  BuildContext context,
  AppStore store,
  Skill skill,
) => showDialog(
  context: context,
  builder: (_) => _AddTimeDialog(store: store, skill: skill),
);

Future<void> showEntriesDialog(
  BuildContext context,
  AppStore store,
  Skill skill,
) => showDialog(
  context: context,
  builder: (_) => _EntriesDialog(store: store, skill: skill),
);

Future<void> confirmDeleteSkill(
  BuildContext context,
  AppStore store,
  Skill skill,
) async {
  final spent = formatDuration(store.allTimeFor(skill.id));
  final parent = store.parentOf(skill);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Удалить «${skill.name}»?'),
      content: Text(
        parent == null
            ? 'Вместе с навыком пропадут его поднавыки, цели и всё записанное '
                  'время: $spent. Вернуть их будет нельзя.'
            : 'Пропадут уровень и опыт поднавыка. Его время ($spent) '
                  'останется в навыке «${parent.name}».',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: context.palette.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Удалить навсегда'),
        ),
      ],
    ),
  );
  if (confirmed == true) store.deleteSkill(skill);
}

/// Пока диалог был открыт, навык удалили на другом устройстве. Закрывает
/// диалог и говорит об этом: молча потерять введённое нельзя.
void _closeAsGone(BuildContext context, Skill skill) {
  final messenger = ScaffoldMessenger.of(context);
  Navigator.pop(context);
  messenger.showSnackBar(
    SnackBar(
      content: Text('Навык «${skill.name}» удалили на другом устройстве.'),
    ),
  );
}

class _SkillDialog extends StatefulWidget {
  const _SkillDialog({required this.store, this.skill, this.parent});

  final AppStore store;
  final Skill? skill;
  final Skill? parent;

  @override
  State<_SkillDialog> createState() => _SkillDialogState();
}

class _SkillDialogState extends State<_SkillDialog> {
  late final _name = TextEditingController(text: widget.skill?.name);
  late int _color =
      widget.skill?.color ??
      widget.store.nextColor(
        Palette.light.series.length,
        parentId: widget.parent?.id,
      );
  late String _icon =
      widget.skill?.icon ?? widget.parent?.icon ?? skillIcons.keys.first;

  String get _title {
    final parent = widget.parent;
    if (parent != null) return 'Поднавык: ${parent.name}';
    return widget.skill == null ? 'Новый навык' : 'Изменить';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final store = widget.store;
    if (widget.skill case final skill?) {
      // Остальное могло измениться, пока диалог был открыт.
      final current = store.skillById(skill.id);
      if (current == null) return _closeAsGone(context, skill);
      store.updateSkill(
        current.copyWith(name: name, color: _color, icon: _icon),
      );
    } else {
      final parent = widget.parent;
      final parentId = parent == null ? null : store.livingId(parent.id);
      if (parent != null && parentId == null) {
        return _closeAsGone(context, parent);
      }
      store.addSkill(
        name: name,
        color: _color,
        icon: _icon,
        parentId: parentId,
      );
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: Text(_title),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              TextField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 40,
                decoration: InputDecoration(
                  labelText: 'Название',
                  hintText: widget.parent == null
                      ? 'Например, музыка'
                      : 'Например, ритм',
                  counterText: '',
                ),
                onSubmitted: (_) => _save(),
              ),
              const _FieldLabel('Цвет'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < p.series.length; i++)
                    _Choice(
                      label: 'Цвет ${i + 1}',
                      selected: i == _color,
                      color: p.series[i],
                      onTap: () => setState(() => _color = i),
                      child: i == _color
                          ? const Icon(
                              Icons.check_rounded,
                              color: Colors.white,
                              size: 20,
                            )
                          : null,
                    ),
                ],
              ),
              const _FieldLabel('Значок'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final MapEntry(:key, :value) in skillIcons.entries)
                    _Choice(
                      label: 'Значок $key',
                      selected: key == _icon,
                      color: key == _icon
                          ? p.series[_color].withValues(alpha: 0.18)
                          : p.page,
                      onTap: () => setState(() => _icon = key),
                      child: Icon(
                        value,
                        size: 20,
                        color: key == _icon ? p.series[_color] : p.muted,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        ListenableBuilder(
          listenable: _name,
          builder: (_, _) => FilledButton(
            onPressed: _name.text.trim().isEmpty ? null : _save,
            child: Text(widget.skill == null ? 'Создать' : 'Сохранить'),
          ),
        ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(
      text,
      style: TextStyle(fontSize: 13, color: context.palette.muted),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
    this.child,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    selected: selected,
    child: Material(
      color: color,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: SizedBox(width: 38, height: 38, child: child),
      ),
    ),
  );
}

/// Выбор длительности кнопками «−/+» и готовыми вариантами.
class DurationPicker extends StatelessWidget {
  const DurationPicker({
    super.key,
    required this.minutes,
    required this.onChanged,
    required this.max,
  });

  final int minutes;
  final int max;
  final ValueChanged<int> onChanged;

  static const _step = 5;
  static const _presets = [15, 30, 45, 60, 90, 120, 180, 240];

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Row(
        children: [
          IconButton.outlined(
            tooltip: 'Меньше на $_step минут',
            onPressed: minutes > _step
                ? () => onChanged(minutes - _step)
                : null,
            icon: const Icon(Icons.remove_rounded),
          ),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                formatDuration(Duration(minutes: minutes)),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          IconButton.outlined(
            tooltip: 'Больше на $_step минут',
            onPressed: minutes + _step <= max
                ? () => onChanged(minutes + _step)
                : null,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          for (final m in _presets)
            if (m <= max)
              ChoiceChip(
                label: Text(formatDuration(Duration(minutes: m))),
                selected: m == minutes,
                showCheckmark: false,
                onSelected: (_) => onChanged(m),
              ),
        ],
      ),
    ],
  );
}

class _GoalDialog extends StatefulWidget {
  const _GoalDialog({required this.store, this.skill});

  final AppStore store;
  final Skill? skill;

  @override
  State<_GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<_GoalDialog> {
  late final Goal? _current = widget.store.goalRowFor(
    widget.skill?.id,
    widget.store.today,
  );
  late final bool _hasGoal = (_current?.minutes ?? 0) > 0;
  late int _minutes = _hasGoal ? _current!.minutes : 60;
  late GoalKind _kind = _hasGoal ? _current!.kind : GoalKind.day;

  void _save(int minutes) {
    final skill = widget.skill;
    final saved = widget.store.setGoal(skill?.id, minutes, _kind);
    if (!saved && skill != null) return _closeAsGone(context, skill);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final skill = widget.skill;
    return AlertDialog(
      title: Text(skill == null ? 'Общая цель на день' : 'Цель: ${skill.name}'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 8),
              DurationPicker(
                minutes: _minutes,
                max: 16 * 60,
                onChanged: (m) => setState(() => _minutes = m),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<GoalKind>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: GoalKind.day,
                      label: Text('Только сегодня'),
                    ),
                    ButtonSegment(
                      value: GoalKind.daily,
                      label: Text('Каждый день'),
                    ),
                  ],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
                ),
              ),
              if (skill == null) ...[
                const SizedBox(height: 14),
                Text(
                  'Без общей цели складываются цели отдельных навыков.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: context.palette.muted),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_hasGoal)
          TextButton(
            onPressed: () => _save(0),
            child: const Text('Убрать цель'),
          )
        else
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
        FilledButton(
          onPressed: () => _save(_minutes),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}

class _AddTimeDialog extends StatefulWidget {
  const _AddTimeDialog({required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  @override
  State<_AddTimeDialog> createState() => _AddTimeDialogState();
}

class _AddTimeDialogState extends State<_AddTimeDialog> {
  late DateTime _day = widget.store.today;
  int _minutes = 30;

  Future<void> _pickDay() async {
    final today = widget.store.today;
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(today.year - 5),
      lastDate: today,
    );
    if (picked != null) setState(() => _day = dayOf(picked));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Добавить время: ${widget.skill.name}'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            DurationPicker(
              minutes: _minutes,
              max: 12 * 60,
              onChanged: (m) => setState(() => _minutes = m),
            ),
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: _pickDay,
              icon: const Icon(Icons.calendar_today_rounded, size: 18),
              label: Text(
                _day == widget.store.today ? 'Сегодня' : formatFullDay(_day),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(
        onPressed: () {
          final added = widget.store.addManualTime(
            widget.skill.id,
            _day,
            Duration(minutes: _minutes),
          );
          if (!added) return _closeAsGone(context, widget.skill);
          Navigator.pop(context);
        },
        child: const Text('Добавить'),
      ),
    ],
  );
}

class _EntriesDialog extends StatefulWidget {
  const _EntriesDialog({required this.store, required this.skill});

  final AppStore store;
  final Skill skill;

  @override
  State<_EntriesDialog> createState() => _EntriesDialogState();
}

class _EntriesDialogState extends State<_EntriesDialog> {
  /// Снимок на момент открытия: удалённая запись остаётся в списке, чтобы её
  /// можно было вернуть.
  late final List<TimeEntry> _entries = widget.store.entriesOf(widget.skill.id);
  final _deleted = <String>{};

  void _toggle(TimeEntry entry) {
    if (!_deleted.contains(entry.id)) {
      widget.store.deleteEntry(entry);
      setState(() => _deleted.add(entry.id));
    } else if (widget.store.restoreEntry(entry)) {
      setState(() => _deleted.remove(entry.id));
    } else {
      _closeAsGone(context, widget.skill);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AlertDialog(
      title: Text('Записи: ${widget.skill.name}'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: _entries.isEmpty
            ? Center(
                child: Text(
                  'Записей пока нет',
                  style: TextStyle(color: p.muted),
                ),
              )
            : ListView.builder(
                itemCount: _entries.length,
                itemBuilder: (context, i) {
                  final e = _entries[i];
                  final gone = _deleted.contains(e.id);
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      _describeDuration(e.duration),
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: gone ? p.muted : p.ink,
                        decoration: gone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    subtitle: Text(
                      '${_partOf(e)}'
                      '${formatDayRelativeTo(e.start, widget.store.today)}, '
                      '${e.manual ? 'добавлено вручную' : '${formatTime(e.start)} – ${formatTime(e.end)}'}',
                      style: TextStyle(color: p.muted),
                    ),
                    trailing: gone
                        ? TextButton(
                            onPressed: () => _toggle(e),
                            child: const Text('Вернуть'),
                          )
                        : IconButton(
                            tooltip: 'Удалить запись',
                            onPressed: () => _toggle(e),
                            icon: const Icon(Icons.delete_outline_rounded),
                          ),
                  );
                },
              ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Готово'),
        ),
      ],
    );
  }

  /// «Ритм, » для записи поднавыка в списке записей навыка.
  String _partOf(TimeEntry e) {
    if (e.skillId == widget.skill.id) return '';
    final part = widget.store.skillById(e.skillId);
    return part == null ? '' : '${part.name}, ';
  }

  static String _describeDuration(Duration d) =>
      d.inMinutes == 0 ? '${d.inSeconds} сек' : formatDuration(d);
}

/// Правила опыта, уровней и серии.
Future<void> showXpRulesDialog(BuildContext context) {
  Widget rule(String title, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(text, style: TextStyle(color: context.palette.muted)),
      ],
    ),
  );

  return showDialog(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Как растут навыки'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              rule(
                'Опыт',
                'Одна минута занятий даёт 1 опыт. Бонусов и штрафов нет.',
              ),
              rule(
                'Занимаешься поднавыком',
                'Опыт полностью получают и поднавык, и сам навык.',
              ),
              rule(
                'Занимаешься самим навыком',
                'Навык получает весь опыт, а поднавыки по доле. Время делится '
                    'на все поднавыки и ещё одну часть. Если их четыре, 20 '
                    'минут дадут каждому 4 опыта.',
              ),
              rule(
                'Уровни',
                'Второй уровень через 30 минут, каждый следующий на 30 минут '
                    'дольше, но не больше 10 часов.',
              ),
              rule(
                'Серия',
                'Считает дни с занятиями. Один пропущенный день её не рвёт, '
                    'рвут только два подряд.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Понятно'),
        ),
      ],
    ),
  );
}
