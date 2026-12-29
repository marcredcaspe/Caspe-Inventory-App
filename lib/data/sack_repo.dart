import 'package:sqflite/sqflite.dart';

import '../core/clues.dart';
import '../core/format.dart';
import 'catalog_repo.dart';
import 'db.dart';
import 'models.dart';
import 'sales_repo.dart';
import 'stock_repo.dart';

/// What happens to the old sack's leftovers when a new sack is opened.
enum Leftovers {
  /// Pour them into the new sack.
  add,

  /// The old sack is empty.
  empty,

  /// Leave the numbers alone. Never records a loss.
  keep,
}

/// What a weight difference turns out to be.
enum GapOutcome {
  /// Match stock to the scale now and find the cause later. Not a loss.
  later,

  /// A known loss, with a reason.
  loss,

  /// A kilo sale nobody rang up. It is added as a missed sale.
  missedSale,

  /// More than expected, and the cause does not matter.
  accept,
}

/// Why a sack cannot be opened. Whole sacks can be sold ahead of a delivery, but
/// kilos need a sack that is really there.
String noSacks(String name) => 'There are no full sacks of $name in stock, so there is nothing to open. If a delivery arrived, tap Restock on the product first.';

/// Open sacks: opening, checking, and tracing every gram that went in or out.
class SackRepo {
  SackRepo(this.app, this.catalog, this.sales);

  final AppDb app;
  final CatalogRepo catalog;
  final SalesRepo sales;
  Database get db => app.db;

  // ---------------- Reading ----------------

  /// Every open sack, the ones most worth checking first.
  Future<List<OpenSack>> openSacks() async {
    final monthAgo = isoOf(DateTime.now().subtract(const Duration(days: 30)));
    final rows = await db.rawQuery('''
      SELECT x.*,
        (SELECT MAX(k.created_at) FROM sack_checks k WHERE k.product_id = x.id) AS checked_at,
        (SELECT MAX(o.opened_at) FROM open_sacks o WHERE o.product_id = x.id) AS opened_at,
        (SELECT -COALESCE(SUM(m.grams), 0) FROM stock_movements m WHERE m.product_id = x.id AND m.type = 'sale'
          AND m.created_at > MAX(?, COALESCE((SELECT MAX(k.created_at) FROM sack_checks k WHERE k.product_id = x.id), ''))) AS sold_g
      FROM (${CatalogRepo.productSelect} WHERE p.unit = 'sack' AND p.active = 1 AND COALESCE(s.grams, 0) <> 0) x
    ''', [monthAgo]);
    DateTime? time(Object? v) => v == null ? null : DateTime.parse(v as String);
    final list = [
      for (final r in rows)
        OpenSack(
          product: Product.fromRow(r),
          checkedAt: time(r['checked_at']),
          openedAt: time(r['opened_at']),
          soldG: (r['sold_g'] as num?)?.toInt() ?? 0,
        )
    ];
    list.sort((a, b) {
      final aNeg = a.product.stockGrams < 0, bNeg = b.product.stockGrams < 0;
      if (aNeg != bNeg) return aNeg ? -1 : 1;
      final byRisk = b.riskC.compareTo(a.riskC);
      if (byRisk != 0) return byRisk;
      return (a.checkedAt ?? DateTime(2000)).compareTo(b.checkedAt ?? DateTime(2000));
    });
    return list;
  }

  /// How many sacks were checked by eye or by scale today.
  Future<int> checkedToday() async {
    return Sqflite.firstIntValue(await db.rawQuery(
            "SELECT COUNT(DISTINCT product_id) FROM sack_checks WHERE created_at >= ? AND method IN ('look','weigh')", [dayKey(DateTime.now())])) ??
        0;
  }

  /// Every change to a product's open kilos, newest first, with the balance after each.
  Future<List<TrailLine>> trail(Product p, {int limit = 60}) async {
    final rows = await db.rawQuery('''
      SELECT type, grams, reason, note, ref_id, created_at FROM stock_movements
      WHERE product_id = ? AND grams <> 0 ORDER BY created_at DESC, id DESC LIMIT ?
    ''', [p.id, limit]);
    var balance = p.stockGrams;
    final out = <TrailLine>[];
    for (final r in rows) {
      final g = (r['grams'] as num).toInt();
      final type = r['type'] as String;
      out.add(TrailLine(
        type: type,
        grams: g,
        balanceG: balance,
        reason: r['reason'] as String?,
        note: r['note'] as String?,
        saleId: const ['sale', 'void', 'correction'].contains(type) ? r['ref_id'] as String? : null,
        at: DateTime.parse(r['created_at'] as String),
      ));
      balance -= g;
    }
    return out;
  }

  /// The last time a product's open weight was known to be right, or null.
  Future<String?> _lastRight(DatabaseExecutor t, String productId) async {
    final rows = await t.rawQuery('SELECT MAX(created_at) AS t FROM sack_checks WHERE product_id = ?', [productId]);
    return rows.first['t'] as String?;
  }

  static const _diffSelect = '''
    SELECT d.*, p.name AS product_name, p.cost_c, p.sack_weight_g FROM differences d JOIN products p ON p.id = d.product_id
  ''';

