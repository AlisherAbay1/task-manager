import 'package:intl/intl.dart';

/// «1 ч 25 мин», «45 мин», «0 мин». Секунды отбрасываются.
String formatDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes % 60;
  if (hours == 0) return '$minutes мин';
  if (minutes == 0) return '$hours ч';
  return '$hours ч $minutes мин';
}

/// «0:07:42» для идущего таймера.
String formatClock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.inHours}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// Русское склонение: 1 день, 2 дня, 5 дней.
String plural(int n, String one, String few, String many) {
  final mod100 = n % 100;
  final mod10 = n % 10;
  if (mod100 >= 11 && mod100 <= 14) return many;
  if (mod10 == 1) return one;
  if (mod10 >= 2 && mod10 <= 4) return few;
  return many;
}

/// «12 дней»
String formatDays(int n) => '$n ${plural(n, 'день', 'дня', 'дней')}';

/// «25 240»
String formatNumber(int n) => NumberFormat.decimalPattern('ru').format(n);

String capitalize(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// «Среда, 30 декабря»
String formatFullDay(DateTime day) =>
    capitalize(DateFormat('EEEE, d MMMM', 'ru').format(day));

/// «30 дек»
String formatShortDay(DateTime day) =>
    '${day.day} ${_shortMonths[day.month - 1]}';

/// «30 дек 2026», если год не совпадает с [reference], иначе «30 дек».
String formatDayRelativeTo(DateTime day, DateTime reference) =>
    day.year == reference.year
    ? formatShortDay(day)
    : '${formatShortDay(day)} ${day.year}';

/// «24 – 30 дек», «29 дек 2025 – 4 янв 2026»
String formatRange(DateTime from, DateTime to) {
  if (from == to) return formatShortDay(from);
  if (from.year != to.year) {
    return '${formatShortDay(from)} ${from.year} – '
        '${formatShortDay(to)} ${to.year}';
  }
  if (from.month == to.month) return '${from.day} – ${formatShortDay(to)}';
  return '${formatShortDay(from)} – ${formatShortDay(to)}';
}

String formatWeekday(DateTime day) => _weekdays[day.weekday - 1];

/// Месяц сам по себе, без числа: «май», а не «мая».
String formatShortMonth(DateTime day) =>
    day.month == DateTime.may ? 'май' : _shortMonths[day.month - 1];

/// «Декабрь 2026»
String formatMonth(DateTime day) =>
    capitalize(DateFormat('LLLL y', 'ru').format(day));

String formatTime(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

const _weekdays = ['пн', 'вт', 'ср', 'чт', 'пт', 'сб', 'вс'];

const _shortMonths = [
  'янв', 'фев', 'мар', 'апр', 'мая', 'июн', //
  'июл', 'авг', 'сен', 'окт', 'ноя', 'дек',
];
