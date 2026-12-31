import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'catalog_repo.dart';
import 'db.dart';
import 'models.dart';
import 'settings_repo.dart';

const fixReasons = ['Wrong quantity typed', 'Wrong price', 'Wrong payment method', 'Customer returned an item', 'Other'];
const voidReasons = ['Customer cancelled', 'Rang up by mistake', 'Duplicate sale', 'Customer returned everything', 'Other'];

/// An edited line in "Fix a sale". qty is in sacks, grams or pieces, even for a
/// line sold as boxes. 0 removes the line.
class FixLine {
  FixLine({required this.item, required this.qty, required this.unitPriceC});

  final SaleItem item;
  int qty;
  int unitPriceC;

  bool get isKilo => item.unit == 'kilo';
  int get totalC => isKilo ? (unitPriceC * qty / 1000).round() : unitPriceC * (qty ~/ item.packSize);

  /// The same share of the cost it was sold at.
  int get costC => item.qty == 0 ? 0 : (item.costC * qty / item.qty).round();

  int get profitC => item.noCost ? 0 : totalC - costC;

  /// What is still saved against the normal price, for a line that was discounted.
  int get discountC {
    final list = item.listPriceC;
    if (list == null || unitPriceC >= list) return 0;
    return (isKilo ? (list * qty / 1000).round() : list * (qty ~/ item.packSize)) - totalC;
  }
}

class SalesRepo {
  SalesRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  Future<String> _nextReceipt(DatabaseExecutor t, {required bool manual}) async {
    final key = manual ? K.nextManual : K.nextReceipt;
    final rows = await t.query('settings', where: 'key = ?', whereArgs: [key]);
    final n = rows.isEmpty ? 1 : (int.tryParse((rows.first['value'] as String?) ?? '1') ?? 1);
    await t.insert('settings', {'key': key, 'value': '${n + 1}'}, conflictAlgorithm: ConflictAlgorithm.replace);
    String prefix = 'M';
    if (!manual) {
      final dev = await t.query('settings', where: 'key = ?', whereArgs: [K.deviceCode]);
      prefix = dev.isEmpty ? 'T1' : ((dev.first['value'] as String?) ?? 'T1');
    }
    return '$prefix-${n.toString().padLeft(6, '0')}';
  }

