import 'dart:async';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../data/models.dart';
import '../data/store.dart';
import '../logic/format.dart';
import '../phone/phone.dart';
import '../sync/sync_service.dart';
import 'growth_page.dart';
import 'level_up.dart';
import 'stats_page.dart';
import 'sync_dialog.dart';
import 'theme.dart';
import 'today_page.dart';

class SkillTimerApp extends StatefulWidget {
  const SkillTimerApp({
    super.key,
    required this.store,
    this.sync,
    this.openPage,
    this.phone,
  });

  final AppStore store;

  /// `null` там, где синхронизации пока нет.
  final SyncService? sync;
  final void Function(Uri)? openPage;

  /// Есть только на телефоне.
  final PhoneLink? phone;

  @override
  State<SkillTimerApp> createState() => _SkillTimerAppState();
}

class _SkillTimerAppState extends State<SkillTimerApp> {
  Timer? _clock;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final phone = widget.phone;
    // На телефоне программа может работать и без экрана: тогда считать
    // секунды незачем. Но экран мог открыться и раньше, пока читалась база, и
    // второй раз об этом не сообщат.
    if (phone == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      _startClock();
    }
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _startClock();
        widget.sync?.onResumed();
      },
      onHide: phone == null
          ? null
          : () {
              _clock?.cancel();
              _clock = null;
              widget.store.saveHeartbeat();
              phone.onHidden();
            },
      onExitRequested: () async {
        widget.store.saveHeartbeat();
        await widget.sync?.flush();
        return AppExitResponse.exit;
      },
    );
    widget.sync?.start();
  }

  void _startClock() {
    if (_clock != null) return;
    widget.store.tick();
    _clock = Timer.periodic(
      const Duration(seconds: 1),
      (_) => widget.store.tick(),
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    _lifecycle.dispose();
    widget.sync?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) => MaterialApp(
      title: 'Навыки',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: _themeMode(widget.store),
      locale: const Locale('ru'),
      supportedLocales: const [Locale('ru')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomeShell(
        store: widget.store,
        sync: widget.sync,
        openPage: widget.openPage,
      ),
    ),
  );
}

ThemeMode _themeMode(AppStore store) => ThemeMode.values.firstWhere(
  (m) => m.name == store.setting('theme'),
  orElse: () => ThemeMode.system,
);

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.store, this.sync, this.openPage});

  final AppStore store;
  final SyncService? sync;
  final void Function(Uri)? openPage;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _page = 0;
  bool _gapDialogOpen = false;

  static const _destinations = [
    (Icons.today_rounded, 'Сегодня'),
    (Icons.trending_up_rounded, 'Развитие'),
    (Icons.bar_chart_rounded, 'Статистика'),
  ];

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_askAboutGap);
    WidgetsBinding.instance.addPostFrameCallback((_) => _askAboutGap());
  }

  @override
  void dispose() {
    widget.store.removeListener(_askAboutGap);
    super.dispose();
  }

  Future<void> _askAboutGap() async {
    final store = widget.store;
    final gap = store.gap;
    if (gap == null || _gapDialogOpen || !mounted) return;
    _gapDialogOpen = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GapDialog(store: store, gap: gap),
    );
    _gapDialogOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final p = context.palette;
    final size = MediaQuery.sizeOf(context);
    // Повёрнутый телефон широкий, но боковая панель в него не помещается.
    final wide = size.width >= 640 && size.height >= 480;
    final controls = [
      if (widget.sync case final sync?)
        SyncButton(sync: sync, openPage: widget.openPage ?? (_) {}),
      _ThemeButton(store: store),
    ];
    final page = SafeArea(
      child: LevelUpLayer(
        store: store,
        child: switch (_page) {
          0 => TodayPage(store: store),
          1 => GrowthPage(store: store),
          _ => StatsPage(store: store),
        },
      ),
    );

    if (!wide) {
      return Scaffold(
        appBar: AppBar(
          title: Text(
            'Навыки',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: p.muted,
            ),
          ),
          toolbarHeight: 48,
          backgroundColor: p.page,
          scrolledUnderElevation: 0,
          actions: [...controls, const SizedBox(width: 4)],
        ),
        body: page,
        bottomNavigationBar: NavigationBar(
          backgroundColor: p.surface,
          selectedIndex: _page,
          onDestinationSelected: (i) => setState(() => _page = i),
          destinations: [
            for (final (icon, label) in _destinations)
              NavigationDestination(icon: Icon(icon), label: label),
          ],
        ),
      );
    }

    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NavigationRail(
            backgroundColor: p.surface,
            minWidth: 92,
            labelType: NavigationRailLabelType.all,
            selectedIndex: _page,
            onDestinationSelected: (i) => setState(() => _page = i),
            destinations: [
              for (final (icon, label) in _destinations)
                NavigationRailDestination(
                  icon: Icon(icon),
                  label: Text(label),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                ),
            ],
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: controls,
                  ),
                ),
              ),
            ),
          ),
          VerticalDivider(width: 1, color: p.line),
          Expanded(child: page),
        ],
      ),
    );
  }
}

/// Переключает тему: как в системе, светлая, тёмная.
class _ThemeButton extends StatelessWidget {
  const _ThemeButton({required this.store});

  final AppStore store;

  @override
  Widget build(BuildContext context) {
    final mode = _themeMode(store);
    final (icon, label) = switch (mode) {
      ThemeMode.system => (Icons.brightness_auto_rounded, 'как в системе'),
      ThemeMode.light => (Icons.light_mode_rounded, 'светлая'),
      ThemeMode.dark => (Icons.dark_mode_rounded, 'тёмная'),
    };
    return IconButton(
      tooltip: 'Тема: $label',
      icon: Icon(icon, color: context.palette.muted),
      onPressed: () => store.setSetting(
        'theme',
        ThemeMode.values[(mode.index + 1) % ThemeMode.values.length].name,
      ),
    );
  }
}

/// Спрашивает, что делать со временем, пока приложение не видело таймер.
class _GapDialog extends StatelessWidget {
  const _GapDialog({required this.store, required this.gap});

  final AppStore store;
  final TimeGap gap;

  @override
  Widget build(BuildContext context) {
    final skill = store.skillById(gap.skillId);
    final name = skill == null ? '' : store.fullNameOf(skill);
    final (from, to) = (formatTime(gap.from), formatTime(gap.to));
    void choose(VoidCallback action) {
      action();
      Navigator.pop(context);
    }

    return AlertDialog(
      title: Text('Засчитать ${formatDuration(gap.duration)}?'),
      content: SizedBox(
        width: 380,
        child: Text(
          Theme.of(context).platform == TargetPlatform.android
              ? 'Таймер «$name» шёл с $from до $to, и программу за это '
                    'время не открывали.'
              : 'Таймер «$name» шёл, когда приложение закрылось или компьютер '
                    'уснул. Не хватает времени с $from до $to.',
        ),
      ),
      actionsOverflowButtonSpacing: 8,
      actions: [
        TextButton(
          onPressed: () => choose(store.stopTimer),
          child: const Text('Завершить без него'),
        ),
        OutlinedButton(
          onPressed: () => choose(store.resumeTimer),
          child: const Text('Продолжить без него'),
        ),
        FilledButton(
          onPressed: () => choose(store.acceptGap),
          child: const Text('Засчитать'),
        ),
      ],
    );
  }
}
