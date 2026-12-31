import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../data/export_service.dart';
import '../state/app_state.dart';
import 'inventory/waiting_cost_screen.dart' show pickCategory;
import 'widgets.dart';

/// Shows that the app is busy while [work] runs, then offers the file to save.
Future<void> _make(BuildContext context, String name, Future<Uint8List> Function() work) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Flexible(child: Text('Making the Excel file…')),
        ]),
      ),
    ),
  );
  Uint8List? bytes;
  Object? problem;
  try {
    bytes = await work();
  } catch (e) {
    problem = e;
  }
  nav.pop();
  if (!context.mounted) return;
  if (bytes == null) {
    showProblem(context, 'The Excel file was not made. ${plainError(problem!)}');
    return;
  }
  await saveFile(context, bytes, name);
}

/// Saves the inventory, all of it or one category, as an Excel file.
Future<void> exportInventory(BuildContext context) async {
  final s = context.read<AppState>();
  final picked = await pickCategory(context, 'Which products?');
  if (picked == null || !context.mounted) return;
  final part = picked.$1 == null ? '' : ' ${picked.$2.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), '')}';
  await _make(context, 'Caspe inventory$part ${dayKey(DateTime.now())}.xlsx', () => s.exports.inventory(categoryId: picked.$1));
}

/// Saves the sales of a day or a longer time as an Excel file. [day] is offered first.
Future<void> exportSales(BuildContext context, {DateTime? day}) async {
  final s = context.read<AppState>();
  final now = DateTime.now();
  final today = startOfDay(now), tomorrow = DateTime(now.year, now.month, now.day + 1);
  final first = await s.reports.firstDay() ?? today;
  if (!context.mounted) return;
  final choices = <(String, DateTime, DateTime)>[
    if (day != null && day != today) (dateLabel(day), day, DateTime(day.year, day.month, day.day + 1)),
    ('Today', today, tomorrow),
    ('This week', DateTime(today.year, today.month, today.day - (today.weekday - 1)), tomorrow),
    ('This month', DateTime(today.year, today.month), tomorrow),
    ('Last month', DateTime(today.year, today.month - 1), DateTime(today.year, today.month)),
    ('This year', DateTime(today.year), tomorrow),
    ('All sales', first.isBefore(today) ? first : today, tomorrow),
  ];
  final picked = await showDialog<Object>(
    context: context,
    builder: (ctx) => SimpleDialog(title: const Text('Which sales?'), children: [
      for (final c in choices) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, c), child: Text(c.$1)),
      SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'pick'), child: const Text('Pick dates')),
    ]),
  );
  if (picked == null || !context.mounted) return;
  late DateTime from, to;
  if (picked is (String, DateTime, DateTime)) {
    from = picked.$2;
    to = picked.$3;
  } else {
    final r = await showDateRangePicker(
        context: context, firstDate: DateTime(2000), lastDate: now, initialDateRange: DateTimeRange(start: DateTime(now.year, now.month), end: today));
    if (r == null || !context.mounted) return;
    from = startOfDay(r.start);
    to = DateTime(r.end.year, r.end.month, r.end.day + 1);
  }
  final lines = await s.exports.countLines(from, to);
  if (!context.mounted) return;
  if (lines == 0) {
    showProblem(context, 'There are no sales in that time.');
    return;
  }
  if (lines > ExportService.maxLines) {
    showProblem(context, 'That is ${count(lines)} items sold, too many for one file. Pick a shorter time, such as one month.');
    return;
  }
  final last = to.subtract(const Duration(hours: 12));
  final name = dayKey(from) == dayKey(last) ? dayKey(from) : '${dayKey(from)} to ${dayKey(last)}';
  await _make(context, 'Caspe sales $name.xlsx', () => s.exports.sales(from, to));
}
