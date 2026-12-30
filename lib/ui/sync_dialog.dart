import 'package:material_ui/material_ui.dart';

import '../logic/days.dart';
import '../logic/format.dart';
import '../sync/sync_error.dart';
import '../sync/sync_service.dart';
import 'join_dialogs.dart';
import 'theme.dart';

final _keyPage = Uri.https('console.cloud.google.com', '/auth/overview/personal');
final _drivePage = Uri.https(
  'console.cloud.google.com',
  '/apis/library/drive.googleapis.com',
);

/// «3 изменения ждут отправки»
String _describeUnsent(int n) =>
    '$n ${plural(n, 'изменение ждёт', 'изменения ждут', 'изменений ждут')} '
    'отправки';

(IconData, String) _describe(SyncService sync) => switch (sync.state) {
  SyncState.off => (Icons.cloud_outlined, 'не подключена'),
  SyncState.signingIn => (Icons.cloud_outlined, 'жду входа в браузере'),
  SyncState.syncing => (Icons.cloud_sync_rounded, 'идёт обмен'),
  SyncState.done => (Icons.cloud_done_rounded, 'всё сохранено'),
  SyncState.offline => (Icons.cloud_off_rounded, 'нет связи'),
  SyncState.signedOut => (Icons.sync_problem_rounded, 'нужно войти снова'),
  SyncState.failed => (Icons.sync_problem_rounded, 'ошибка'),
};

bool _needsAttention(SyncService sync) =>
    sync.state == SyncState.signedOut || sync.state == SyncState.failed;

/// Состояние обмена. Нажатие открывает подробности.
class SyncButton extends StatelessWidget {
  const SyncButton({super.key, required this.sync, required this.openPage});

  final SyncService sync;
  final void Function(Uri) openPage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final p = context.palette;
      final (icon, label) = _describe(sync);
      final unsent = sync.isConnected ? sync.unsentCount : 0;
      final waiting = unsent > 0 && sync.state != SyncState.syncing;
      return IconButton(
        tooltip:
            'Синхронизация: $label'
            '${waiting ? ', ${_describeUnsent(unsent)}' : ''}',
        icon: Badge(
          isLabelVisible: waiting,
          backgroundColor: p.ink,
          textColor: p.surface,
          // Число уже есть в подсказке, а вместе с ним её не читают вслух.
          label: ExcludeSemantics(child: Text(unsent > 99 ? '99+' : '$unsent')),
          child: Icon(icon, color: _needsAttention(sync) ? p.danger : p.muted),
        ),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => _SyncDialog(sync: sync, openPage: openPage),
        ),
      );
    },
  );
}

class _SyncDialog extends StatelessWidget {
  const _SyncDialog({required this.sync, required this.openPage});

