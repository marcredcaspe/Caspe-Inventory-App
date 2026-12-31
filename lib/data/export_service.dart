import 'package:flutter/foundation.dart' show Uint8List;

import '../core/format.dart';
import 'catalog_repo.dart';
import 'db.dart';
import 'excel_service.dart';
import 'models.dart';

/// Excel files made to be read or printed: the sales of a period, and the inventory.
class ExportService {
  ExportService(this.app, this.catalog, this.excel);

  final AppDb app;
  final CatalogRepo catalog;
  final ExcelService excel;

  /// More sale lines than this at once could be too much for a small tablet.
  static const maxLines = 40000;

  static double _c(Object? v) => ((v as num?) ?? 0) / 100;
  static String _time(DateTime d) => timeLabel(d);

  Future<int> countLines(DateTime from, DateTime to) async =>
      ((await app.db.rawQuery('SELECT COUNT(*) AS n FROM sale_items i JOIN sales s ON s.id = i.sale_id WHERE s.created_at >= ? AND s.created_at < ?',
              [dayKey(from), dayKey(to)]))
          .first['n'] as num)
          .toInt();

  /// Four sheets: each sale, each item sold, totals by product, and the voided sales.
  /// Voided sales stay out of the first three, so their columns can be added up.
  Future<Uint8List> sales(DateTime from, DateTime to) async => writeBook(await salesSheets(from, to));

  Future<List<SheetData>> salesSheets(DateTime from, DateTime to) async {
    final range = [dayKey(from), dayKey(to)];
    final sales = await app.db.rawQuery('''
      SELECT s.*, (SELECT group_concat(i.product_name, ', ') FROM sale_items i WHERE i.sale_id = s.id) AS item_names
      FROM sales s WHERE s.created_at >= ? AND s.created_at < ? ORDER BY s.created_at
    ''', range);
    final items = await app.db.rawQuery('''
      SELECT i.*, s.created_at, s.receipt_no, s.day_no, c.name AS category, b.name AS brand,
        CASE WHEN p.deleted_at IS NULL THEN p.code ELSE substr(p.code, 1, length(p.code) - 9) END AS code
      FROM sale_items i JOIN sales s ON s.id = i.sale_id LEFT JOIN products p ON p.id = i.product_id
        LEFT JOIN categories c ON c.id = i.category_id LEFT JOIN brands b ON b.id = i.brand_id
      WHERE s.status = 'completed' AND s.created_at >= ? AND s.created_at < ? ORDER BY s.created_at, i.rowid
    ''', range);
    DateTime at(Map<String, Object?> r) => DateTime.parse(r['created_at'] as String);
    int cents(Map<String, Object?> r, String k) => ((r[k] as num?) ?? 0).toInt();

    final done = sales.where((r) => r['status'] == 'completed').toList();
    final voided = sales.where((r) => r['status'] != 'completed').toList();
    int sum(String k) => done.fold<int>(0, (t, r) => t + cents(r, k));

    // One row per product and way of selling, so kilos are never added to sacks.
    final byProduct = <String, List<Object?>>{};
    final itemRows = <List<Object?>>[];
    for (final r in items) {
      final i = SaleItem.fromRow(r);
      final unit = switch (i.pack ?? i.unit) {
        'sack' => 'Sack', 'kilo' => 'Kilo', 'box' => 'Box', 'bottle' => 'Bottle', 'ml' => 'ml', 'strip' => 'Strip', _ => 'Piece', //
      };
      final num qty = i.unit == 'kilo' ? i.qty / 1000 : i.soldQty;
      itemRows.add([
        dayKey(at(r)), _time(at(r)), r['day_no'], i.receiptOf(r), r['code'] ?? '', i.productName, r['category'] ?? '', r['brand'] ?? '', //
        unit, qty, i.unitPriceC / 100, _c(i.discountC), i.totalC / 100, i.noCost ? null : i.costC / 100, i.noCost ? null : i.profitC / 100,
        i.noCost ? 'No cost yet' : '',
      ]);
      final t = byProduct.putIfAbsent('${i.productId}|$unit', () => [r['code'] ?? '', i.productName, r['category'] ?? '', r['brand'] ?? '', unit, 0, 0, 0, 0, 0]);
      t[5] = (t[5]! as num) + qty;
      t[6] = (t[6]! as int) + i.discountC;
      t[7] = (t[7]! as int) + i.totalC;
      t[8] = (t[8]! as int) + (i.noCost ? 0 : i.profitC);
      t[9] = (t[9]! as int) + (i.noCost ? i.totalC : 0);
    }
    final products = byProduct.values.toList()..sort((a, b) => (b[7]! as int).compareTo(a[7]! as int));

    return [
      (
        'Sales',
        const ['Date', 'Time', 'Sale no.', 'Receipt', 'Items', 'Customer', 'Paid by', 'GCash reference', 'Discount', 'Total', 'Profit', 'Sold with no cost yet', 'Note'],
        [
          for (final r in done)
            [
              dayKey(at(r)), _time(at(r)), r['day_no'], r['receipt_no'], r['item_names'] ?? '', r['customer'] ?? '', //
              paymentLabel(r['payment_method'] as String), r['payment_ref'] ?? '', _c(r['discount_c']), _c(r['total_c']), _c(r['profit_c']),
              cents(r, 'no_cost_c') == 0 ? null : _c(r['no_cost_c']),
              [if (cents(r, 'edited') == 1) 'Edited', if (r['source'] == 'manual') 'Added by hand'].join(', '),
            ],
          ['Total', '', null, '${done.length} sale${done.length == 1 ? '' : 's'}', '', '', '', '', sum('discount_c') / 100, sum('total_c') / 100, sum('profit_c') / 100,
              sum('no_cost_c') == 0 ? null : sum('no_cost_c') / 100, ''],
        ]
      ),
      (
        'Items sold',
        const ['Date', 'Time', 'Sale no.', 'Receipt', 'Code', 'Product', 'Category', 'Brand', 'Sold by', 'Quantity', 'Price each', 'Discount', 'Total', 'Cost', 'Profit', 'Note'],
        itemRows
      ),
      (
        'By product',
        const ['Code', 'Product', 'Category', 'Brand', 'Sold by', 'Quantity', 'Discount', 'Total', 'Profit', 'Sold with no cost yet'],
        [
          for (final t in products)
            [...t.take(6), (t[6]! as int) / 100, (t[7]! as int) / 100, (t[8]! as int) / 100, (t[9]! as int) == 0 ? null : (t[9]! as int) / 100],
        ]
      ),
      (
        'Voided sales',
        const ['Date', 'Time', 'Sale no.', 'Receipt', 'Items', 'Total', 'Reason'],
        [
          for (final r in voided)
            [dayKey(at(r)), _time(at(r)), r['day_no'], r['receipt_no'], r['item_names'] ?? '', _c(r['total_c']), r['void_reason'] ?? ''],
        ]
      ),
    ];
  }

