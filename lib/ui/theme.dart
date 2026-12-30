import 'package:material_ui/material_ui.dart';

import '../data/models.dart';

/// Цвета приложения. Интерфейс нейтральный, цвет приносят навыки.
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.page,
    required this.surface,
    required this.ink,
    required this.muted,
    required this.line,
    required this.axis,
    required this.danger,
    required this.series,
  });

  final Color page;
  final Color surface;
  final Color ink;
  final Color muted;
  final Color line;
  final Color axis;
  final Color danger;

  /// Цвета навыков. Порядок подобран так, чтобы соседние оттенки различались
  /// и при нарушениях цветового зрения; у каждой темы свои тона.
  final List<Color> series;

  Color of(Skill skill) => series[skill.color % series.length];

  static const light = Palette(
    page: Color(0xFFF5F5F3),
    surface: Color(0xFFFFFFFF),
    ink: Color(0xFF191919),
    muted: Color(0xFF666666),
    line: Color(0xFFE7E7E7),
    axis: Color(0xFFC2C2C2),
    danger: Color(0xFFDC3C3D),
    series: [
      Color(0xFF257DE0),
      Color(0xFFF47230),
      Color(0xFF00B894),
      Color(0xFFF2A600),
      Color(0xFFEE7FAC),
      Color(0xFF008A17),
      Color(0xFF6A4CE2),
      Color(0xFFEC4647),
    ],
  );

  static const dark = Palette(
    page: Color(0xFF0E0E0F),
    surface: Color(0xFF191919),
    ink: Color(0xFFEFEFEF),
    muted: Color(0xFF9C9C9C),
    line: Color(0xFF303030),
    axis: Color(0xFF474747),
    danger: Color(0xFFEB6263),
    series: [
      Color(0xFF338CED),
      Color(0xFFE76624),
      Color(0xFF00A888),
      Color(0xFFD28E05),
      Color(0xFFE24D8B),
      Color(0xFF0AAC23),
      Color(0xFF9887EF),
      Color(0xFFEB6263),
    ],
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

extension PaletteContext on BuildContext {
  Palette get palette => Theme.of(this).extension<Palette>()!;
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.light ? Palette.light : Palette.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: p.series.first,
        brightness: brightness,
      ).copyWith(
        primary: p.ink,
        onPrimary: p.surface,
        secondaryContainer: p.line,
        onSecondaryContainer: p.ink,
        surface: p.surface,
        onSurface: p.ink,
        onSurfaceVariant: p.muted,
        surfaceContainerHigh: p.surface,
        outline: p.axis,
        outlineVariant: p.line,
        error: p.danger,
      );

  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  const buttonPadding = EdgeInsets.symmetric(horizontal: 20, vertical: 14);

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: p.page,
    extensions: [p],
    dividerTheme: DividerThemeData(color: p.line, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: rounded, padding: buttonPadding),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: rounded,
        padding: buttonPadding,
        side: BorderSide(color: p.axis),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: rounded, padding: buttonPadding),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: p.ink,
        selectedForegroundColor: p.surface,
        side: BorderSide(color: p.line),
        shape: rounded,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.line),
      ),
    ),
  );
}

/// Моноширинные цифры, чтобы идущий таймер не дрожал.
const tabularFigures = [FontFeature.tabularFigures()];

const skillIcons = <String, IconData>{
  'star': Icons.star_rounded,
  'code': Icons.code_rounded,
  'language': Icons.translate_rounded,
  'book': Icons.menu_book_rounded,
  'write': Icons.edit_rounded,
  'music': Icons.music_note_rounded,
  'piano': Icons.piano_rounded,
  'draw': Icons.brush_rounded,
  'camera': Icons.photo_camera_rounded,
  'fitness': Icons.fitness_center_rounded,
  'run': Icons.directions_run_rounded,
  'mind': Icons.self_improvement_rounded,
  'math': Icons.calculate_rounded,
  'science': Icons.science_rounded,
  'cook': Icons.restaurant_rounded,
  'work': Icons.work_rounded,
};

IconData iconOf(Skill skill) => skillIcons[skill.icon] ?? Icons.star_rounded;