  final SyncService sync;
  final void Function(Uri) openPage;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final (content, actions) = sync.state == SyncState.signingIn
          ? _signingIn()
          : sync.isConnected
          ? _status(context)
          : sync.joinsByCode
          ? _setupPhone(context)
          : _setup(context);
      return AlertDialog(
        title: const Text('Синхронизация'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(child: content),
        ),
        actionsOverflowButtonSpacing: 8,
        actions: actions,
      );
    },
  );

  (Widget, List<Widget>) _signingIn() => (
    const Text(
      'Открыл вход в браузере. Выбери аккаунт Google и разреши доступ, '
      'потом вернись сюда.',
    ),
    [
      TextButton(onPressed: sync.cancelConnect, child: const Text('Отмена')),
    ],
  );

  (Widget, List<Widget>) _setup(BuildContext context) => (
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Данные будут храниться на твоём Google Диске, в скрытой папке '
          'программы. Остальные файлы на Диске ей не видны.',
        ),
        const SizedBox(height: 20),
        _Step(
          number: 1,
          text:
              'Создай ключ: выбери тип Desktop app и в конце нажми '
              'Download JSON.',
          action: 'Открыть страницу ключа',
          onPressed: () => openPage(_keyPage),
        ),
        _Step(
          number: 2,
          text: 'Включи Google Drive API в том же проекте, кнопка Enable.',
          action: 'Открыть страницу Drive API',
          onPressed: () => openPage(_drivePage),
        ),
        const _Step(
          number: 3,
          text:
              'Нажми «Подключить». Скачанный ключ найдётся в «Загрузках» '
              'сам, останется войти в Google.',
        ),
        if (sync.error case final error?) _ErrorText(error.message),
      ],
    ),
    [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Закрыть'),
      ),
      FilledButton(onPressed: sync.connect, child: const Text('Подключить')),
    ],
  );

  (Widget, List<Widget>) _setupPhone(BuildContext context) => (
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Телефон подключается к той же папке на Google Диске, что и '
          'компьютер. Входить в Google на телефоне не нужно.',
        ),
        const SizedBox(height: 20),
        const _Step(
          number: 1,
          text:
              'На компьютере нажми на облако, потом «Подключить телефон». Если '
              'Google там ещё не подключён, начни с него.',
        ),
        const _Step(number: 2, text: 'Отсканируй код с экрана компьютера.'),
        if (sync.error case final error?) _ErrorText(error.message),
      ],
    ),
    [
      TextButton(
        onPressed: () => showCodeInput(context, sync),
        child: const Text('Ввести код вручную'),
      ),
      FilledButton(
        onPressed: sync.connect,
        child: const Text('Отсканировать код'),
      ),
    ],
  );

  (Widget, List<Widget>) _status(BuildContext context) {
    final p = context.palette;
    final unsent = sync.unsentCount;
    final last = sync.lastSync;
    final error = sync.error;
    final text = Theme.of(context).textTheme;
    final (icon, _) = _describe(sync);
    final title = switch (sync.state) {
      SyncState.syncing => 'Идёт обмен',
      SyncState.offline => 'Нет связи с Google',
      SyncState.signedOut => 'Нужно снова войти в Google',
      SyncState.failed => 'Обмен не удался',
      _ => unsent == 0 ? 'Всё сохранено на Диске' : 'Скоро отправлю',
    };
    return (
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, color: _needsAttention(sync) ? p.danger : p.ink),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: text.titleMedium)),
            ],
          ),
          const SizedBox(height: 12),
          if (unsent > 0 && sync.state != SyncState.syncing)
            Text(
              '${_describeUnsent(unsent)}. Здесь всё сохранено'
              '${_whatHappensNext(sync.state)}.',
            )
          else if (sync.state == SyncState.offline)
            const Text('Неотправленного нет. Позже попробую снова.'),
          if (last != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Последний обмен: ${_describeMoment(last)}',
                style: TextStyle(color: p.muted),
              ),
            ),
          if (sync.state == SyncState.failed && error != null)
            _ErrorText(error.message),
          if (error is DriveApiDisabled)
            TextButton(
              onPressed: () => openPage(_drivePage),
              child: const Text('Открыть страницу Drive API'),
            ),
          if (sync.joinCode case final code?
              when !sync.joinsByCode && sync.state != SyncState.signedOut)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: OutlinedButton.icon(
                onPressed: () => showJoinCode(context, code),
                icon: const Icon(Icons.smartphone_rounded, size: 20),
                label: const Text('Подключить телефон'),
              ),
            ),
        ],
      ),
      [
        TextButton(
          onPressed: sync.disconnect,
          child: const Text('Отключить'),
        ),
        // На телефоне кнопки не помещаются в ряд, а закрыть можно и «назад».
        if (!sync.joinsByCode)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        if (sync.state == SyncState.signedOut)
          FilledButton(
            onPressed: sync.connect,
            child: Text(sync.joinsByCode ? 'Отсканировать код' : 'Войти'),
          )
        else
          FilledButton(
            onPressed: sync.state == SyncState.syncing ? null : sync.syncNow,
            child: const Text('Синхронизировать'),
          ),
      ],
    );
  }

  static String _whatHappensNext(SyncState state) => switch (state) {
    SyncState.offline => ' и уйдёт само, когда появится сеть',
    SyncState.signedOut => ' и уйдёт само после входа',
    _ => '',
  };

  static String _describeMoment(DateTime t) {
    final now = DateTime.now();
    final day = dayOf(t) == dayOf(now)
        ? 'сегодня'
        : formatDayRelativeTo(t, now);
    return '$day в ${formatTime(t)}';
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.text,
    this.action,
    this.onPressed,
  });

  final int number;
  final String text;
  final String? action;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 28,
            child: Text(
              '$number',
              style: TextStyle(color: p.muted, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text),
                if (action case final label?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton(
                      onPressed: onPressed,
                      child: Text(label),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorText extends StatelessWidget {
  const _ErrorText(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(message, style: TextStyle(color: context.palette.danger)),
  );
}
