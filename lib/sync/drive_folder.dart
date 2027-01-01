import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../data/database.dart';
import 'sync_error.dart';

typedef DriveFile = ({String name, SyncMark mark});

/// Скрытая папка программы на Google Диске. Другие файлы отсюда не видны.
class DriveFolder {
  const DriveFolder(this._http, this._api, this._token);

  final http.Client _http;
  final Uri _api;
  final String _token;

  static const _fields = 'id,name,md5Checksum,modifiedTime';

  Future<List<DriveFile>> list() async {
    final files = <DriveFile>[];
    String? page;
    do {
      final json = _decode(
        await _send('GET', '/drive/v3/files', {
          'spaces': 'appDataFolder',
          'fields': 'nextPageToken,files($_fields)',
          'pageSize': '100',
          'pageToken': ?page,
        }),
      );
      if (json['files'] case final List<Object?> found) {
        files.addAll(found.map(_parse));
      } else {
        throw const NoConnection();
      }
      page = json['nextPageToken'] as String?;
    } while (page != null);
    return files;
  }

  Future<Uint8List> download(String id) async =>
      (await _send('GET', '/drive/v3/files/$id', {'alt': 'media'})).bodyBytes;

  Future<DriveFile> create(String name, List<int> content) async {
    const boundary = 'skill-timer-part';
    final meta = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
    });
    return _parseSent(
      content,
      _decode(
        await _send(
          'POST',
          '/upload/drive/v3/files',
          {'uploadType': 'multipart', 'fields': _fields},
          contentType: 'multipart/related; boundary=$boundary',
          body: [
            ...utf8.encode(
              '--$boundary\r\n'
              'Content-Type: application/json; charset=UTF-8\r\n\r\n'
              '$meta\r\n'
              '--$boundary\r\n'
              'Content-Type: application/gzip\r\n\r\n',
            ),
            ...content,
            ...utf8.encode('\r\n--$boundary--\r\n'),
          ],
        ),
      ),
    );
  }

  Future<DriveFile> update(String id, List<int> content) async => _parseSent(
    content,
    _decode(
      await _send(
        'PATCH',
        '/upload/drive/v3/files/$id',
        {'uploadType': 'media', 'fields': _fields},
        contentType: 'application/gzip',
        body: content,
      ),
    ),
  );

  Future<http.Response> _send(
    String method,
    String path,
    Map<String, String> query, {
    String? contentType,
    List<int>? body,
  }) => guardNetwork(() async {
    final request = http.Request(
      method,
      _api.replace(path: path, queryParameters: query),
    )..headers['authorization'] = 'Bearer $_token';
    if (contentType != null) request.headers['content-type'] = contentType;
    if (body != null) request.bodyBytes = body;
    // Предел на весь запрос: без него обрыв связи посреди отправки остановил
    // бы обмен навсегда.
    final response = await _http
        .send(request)
        .then(http.Response.fromStream)
        .timeout(transferTimeout);
    if (response.statusCode == HttpStatus.ok) return response;
    throw _problem(response);
  });

  static SyncException _problem(http.Response response) {
    final error = tryDecodeObject(response.body)?['error'];
    if (error is! Map<String, Object?>) return const NoConnection();
    final reasons = {
      if (error['errors'] case final List<Object?> errors)
        for (final e in errors)
          if (e case {'reason': final String reason}) reason,
    };
    if (reasons.contains('accessNotConfigured')) {
      return const DriveApiDisabled();
    }
    if (reasons.contains('storageQuotaExceeded')) {
      return const SyncException('На Google Диске закончилось место.');
    }
    final status = response.statusCode;
    if (status == HttpStatus.unauthorized) return const SignInRequired();
    if (status == HttpStatus.tooManyRequests ||
        status >= 500 ||
        status == HttpStatus.notFound ||
        reasons.any((r) => r.toLowerCase().contains('ratelimit'))) {
      return const NoConnection();
    }
    return SyncException('Google Диск ответил ошибкой $status.');
  }

  static Map<String, Object?> _decode(http.Response response) =>
      tryDecodeObject(response.body) ?? (throw const NoConnection());

  /// Правки считаются отправленными, только если файл дошёл целым.
  static DriveFile _parseSent(List<int> content, Map<String, Object?> json) {
    final sum = json['md5Checksum'];
    if (sum != null && sum != '${md5.convert(content)}') {
      throw const NoConnection();
    }
    return _parse(json);
  }

  static DriveFile _parse(Object? json) {
    if (json case {'id': final String id, 'name': final String name}) {
      return (
        name: name,
        mark: (id: id, mark: '${json['md5Checksum'] ?? json['modifiedTime']}'),
      );
    }
    throw const NoConnection();
  }
}
