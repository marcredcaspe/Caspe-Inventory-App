import 'package:sqflite/sqflite.dart';

import '../core/forecast.dart';
import '../core/format.dart';
import 'db.dart';
import 'models.dart';

/// Ways to break profit down. The keys are stored nowhere; they only pick the query.
enum GroupBy { category, brand, animal, product, payment, bucket }

String groupByLabel(GroupBy g) {
  switch (g) {
    case GroupBy.category:
      return 'Category';
    case GroupBy.brand:
      return 'Brand';
    case GroupBy.animal:
      return 'Animal';
    case GroupBy.product:
      return 'Product';
    case GroupBy.payment:
      return 'Payment';
    case GroupBy.bucket:
      return 'Sack or retail';
  }
}

/// Profit of one day, or of one month in long reports.
class DayProfit {
  DayProfit(this.day, this.sackC, this.retailC, [this.otherC = 0]);
  final DateTime day;
  final int sackC;
  final int retailC;
  final int otherC; // imported totals with no sack or retail split
  int get totalC => sackC + retailC + otherC;

  /// The length of this day's bar: only the parts that made money.
  int get barC => (sackC > 0 ? sackC : 0) + (retailC > 0 ? retailC : 0) + (otherC > 0 ? otherC : 0);
}

/// Loss movements, plus undone losses (which carry the original reason in note).
/// 'count' is how closing counts were saved before version 2.
const lossWhere = "(m.type IN ('loss','count') OR (m.type = 'adjust' AND m.reason = 'Loss undone'))";

/// Reports read [profit_lines]: the per-day totals of the app's own sales plus
/// past profit imported from Excel. All ranges are whole days, [to] not included.
class ReportRepo {
  ReportRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  static int _n(Object? v) => (v as num?)?.toInt() ?? 0;

  Future<ProfitSummary> summary(DateTime from, DateTime to) async {
    final args = [dayKey(from), dayKey(to)];
    final r = (await db.rawQuery('''
      SELECT SUM(sales_c) AS sales_c, SUM(cost_c) AS cost_c, SUM(profit_c) AS profit_c, SUM(no_cost_c) AS no_cost_c,
        SUM(CASE WHEN bucket = 'sack' THEN profit_c ELSE 0 END) AS sack_c,
        SUM(CASE WHEN bucket = 'retail' THEN profit_c ELSE 0 END) AS retail_c
      FROM profit_lines WHERE day >= ? AND day < ?
    ''', args)).first;
    final past = (await db.rawQuery('SELECT SUM(profit_c) AS p, SUM(loss_c) AS l FROM past_profit WHERE day >= ? AND day < ?', args)).first;
    final receipts =
        Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sales WHERE status = 'completed' AND created_at >= ? AND created_at < ?", args)) ?? 0;
    final lossValue = Sqflite.firstIntValue(
            await db.rawQuery('SELECT COALESCE(SUM(m.value_c), 0) FROM stock_movements m WHERE $lossWhere AND m.created_at >= ? AND m.created_at < ?', args)) ??
        0;
    return ProfitSummary(
      salesC: _n(r['sales_c']),
      costC: _n(r['cost_c']),
      profitC: _n(r['profit_c']),
      sackProfitC: _n(r['sack_c']),
      retailProfitC: _n(r['retail_c']),
      receipts: receipts,
      lossesC: _n(past['l']) - lossValue,
      unexplainedC: await unexplained(from, to),
      importedC: _n(past['p']),
      noCostC: _n(r['no_cost_c']),
    );
  }

  /// Cost of short weight found in this range that nobody has explained yet.
  Future<int> unexplained(DateTime from, DateTime to) async {
    final r = await db.rawQuery('''
      SELECT SUM(-d.left_g * p.cost_c * 1.0 / p.sack_weight_g) AS v FROM differences d JOIN products p ON p.id = d.product_id
      WHERE d.status = 'open' AND d.left_g < 0 AND p.sack_weight_g > 0 AND d.created_at >= ? AND d.created_at < ?
    ''', [dayKey(from), dayKey(to)]);
    return (r.first['v'] as num?)?.round() ?? 0;
  }

