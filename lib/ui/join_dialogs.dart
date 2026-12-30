import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../sync/join_code.dart';
import '../sync/sync_service.dart';
import 'theme.dart';

/// Показывает на компьютере код для телефона.
Future<void> showJoinCode(BuildContext context, JoinCode code) => showDialog(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Подключить телефон'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Открой «Навыки» на телефоне, нажми на облако вверху и '
              'отсканируй этот код.',
            ),
            const SizedBox(height: 20),
            Center(child: QrView('$code')),
            const SizedBox(height: 16),
            Text(
              'Никому не показывай код: с ним можно читать и менять данные '
              'программы на твоём Диске.',
              style: TextStyle(color: context.palette.muted),
            ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Готово'),
      ),
    ],
  ),
);

/// Запасной путь для телефона, если сканер не работает.
Future<void> showCodeInput(BuildContext context, SyncService sync) =>
    showDialog(
      context: context,
      builder: (_) => _CodeInput(sync),
    );

class _CodeInput extends StatefulWidget {
  const _CodeInput(this.sync);

  final SyncService sync;

  @override
  State<_CodeInput> createState() => _CodeInputState();
}

class _CodeInputState extends State<_CodeInput> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _connect() {
    Navigator.pop(context);
    widget.sync.connectWith(_code.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Код с компьютера'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Отсканируй код обычной камерой телефона, скопируй текст и вставь '
            'сюда.',
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _code,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Код'),
            onSubmitted: (_) => _connect(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Отмена'),
      ),
      FilledButton(onPressed: _connect, child: const Text('Подключить')),
    ],
  );
}

/// QR-код. Всегда чёрный на белом, даже в тёмной теме: иначе его прочтёт не
/// каждый сканер.
class QrView extends StatelessWidget {
  const QrView(this.data, {super.key});

  final String data;

  /// Белое поле вокруг кода, в клетках. Без него сканер не найдёт края.
  static const _margin = 4;

  @override
  Widget build(BuildContext context) {
    final image = QrImage(
      QrCode(
        payload: QrPayload.fromString(data),
        errorCorrectLevel: QrErrorCorrectLevel.low,
      ),
    );
    // Целое число пикселей на клетку: дробные края размываются.
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final cells = image.moduleCount + 2 * _margin;
    final cell = max(1, (300 * ratio / cells).floor()) / ratio;
    return Semantics(
      label: 'QR-код для телефона',
      image: true,
      child: CustomPaint(
        size: Size.square(cells * cell),
        painter: _QrPainter(image, cell),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image, this.cell);

  final QrImage image;
  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final dark = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var column = 0; column < image.moduleCount; column++) {
        if (!image.isDark(row, column)) continue;
        canvas.drawRect(
          Rect.fromLTWH(
            (column + QrView._margin) * cell,
            (row + QrView._margin) * cell,
            cell,
            cell,
          ),
          dark,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) =>
      old.image != image || old.cell != cell;
}
