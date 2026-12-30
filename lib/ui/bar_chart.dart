import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../logic/format.dart';
import 'theme.dart';

class ChartSegment {
  const ChartSegment(this.name, this.color, this.value);

  final String name;
  final Color color;
  final Duration value;
}

class ChartBar {
  const ChartBar({
    required this.label,
    required this.title,
    required this.segments,
  });

  /// Короткая подпись под столбиком.
  final String label;

  /// Полная подпись для подсказки и таблицы.
  final String title;
  final List<ChartSegment> segments;

  Duration get total =>
      segments.fold(Duration.zero, (sum, s) => sum + s.value);
}

/// Столбики времени, сложенные из навыков. Подсказка появляется при наведении,
/// касании и по стрелкам на клавиатуре.
class TimeBarChart extends StatefulWidget {
  const TimeBarChart({super.key, required this.bars, this.height = 240});

  final List<ChartBar> bars;
  final double height;

  @override
  State<TimeBarChart> createState() => _TimeBarChartState();
}

class _TimeBarChartState extends State<TimeBarChart> {
  static const _axisWidth = 52.0;
  static const _labelBand = 26.0;

  int? _active;

  @override
  void didUpdateWidget(TimeBarChart old) {
    super.didUpdateWidget(old);
    // Сменился период: выбранный столбик теперь означает другое время.
    if (old.bars.length != widget.bars.length ||
        old.bars.first.title != widget.bars.first.title) {
      _active = null;
    }
  }

