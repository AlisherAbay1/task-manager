import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:skill_timer/data/database.dart';
import 'package:skill_timer/data/store.dart';
import 'package:skill_timer/sync/google_auth.dart';
import 'package:skill_timer/sync/secrets.dart';
import 'package:skill_timer/sync/sync_service.dart';

/// Google в памяти: вход и скрытая папка на Диске, которые умеют ломаться.
class FakeGoogle {
  final files = <String, ({String name, List<int> content})>{};
  bool online = true;
  bool apiEnabled = true;
  bool accessRevoked = false;

  /// Запросы уходят, но ответа на них нет никогда.
  bool silent = false;

  /// Файл сохранится, но ответ об этом потеряется.
  bool loseNextReply = false;

  /// Вызывается, пока файл «в пути».
  void Function()? duringUpload;

  final accessTokens = <String>{};
  final uploads = <String>[];
  int requests = 0;
  String? challenge;

  static String mark(List<int> content) => '${md5.convert(content)}';

  http.Client client() => MockClient(_handle);

  Future<http.Response> _handle(http.Request request) async {
    requests++;
    if (!online) throw const SocketException('нет сети');
    if (silent) await Completer<void>().future;
    if (request.url.path == '/token') return _token(request.bodyFields);
    if (!apiEnabled) return _error(403, 'accessNotConfigured');
    final bearer = request.headers['authorization']?.split(' ').last;
    if (!accessTokens.contains(bearer)) return _error(401, 'authError');

    final id = request.url.pathSegments.last;
    switch (request.method) {
      case 'GET' when id == 'files':
        return _json({
          'files': [for (final id in files.keys) _describe(id)],
        });
      case 'GET':
        return http.Response.bytes(files[id]!.content, 200);
      case 'POST':
        final (name, content) = _multipart(request.bodyBytes);
        return _store('file${files.length + 1}', name, content);
      case 'PATCH':
        return _store(id, files[id]!.name, request.bodyBytes);
    }
    return _error(400, 'badRequest');
  }

  http.Response _store(String id, String name, List<int> content) {
    files[id] = (name: name, content: content);
    uploads.add(name);
    final hook = duringUpload;
    duringUpload = null;
    hook?.call();
    if (loseNextReply) {
      loseNextReply = false;
      throw const SocketException('связь оборвалась');
    }
    return _json(_describe(id));
  }

  http.Response _token(Map<String, String> form) {
    if (accessRevoked) return _json({'error': 'invalid_grant'}, 400);
    if (form['grant_type'] == 'authorization_code') {
      final sent = base64Url
          .encode(sha256.convert(ascii.encode(form['code_verifier']!)).bytes)
          .replaceAll('=', '');
      if (form['code'] != 'code' || sent != challenge) {
        return _json({'error': 'invalid_grant'}, 400);
      }
    }
    final token = 'access${accessTokens.length + 1}';
    accessTokens.add(token);
    return _json({
      'access_token': token,
      'expires_in': 3599,
      'refresh_token': 'refresh',
      'scope': GoogleAuth.scope,
    });
  }

  Map<String, Object?> _describe(String id) => {
    'id': id,
    'name': files[id]!.name,
    'md5Checksum': mark(files[id]!.content),
  };

  static (String, List<int>) _multipart(List<int> body) {
    final text = latin1.decode(body);
    final boundary = text.substring(0, text.indexOf('\r\n'));
    final parts = text.split('\r\n$boundary');
    String content(String part) =>
        part.substring(part.indexOf('\r\n\r\n') + 4);
    final meta =
        jsonDecode(content(parts[0])) as Map<String, Object?>;
    if (meta['parents'].toString() != '[appDataFolder]') {
      throw StateError('Файл не в папке программы');
    }
    return (meta['name']! as String, latin1.encode(content(parts[1])));
  }

  static http.Response _json(Object json, [int status = 200]) =>
      http.Response(jsonEncode(json), status);

  static http.Response _error(int status, String reason) => _json({
    'error': {
      'code': status,
      'errors': [
        {'reason': reason},
      ],
    },
  }, status);
}

class MemorySecrets implements Secrets {
  MemorySecrets([this.values = const {}]);

  Map<String, String> values;

  @override
  Map<String, String> read() => values;

  @override
  void write(Map<String, String> values) => this.values = values;
}

const signedIn = {
  'client_id': 'id',
  'client_secret': 'secret',
  'refresh_token': 'refresh',
};

/// Одно устройство со своей базой и своими часами.
class Device {
  Device(
    this.google, {
    required this.clock,
    AppDatabase? database,
    Map<String, String> secrets = signedIn,
    Future<Directory?> Function()? keyFolder,
    Future<void> Function(Uri)? openBrowser,
  }) : store = AppStore(database ?? AppDatabase.inMemory(), now: clock),
       secrets = MemorySecrets(secrets) {
    sync = SyncService(
      store: store,
      secrets: this.secrets,
      endpoints: GoogleEndpoints.google(),
      openBrowser: openBrowser ?? (_) async {},
      keyFolder: keyFolder ?? () async => null,
      client: google.client(),
    );
  }

  final FakeGoogle google;
  final DateTime Function() clock;
  final AppStore store;
  final MemorySecrets secrets;
  late final SyncService sync;

  String get content => jsonEncode(store.takeSnapshot().data);

  void dispose() {
    sync.dispose();
    store.dispose();
  }
}
