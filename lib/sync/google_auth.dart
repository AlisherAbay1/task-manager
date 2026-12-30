import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'sync_error.dart';

/// Адреса Google. Для проверок их заменяет сервер на этом же компьютере.
class GoogleEndpoints {
  const GoogleEndpoints({
    required this.consent,
    required this.token,
    required this.api,
  });

  factory GoogleEndpoints.google() => GoogleEndpoints(
    consent: Uri.https('accounts.google.com', '/o/oauth2/v2/auth'),
    token: Uri.https('oauth2.googleapis.com', '/token'),
    api: Uri.https('www.googleapis.com'),
  );

  factory GoogleEndpoints.at(Uri server) => GoogleEndpoints(
    consent: server.resolve('/auth'),
    token: server.resolve('/token'),
    api: server,
  );

  final Uri consent;
  final Uri token;
  final Uri api;
}

/// Ключ программы, который выдаёт консоль Google. У настольных программ его
/// секрет, вопреки названию, не считается тайной: доступ к данным даёт только
/// вход человека.
class OAuthClient {
  const OAuthClient(this.id, this.secret);

  /// Разбирает файл `client_secret_….json`.
  factory OAuthClient.parse(String source) {
    Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      json = null;
    }
    if (json case {
      'installed': {
        'client_id': final String id,
        'client_secret': final String secret,
      },
    }) {
      return OAuthClient(id, secret);
    }
    if (json case {'web': _}) {
      throw const SyncException(
        'Этот ключ для сайта. Создай новый с типом Desktop app.',
      );
    }
    throw const SyncException('Файл с ключом Google не читается.');
  }

  final String id;
  final String secret;
}

/// Вход в Google и пропуска к Диску.
class GoogleAuth {
  GoogleAuth({
    required this.endpoints,
    required http.Client client,
    required this.openBrowser,
  }) : _http = client;

  /// Доступ только к скрытой папке самой программы.
  static const scope = 'https://www.googleapis.com/auth/drive.appdata';
  static const _signInTimeout = Duration(minutes: 5);

  final GoogleEndpoints endpoints;
  final Future<void> Function(Uri) openBrowser;
  final http.Client _http;
  HttpServer? _server;

  /// Открывает вход в браузере и ждёт ответа на адресе этого компьютера.
  /// Возвращает долгий пропуск (refresh token).
  Future<String> signIn(OAuthClient client) async {
    cancelSignIn();
    final server = _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final timeout = Timer(_signInTimeout, cancelSignIn);
    try {
      final redirect = 'http://127.0.0.1:${server.port}';
      final state = _randomString(32);
      final verifier = _randomString(64);
      await _open(
        endpoints.consent.replace(
          queryParameters: {
            'client_id': client.id,
            'redirect_uri': redirect,
            'response_type': 'code',
            'scope': scope,
            'state': state,
            'code_challenge': base64Url
                .encode(sha256.convert(ascii.encode(verifier)).bytes)
                .replaceAll('=', ''),
            'code_challenge_method': 'S256',
            'access_type': 'offline',
            'prompt': 'consent',
          },
        ),
      );
      await for (final request in server) {
        final answer = request.uri.queryParameters;
        // Браузер просит ещё и значок, а чужие запросы не знают `state`.
        if (answer['state'] != state) {
          await _reply(request, HttpStatus.notFound, 'Страница не найдена.');
          continue;
        }
        try {
          final code = answer['code'];
          if (code == null) {
            throw const SyncException('Google не дал доступ к Диску.');
          }
          final token = await _exchangeCode(client, code, verifier, redirect);
          await _reply(
            request,
            HttpStatus.ok,
            'Готово. Вернись в программу «Навыки», эту вкладку можно закрыть.',
          );
          return token;
        } on SyncException catch (error) {
          await _reply(request, HttpStatus.ok, error.message);
          rethrow;
        }
      }
      throw const SignInCancelled();
    } finally {
      timeout.cancel();
      await server.close(force: true);
      if (identical(_server, server)) _server = null;
    }
  }

  Future<void> _open(Uri url) async {
    try {
      await openBrowser(url);
    } on Exception {
      throw const SyncException('Не получилось открыть браузер.');
    }
  }

  void cancelSignIn() => _server?.close(force: true);

  Future<String> _exchangeCode(
    OAuthClient client,
    String code,
    String verifier,
    String redirect,
  ) async {
    final json = await _post(endpoints.token, {
      'client_id': client.id,
      'client_secret': client.secret,
      'code': code,
      'code_verifier': verifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirect,
    });
    final granted = '${json['scope'] ?? ''}'.split(' ');
    if (!granted.contains(scope)) {
      throw const SyncException(
        'Google не дал доступ к Диску. Войди ещё раз и разреши его.',
      );
    }
    final token = json['refresh_token'];
    if (token is! String) {
      throw const SyncException('Google не прислал пропуск. Войди ещё раз.');
    }
    return token;
  }

  /// Меняет долгий пропуск на короткий, примерно на час.
  Future<AccessToken> refresh(OAuthClient client, String refreshToken) async {
    final json = await _post(endpoints.token, {
      'client_id': client.id,
      'client_secret': client.secret,
      'refresh_token': refreshToken,
      'grant_type': 'refresh_token',
    });
    final token = json['access_token'];
    final seconds = json['expires_in'];
    if (token is! String || seconds is! int) throw const NoConnection();
    return AccessToken(
      token,
      // С запасом, чтобы пропуск не кончился посреди обмена.
      DateTime.now().add(Duration(seconds: seconds - 60)),
    );
  }

  Future<Map<String, Object?>> _post(Uri url, Map<String, String> body) =>
      guardNetwork(() async {
        final response = await _http
            .post(url, body: body)
            .timeout(networkTimeout);
        final json = tryDecodeObject(response.body);
        if (response.statusCode == HttpStatus.ok) return json ?? const {};
        throw switch (json?['error']) {
          'invalid_grant' => const SignInRequired(),
          'invalid_client' || 'unauthorized_client' => const SyncException(
            'Google не узнал ключ программы. Скачай его заново и подключись.',
          ),
          _ when response.statusCode >= 500 || json == null =>
            const NoConnection(),
          final error => SyncException('Google отказал во входе: $error.'),
        };
      });

  static Future<void> _reply(HttpRequest request, int status, String text) {
    final body = const HtmlEscape().convert(text);
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.html
      ..write(
        '<!doctype html><html lang="ru"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width">'
        '<title>Навыки</title><body style="font:18px system-ui;'
        'display:grid;place-items:center;height:90vh;text-align:center">'
        '<p>$body</p></body></html>',
      );
    return request.response.close();
  }

  static String _randomString(int bytes) {
    final random = Random.secure();
    return base64Url
        .encode([for (var i = 0; i < bytes; i++) random.nextInt(256)])
        .replaceAll('=', '');
  }
}

class AccessToken {
  const AccessToken(this.value, this.expires);

  final String value;
  final DateTime expires;

  bool get isFresh => DateTime.now().isBefore(expires);
}
