import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'db.dart';
import 'models.dart';

const lossReasons = [
  'Eaten by rats or pests',
  'Spilled while serving',
  'Wet or spoiled',
  'Torn or damaged sack',
  'Expired',
  'Other',
];

const servingWaste = 'Serving waste';

/// How a count typed by hand is saved. It is not a loss and does not change profit.
const stockCorrected = 'Stock corrected';

/// Writes one stock movement. Triggers keep stock_totals in step with it.
Future<void> insertMove(DatabaseExecutor t,
    {required String productId,
    required String type,
    int units = 0,
    int grams = 0,
    int valueC = 0,
    String? reason,
    String? note,
    String? refId,
    required String userId,
    String? at}) {
  return t.insert('stock_movements', {
    'id': newId(),
    'product_id': productId,
    'type': type,
    'units': units,
    'grams': grams,
    'value_c': valueC,
    'reason': reason,
    'note': note,
    'ref_id': refId,
    'user_id': userId,
    'created_at': at ?? nowIso(),
  });
}

class StockRepo {
  StockRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  Future<List<Movement>> movements(String productId, {int limit = 60}) async {
    final rows = await db.rawQuery('''
      SELECT m.*, u.name AS user_name,
        EXISTS (SELECT 1 FROM stock_movements x WHERE x.product_id = m.product_id AND x.created_at >= m.created_at
          AND x.type = 'adjust' AND x.ref_id = m.id) AS undone
      FROM stock_movements m
      LEFT JOIN users u ON u.id = m.user_id
      WHERE m.product_id = ? ORDER BY m.created_at DESC, m.id DESC LIMIT ?
    ''', [productId, limit]);
    return rows.map(Movement.fromRow).toList();
  }

  /// Adds sacks or pieces. A new cost updates the product and goes in price history.
  /// For a product with packs, [packCostC] is the cost of the biggest one. A null
  /// [costC] means the cost is still not known.
  Future<void> restock(Product p, {required int units, required int? costC, int? packCostC, required String userId, String? note}) async {
    final value = costC == null ? 0 : packCostC == null ? units * costC : (packCostC * units / p.bigSize).round();
    await db.transaction((t) async {
      final now = nowIso();
      await insertMove(t, productId: p.id, type: 'restock', units: units, valueC: value, reason: 'Restock', note: note, userId: userId, at: now);
      if (packCostC != null && packCostC != p.packCostC) {
        await t.update('products', {'pack_cost_c': packCostC, 'updated_at': now}, where: 'id = ?', whereArgs: [p.id]);
      }
      if (costC != null && (p.noCost || costC != p.costC)) {
        await t.update('products', {'cost_c': costC, 'no_cost': 0, 'updated_at': now}, where: 'id = ?', whereArgs: [p.id]);
        await t.insert('price_history', {
          'id': newId(),
          'product_id': p.id,
          'field': 'cost',
          'old_c': p.noCost ? null : p.costC,
          'new_c': costC,
          'source': 'restock',
          'user_id': userId,
          'created_at': now,
        });
      }
    });
  }

  /// When the same amount of the same product was added in the last [minutes], or null.
  Future<DateTime?> recentRestock(String productId, int units, {int minutes = 10}) async {
    final from = isoOf(DateTime.now().subtract(Duration(minutes: minutes)));
    for (final m in await movements(productId, limit: 20)) {
      if (m.type == 'restock' && m.units == units && !m.undone && isoOf(m.createdAt).compareTo(from) >= 0) return m.createdAt;
    }
    return null;
  }

  /// A loss from open kilos (grams) or whole sacks or pieces (units), valued at cost.
  Future<int> recordLoss(Product p, {int units = 0, int grams = 0, required String reason, String? note, required String userId}) async {
    final value = p.costOfUnits(units) + p.costOfGrams(grams);
    await insertMove(db,
        productId: p.id, type: 'loss', units: -units, grams: -grams, valueC: -value, reason: reason, note: note, userId: userId);
    return value;
  }

  /// Makes the stock match what is really there. [units] is the full count in sacks,
  /// pieces or ml. The change stays in the product's history. Returns the difference.
  Future<int> correct(Product p, int units, {String? note, required String userId}) {
    return db.transaction((t) async {
      final r = await t.query('stock_totals', where: 'product_id = ?', whereArgs: [p.id]);
      final diff = units - (r.isEmpty ? 0 : (r.first['units'] as num).toInt());
      if (diff != 0) {
        await insertMove(t,
            productId: p.id, type: 'adjust', units: diff, valueC: p.costOfUnits(diff), reason: stockCorrected, note: note, userId: userId);
      }
      return diff;
    });
  }

  /// Corrections made by hand in a range, newest first.
  Future<List<StockFix>> corrections(DateTime from, DateTime to) async {
    final rows = await db.rawQuery('''
      SELECT p.*, m.units AS fix_units, m.note AS fix_note, m.created_at AS fix_at
      FROM stock_movements m JOIN products p ON p.id = m.product_id
      WHERE m.type = 'adjust' AND m.reason = ? AND m.created_at >= ? AND m.created_at < ?
      ORDER BY m.created_at DESC
    ''', [stockCorrected, dayKey(from), dayKey(to)]);
    return [
      for (final r in rows)
        StockFix(
            product: Product.fromRow(r),
            units: (r['fix_units'] as num).toInt(),
            note: r['fix_note'] as String?,
            at: DateTime.parse(r['fix_at'] as String)),
    ];
  }

  /// Undo a loss or a restock: writes the opposite movement. Works once; returns
  /// false when it was undone before.
  Future<bool> undo(String productId, Movement m, {required String userId}) {
    return db.transaction((t) async {
      final before = await t.rawQuery("SELECT 1 FROM stock_movements WHERE product_id = ? AND type = 'adjust' AND ref_id = ? LIMIT 1", [productId, m.id]);
      if (before.isNotEmpty) return false;
      await insertMove(t,
          productId: productId,
          type: 'adjust',
          units: -m.units,
          grams: -m.grams,
          valueC: -m.valueC,
          reason: m.type == 'loss' ? 'Loss undone' : 'Restock undone',
          note: m.type == 'loss' ? m.reason : null,
          refId: m.id,
          userId: userId);
      return true;
    });
  }
}
