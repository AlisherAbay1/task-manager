import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../data/store.dart';
import '../logic/format.dart';
import '../sync/secrets.dart';
import '../sync/sync_error.dart';
import '../sync/sync_service.dart';
import '../ui/theme.dart';

/// То, что умеет только Android. Вторая половина лежит в `Phone.kt`.
class Phone {
  const Phone();

  static const _channel = MethodChannel('skill_timer/phone');

  /// Нажатия в уведомлении, до которых программа ещё не добралась.
  Future<List<TimerTap>> takeTaps() async => [
    for (final tap in await _channel.invokeListMethod<String>('takeTaps') ?? [])
      if (tap.split(' ') case [final action, final at])
        (
          action: TimerAction.values.byName(action),
          at: DateTime.fromMillisecondsSinceEpoch(int.parse(at)),
        ),
  ];

  /// [onWake] вызывается после нажатия в уведомлении или когда появилась сеть.
  /// Он возвращает, всё ли удалось отправить.
  void listen(Future<bool> Function() onWake) =>
      _channel.setMethodCallHandler((call) => onWake());

  Future<void> showTimer(TimerNotice notice) =>
      _channel.invokeMethod('showTimer', {
        'title': notice.title,
        'text': notice.text,
        'color': notice.color,
        'startedAt': notice.startedAt?.millisecondsSinceEpoch,
      });

  Future<void> hideTimer() => _channel.invokeMethod('hideTimer');

  /// Просит Android разбудить программу, когда будет сеть.
  Future<void> syncLater() => _channel.invokeMethod('syncLater');

  Future<String?> readSecret() => _channel.invokeMethod('readSecret');

  Future<void> writeSecret(String text) =>
      _channel.invokeMethod('writeSecret', text);

  /// Открывает сканер. `null`, если человек его закрыл.
  Future<String?> scan() async {
    try {
      return await _channel.invokeMethod('scan');
    } on PlatformException catch (error) {
      throw SyncException(
        error.code == 'downloading'
            ? 'Android скачивает сканер, это нужно один раз. Попробуй через '
                  'минуту или введи код вручную.'
            : 'Сканер не открылся. Введи код вручную.',
      );
    }
  }

  Future<void> openPage(Uri url) => _channel.invokeMethod('openPage', '$url');
}

/// Доступ к Google, зашифрованный ключом из хранилища Android.
class PhoneSecrets implements Secrets {
  PhoneSecrets._(this._phone, this._values);

  static Future<PhoneSecrets> load(Phone phone) async {
    final text = await phone.readSecret();
    return PhoneSecrets._(
      phone,
      text == null ? const {} : (jsonDecode(text) as Map).cast(),
    );
  }

  final Phone _phone;
  Map<String, String> _values;

  @override
  Map<String, String> read() => _values;

  @override
  void write(Map<String, String> values) {
    _values = values;
    unawaited(_phone.writeSecret(jsonEncode(values)));
  }
}

/// Уведомление таймера. Секунды Android считает сам от [startedAt], поэтому
/// обновлять уведомление нужно только при переменах.
typedef TimerNotice = ({
  String title,
  String text,
  int color,

  /// `null` на паузе.
  DateTime? startedAt,
});

TimerNotice? noticeOf(AppStore store) {
  final timer = store.timer;
  final skill = timer == null ? null : store.skillById(timer.skillId);
  // Пока не ясно, засчитать ли пропущенное время, показывать нечего.
  if (timer == null || skill == null || store.gap != null) return null;
  return (
    title: store.fullNameOf(skill),
    text: timer.isPaused
        ? 'Пауза, прошло ${formatClock(timer.accumulated)}'
        : 'Идёт занятие',
    color: Palette.light.of(skill).toARGB32(),
    startedAt: timer.segmentStart?.subtract(timer.accumulated),
  );
}

/// Держит в курсе Android, пока программа меняется, и программу, пока её не
/// видно.
class PhoneLink {
  PhoneLink(this._phone, this._store, this._sync) {
    _phone.listen(wake);
    _store.addListener(_updateNotice);
    _updateNotice();
  }

  /// Android даёт на ответ около десяти секунд.
  static const _wakeLimit = Duration(seconds: 8);

  final Phone _phone;
  final AppStore _store;
  final SyncService _sync;
  TimerNotice? _shown;
  bool _isShown = false;

  void _updateNotice() {
    final notice = noticeOf(_store);
    if (_isShown && notice == _shown) return;
    _isShown = true;
    _shown = notice;
    unawaited(notice == null ? _phone.hideTimer() : _phone.showTimer(notice));
  }

  Future<bool> wake() async {
    _store.applyTaps(await _phone.takeTaps());
    await _sync.syncNow().timeout(_wakeLimit, onTimeout: () {});
    return !_hasUnsent;
  }

  /// Программу убрали с экрана, и дальше её могут выгрузить в любой момент.
  Future<void> onHidden() async {
    if (!_hasUnsent) return;
    await _phone.syncLater();
    await _sync.flush();
  }

  /// Есть правки, которые уйдут сами. Без нового входа ждать нечего.
  bool get _hasUnsent =>
      _sync.isConnected &&
      _sync.state != SyncState.signedOut &&
      _store.unsentCount > 0;
}
