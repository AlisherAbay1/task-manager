/// Вызовы Windows, ради которых не стоило бы тянуть отдельные плагины.
library;

import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _Crypt =
    int Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

final _crypt32 = DynamicLibrary.open('crypt32.dll');
final _shell32 = DynamicLibrary.open('shell32.dll');
final _kernel32 = DynamicLibrary.open('kernel32.dll');

final _localFree = _kernel32
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('LocalFree');

final _shellExecute = _shell32
    .lookupFunction<
      IntPtr Function(
        Pointer<Void>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Int32,
      ),
      int Function(
        Pointer<Void>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Pointer<Utf16>,
        int,
      )
    >('ShellExecuteW');

/// Шифрует данные ключом текущего пользователя Windows (DPAPI).
Uint8List protect(Uint8List data) => _crypt('CryptProtectData', data);

Uint8List unprotect(Uint8List data) => _crypt('CryptUnprotectData', data);

Uint8List _crypt(String function, Uint8List input) {
  const uiForbidden = 0x1;
  final crypt = _crypt32.lookupFunction<_CryptNative, _Crypt>(function);
  return using((arena) {
    final source = arena<_Blob>();
    final result = arena<_Blob>();
    final bytes = arena<Uint8>(input.length);
    bytes.asTypedList(input.length).setAll(0, input);
    source.ref
      ..length = input.length
      ..data = bytes;
    final ok = crypt(
      source,
      nullptr,
      nullptr,
      nullptr,
      nullptr,
      uiForbidden,
      result,
    );
    if (ok == 0) throw Exception('$function не сработала');
    try {
      return Uint8List.fromList(
        result.ref.data.asTypedList(result.ref.length),
      );
    } finally {
      _localFree(result.ref.data.cast());
    }
  });
}

/// Открывает страницу в браузере по умолчанию.
Future<void> openInBrowser(Uri url) async {
  if (!url.isScheme('https')) throw ArgumentError.value(url, 'url');
  final code = using(
    (arena) => _shellExecute(
      nullptr,
      'open'.toNativeUtf16(allocator: arena),
      '$url'.toNativeUtf16(allocator: arena),
      nullptr,
      nullptr,
      1,
    ),
  );
  if (code <= 32) throw Exception('Браузер не открылся (код $code)');
}
