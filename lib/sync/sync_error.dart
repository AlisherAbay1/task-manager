import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

const networkTimeout = Duration(seconds: 30);

/// Для запросов с файлами: по слабой связи они идут дольше.
const transferTimeout = Duration(minutes: 2);

/// Обмен не удался. [message] можно показать человеку.
class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Сети нет или Google временно не отвечает: надо просто попробовать позже.
class NoConnection extends SyncException {
  const NoConnection() : super('Нет связи с Google.');
}

/// Доступ отозван или устарел.
class SignInRequired extends SyncException {
  const SignInRequired() : super('Нужно снова войти в Google.');
}

class SignInCancelled extends SyncException {
  const SignInCancelled() : super('Вход отменён.');
}

/// В проекте Google не включён доступ к Диску.
class DriveApiDisabled extends SyncException {
  const DriveApiDisabled()
    : super('В твоём проекте Google не включён Google Drive API.');
}

/// Превращает любые сетевые сбои в [NoConnection].
Future<T> guardNetwork<T>(Future<T> Function() body) async {
  try {
    return await body();
  } on IOException {
    throw const NoConnection();
  } on http.ClientException {
    throw const NoConnection();
  } on TimeoutException {
    throw const NoConnection();
  }
}

/// `null`, если ответ не JSON: например, его подменила страница входа в Wi‑Fi.
Map<String, Object?>? tryDecodeObject(String source) {
  try {
    final json = jsonDecode(source);
    return json is Map<String, Object?> ? json : null;
  } on FormatException {
    return null;
  }
}
