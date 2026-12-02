import 'package:intl/intl.dart';

String formatBytes(int bytes, {bool compact = true}) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 'B';
  for (final next in units) {
    value /= 1024;
    unit = next;
    if (value < 1024) break;
  }
  final digits = compact && value < 10 ? 1 : (value >= 100 ? 0 : 1);
  return '${value.toStringAsFixed(digits)} $unit';
}

String formatDate(DateTime date) =>
    DateFormat('MMM d, yyyy · HH:mm').format(date);