  /// The first day with any profit, for the "All time" range.
  Future<DateTime?> firstDay() async {
    final r = await db.rawQuery('SELECT MIN(d) AS d FROM (SELECT MIN(day) AS d FROM daily_profit UNION ALL SELECT MIN(day) FROM past_profit)');
    final d = r.first['d'] as String?;
    return d == null ? null : DateTime.parse(d);
  }

  /// Profit broken down by one dimension. Uses the category, brand and animal
  /// copied onto each sale line, so past sales stay in the group they were sold in.
  Future<List<BreakdownRow>> breakdown(DateTime from, DateTime to, GroupBy by) async {
    final args = [dayKey(from), dayKey(to)];
    final List<Map<String, Object?>> rows;
    if (by == GroupBy.payment) {
      rows = await db.rawQuery('''
        SELECT payment_method AS k, payment_method AS label, SUM(total_c) AS sales_c, SUM(cost_c) AS cost_c, SUM(profit_c) AS profit_c, SUM(no_cost_c) AS no_cost_c, COUNT(*) AS lines
        FROM sales WHERE status = 'completed' AND created_at >= ? AND created_at < ?
        GROUP BY payment_method ORDER BY profit_c DESC
      ''', args);
    } else {
      final (key, label, join) = switch (by) {
        GroupBy.category => ("COALESCE(l.category_id, '')", "COALESCE(MAX(c.name), 'No category')", 'LEFT JOIN categories c ON c.id = l.category_id'),
        GroupBy.brand => ("COALESCE(l.brand_id, '')", "COALESCE(MAX(b.name), 'No brand')", 'LEFT JOIN brands b ON b.id = l.brand_id'),
        GroupBy.animal => ("COALESCE(l.animal, '')", "COALESCE(l.animal, '')", ''),
        GroupBy.product => (
            "CASE WHEN l.product_id = '' THEN l.product_name ELSE l.product_id END",
            "COALESCE(MAX(p.name), NULLIF(MAX(l.product_name), ''), 'Imported totals')",
            'LEFT JOIN products p ON p.id = l.product_id'
          ),
        _ => ('l.bucket', 'l.bucket', ''),
      };
      rows = await db.rawQuery('''
        SELECT $key AS k, $label AS label, SUM(l.sales_c) AS sales_c, SUM(l.cost_c) AS cost_c, SUM(l.profit_c) AS profit_c, SUM(l.lines) AS lines,
          SUM(l.no_cost_c) AS no_cost_c
        FROM profit_lines l $join
        WHERE l.day >= ? AND l.day < ?
        GROUP BY 1 ORDER BY 5 DESC, 3 DESC
      ''', args);
    }
    return rows.map((r) {
      var label = (r['label'] as String?) ?? '';
      if (by == GroupBy.animal) label = animalLabel(label.isEmpty ? null : label);
      if (by == GroupBy.payment) label = paymentLabel(label);
      if (by == GroupBy.bucket) label = label == 'sack' ? 'Whole sacks' : (label == 'retail' ? 'Retail (kilos and pieces)' : 'Imported, not split');
      return BreakdownRow(
        key: (r['k'] as String?) ?? '',
        label: label,
        salesC: _n(r['sales_c']),
        costC: _n(r['cost_c']),
        profitC: _n(r['profit_c']),
        lines: _n(r['lines']),
        noCostC: _n(r['no_cost_c']),
      );
    }).toList();
  }