  /// Two sheets: the inventory to read, and the same products in the layout the app
  /// can import again.
  Future<Uint8List> inventory({String? categoryId}) async => writeBook(await inventorySheets(categoryId: categoryId));

  Future<List<SheetData>> inventorySheets({String? categoryId}) async {
    final products = await catalog.products(ProductFilter(categoryId: categoryId));
    var cost = 0, price = 0;
    final rows = <List<Object?>>[];
    for (final p in products) {
      final units = p.stockUnits < 0 ? 0 : p.stockUnits, grams = p.stockGrams < 0 ? 0 : p.stockGrams;
      final worth = p.costOfUnits(units) + p.costOfGrams(grams);
      final sells = p.isSack
          ? units * p.priceC + (p.canSellKilo ? (p.kiloPriceC! * grams / 1000).round() : 0)
          : (p.boxPriceC != null && p.hasPacks ? units ~/ p.bigSize * p.boxPriceC! + units % p.bigSize * p.priceC : units * p.priceC);
      cost += worth;
      price += sells;
      rows.add([
        p.code, p.name, p.categoryName ?? '', p.brandName ?? '', animalLabel(p.animal), //
        p.isSack ? 'Sack' : (p.isMl ? 'ml' : 'Piece'),
        p.stockUnits, p.isSack ? p.stockGrams / 1000 : null,
        [p.isSack ? packCount('sack', p.stockUnits) : p.packWords(p.stockUnits), if (p.isSack && p.stockGrams != 0) '${kg(p.stockGrams)} open'].join(' + '),
        p.noCost ? null : p.costC / 100, p.priceC / 100, p.canSellKilo ? p.kiloPriceC! / 100 : null, p.boxPriceC == null ? null : p.boxPriceC! / 100,
        p.noCost ? null : worth / 100, sells / 100,
        [if (p.isOut) 'No stock' else if (p.isLow) 'Low stock', if (p.noCost) 'No cost yet'].join(', '),
      ]);
    }
    rows.add(['Total', '${products.length} products', '', '', '', '', null, null, '', null, null, null, null, cost / 100, price / 100, '']);
    return [
      (
        'Inventory',
        const [
          'Code', 'Product', 'Category', 'Brand', 'Animal', 'Unit', 'In stock', 'Open kg', 'Stock in words', 'Cost', 'Price', 'Price per kg', //
          'Price per box', 'Stock value at cost', 'Stock value at selling price', 'Note',
        ],
        rows
      ),
      await excel.templateSheet(withStock: true, categoryId: categoryId),
    ];
  }
}