  void _pointAt(Offset position, double width) {
    final slot = (width - _axisWidth) / widget.bars.length;
    final i = ((position.dx - _axisWidth) / slot).floor();
    final next = i < 0 || i >= widget.bars.length ? null : i;
    if (next != _active) setState(() => _active = next);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final last = widget.bars.length - 1;
    setState(() => _active = ((_active ?? last + 1) + step).clamp(0, last));
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Focus(
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        if (!focused) setState(() => _active = null);
      },
      child: SizedBox(
        height: widget.height,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final active = _active;
            final slot = (width - _axisWidth) / widget.bars.length;
            return MouseRegion(
              onHover: (e) => _pointAt(e.localPosition, width),
              onExit: (_) => setState(() => _active = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (e) {
                  final before = _active;
                  _pointAt(e.localPosition, width);
                  // Пальцем подсказку убирает повторное касание.
                  if (e.kind == PointerDeviceKind.touch && before == _active) {
                    setState(() => _active = null);
                  }
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _BarChartPainter(
                          bars: widget.bars,
                          active: active,
                          palette: p,
                          axisWidth: _axisWidth,
                          labelBand: _labelBand,
                          textStyle: DefaultTextStyle.of(
                            context,
                          ).style.copyWith(fontSize: 12, color: p.muted),
                          textScaler: MediaQuery.textScalerOf(context),
                        ),
                      ),
                    ),
                    if (active != null)
                      _tooltip(
                        context,
                        widget.bars[active],
                        center: _axisWidth + slot * (active + 0.5),
                        width: width,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _tooltip(
    BuildContext context,
    ChartBar bar, {
    required double center,
    required double width,
  }) {
    const boxWidth = 210.0;
    final p = context.palette;
    // Подсказка встаёт сбоку от столбика и не закрывает его.
    final right = center + 18 + boxWidth <= width;
    final left = right ? center + 18 : max(0.0, center - 18 - boxWidth);
    final segments = bar.segments
        .where((s) => s.value > Duration.zero)
        .toList()
        .reversed;
    return Positioned(
      left: left,
      top: 0,
      width: boxWidth,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.line),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.12),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(bar.title, style: TextStyle(fontSize: 12, color: p.muted)),
              Text(
                formatDuration(bar.total),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (bar.segments.length > 1 && segments.isNotEmpty) ...[
                const SizedBox(height: 6),
                for (final s in segments)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Row(
                      children: [
                        Container(width: 10, height: 3, color: s.color),
                        const SizedBox(width: 6),
                        Text(
                          formatDuration(s.value),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            s.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: p.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Шаг сетки, при котором до [maximum] получается не больше четырёх делений.
Duration axisStep(Duration maximum) {
  const minutes = [
    5, 10, 15, 30, 60, 120, 180, 300, 600, 1200, 1800, 3000, 6000, 12000, //
  ];
  for (final m in minutes) {
    if (maximum.inSeconds <= m * 60 * 4) return Duration(minutes: m);
  }
  return Duration(hours: (maximum.inSeconds / 3600 / 4).ceil());
}

class _BarChartPainter extends CustomPainter {
  _BarChartPainter({
    required this.bars,
    required this.active,
    required this.palette,
    required this.axisWidth,
    required this.labelBand,
    required this.textStyle,
    required this.textScaler,
  });

  final List<ChartBar> bars;
  final int? active;
  final Palette palette;
  final double axisWidth;
  final double labelBand;
  final TextStyle textStyle;
  final TextScaler textScaler;

  TextPainter _text(String s) => TextPainter(
    text: TextSpan(text: s, style: textStyle),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
  )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    const topPadding = 8.0;
    final baseline = size.height - labelBand;
    final plotHeight = baseline - topPadding;

    final highest = bars.fold(
      Duration.zero,
      (m, b) => b.total > m ? b.total : m,
    );
    final step = axisStep(highest);
    final tickCount = max(1, (highest.inSeconds / step.inSeconds).ceil());
    final top = step * tickCount;

    for (var i = 0; i <= tickCount; i++) {
      final y = baseline - plotHeight * i / tickCount;
      canvas.drawLine(
        Offset(axisWidth, y),
        Offset(size.width, y),
        Paint()
          ..color = i == 0 ? palette.axis : palette.line
          ..strokeWidth = 1,
      );
      final label = _text(i == 0 ? '0' : formatDuration(step * i));
      label.paint(
        canvas,
        Offset(axisWidth - 8 - label.width, y - label.height / 2),
      );
    }

    final slot = (size.width - axisWidth) / bars.length;
    final barWidth = min(24.0, max(2.0, slot * 0.62));

    for (var i = 0; i < bars.length; i++) {
      final center = axisWidth + slot * (i + 0.5);
      if (i == active) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              center - slot / 2,
              topPadding,
              center + slot / 2,
              baseline,
            ),
            const Radius.circular(6),
          ),
          Paint()..color = palette.ink.withValues(alpha: 0.06),
        );
      }
      _paintBar(canvas, bars[i], center, barWidth, baseline, (d) {
        return plotHeight * d.inSeconds / top.inSeconds;
      });
    }

    _paintLabels(canvas, slot, baseline);
  }

  void _paintBar(
    Canvas canvas,
    ChartBar bar,
    double center,
    double width,
    double baseline,
    double Function(Duration) heightOf,
  ) {
    final segments = bar.segments
        .where((s) => s.value > Duration.zero)
        .toList();
    var bottom = baseline;
    for (var i = 0; i < segments.length; i++) {
      final isTop = i == segments.length - 1;
      final height = heightOf(segments[i].value);
      // Просвет в 2 пикселя отделяет навыки друг от друга.
      final gap = isTop || height < 4 ? 0.0 : 2.0;
      final visible = Rect.fromLTRB(
        center - width / 2,
        bottom - max(height, 1) + gap,
        center + width / 2,
        bottom,
      );
      final radius = isTop
          ? Radius.circular(min(4, min(width / 2, visible.height)))
          : Radius.zero;
      canvas.drawRRect(
        RRect.fromRectAndCorners(visible, topLeft: radius, topRight: radius),
        Paint()..color = segments[i].color,
      );
      bottom -= height;
    }
  }

  void _paintLabels(Canvas canvas, double slot, double baseline) {
    final painters = [for (final b in bars) _text(b.label)];
    final widest = painters.fold(0.0, (m, t) => max(m, t.width));
    // Подписываем каждый k-й столбик, считая от последнего, чтобы подписи не
    // налезали друг на друга.
    final every = max(1, ((widest + 10) / slot).ceil());
    for (var i = bars.length - 1; i >= 0; i -= every) {
      final t = painters[i];
      final center = axisWidth + slot * (i + 0.5);
      final x = min(
        center - t.width / 2,
        axisWidth + slot * bars.length - t.width,
      );
      t.paint(canvas, Offset(x, baseline + 7));
    }
  }

  @override
  bool shouldRepaint(_BarChartPainter old) => true;
}
