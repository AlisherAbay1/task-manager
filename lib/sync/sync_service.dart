import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../data/database.dart';
import '../data/store.dart';
import 'drive_folder.dart';
import 'google_auth.dart';
import 'join_code.dart';
import 'secrets.dart';
import 'sync_error.dart';

enum SyncState {
  /// Google не подключён.
  off,

  /// Ждём, пока человек войдёт в браузере.
  signingIn,
  syncing,

  /// Последний обмен удался.
  done,

  /// Связи нет, позже попробуем сами.
  offline,

  /// Нужен новый вход.
  signedOut,

  /// Ошибка, с которой человеку надо что-то сделать.
  failed,
}

/// Держит данные одинаковыми на всех устройствах.
///
/// Правки сначала пишутся в базу с отметкой «не отправлено» и только потом
/// уходят на Диск, поэтому без сети программа работает как обычно. У каждого
/// устройства на Диске свой файл с полным снимком: пишет в него только оно, а
/// остальные читают его и сводят со своей базой. Затереть чужие правки так
/// нельзя, а прерванный обмен можно повторять сколько угодно.
class SyncService extends ChangeNotifier {
  /// Компьютер входит в Google сам, через браузер. Ключ программы он берёт из
  /// папки [keyFolder].
  SyncService({
    required AppStore store,
    required Secrets secrets,
    required GoogleEndpoints endpoints,
    required Future<Directory?> Function() keyFolder,
    required Future<void> Function(Uri) openBrowser,
    http.Client? client,
  }) : this._(store, secrets, endpoints, openBrowser, client, keyFolder, null);

  /// Телефон получает вход от компьютера: [scan] читает код с его экрана.
  SyncService.phone({
    required AppStore store,
    required Secrets secrets,
    required GoogleEndpoints endpoints,
    required Future<String?> Function() scan,
    http.Client? client,
  }) : this._(
         store,
         secrets,
         endpoints,
         (_) async {},
         client,
         () async => null,
         scan,
       );

  SyncService._(
    this._store,
    this._secrets,
    GoogleEndpoints endpoints,
    Future<void> Function(Uri) openBrowser,
    http.Client? client,
    this._keyFolder,
    this._scan,
  ) : _api = endpoints.api,
       _http = client ?? http.Client() {
    _auth = GoogleAuth(
      endpoints: endpoints,
      client: _http,
      openBrowser: openBrowser,
    );
    _saved = _secrets.read();
    final synced = int.tryParse(_store.setting(_syncedAtKey) ?? '');
    if (synced != null) {
      _lastSync = DateTime.fromMillisecondsSinceEpoch(synced);
    }
  }

  /// Правки уходят почти сразу, но несколько подряд отправляются вместе.
  static const _afterChange = Duration(seconds: 2);
  static const _interval = Duration(minutes: 5);
  static const _retries = [
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    _interval,
  ];

  static const _syncedAtKey = 'synced_at';
  static const _deviceKey = 'device_id';
  static final _fileName = RegExp(r'^device-.+\.json\.gz$');

  final AppStore _store;
  final Secrets _secrets;
  final Uri _api;
  final Future<Directory?> Function() _keyFolder;
  final Future<String?> Function()? _scan;
  final http.Client _http;
  late final GoogleAuth _auth;

  Map<String, String> _saved = const {};
  AccessToken? _access;
  Timer? _timer;
  Future<void>? _running;
  DateTime? _lastAttempt;
  DateTime? _lastSync;
  int _failures = 0;
  SyncState _state = SyncState.off;
  SyncException? _error;
  bool _disposed = false;

  SyncState get state => _state;

  /// Что пошло не так, если [state] об этом говорит.
  SyncException? get error => _error;

  /// Время последнего удачного обмена.
  DateTime? get lastSync => _lastSync;
  int get unsentCount => _store.unsentCount;
  bool get isConnected => _saved.containsKey('refresh_token');

