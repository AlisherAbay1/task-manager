import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../logic/format.dart';
import '../logic/levels.dart';
import 'theme.dart';

/// Карточка со скруглёнными углами и тонкой рамкой.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
  });

  final Widget child;
  final EdgeInsets padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: color ?? p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.line),
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

/// Прокручиваемая страница с ограниченной шириной.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 640;
    return SingleChildScrollView(
      padding: narrow
          ? const EdgeInsets.fromLTRB(16, 8, 16, 20)
          : const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600),
  );
}

class SkillBadge extends StatelessWidget {
  const SkillBadge(this.skill, {super.key, this.size = 44});

  final Skill skill;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = context.palette.of(skill);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(iconOf(skill), color: color, size: size * 0.52),
    );
  }
}

/// Полоса прогресса из отрезков разного цвета.
class SegmentedProgress extends StatelessWidget {
  const SegmentedProgress({
    super.key,
    required this.parts,
    required this.goal,
    this.height = 8,
  });

  final List<(Color, Duration)> parts;

  /// Полная длина полосы. Если сделано больше, полоса просто заполнена.
  final Duration goal;
  final double height;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(double.infinity, height),
    painter: _SegmentedProgressPainter(
      parts: parts,
      goal: goal,
      track: context.palette.line,
    ),
  );
}

class _SegmentedProgressPainter extends CustomPainter {
  _SegmentedProgressPainter({
    required this.parts,
    required this.goal,
    required this.track,
  });

  final List<(Color, Duration)> parts;
  final Duration goal;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(size.height / 2),
      ),
    );
    canvas.drawRect(Offset.zero & size, Paint()..color = track);

    final done = parts.fold(0, (sum, part) => sum + part.$2.inSeconds);
    final whole = goal.inSeconds > done ? goal.inSeconds : done;
    if (whole == 0) return;

    var x = 0.0;
    for (final (i, (color, d)) in parts.indexed) {
      final width = size.width * d.inSeconds / whole;
      // Два пикселя между отрезками отделяют соседние навыки.
      final isLast = i == parts.length - 1;
      final visible = !isLast && width > 3 ? width - 2 : width;
      canvas.drawRect(
        Rect.fromLTWH(x, 0, visible, size.height),
        Paint()..color = color,
      );
      x += width;
    }
  }

  @override
  bool shouldRepaint(_SegmentedProgressPainter old) => true;
}

/// Подпись с цветной меткой навыка.
class ColorKey extends StatelessWidget {
  const ColorKey({super.key, required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: context.palette.muted),
        ),
      ),
    ],
  );
}

/// Значок навыка с уровнем. Кольцо показывает путь до следующего.
class LevelBadge extends StatelessWidget {
  const LevelBadge({
    super.key,
    required this.skill,
    required this.progress,
    this.size = 48,
  });

  final Skill skill;
  final LevelProgress progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = p.of(skill);
    return Semantics(
      label: '${progress.level} уровень',
      child: ExcludeSemantics(
        child: SizedBox.square(
          dimension: size,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                value: progress.fraction,
                strokeWidth: size >= 44 ? 4 : 3,
                strokeCap: StrokeCap.round,
                color: color,
                backgroundColor: color.withValues(alpha: 0.18),
              ),
              Icon(iconOf(skill), color: color, size: size * 0.46),
              Positioned(
                right: -5,
                bottom: -4,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: p.ink,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.surface, width: 2),
                  ),
                  child: Text(
                    '${progress.level}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: p.surface,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Полоса опыта внутри уровня и сколько осталось заниматься.
class LevelBar extends StatelessWidget {
  const LevelBar({super.key, required this.color, required this.progress});

  final Color color;
  final LevelProgress progress;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 13, color: context.palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedProgress(
          height: 6,
          goal: Duration(minutes: progress.cost),
          parts: [
            if (progress.gained > 0)
              (color, Duration(minutes: progress.gained)),
          ],
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Expanded(
              child: Text(
                'До ${progress.level + 1} уровня '
                '${formatDuration(progress.left)}',
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            Text(
              '${progress.gained} / ${progress.cost}',
              style: style.copyWith(fontFeatures: tabularFigures),
            ),
          ],
        ),
      ],
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    required this.note,
  });

  final String label;
  final String value;
  final String note;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 13, color: context.palette.muted);
    return Panel(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: muted),
          const SizedBox(height: 6),
          FittedBox(
            child: Text(
              value,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 4),
          Text(note, style: muted),
        ],
      ),
    );
  }
}

/// Плитки одинаковой высоты в несколько колонок.
class TileRow extends StatelessWidget {
  const TileRow({
    super.key,
    required this.tiles,
    required this.columnsWhenWide,
    required this.columnsWhenNarrow,
  });

  final List<Widget> tiles;
  final int columnsWhenWide;
  final int columnsWhenNarrow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      const gap = 14.0;
      final columns = constraints.maxWidth >= 760
          ? columnsWhenWide
          : columnsWhenNarrow;
      return Column(
        children: [
          for (var i = 0; i < tiles.length; i += columns) ...[
            if (i > 0) const SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + columns; j++) ...[
                    if (j > i) const SizedBox(width: gap),
                    Expanded(child: tiles[j]),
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