  /// Sales of products whose cost was not known, biggest first. [BreakdownRow.lines]
  /// is how many products are in the group.
  Future<List<BreakdownRow>> waiting(DateTime from, DateTime to, GroupBy by) async {
    final (key, label) = switch (by) {
      GroupBy.brand => ("COALESCE(l.brand_id, '')", "COALESCE(MAX(b.name), 'No brand')"),
      GroupBy.animal => ("COALESCE(l.animal, '')", "COALESCE(l.animal, '')"),
      GroupBy.product => ('l.product_id', 'MAX(p.name)'),
      _ => ("COALESCE(l.category_id, '')", "COALESCE(MAX(c.name), 'No category')"),
    };
    final rows = await db.rawQuery('''
      SELECT $key AS k, $label AS label, SUM(l.no_cost_c) AS c, COUNT(DISTINCT l.product_id) AS n
      FROM daily_profit l JOIN products p ON p.id = l.product_id
        LEFT JOIN categories c ON c.id = l.category_id LEFT JOIN brands b ON b.id = l.brand_id
      WHERE l.no_cost_c > 0 AND l.day >= ? AND l.day < ?
      GROUP BY 1 ORDER BY 3 DESC
    ''', [dayKey(from), dayKey(to)]);
    return [
      for (final r in rows)
        BreakdownRow(
          key: r['k'] as String,
          label: by == GroupBy.animal ? animalLabel((r['label'] as String).isEmpty ? null : r['label'] as String) : r['label'] as String,
          salesC: _n(r['c']),
          costC: 0,
          profitC: 0,
          lines: _n(r['n']),
          noCostC: _n(r['c']),
        ),
    ];
  }