  Future<List<Difference>> differences({required bool solved, int limit = 100}) async {
    final rows = await db.rawQuery('$_diffSelect WHERE d.status = ? ORDER BY d.created_at DESC LIMIT ?', [solved ? 'solved' : 'open', limit]);
    return rows.map(Difference.fromRow).toList();
  }

  Future<Difference?> difference(String id) async {
    final rows = await db.rawQuery('$_diffSelect WHERE d.id = ?', [id]);
    return rows.isEmpty ? null : Difference.fromRow(rows.first);
  }

  Future<List<Map<String, Object?>>> steps(String differenceId) =>
      db.query('difference_steps', where: 'difference_id = ?', whereArgs: [differenceId], orderBy: 'created_at');

  Future<int> openDifferences() async =>
      Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM differences WHERE status = 'open'")) ?? 0;

  /// The kilo sales between the last good check and the day the gap was found.
  /// The mistake is one of these, or a sale that is missing from them.
  Future<List<SoldLine>> suspects(Difference d) async {
    final rows = await db.rawQuery('''
      SELECT s.id, s.receipt_no, si.qty, s.created_at FROM sales s JOIN sale_items si ON si.sale_id = s.id
      WHERE s.created_at > ? AND s.created_at <= ? AND s.status = 'completed' AND si.product_id = ? AND si.unit = 'kilo'
      ORDER BY s.created_at DESC LIMIT 200
    ''', [d.since == null ? isoOf(d.createdAt.subtract(const Duration(days: 30))) : isoOf(d.since!), isoOf(d.createdAt), d.productId]);
    return [
      for (final r in rows)
        SoldLine(
          saleId: r['id'] as String,
          receiptNo: r['receipt_no'] as String,
          grams: (r['qty'] as num).toInt(),
          at: DateTime.parse(r['created_at'] as String),
        )
    ];
  }

  // ---------------- Writing ----------------

  Future<Product> _fresh(DatabaseExecutor t, String id) async => (await catalog.product(id, ex: t))!;

  Future<void> _check(DatabaseExecutor t, Product p, String method, int foundG, String userId, String now) {
    return t.insert('sack_checks', {
      'id': newId(),
      'product_id': p.id,
      'method': method,
      'expected_g': p.stockGrams,
      'found_g': foundG,
      'user_id': userId,
      'created_at': now,
    });
  }

  /// "Looks right": the sack was checked by eye. Stock does not change.
  Future<void> looksRight(Product p, {required String userId}) async {
    final fresh = await _fresh(db, p.id);
    await _check(db, fresh, 'look', fresh.stockGrams, userId, nowIso());
  }

  /// Saves the real weight of an open sack. Stock matches the scale right away;
  /// [outcome] says what the gap was, or leaves it to be traced later.
  Future<void> recordWeight(Product p, int foundG, {required GapOutcome outcome, String? reason, required String userId}) async {
    await db.transaction((t) async {
      final fresh = await _fresh(t, p.id);
      final now = nowIso();
      await _settle(t, fresh, foundG, source: 'weigh', outcome: outcome, reason: reason, userId: userId, now: now);
      await _check(t, fresh, 'weigh', foundG, userId, now);
    });
  }

  /// Opens a new sack. With [Leftovers.keep] nothing else is touched.
  Future<void> openSack(Product p,
      {required Leftovers leftovers, int leftoverG = 0, GapOutcome outcome = GapOutcome.later, String? reason, required String userId}) async {
    await db.transaction((t) async {
      final now = nowIso();
      final fresh = await _fresh(t, p.id);
      var carried = fresh.stockGrams;
      if (leftovers != Leftovers.keep) {
        carried = leftovers == Leftovers.empty ? 0 : leftoverG;
        await _settle(t, fresh, carried, source: 'open', outcome: outcome, reason: reason, userId: userId, now: now);
        await _check(t, fresh, 'open', carried, userId, now);
      }
      await _open(t, fresh, carried, leftovers, userId, now);
    });
  }

  Future<void> _open(DatabaseExecutor t, Product p, int carriedG, Leftovers mode, String userId, String now) async {
    if (p.stockUnits <= 0) throw StateError(noSacks(p.name));
    final sackG = p.sackWeightG ?? 0;
    await t.update('open_sacks', {'closed_at': now}, where: 'product_id = ? AND closed_at IS NULL', whereArgs: [p.id]);
    final id = newId();
    await t.insert('open_sacks', {
      'id': id,
      'product_id': p.id,
      'sack_g': sackG,
      'leftover_g': carriedG,
      'leftover_mode': mode.name,
      'user_id': userId,
      'opened_at': now,
    });
    await insertMove(t,
        productId: p.id,
        type: 'open_sack',
        units: -1,
        grams: sackG,
        reason: mode == Leftovers.add && carriedG > 0 ? 'Opened a sack, ${kg(carriedG)} left over added in' : 'Opened a sack',
        refId: id,
        userId: userId,
        at: now);
  }

