import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// UUID v7: unique on every device and sortable by time.
String newId() => _uuid.v7();

/// Local time as ISO text, e.g. 2026-12-23T17:20:05.123. Sorts and compares as text.
String nowIso() => DateTime.now().toIso8601String();

String isoOf(DateTime d) => d.toIso8601String();

/// The day a time falls on, as "2026-12-29".
String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

final NumberFormat _money = NumberFormat('#,##0.00', 'en_US');
final NumberFormat _kg = NumberFormat('#,##0.###', 'en_US');
final NumberFormat _int = NumberFormat('#,##0', 'en_US');

/// Centavos to "₱1,234.50". Negative values get a minus sign before the peso sign.
String peso(int centavos) {
  final s = _money.format(centavos.abs() / 100);
  return centavos < 0 ? '-₱$s' : '₱$s';
}

/// Centavos to "1,234.50" with no sign.
String money(int centavos) => _money.format(centavos / 100);

/// Grams to "12.5 kg".
String kg(int grams) => '${_kg.format(grams / 1000)} kg';

/// Bytes to "12.3 MB".
String mb(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';

String count(int n) => _int.format(n);

/// An error in plain words, without Dart's own prefix.
String plainError(Object e) => e is StateError ? e.message : (e is FormatException ? e.message : '$e');

/// A name for comparing: "Hog  Grower " and "hog grower" are the same.
String nameKey(String s) => s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// "₱1,234.50", "1234.5", "1,234" to centavos. Returns null when it is not a number.
int? parseMoney(String text) {
  final t = text.replaceAll(RegExp(r'[₱,\s]'), '');
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  if (v == null) return null;
  return (v * 100).round();
}

/// "3.5" kilos to 3500 grams.
int? parseKgToGrams(String text) {
  final t = text.replaceAll(RegExp(r'[,\s]'), '').replaceAll('kg', '');
  if (t.isEmpty) return null;
  final v = double.tryParse(t);
  if (v == null) return null;
  return (v * 1000).round();
}

int? parseInt(String text) => int.tryParse(text.replaceAll(RegExp(r'[,\s]'), '').replaceFirst(RegExp(r'\.0+$'), ''));

const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

/// Reads a date typed in Excel: 2026-12-29, 12/29/2026 (month first), 29 Dec 2026,
/// Dec 29, 2026, or Excel's own day number. Returns null when it is not a real date.
DateTime? parseDate(String text) {
  final t = text.trim().toLowerCase();
  DateTime? make(int y, int m, int d) {
    if (y < 100) y += 2000;
    if (y < 1990 || y > 2100) return null;
    final v = DateTime(y, m, d);
    return v.month == m && v.day == d ? v : null;
  }

  var m = RegExp(r'^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})').firstMatch(t);
  if (m != null) return make(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  m = RegExp(r'^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})$').firstMatch(t);
  if (m != null) return make(int.parse(m[3]!), int.parse(m[1]!), int.parse(m[2]!));
  m = RegExp(r'^(\d{1,2})[\s-]+([a-z]{3})[a-z]*[\s,.-]+(\d{2,4})$').firstMatch(t);
  if (m != null && _months.contains(m[2])) return make(int.parse(m[3]!), _months.indexOf(m[2]!) + 1, int.parse(m[1]!));
  m = RegExp(r'^([a-z]{3})[a-z]*[\s.]+(\d{1,2})[\s,]+(\d{4})$').firstMatch(t);
  if (m != null && _months.contains(m[1])) return make(int.parse(m[3]!), _months.indexOf(m[1]!) + 1, int.parse(m[2]!));
  final serial = double.tryParse(t);
  if (serial != null && serial > 32000 && serial < 74000) return DateTime(1899, 12, 30 + serial.floor());
  return null;
}

String dateLabel(DateTime d) => DateFormat('EEE, d MMM yyyy', 'en_US').format(d);
String timeLabel(DateTime d) => DateFormat('h:mm a', 'en_US').format(d);
String monthLabel(DateTime d) => DateFormat('MMM yyyy', 'en_US').format(d);
String shortDate(DateTime d) => DateFormat('d MMM', 'en_US').format(d);
String dateTimeLabel(DateTime d) => DateFormat('d MMM yyyy, h:mm a', 'en_US').format(d);

DateTime startOfDay(DateTime d) => DateTime(d.year, d.month, d.day);

/// PIN hashing: SHA-256 of salt + PIN. The PIN itself is never stored.
String newSalt() {
  final r = Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  return base64Url.encode(bytes);
}

String hashPin(String pin, String salt) => sha256.convert(utf8.encode('$salt:$pin')).toString();

String animalLabel(String? a) {
  switch (a) {
    case 'poultry':
      return 'Poultry';
    case 'pigs':
      return 'Pigs';
    case 'dogs':
      return 'Dogs';
    case 'cats':
      return 'Cats';
    case 'fish':
      return 'Fish';
    case 'other':
      return 'Other animals';
    default:
      return 'No animal';
  }
}

const animals = ['poultry', 'pigs', 'dogs', 'cats', 'fish', 'other'];

String paymentLabel(String m) {
  switch (m) {
    case 'gcash':
      return 'GCash';
    case 'card':
      return 'Card';
    default:
      return 'Cash';
  }
}