  /// Подключается кодом с компьютера, а не входом в браузере.
  bool get joinsByCode => _scan != null;

  void start() {
    _store.addListener(_onStoreChanged);
    if (isConnected) unawaited(syncNow());
  }

  void _onStoreChanged() {
    if (!isConnected || _state == SyncState.signedOut) return;
    if (_store.unsentCount == 0) return;
    // Во время обмена новые правки подождут его конца.
    if (_running == null) _schedule(_afterChange);
    _notify();
  }

  /// Окно снова на экране: другое устройство могло что-то прислать.
  void onResumed() {
    final last = _lastAttempt;
    if (!isConnected || _state == SyncState.signedOut) return;
    if (last != null && DateTime.now().difference(last) < _retries.first) {
      return;
    }
    unawaited(syncNow());
  }

  /// Перед закрытием окна досылает последние правки, но не держит окно, если
  /// связи нет.
  Future<void> flush() async {
    if (!isConnected || _store.unsentCount == 0) return;
    if (_state == SyncState.signedOut || _state == SyncState.offline) return;
    await syncNow().timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  // --- Подключение ---

  /// Компьютер берёт ключ программы из папки загрузок и открывает вход в
  /// Google, телефон открывает сканер.
  Future<void> connect() async {
    if (_state == SyncState.signingIn) return;
    final scan = _scan;
    await _connect(() async {
      if (scan != null) {
        final text = await scan();
        return text == null ? null : JoinCode.parse(text);
      }
      final client = await _findKey();
      _set(SyncState.signingIn);
      return JoinCode(client, await _auth.signIn(client));
    });
  }

  /// Подключает телефон кодом, введённым руками.
  Future<void> connectWith(String text) =>
      _connect(() async => JoinCode.parse(text));

  /// Код, которым к той же папке подключается телефон.
  JoinCode? get joinCode {
    final (client, token) = (_savedClient, _saved['refresh_token']);
    return client == null || token == null ? null : JoinCode(client, token);
  }

  Future<void> _connect(Future<JoinCode?> Function() receive) async {
    try {
      final access = await receive();
      if (_disposed || access == null) return;
      _saved = {
        'client_id': access.client.id,
        'client_secret': access.client.secret,
        'refresh_token': access.refreshToken,
      };
      _secrets.write(_saved);
      _access = null;
    } on SyncException catch (error) {
      _set(
        isConnected ? SyncState.signedOut : SyncState.off,
        error is SignInCancelled ? null : error,
      );
      return;
    }
    await syncNow();
  }

  void cancelConnect() => _auth.cancelSignIn();

  /// Забывает вход на этом устройстве. Данные остаются и здесь, и на Диске.
  void disconnect() {
    _timer?.cancel();
    _access = null;
    _saved = {..._saved}..remove('refresh_token');
    _secrets.write(_saved);
    _set(SyncState.off);
  }

  Future<OAuthClient> _findKey() async {
    final folder = await _keyFolder();
    final files = <File>[
      if (folder != null && folder.existsSync())
        for (final file in folder.listSync().whereType<File>())
          if (p.basename(file.path) case final name
              when name.startsWith('client_secret') && name.endsWith('.json'))
            file,
    ]..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    if (files.isNotEmpty) {
      return OAuthClient.parse(files.first.readAsStringSync());
    }
    return _savedClient ??
        (throw SyncException(
          'Не нашёл ключ. Файл client_secret_….json должен лежать в папке '
          '${folder?.path ?? '«Загрузки»'}.',
        ));
  }

  OAuthClient? get _savedClient => switch (_saved) {
    {'client_id': final id, 'client_secret': final secret} => OAuthClient(
      id,
      secret,
    ),
    _ => null,
  };

  // --- Обмен ---

  /// Обменивается прямо сейчас. Если обмен уже идёт, ждёт его.
  Future<void> syncNow() =>
      _running ??= _run().whenComplete(() => _running = null);

  Future<void> _run() async {
    if (!isConnected) return;
    _timer?.cancel();
    _lastAttempt = DateTime.now();
    _set(SyncState.syncing);
    try {
      await _exchange();
      _failures = 0;
      final now = _lastSync = DateTime.now();
      _store.setSettingQuietly(_syncedAtKey, '${now.millisecondsSinceEpoch}');
      _finish(SyncState.done, _interval);
    } on NoConnection {
      final wait = _retries[_failures.clamp(0, _retries.length - 1)];
      _failures++;
      _finish(SyncState.offline, wait);
    } on SignInRequired catch (error) {
      _finish(SyncState.signedOut, null, error);
    } on SyncException catch (error) {
      _finish(SyncState.failed, _interval, error);
    }
  }

  void _finish(SyncState state, Duration? next, [SyncException? error]) {
    if (_disposed) return;
    // Пока шёл обмен, могли нажать «Отключить».
    if (!isConnected) return _set(SyncState.off);
    if (next != null) {
      final more = state == SyncState.done && _store.unsentCount > 0;
      _schedule(more ? _afterChange : next);
    }
    _set(state, error);
  }

  Future<void> _exchange() async {
    try {
      await _exchangeWith(await _token());
    } on SignInRequired {
      // Короткий пропуск мог кончиться раньше срока. Если дело не в нём,
      // вторая попытка скажет то же самое.
      _access = null;
      await _exchangeWith(await _token());
    }
  }

  Future<String> _token() async {
    final access = _access;
    if (access != null && access.isFresh) return access.value;
    final code = joinCode;
    if (code == null) throw const SignInRequired();
    return (_access = await _auth.refresh(code.client, code.refreshToken))
        .value;
  }

  Future<void> _exchangeWith(String token) async {
    final drive = DriveFolder(_http, _api, token);
    final ownName = 'device-$_deviceId.json.gz';
    DriveFile? own;
    SyncException? problem;

    for (final file in await drive.list()) {
      if (file.name == ownName) own ??= file;
      // Свой файл тоже читаем, если его записали не мы: так бывает, когда
      // папку с данными скопировали на другой компьютер.
      if (!_fileName.hasMatch(file.name) || _store.hasSeen(file.mark)) {
        continue;
      }
      final bytes = await drive.download(file.mark.id);
      if (_disposed || !isConnected) return;
      try {
        _store.mergeSnapshot(_unpack(bytes), file: file.mark);
      } on NewerSnapshotException {
        problem = const SyncException(
          'На другом устройстве программа новее. Обнови её и здесь.',
        );
      } on FormatException {
        problem = const SyncException(
          'Файл одного из устройств на Диске не читается. Он исправится, '
          'когда то устройство снова что-нибудь отправит.',
        );
      }
    }

    if (own == null || _store.unsentCount > 0) {
      final snapshot = _store.takeSnapshot();
      final bytes = gzip.encode(utf8.encode(jsonEncode(snapshot.data)));
      final sent = own == null
          ? await drive.create(ownName, bytes)
          : await drive.update(own.mark.id, bytes);
      if (_disposed) return;
      _store.markSent(snapshot, file: sent.mark);
    }
    if (problem != null) throw problem;
  }

  static Map<String, Object?> _unpack(List<int> bytes) {
    final json = jsonDecode(utf8.decode(gzip.decode(bytes)));
    if (json is Map<String, Object?>) return json;
    throw const FormatException('Снимок не читается');
  }

  String get _deviceId {
    final saved = _store.setting(_deviceKey);
    if (saved != null) return saved;
    final id = newId();
    _store.setSettingQuietly(_deviceKey, id);
    return id;
  }

  // --- Служебное ---

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(syncNow()));
  }

  void _set(SyncState state, [SyncException? error]) {
    _state = state;
    _error = error;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _auth.cancelSignIn();
    _store.removeListener(_onStoreChanged);
    _http.close();
    super.dispose();
  }
}
