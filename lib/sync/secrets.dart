import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'windows.dart' as windows;

/// Где хранится доступ к Google. В базу он не попадает, чтобы не утечь вместе
/// с её копией.
abstract interface class Secrets {
  Map<String, String> read();
  void write(Map<String, String> values);
}

/// Файл, зашифрованный средствами Windows: его может прочитать только этот
/// пользователь на этом компьютере.
class WindowsSecrets implements Secrets {
  const WindowsSecrets(this._file);

  final File _file;

  @override
  Map<String, String> read() {
    try {
      if (!_file.existsSync()) return const {};
      final json = jsonDecode(
        utf8.decode(windows.unprotect(_file.readAsBytesSync())),
      );
      return (json as Map<String, Object?>).cast();
    } on Exception {
      // Файл повреждён или перенесён с другого компьютера: войти заново.
      return const {};
    }
  }

  @override
  void write(Map<String, String> values) {
    final data = Uint8List.fromList(utf8.encode(jsonEncode(values)));
    // Через временный файл: прерванная запись не испортит прежний.
    File('${_file.path}.tmp')
      ..writeAsBytesSync(windows.protect(data), flush: true)
      ..renameSync(_file.path);
  }
}
