import 'google_auth.dart';
import 'sync_error.dart';

/// Код, который компьютер показывает телефону: ключ программы и вход в Google.
/// Телефон получает тот же доступ, поэтому видит ту же папку на Диске.
class JoinCode {
  const JoinCode(this.client, this.refreshToken);

  factory JoinCode.parse(String text) {
    // При копировании в код могли попасть переносы строк.
    final parts = text.replaceAll(RegExp(r'\s'), '').split('|');
    if (parts case [_mark, final id, final secret, final token]
        when id.isNotEmpty && secret.isNotEmpty && token.isNotEmpty) {
      return JoinCode(OAuthClient(id, secret), token);
    }
    throw const SyncException(
      'Это не тот код. Нужен код из программы «Навыки» на компьютере.',
    );
  }

  static const _mark = 'skills1';

  final OAuthClient client;
  final String refreshToken;

  @override
  String toString() => [_mark, client.id, client.secret, refreshToken].join('|');
}