  /// Discounts given, by customer, biggest first: name, how many sales, and how much.
  /// They are already out of sales and profit.
  Future<List<(String, int, int)>> discounts(DateTime from, DateTime to) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(MAX(NULLIF(TRIM(customer), '')), 'No name') AS label, COUNT(*) AS n, SUM(discount_c) AS c
      FROM sales WHERE status = 'completed' AND discount_c > 0 AND created_at >= ? AND created_at < ?
      GROUP BY lower(TRIM(COALESCE(customer, ''))) ORDER BY c DESC
    ''', [dayKey(from), dayKey(to)]);
    return [for (final r in rows) (r['label'] as String, _n(r['n']), _n(r['c']))];
  }

  /// Profit per day, or per month when [byMonth] is on. Empty days are filled in.
  Future<List<DayProfit>> daily(DateTime from, DateTime to, {bool byMonth = false}) async {
    final rows = await db.rawQuery('''
      SELECT substr(day, 1, ${byMonth ? 7 : 10}) AS d,
        SUM(CASE WHEN bucket = 'sack' THEN profit_c ELSE 0 END) AS sack_c,
        SUM(CASE WHEN bucket = 'retail' THEN profit_c ELSE 0 END) AS retail_c,
        SUM(CASE WHEN bucket = '' THEN profit_c ELSE 0 END) AS other_c
      FROM profit_lines WHERE day >= ? AND day < ? GROUP BY 1
    ''', [dayKey(from), dayKey(to)]);
    final found = {for (final r in rows) r['d'] as String: r};
    final out = <DayProfit>[];
    var d = byMonth ? DateTime(from.year, from.month) : startOfDay(from);
    while (d.isBefore(to)) {
      final r = found[dayKey(d).substring(0, byMonth ? 7 : 10)];
      out.add(DayProfit(d, _n(r?['sack_c']), _n(r?['retail_c']), _n(r?['other_c'])));
      d = byMonth ? DateTime(d.year, d.month + 1) : DateTime(d.year, d.month, d.day + 1);
    }
    return out;
  }

  List<LossRow> _losses(List<Map<String, Object?>> rows) => [
        for (final r in rows) LossRow(label: r['label'] as String, valueC: _n(r['value_c']), grams: _n(r['grams']), units: _n(r['units'])),
      ];

  Future<List<LossRow>> lossesByReason(DateTime from, DateTime to) async {
    final args = [dayKey(from), dayKey(to)];
    final rows = await db.rawQuery('''
      SELECT CASE WHEN m.type = 'adjust' THEN COALESCE(m.note, 'Other') ELSE COALESCE(m.reason, 'Other') END AS label,
        -SUM(m.value_c) AS value_c, -SUM(m.grams) AS grams, -SUM(m.units) AS units
      FROM stock_movements m
      WHERE $lossWhere AND m.created_at >= ? AND m.created_at < ?
      GROUP BY 1 ORDER BY value_c DESC
    ''', args);
    final out = _losses(rows);
    final past = Sqflite.firstIntValue(await db.rawQuery('SELECT COALESCE(SUM(loss_c), 0) FROM past_profit WHERE day >= ? AND day < ?', args)) ?? 0;
    if (past != 0) out.add(LossRow(label: 'Imported from Excel', valueC: past, grams: 0, units: 0));
    return out;
  }

  Future<List<LossRow>> lossesByProduct(DateTime from, DateTime to, {int limit = 30}) async {
    return _losses(await db.rawQuery('''
      SELECT p.name AS label, -SUM(m.value_c) AS value_c, -SUM(m.grams) AS grams, -SUM(m.units) AS units
      FROM stock_movements m JOIN products p ON p.id = m.product_id
      WHERE $lossWhere AND m.created_at >= ? AND m.created_at < ?
      GROUP BY m.product_id ORDER BY value_c DESC LIMIT ?
    ''', [dayKey(from), dayKey(to), limit]));
  }

  /// How many full weeks of loss records there are, up to 12.
  Future<int> _lossWeeks(DateTime end) async {
    final r = await db.rawQuery('''
      SELECT MIN(d) AS d FROM (SELECT substr(MIN(created_at), 1, 10) AS d FROM products
        UNION ALL SELECT MIN(day) FROM past_profit WHERE loss_c <> 0)
    ''');
    final d = r.first['d'] as String?;
    if (d == null) return 0;
    final weeks = end.difference(DateTime.parse(d)).inDays ~/ 7;
    return weeks > 12 ? 12 : weeks;
  }

  /// Expected losses over the next [days], from up to 12 full past weeks.
  /// Null when there are fewer than 3 weeks to learn from.
  Future<LossForecast?> lossForecast({int days = 30}) async {
    final end = startOfDay(DateTime.now()); // today is not over, so it is left out
    final weeks = await _lossWeeks(end);
    if (weeks < LossForecast.minWeeks) return null;
    final from = dayKey(DateTime(end.year, end.month, end.day - weeks * 7));
    final until = dayKey(end);
    final rows = await db.rawQuery('''
      SELECT CAST((julianday(?) - julianday(substr(m.created_at, 1, 10)) - 1) / 7 AS INTEGER) AS w,
        m.product_id, p.name, -SUM(m.value_c) AS value_c, -SUM(m.grams) AS grams
      FROM stock_movements m JOIN products p ON p.id = m.product_id
      WHERE $lossWhere AND m.created_at >= ? AND m.created_at < ?
      GROUP BY 1, 2
    ''', [until, from, until]);
    final past = await db.rawQuery('''
      SELECT CAST((julianday(?) - julianday(day) - 1) / 7 AS INTEGER) AS w, SUM(loss_c) AS value_c
      FROM past_profit WHERE loss_c <> 0 AND day >= ? AND day < ? GROUP BY 1
    ''', [until, from, until]);
    final weekly = List<int>.filled(weeks, 0);
    final byProduct = <String, WeeklyLoss>{};
    for (final r in rows) {
      final w = _n(r['w']);
      if (w < 0 || w >= weeks) continue;
      weekly[w] += _n(r['value_c']);
      final p = byProduct.putIfAbsent(r['product_id'] as String,
          () => WeeklyLoss(label: r['name'] as String, valueC: List<int>.filled(weeks, 0), grams: List<int>.filled(weeks, 0)));
      p.valueC[w] += _n(r['value_c']);
      p.grams[w] += _n(r['grams']);
    }
    for (final r in past) {
      final w = _n(r['w']);
      if (w >= 0 && w < weeks) weekly[w] += _n(r['value_c']);
    }
    return forecastLosses(weekly, byProduct.values.toList(), days: days);
  }

  /// Kilos sold loose per product, most first.
  Future<List<LossRow>> retailSold(DateTime from, DateTime to, {int limit = 50}) async {
    return _losses(await db.rawQuery('''
      SELECT p.name AS label, SUM(l.sales_c) AS value_c, SUM(l.qty) AS grams, 0 AS units
      FROM daily_profit l JOIN products p ON p.id = l.product_id
      WHERE l.unit = 'kilo' AND l.day >= ? AND l.day < ?
      GROUP BY l.product_id ORDER BY grams DESC LIMIT ?
    ''', [dayKey(from), dayKey(to), limit]));
  }

  /// Every profit line in the range, one per day and product, for the Excel export.
  /// Cost stays blank where some of it is not known yet, and the last column says how
  /// much was sold that way.
  Future<List<List<Object?>>> exportLines(DateTime from, DateTime to, {String? categoryId}) async {
    final rows = await db.rawQuery('''
      SELECT l.day, CASE WHEN p.deleted_at IS NULL THEN p.code ELSE substr(p.code, 1, length(p.code) - 9) END AS code,
        COALESCE(p.name, l.product_name) AS name, c.name AS category, b.name AS brand, l.unit, l.qty, l.sales_c, l.cost_c, l.profit_c, l.no_cost_c
      FROM profit_lines l LEFT JOIN products p ON p.id = l.product_id
        LEFT JOIN categories c ON c.id = l.category_id LEFT JOIN brands b ON b.id = l.brand_id
      WHERE l.day >= ? AND l.day < ? ${categoryId == null ? '' : 'AND l.category_id = ?'} ORDER BY l.day, name
    ''', [dayKey(from), dayKey(to), if (categoryId != null) categoryId]);
    return [
      for (final r in rows)
        [
          r['day'],
          r['code'] ?? '',
          r['name'] ?? '',
          r['category'] ?? '',
          r['brand'] ?? '',
          switch (r['unit']) { 'sack' => 'Sack', 'kilo' => 'Kilo', 'piece' => 'Piece', _ => '' },
          r['unit'] == 'kilo' ? _n(r['qty']) / 1000 : _n(r['qty']),
          _n(r['sales_c']) / 100,
          _n(r['no_cost_c']) == 0 ? _n(r['cost_c']) / 100 : null,
          _n(r['profit_c']) / 100,
          null,
          _n(r['no_cost_c']) == 0 ? null : _n(r['no_cost_c']) / 100,
        ]
    ];
  }

  /// Stock value at cost, grouped by category or brand.
  Future<List<BreakdownRow>> stockValue(GroupBy by) async {
    final isBrand = by == GroupBy.brand;
    final rows = await db.rawQuery('''
      SELECT ${isBrand ? "COALESCE(p.brand_id, '')" : 'p.category_id'} AS k,
        ${isBrand ? "COALESCE(MAX(b.name), 'No brand')" : 'MAX(c.name)'} AS label,
        SUM(CASE WHEN p.pack_cost_c IS NOT NULL THEN COALESCE(s.units, 0) * p.pack_cost_c / COALESCE(p.box_size, 1)
          ELSE COALESCE(s.units, 0) * p.cost_c END + CASE WHEN p.unit = 'sack' AND p.sack_weight_g > 0
          THEN COALESCE(s.grams, 0) * p.cost_c / p.sack_weight_g ELSE 0 END) AS value_c,
        COUNT(*) AS lines
      FROM products p
      JOIN categories c ON c.id = p.category_id
      LEFT JOIN brands b ON b.id = p.brand_id
      LEFT JOIN stock_totals s ON s.product_id = p.id
      WHERE p.active = 1
      GROUP BY 1 ORDER BY value_c DESC
    ''');
    return [
      for (final r in rows)
        BreakdownRow(key: (r['k'] as String?) ?? '', label: (r['label'] as String?) ?? '', salesC: 0, costC: _n(r['value_c']), profitC: 0, lines: _n(r['lines'])),
    ];
  }
}
