import 'dart:async';
import 'dart:io';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'data/database.dart';
import 'data/store.dart';
import 'phone/phone.dart';
import 'sync/google_auth.dart';
import 'sync/secrets.dart';
import 'sync/sync_service.dart';
import 'sync/windows.dart' as windows;
import 'ui/app.dart';

/// `--data-dir=<папка>` запускает приложение на отдельной базе, чтобы при
/// проверках не трогать настоящие данные.
const _dataDirFlag = '--data-dir=';

/// `--sync-server=http://127.0.0.1:<порт>` вместе с отдельной базой заменяет
/// Google проверочным сервером на этом же компьютере.
const _syncServerFlag = '--sync-server=';

/// То же для телефона, но задаётся при сборке. В настоящей сборке пусто.
const _phoneSyncServer = String.fromEnvironment('SYNC_SERVER');

/// Телефон убирают в карман, и система вправе выгрузить программу, хотя
/// занятие продолжается. Поэтому спрашиваем только про очень долгое.
const _phoneGapThreshold = Duration(hours: 2);

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('ru');
  try {
    runApp(
      await (Platform.isAndroid ? _createForPhone() : _createForComputer(args)),
    );
  } catch (error) {
    runApp(_StartupError(error));
  }
}

Future<Widget> _createForComputer(List<String> args) async {
  final own = _flag(args, _dataDirFlag);
  final dir = own == null
      ? await getApplicationSupportDirectory()
      : Directory(own);
  final store = AppStore(await _openDatabase(dir));
  return SkillTimerApp(
    store: store,
    sync: Platform.isWindows ? _windowsSync(args, dir, store) : null,
    openPage: Platform.isWindows ? windows.openInBrowser : null,
  );
}

Future<Widget> _createForPhone() async {
  const phone = Phone();
  final database = await _openDatabase(await getApplicationSupportDirectory());
  final store = AppStore(
    database,
    gapThreshold: _phoneGapThreshold,
    taps: await phone.takeTaps(),
  );
  final sync = SyncService.phone(
    store: store,
    secrets: await PhoneSecrets.load(phone),
    endpoints: _phoneSyncServer.isEmpty
        ? GoogleEndpoints.google()
        : GoogleEndpoints.at(Uri.parse(_phoneSyncServer)),
    scan: phone.scan,
  );
  return SkillTimerApp(
    store: store,
    sync: sync,
    openPage: phone.openPage,
    phone: PhoneLink(phone, store, sync),
  );
}

Future<AppDatabase> _openDatabase(Directory dir) async {
  await dir.create(recursive: true);
  return AppDatabase.open(p.join(dir.path, 'skills.db'));
}

String? _flag(List<String> args, String name) {
  for (final arg in args) {
    if (arg.startsWith(name)) return arg.substring(name.length);
  }
  return null;
}

SyncService _windowsSync(List<String> args, Directory dir, AppStore store) {
  final secrets = WindowsSecrets(File(p.join(dir.path, 'google.bin')));
  final server = Uri.tryParse(_flag(args, _syncServerFlag) ?? '');
  if (_flag(args, _dataDirFlag) != null && server?.host == '127.0.0.1') {
    return SyncService(
      store: store,
      secrets: secrets,
      endpoints: GoogleEndpoints.at(server!),
      openBrowser: _visit,
      keyFolder: () async => dir,
    );
  }
  return SyncService(
    store: store,
    secrets: secrets,
    endpoints: GoogleEndpoints.google(),
    openBrowser: windows.openInBrowser,
    keyFolder: getDownloadsDirectory,
  );
}

/// Проходит вход на проверочном сервере вместо браузера.
Future<void> _visit(Uri url) async {
  final client = HttpClient();
  unawaited(
    client
        .getUrl(url)
        .then((request) => request.close())
        .then((response) => response.drain<void>())
        .whenComplete(client.close),
  );
}

class _StartupError extends StatelessWidget {
  const _StartupError(this.error);

  final Object error;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: SelectableText(
            'Не удалось открыть базу данных.\n\n$error',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