  /// Saves a sale with its lines and stock movements in one transaction.
  /// Today's totals change the moment this returns. [heldSales] is what is still open
  /// afterwards; it is saved in the same step, so a brownout cannot bring a paid sale back.
  Future<String> completeSale({
    required List<CartLine> cart,
    required String paymentMethod,
    String? paymentRef,
    int? tenderedC,
    required String userId,
    bool manual = false,
    DateTime? at,
    String? note,
    String? customer,
    String? heldSales,
  }) async {
    if (cart.isEmpty) throw StateError('The cart is empty.');
    return db.transaction((t) async {
      final id = await insertSale(t,
          cart: cart, paymentMethod: paymentMethod, paymentRef: paymentRef, tenderedC: tenderedC, userId: userId, manual: manual, at: at, note: note, customer: customer);
      if (heldSales != null) {
        await t.insert('settings', {'key': K.heldSales, 'value': heldSales}, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return id;
    });
  }

  /// The same, inside a transaction that is already open.
  Future<String> insertSale(
    DatabaseExecutor t, {
    required List<CartLine> cart,
    required String paymentMethod,
    String? paymentRef,
    int? tenderedC,
    required String userId,
    bool manual = false,
    DateTime? at,
    String? note,
    String? customer,
  }) async {
    final id = newId();
    final when = at == null ? nowIso() : isoOf(at);
    final receiptNo = await _nextReceipt(t, manual: manual);
    final day = when.substring(0, 10);
    final last = await t.rawQuery('SELECT MAX(day_no) FROM sales WHERE created_at >= ? AND created_at < ?', [day, '$day~']);
    var total = 0, cost = 0, profit = 0, noCost = 0, discount = 0;
    for (final l in cart) {
      discount += l.discountC;
      total += l.totalC;
      cost += l.costC;
      profit += l.profitC;
      if (l.noCost) noCost += l.totalC;
    }
    await t.insert('sales', {
      'id': id,
      'receipt_no': receiptNo,
      'status': 'completed',
      'source': manual ? 'manual' : 'app',
      'total_c': total,
      'cost_c': cost,
      'profit_c': profit,
      'no_cost_c': noCost,
      'discount_c': discount,
      'customer': (customer ?? '').trim().isEmpty ? null : customer!.trim(),
      'day_no': (Sqflite.firstIntValue(last) ?? 0) + 1,
      'payment_method': paymentMethod,
      'payment_ref': paymentRef,
      'tendered_c': tenderedC,
      'change_c': tenderedC == null ? null : tenderedC - total,
      'user_id': userId,
      'note': note,
      'edited': 0,
      'created_at': when,
      'updated_at': nowIso(),
    });
    for (final l in cart) {
      final p = l.product;
      await t.insert('sale_items', {
        'id': newId(),
        'sale_id': id,
        'product_id': p.id,
        'product_name': p.name,
        'category_id': p.categoryId,
        'brand_id': p.brandId,
        'animal': p.animal,
        'unit': l.isPack ? 'piece' : l.unit,
        'qty': l.stockQty,
        'pack': l.isPack ? l.unit : null,
        'pack_size': l.isPack ? l.packSize : null,
        'unit_price_c': l.unitPriceC,
        'list_price_c': l.discountC > 0 ? l.listPriceC : null,
        'discount_c': l.discountC,
        'unit_cost_c': l.unitCostC,
        'total_c': l.totalC,
        'cost_c': l.costC,
        'profit_c': l.profitC,
        'no_cost': l.noCost ? 1 : 0,
        'bucket': l.bucket,
      });
      await t.insert('stock_movements', {
        'id': newId(),
        'product_id': p.id,
        'type': 'sale',
        'units': l.isKilo ? 0 : -l.stockQty,
        'grams': l.isKilo ? -l.qty : 0,
        'value_c': -l.costC,
        'reason': receiptNo,
        'ref_id': id,
        'user_id': userId,
        'created_at': when,
      });
    }
    await rebuildDay(t, day);
    return id;
  }

  /// The sale that already used this GCash reference, or null. A voided sale does
  /// not count, so its payment can be used when the sale is rung up again.
  Future<Sale?> gcashUsed(String ref, {String? exceptId}) async {
    final rows = await db.query('sales',
        where: "payment_ref = ? AND payment_method = 'gcash' AND status = 'completed' AND id <> ?", whereArgs: [ref, exceptId ?? ''], limit: 1);
    return rows.isEmpty ? null : Sale.fromRow(rows.first);
  }

  /// A sale with the same lines and total saved in the last [minutes], if any.
  /// Checkout uses it to ask before saving what looks like the same sale twice.
  Future<Sale?> recentTwin(List<CartLine> cart, {int minutes = 3}) async {
    final total = cart.fold<int>(0, (sum, l) => sum + l.totalC);
    final from = isoOf(DateTime.now().subtract(Duration(minutes: minutes)));
    final rows = await db.query('sales',
        where: "created_at >= ? AND status = 'completed' AND total_c = ?", whereArgs: [from, total], orderBy: 'created_at DESC', limit: 3);
    String keyOf(String productId, String unit, int qty) => '$productId/$unit/$qty';
    final want = [for (final l in cart) keyOf(l.product.id, l.unit, l.qty)]..sort();
    for (final r in rows) {
      final sale = Sale.fromRow(r);
      final have = [for (final i in await items(sale.id)) keyOf(i.productId, i.pack ?? i.unit, i.soldQty)]..sort();
      if (have.join('|') == want.join('|')) return sale;
    }
    return null;
  }

  /// Sales in a range, newest first. With [categoryId] or [noCostOnly], only sales
  /// that have at least one line like that. [search] looks for a product, a product
  /// code, a customer, a receipt number, "#47", or the exact total in pesos.
  Future<List<Sale>> salesBetween(DateTime from, DateTime to, {String? categoryId, bool noCostOnly = false, String search = ''}) async {
    final line = [if (categoryId != null) 'i.category_id = ?', if (noCostOnly) 'i.no_cost = 1'];
    final q = search.trim();
    final short = q.startsWith('#') ? parseInt(q.substring(1)) : null; // "#47" is only ever the short number
    final number = q.startsWith('#') ? null : parseInt(q), amount = q.startsWith('#') ? null : parseMoney(q);
    final find = [
      if (short != null || number != null) 's.day_no = ?',
      if (amount != null) 's.total_c = ?',
      if (short == null) ...[
        's.receipt_no LIKE ?',
        's.customer LIKE ?',
        'EXISTS (SELECT 1 FROM sale_items i LEFT JOIN products p ON p.id = i.product_id WHERE i.sale_id = s.id AND (i.product_name LIKE ? OR p.code LIKE ?))',
      ],
    ];
    final rows = await db.rawQuery('''
      SELECT s.*, u.name AS user_name,
        (SELECT group_concat(i.product_name, ', ') FROM sale_items i WHERE i.sale_id = s.id) AS item_names
      FROM sales s LEFT JOIN users u ON u.id = s.user_id
      WHERE s.created_at >= ? AND s.created_at < ?
      ${line.isEmpty ? '' : 'AND EXISTS (SELECT 1 FROM sale_items i WHERE i.sale_id = s.id AND ${line.join(' AND ')})'}
      ${q.isEmpty ? '' : 'AND (${find.join(' OR ')})'}
      ORDER BY s.created_at DESC
    ''', [
      isoOf(from),
      isoOf(to),
      if (categoryId != null) categoryId,
      if (q.isNotEmpty) ...[
        if (short != null || number != null) short ?? number,
        if (amount != null) amount,
        if (short == null) ...['%$q%', '%$q%', '%$q%', '%$q%'],
      ],
    ]);
    return rows.map(Sale.fromRow).toList();
  }

  Future<Sale?> sale(String id) async {
    final rows = await db.rawQuery(
        'SELECT s.*, u.name AS user_name FROM sales s LEFT JOIN users u ON u.id = s.user_id WHERE s.id = ?', [id]);
    return rows.isEmpty ? null : Sale.fromRow(rows.first);
  }

  Future<List<SaleItem>> items(String saleId) async {
    final rows = await db.query('sale_items', where: 'sale_id = ?', whereArgs: [saleId], orderBy: 'rowid');
    return rows.map(SaleItem.fromRow).toList();
  }

  Future<List<Map<String, Object?>>> corrections(String saleId) {
    return db.rawQuery('''
      SELECT c.*, u.name AS user_name FROM sale_corrections c LEFT JOIN users u ON u.id = c.user_id
      WHERE c.sale_id = ? ORDER BY c.created_at DESC
    ''', [saleId]);
  }

  Future<void> _keepBefore(DatabaseExecutor t, Sale s, List<SaleItem> items,
      {required String kind, required String reason, String? note, required String userId}) {
    final before = jsonEncode({
      'total_c': s.totalC,
      'cost_c': s.costC,
      'profit_c': s.profitC,
      'payment_method': s.paymentMethod,
      'payment_ref': s.paymentRef,
      'items': items.map((i) => i.toMap()).toList(),
    });
    return t.insert('sale_corrections', {
      'id': newId(),
      'sale_id': s.id,
      'kind': kind,
      'reason': reason,
      'note': note,
      'before_json': before,
      'user_id': userId,
      'created_at': nowIso(),
    });
  }

  /// Fix a sale: keeps the first version, replaces the lines, and moves stock by the difference.
  Future<void> fixSale(Sale s, List<FixLine> lines,
      {required String paymentMethod, String? paymentRef, required String reason, String? note, required String userId}) async {
    await db.transaction((t) async {
      final old = (await t.query('sale_items', where: 'sale_id = ?', whereArgs: [s.id])).map(SaleItem.fromRow).toList();
      await _keepBefore(t, s, old, kind: 'fix', reason: reason, note: note, userId: userId);

      // Stock difference per product and unit kind: old quantity back in, new quantity out.
      final unitsDiff = <String, int>{};
      final gramsDiff = <String, int>{};
      final costDiff = <String, int>{};
      for (final i in old) {
        if (i.unit == 'kilo') {
          gramsDiff[i.productId] = (gramsDiff[i.productId] ?? 0) + i.qty;
        } else {
          unitsDiff[i.productId] = (unitsDiff[i.productId] ?? 0) + i.qty;
        }
        costDiff[i.productId] = (costDiff[i.productId] ?? 0) + i.costC;
      }
      await t.delete('sale_items', where: 'sale_id = ?', whereArgs: [s.id]);
      var total = 0, cost = 0, profit = 0, noCost = 0, discount = 0;
      for (final l in lines) {
        if (l.qty <= 0) continue;
        discount += l.discountC;
        final i = l.item;
        final lineTotal = l.totalC, lineCost = l.costC;
        total += lineTotal;
        cost += lineCost;
        profit += l.profitC;
        if (i.noCost) noCost += lineTotal;
        await t.insert('sale_items', {
          ...i.toMap(),
          'id': newId(),
          'qty': l.qty,
          'unit_price_c': l.unitPriceC,
          'list_price_c': l.discountC > 0 ? i.listPriceC : null,
          'discount_c': l.discountC,
          'total_c': lineTotal,
          'cost_c': lineCost,
          'profit_c': l.profitC,
        });
        if (i.unit == 'kilo') {
          gramsDiff[i.productId] = (gramsDiff[i.productId] ?? 0) - l.qty;
        } else {
          unitsDiff[i.productId] = (unitsDiff[i.productId] ?? 0) - l.qty;
        }
        costDiff[i.productId] = (costDiff[i.productId] ?? 0) - lineCost;
      }
      final now = nowIso();
      final ids = {...unitsDiff.keys, ...gramsDiff.keys};
      for (final pid in ids) {
        final u = unitsDiff[pid] ?? 0, g = gramsDiff[pid] ?? 0;
        if (u == 0 && g == 0) continue;
        await t.insert('stock_movements', {
          'id': newId(),
          'product_id': pid,
          'type': 'correction',
          'units': u,
          'grams': g,
          'value_c': costDiff[pid] ?? 0,
          'reason': 'Fix of ${s.receiptNo}: $reason',
          'ref_id': s.id,
          'user_id': userId,
          'created_at': now,
        });
      }
      await t.update(
          'sales',
          {
            'total_c': total,
            'cost_c': cost,
            'profit_c': profit,
            'no_cost_c': noCost,
            'discount_c': discount,
            'payment_method': paymentMethod,
            'payment_ref': paymentRef,
            'tendered_c': null,
            'change_c': null,
            'edited': 1,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [s.id]);
      await rebuildDay(t, dayKey(s.createdAt));
    });
  }

  /// Sales and profit of only the matching lines in a range: one category, products
  /// with no cost yet, or both.
  Future<(int, int)> linesTotal(DateTime from, DateTime to, {String? categoryId, bool noCostOnly = false}) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(i.total_c), 0) AS t, COALESCE(SUM(i.profit_c), 0) AS p
      FROM sales s JOIN sale_items i ON i.sale_id = s.id
      WHERE s.created_at >= ? AND s.created_at < ? AND s.status = 'completed'
      ${categoryId == null ? '' : 'AND i.category_id = ?'} ${noCostOnly ? 'AND i.no_cost = 1' : ''}
    ''', [isoOf(from), isoOf(to), if (categoryId != null) categoryId]);
    return ((rows.first['t'] as num).toInt(), (rows.first['p'] as num).toInt());
  }

  /// What was sold of each product before its cost was known, by product id.
  Future<Map<String, int>> waitingByProduct() async {
    final rows = await db.rawQuery('''
      SELECT i.product_id, SUM(i.total_c) AS c FROM sale_items i JOIN sales s ON s.id = i.sale_id
      WHERE i.no_cost = 1 AND s.status = 'completed' GROUP BY i.product_id
    ''');
    return {for (final r in rows) r['product_id'] as String: (r['c'] as num).toInt()};
  }

  /// How much was sold of these products before their cost was known, in centavos.
  Future<int> waitingC(Iterable<String> productIds) async {
    var sum = 0;
    for (final id in productIds) {
      sum += Sqflite.firstIntValue(await db.rawQuery('''
            SELECT COALESCE(SUM(i.total_c), 0) FROM sale_items i JOIN sales s ON s.id = i.sale_id
            WHERE i.product_id = ? AND i.no_cost = 1 AND s.status = 'completed'
          ''', [id])) ??
          0;
    }
    return sum;
  }

  /// Uses each product's cost of today for the sales, deliveries and losses that were
  /// saved while its cost was not known. Their profit then counts on the day of the sale.
  Future<void> applyCost(Iterable<String> productIds) async {
    await db.transaction((t) async {
      final days = <String>{};
      for (final id in productIds) {
        final found = await t.query('products', where: 'id = ? AND no_cost = 0', whereArgs: [id]);
        if (found.isEmpty) continue;
        final p = Product.fromRow(found.first);
        // The cost of [whole] pieces or sacks. A box cost stays exact this way.
        final byPack = p.hasPacks && p.packCostC != null;
        final whole = byPack ? p.packCostC! : p.costC, per = byPack ? p.bigSize : 1;
        final sackG = (p.sackWeightG ?? 0) > 0 ? p.sackWeightG! : 1;
        for (final r in await t.rawQuery('''
          SELECT DISTINCT substr(s.created_at, 1, 10) AS d FROM sale_items i JOIN sales s ON s.id = i.sale_id
          WHERE i.product_id = ? AND i.no_cost = 1
        ''', [id])) {
          days.add(r['d'] as String);
        }
        await t.execute('''
          UPDATE sale_items SET
            unit_cost_c = CASE WHEN unit = 'kilo' THEN ? ELSE CAST(ROUND(? * 1.0 * COALESCE(pack_size, 1) / ?) AS INTEGER) END,
            cost_c = CASE WHEN unit = 'kilo' THEN CAST(ROUND(? * 1.0 * qty / ?) AS INTEGER) ELSE CAST(ROUND(? * 1.0 * qty / ?) AS INTEGER) END
          WHERE product_id = ? AND no_cost = 1
        ''', [p.costPerKgC, whole, per, p.costC, sackG, whole, per, id]);
        await t.execute('UPDATE sale_items SET profit_c = total_c - cost_c WHERE product_id = ? AND no_cost = 1', [id]);
        await t.execute('''
          UPDATE sales SET
            cost_c = (SELECT SUM(i.cost_c) FROM sale_items i WHERE i.sale_id = sales.id),
            profit_c = (SELECT SUM(i.profit_c) FROM sale_items i WHERE i.sale_id = sales.id),
            no_cost_c = (SELECT COALESCE(SUM(i.total_c), 0) FROM sale_items i WHERE i.sale_id = sales.id AND i.no_cost = 1 AND i.product_id <> ?)
          WHERE id IN (SELECT sale_id FROM sale_items WHERE product_id = ? AND no_cost = 1)
        ''', [id, id]);
        await t.execute('UPDATE sale_items SET no_cost = 0 WHERE product_id = ? AND no_cost = 1', [id]);
        await t.execute('''
          UPDATE stock_movements SET value_c = CAST(ROUND(? * 1.0 * units / ?) AS INTEGER) + CAST(ROUND(? * 1.0 * grams / ?) AS INTEGER)
          WHERE product_id = ? AND value_c = 0
            AND (type IN ('initial', 'restock', 'sale', 'void', 'correction', 'loss') OR (type = 'adjust' AND reason IN ('Loss undone', 'Restock undone')))
        ''', [whole, per, p.costC, sackG, id]);
      }
      for (final d in days) {
        await rebuildDay(t, d);
      }
    });
  }

  Future<int> countAll() async => Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM sales')) ?? 0;

  /// Deletes every sale and receipt, with their profit. Products, recorded losses
  /// and imported past profit stay. Stock stays as it is now, or goes back to what
  /// it was before the sales with [putStockBack]. Receipt numbers carry on, so a
  /// printed receipt never shares its number with a new one.
  Future<int> deleteAll({required bool putStockBack, required String userId}) {
    return db.transaction((t) async {
      final n = Sqflite.firstIntValue(await t.rawQuery('SELECT COUNT(*) FROM sales')) ?? 0;
      await bulkMoves(t, () async {
        if (!putStockBack) {
          // One line per product takes the place of all its sales.
          await t.execute('''
            INSERT INTO stock_movements (id, product_id, type, units, grams, value_c, reason, user_id, created_at)
            SELECT lower(hex(randomblob(16))), m.product_id, 'adjust', SUM(m.units), SUM(m.grams), SUM(m.value_c), 'Sold before the sales were cleared', ?, ?
            FROM stock_movements m JOIN products p ON p.id = m.product_id
            WHERE m.type IN ('sale','void','correction') AND p.deleted_at IS NULL
            GROUP BY m.product_id HAVING SUM(m.units) <> 0 OR SUM(m.grams) <> 0
          ''', [userId, nowIso()]);
        }
        await t.execute("DELETE FROM stock_movements WHERE type IN ('sale','void','correction')");
      });
      for (final table in const ['sale_corrections', 'sale_items', 'sales', 'daily_profit']) {
        await t.delete(table);
      }
      await t.execute('UPDATE difference_steps SET sale_id = NULL WHERE sale_id IS NOT NULL');
      await CatalogRepo.purgeDeleted(t);
      return n;
    });
  }

  /// Void a sale: it stays listed, stops counting, and its stock comes back.
  Future<void> voidSale(Sale s, {required String reason, String? note, required String userId}) async {
    await db.transaction((t) async {
      final items = (await t.query('sale_items', where: 'sale_id = ?', whereArgs: [s.id])).map(SaleItem.fromRow).toList();
      await _keepBefore(t, s, items, kind: 'void', reason: reason, note: note, userId: userId);
      final now = nowIso();
      for (final i in items) {
        await t.insert('stock_movements', {
          'id': newId(),
          'product_id': i.productId,
          'type': 'void',
          'units': i.unit == 'kilo' ? 0 : i.qty,
          'grams': i.unit == 'kilo' ? i.qty : 0,
          'value_c': i.costC,
          'reason': 'Void of ${s.receiptNo}: $reason',
          'ref_id': s.id,
          'user_id': userId,
          'created_at': now,
        });
      }
      await t.update('sales', {'status': 'voided', 'void_reason': reason, 'voided_at': now, 'updated_at': now},
          where: 'id = ?', whereArgs: [s.id]);
      await rebuildDay(t, dayKey(s.createdAt));
    });
  }
}
