import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'db.dart';
import 'models.dart';

/// The expense kinds always offered. Any other name can be typed.
const expenseKinds = ['Salaries', 'Daily needs', 'Parcels and delivery', 'Electricity and water', 'Rent', 'Repairs'];

/// Expenses are kept apart from sales and never change a product's cost or profit.
class ExpenseRepo {
  ExpenseRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  Future<List<Expense>> between(DateTime from, DateTime to) async {
    final rows = await db.query('expenses',
        where: 'deleted_at IS NULL AND day >= ? AND day < ?', whereArgs: [dayKey(from), dayKey(to)], orderBy: 'day DESC, created_at DESC');
    return rows.map(Expense.fromRow).toList();
  }

  Future<int> totalC(DateTime from, DateTime to) async =>
      Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COALESCE(SUM(amount_c), 0) FROM expenses WHERE deleted_at IS NULL AND day >= ? AND day < ?', [dayKey(from), dayKey(to)])) ??
      0;

  /// The first day with an expense, for the "All time" range.
  Future<DateTime?> firstDay() async {
    final d = (await db.rawQuery('SELECT MIN(day) AS d FROM expenses WHERE deleted_at IS NULL')).first['d'] as String?;
    return d == null ? null : DateTime.parse(d);
  }

  /// The usual kinds, then any others typed before.
  Future<List<String>> kinds() async {
    final used = await db.rawQuery('SELECT category FROM expenses WHERE deleted_at IS NULL GROUP BY category ORDER BY COUNT(*) DESC');
    return {...expenseKinds, for (final r in used) r['category'] as String}.toList();
  }

  Future<void> save({String? id, required DateTime day, required String category, required int amountC, String? note, required String userId}) async {
    final now = nowIso();
    final values = {
      'day': dayKey(day),
      'category': category.trim(),
      'amount_c': amountC,
      'note': (note ?? '').trim().isEmpty ? null : note!.trim(),
      'updated_at': now,
    };
    if (id == null) {
      await db.insert('expenses', {...values, 'id': newId(), 'user_id': userId, 'created_at': now});
    } else {
      await db.update('expenses', values, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> delete(String id) async {
    final now = nowIso();
    await db.update('expenses', {'deleted_at': now, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> restore(String id) async {
    await db.update('expenses', {'deleted_at': null, 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [id]);
  }
}