  /// Moves stock to the real weight and records the gap.
  Future<void> _settle(DatabaseExecutor t, Product p, int foundG,
      {required String source, required GapOutcome outcome, String? reason, required String userId, required String now}) async {
    final diff = foundG - p.stockGrams;
    if (diff == 0) return;
    final id = newId();
    final later = outcome == GapOutcome.later;
    await t.insert('differences', {
      'id': id,
      'product_id': p.id,
      'source': source,
      'expected_g': p.stockGrams,
      'found_g': foundG,
      'diff_g': diff,
      'left_g': later ? diff : 0,
      'since': await _lastRight(t, p.id),
      'status': later ? 'open' : 'solved',
      'user_id': userId,
      'created_at': now,
      'solved_at': later ? null : now,
    });
    if (later || diff > 0) {
      await insertMove(t,
          productId: p.id,
          type: 'adjust',
          grams: diff,
          valueC: diff.sign * p.costOfGrams(diff.abs()),
          reason: diff < 0 ? 'Weighed less than expected' : 'Weighed more than expected',
          refId: id,
          userId: userId,
          at: now);
      if (!later) await _step(t, id, 'accept', diff.abs(), userId: userId, now: now);
      return;
    }
    if (outcome == GapOutcome.missedSale) {
      final saleId = await _missedSale(t, p, -diff, userId: userId, at: DateTime.parse(now));
      await _step(t, id, 'missed_sale', -diff, saleId: saleId, userId: userId, now: now);
    } else {
      final why = reason ?? servingWaste;
      await insertMove(t,
          productId: p.id, type: 'loss', grams: diff, valueC: -p.costOfGrams(-diff), reason: why, refId: id, userId: userId, at: now);
      await _step(t, id, 'loss', -diff, reason: why, userId: userId, now: now);
    }
  }

  Future<String> _missedSale(DatabaseExecutor t, Product p, int grams, {required String userId, required DateTime at}) {
    return sales.insertSale(t,
        cart: [CartLine(product: p, unit: 'kilo', qty: grams, unitPriceC: p.kiloPriceC ?? 0)],
        paymentMethod: 'cash',
        userId: userId,
        manual: true,
        at: at,
        note: 'Missed sale found by a weight check');
  }

  Future<void> _step(DatabaseExecutor t, String differenceId, String kind, int grams,
      {String? reason, String? saleId, required String userId, required String now}) {
    return t.insert('difference_steps', {
      'id': newId(),
      'difference_id': differenceId,
      'kind': kind,
      'grams': grams,
      'reason': reason,
      'sale_id': saleId,
      'user_id': userId,
      'created_at': now,
    });
  }

  /// Explains [grams] of a difference. [kind] is one of:
  /// - loss: it was lost, with a [reason]
  /// - missed_sale: it was sold but never rung up; a sale is added
  /// - sale_fixed: a recorded sale was wrong and has been fixed or voided
  /// - wrong_weight: the weight was typed or read wrong
  /// - sack_opened: a sack was opened without recording it
  /// - sack_undo: a sack was recorded as opened twice
  /// - accept: more than expected, keep the extra
  Future<void> solve(Difference d, {required String kind, required int grams, String? reason, required String userId}) async {
    await db.transaction((t) async {
      final rows = await t.rawQuery('$_diffSelect WHERE d.id = ?', [d.id]);
      final now = Difference.fromRow(rows.first);
      final p = await _fresh(t, d.productId);
      // A sack counts for its full weight, so a small part of the gap can stay open.
      final wholeSack = kind == 'sack_opened' || kind == 'sack_undo';
      final g = wholeSack ? (p.sackWeightG ?? 0) : (grams > now.leftG.abs() ? now.leftG.abs() : grams);
      if (g <= 0 || now.leftG == 0) return;
      final sign = now.leftG.sign;
      final at = nowIso();
      String? saleId;

      // Take back this part of the adjustment; what follows puts the real cause in its place.
      if (kind != 'accept') {
        await insertMove(t,
            productId: p.id,
            type: 'adjust',
            grams: -sign * g,
            valueC: -sign * p.costOfGrams(g),
            reason: 'Difference explained',
            refId: d.id,
            userId: userId,
            at: at);
      }
      switch (kind) {
        case 'loss':
          await insertMove(t,
              productId: p.id, type: 'loss', grams: -g, valueC: -p.costOfGrams(g), reason: reason ?? 'Other', refId: d.id, userId: userId, at: at);
          break;
        case 'missed_sale':
          saleId = await _missedSale(t, p, g, userId: userId, at: d.createdAt);
          break;
        case 'sack_opened':
          await _open(t, p, 0, Leftovers.keep, userId, at);
          break;
        case 'sack_undo':
          await insertMove(t,
              productId: p.id, type: 'open_sack', units: 1, grams: -(p.sackWeightG ?? 0), reason: 'Opening recorded twice', refId: d.id, userId: userId, at: at);
          break;
      }
      final left = now.leftG - sign * g;
      await t.update('differences', {'left_g': left, 'status': left == 0 ? 'solved' : 'open', 'solved_at': left == 0 ? at : null},
          where: 'id = ?', whereArgs: [d.id]);
      await _step(t, d.id, kind, g, reason: reason, saleId: saleId, userId: userId, now: at);
    });
  }
}
