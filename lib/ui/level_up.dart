import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../data/store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Показывает поверх [child] карточку, когда навык получает новый уровень.
///
/// Во время занятия окно часто свёрнуто, поэтому карточка ждёт, пока на неё
/// посмотрят: отсчёт до скрытия идёт, только когда приложение активно.
class LevelUpLayer extends StatefulWidget {
  const LevelUpLayer({super.key, required this.store, required this.child});

  final AppStore store;
  final Widget child;

  @override
  State<LevelUpLayer> createState() => _LevelUpLayerState();
}

class _LevelUpLayerState extends State<LevelUpLayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _visibleFor = Duration(seconds: 6);

  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  List<LevelUp> _shown = const [];
  Timer? _hide;

  bool get _active {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.store.levelUps.addListener(_receive);
    // Уровень мог появиться раньше экрана.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _receive();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.store.levelUps.removeListener(_receive);
    _hide?.cancel();
    _animation.dispose();
    super.dispose();
  }

  /// Окно хотя бы видно, пусть и не выбрано.
  bool get _visible =>
      _active ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _receive();
    if (_shown.isNotEmpty && _active) _play();
  }

  void _receive() {
    final ups = widget.store.levelUps.value;
    // Без экрана показывать некому: список подождёт в хранилище.
    if (ups.isEmpty || !_visible) return;
    widget.store.levelUps.value = const [];
    final fresh = {for (final up in ups) up.skill.id};
    setState(() {
      // Пока окно было свёрнуто, навык мог вырасти дважды: нужен последний
      // уровень.
      _shown = [..._shown.where((up) => !fresh.contains(up.skill.id)), ...ups];
    });
    _play();
  }

  void _play() {
    _hide?.cancel();
    if (!_active) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
    } else {
      _animation.forward(from: 0);
    }
    _hide = Timer(_visibleFor, _dismiss);
  }

  void _dismiss() {
    _hide?.cancel();
    setState(() => _shown = const []);
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (_shown.isNotEmpty)
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Center(
            child: _LevelUpCard(
              store: widget.store,
              ups: _shown,
              animation: _animation,
              onTap: _dismiss,
            ),
          ),
        ),
    ],
  );
}

class _LevelUpCard extends StatelessWidget {
  const _LevelUpCard({
    required this.store,
    required this.ups,
    required this.animation,
    required this.onTap,
  });

  final AppStore store;
  final List<LevelUp> ups;
  final Animation<double> animation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final appear = CurvedAnimation(
      parent: animation,
      curve: const Interval(0, 0.35, curve: Curves.easeOut),
    );
    final bounce = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.05, 0.7, curve: Curves.elasticOut),
    );
    return FadeTransition(
      opacity: appear,
      child: Material(
        color: p.surface,
        elevation: 12,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 28, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ups.length == 1 ? 'Новый уровень' : 'Новые уровни',
                    style: TextStyle(fontSize: 13, color: p.muted),
                  ),
                  for (final up in ups)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CustomPaint(
                            painter: _BurstPainter(
                              animation: animation,
                              color: p.of(up.skill),
                            ),
                            child: ScaleTransition(
                              scale: bounce,
                              child: LevelBadge(
                                skill: up.skill,
                                progress: up.progress,
                                size: 52,
                              ),
                            ),
                          ),
                          const SizedBox(width: 18),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  store.fullNameOf(up.skill),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  up.isNewRank
                                      ? '${up.progress.level} уровень, '
                                            'новое звание: '
                                            '${up.progress.rank.label}'
                                      : '${up.progress.level} уровень',
                                  style: TextStyle(color: p.muted),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Лучи, которые разлетаются от значка.
class _BurstPainter extends CustomPainter {
  _BurstPainter({required this.animation, required this.color})
    : super(repaint: animation);

  final Animation<double> animation;
  final Color color;

  static const _rays = 12;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOutCubic.transform(
      const Interval(0.1, 0.8).transform(animation.value),
    );
    if (t == 0 || t == 1) return;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final paint = Paint()
      ..color = color.withValues(alpha: 1 - t)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < _rays; i++) {
      final angle = 2 * pi * i / _rays;
      final direction = Offset(cos(angle), sin(angle));
      canvas.drawLine(
        center + direction * radius * (1 + 0.45 * t),
        center + direction * radius * (1.1 + 0.75 * t),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.color != color;
}
