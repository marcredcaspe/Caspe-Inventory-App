import 'dart:io';

import 'package:caspe_inventory/core/version.dart';
import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/excel_service.dart';
import 'package:caspe_inventory/data/expense_repo.dart';
import 'package:caspe_inventory/data/export_service.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/receipt_service.dart';
import 'package:caspe_inventory/data/report_repo.dart';
import 'package:caspe_inventory/data/sales_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/data/stock_repo.dart';
import 'package:caspe_inventory/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Version 1.4: discounts, finding a sale, stock corrections, low stock and expenses.
void main() {
  test('Settings shows the same version as the build', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.substring(8).trim().split('+').first, appVersion);
  });

  group('the data', () {
    late Directory dir;
    late AppDb app;
    late CatalogRepo catalog;
    late SalesRepo sales;
    late ReportRepo reports;
    late StockRepo stock;
    late String user, pieces, sacks, syringe, pyristat, feed;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);

    Future<Product> get(String id) async => (await catalog.product(id))!;
    Future<CartLine> line(String id, String unit, int qty, {int? price}) async {
      final p = await get(id);
      return CartLine(product: p, unit: unit, qty: qty, unitPriceC: price ?? p.priceOf(unit)!, listPriceC: p.priceOf(unit)!);
    }

    Future<String> sell(List<CartLine> cart, {DateTime? at, String? customer}) =>
        sales.completeSale(cart: cart, paymentMethod: 'cash', userId: user, at: at, manual: at != null, customer: customer);

    setUp(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      dir = Directory.systemTemp.createTempSync('caspe');
      app = await AppDb.openFile('${dir.path}/test.db');
      catalog = CatalogRepo(app);
      sales = SalesRepo(app);
      reports = ReportRepo(app);
      stock = StockRepo(app);
      final settings = SettingsRepo(app);
      await settings.firstSetup(storeName: 'Test', deviceCode: 'T1');
      user = (await settings.users()).first.id;
      pieces = (await catalog.categories()).firstWhere((c) => c.soldBy == 'piece').id;
      sacks = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack').id;
      syringe = await catalog.saveProduct(
          ProductInput(code: 'SY', name: 'Syringe', categoryId: pieces, unit: 'piece', costC: 500, priceC: 1000, soldByKilo: false, reorderLevel: 0, initialUnits: 10),
          userId: user);
      pyristat = await catalog.saveProduct(
          ProductInput(
              code: 'PY', name: 'Pyristat', categoryId: pieces, unit: 'piece', costC: 200, priceC: 500, soldByKilo: false, reorderLevel: 0,
              initialUnits: 250, boxSize: 100, packCostC: 20000, boxPriceC: 40000),
          userId: user);
      feed = await catalog.saveProduct(
          ProductInput(
              code: 'HG', name: 'Hog Grower', categoryId: sacks, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
              soldByKilo: true, kiloPriceC: 4000, reorderLevel: 0, initialUnits: 5, initialGrams: 10000),
          userId: user);
    });

    tearDown(() async {
      await app.db.close();
      dir.deleteSync(recursive: true);
    });

    test('a discount lowers sales and profit, and is totalled by customer', () async {
      final id = await sell([await line(feed, 'sack', 2, price: 170000), await line(syringe, 'piece', 1)], customer: 'Aling Nena');
      await sell([await line(syringe, 'piece', 1, price: 900)], customer: 'aling nena');
      await sell([await line(syringe, 'piece', 1, price: 950)]);
      final sale = (await sales.sale(id))!;
      expect((sale.totalC, sale.profitC, sale.discountC, sale.customer), (341000, 20500, 10000, 'Aling Nena'));
      final item = (await sales.items(id)).first;
      expect((item.unitPriceC, item.listPriceC, item.discountC), (170000, 175000, 10000));
      expect([for (final d in await reports.discounts(today, tomorrow)) (d.$2, d.$3)], [(2, 10100), (1, 50)]);
      expect((await get(feed)).priceC, 175000);
      await sales.voidSale(sale, reason: 'Other', userId: user);
      expect([for (final d in await reports.discounts(today, tomorrow)) (d.$2, d.$3)], [(1, 100), (1, 50)]);
    });

    test('a price below cost is saved as a loss, not refused', () async {
      final id = await sell([await line(syringe, 'piece', 2, price: 400)]);
      final sale = (await sales.sale(id))!;
      expect((sale.totalC, sale.profitC, sale.discountC), (800, -200, 1200));
    });

    test('fixing a discounted sale keeps the discount in step', () async {
      final id = await sell([await line(syringe, 'piece', 4, price: 900)]);
      final item = (await sales.items(id)).single;
      await sales.fixSale((await sales.sale(id))!, [FixLine(item: item, qty: 2, unitPriceC: 900)], paymentMethod: 'cash', reason: 'Other', userId: user);
      expect((await sales.sale(id))!.discountC, 200);
      final after = (await sales.items(id)).single;
      await sales.fixSale((await sales.sale(id))!, [FixLine(item: after, qty: 2, unitPriceC: 1000)], paymentMethod: 'cash', reason: 'Other', userId: user);
      expect((await sales.sale(id))!.discountC, 0);
    });

    test('the receipt shows the short number, the old price and the savings', () async {
      final id = await sell([await line(syringe, 'piece', 2, price: 900)], customer: 'Aling Nena');
      final lines = ReceiptService.build(sale: (await sales.sale(id))!, items: await sales.items(id), settings: const {}, width: 40);
      final text = lines.map((l) => l.text).join(' ');
      expect(text, contains('#1'));
      expect(text, contains('Aling Nena'));
      expect(text, contains('10.00'));
      expect(text.toLowerCase(), contains('saved'));
    });

    test('sales are numbered from 1 each day', () async {
      final yesterday = today.subtract(const Duration(hours: 10));
      final a = await sell([await line(syringe, 'piece', 1)]);
      final b = await sell([await line(syringe, 'piece', 1)]);
      final c = await sell([await line(syringe, 'piece', 1)], at: yesterday);
      expect([for (final id in [a, b, c]) (await sales.sale(id))!.dayNo], [1, 2, 1]);
    });

    test('a sale is found by product, amount, number, customer and time', () async {
      DateTime at(int h, int m) => DateTime(now.year, now.month, now.day - 1, h, m);
      final day = at(0, 0), next = at(24, 0);
      await sell([await line(pyristat, 'piece', 3), await line(syringe, 'piece', 1)], at: at(9, 0));
      final wanted = await sell([await line(pyristat, 'piece', 3)], at: at(13, 30));
      await sell([await line(feed, 'sack', 1)], at: at(14, 0), customer: 'Mang Jose');
      Future<List<Sale>> find(String q, {DateTime? from, DateTime? to}) => sales.salesBetween(from ?? day, to ?? next, search: q);
      expect((await find('pyri')).length, 2);
      expect([for (final x in await find('Pyristat', from: at(13, 0), to: at(15, 1))) x.id], [wanted]);
      expect([for (final x in await find('15')) x.id], [wanted]);
      expect([for (final x in await find('#2')) x.id], [wanted]);
      expect((await find('jose')).single.itemNames, 'Hog Grower');
      expect((await find('HG')).length, 1);
      expect(await find('zzz'), isEmpty);
    });

    test('correcting the stock is not a loss and stays in the history', () async {
      final before = await reports.summary(today, tomorrow);
      expect(await stock.correct(await get(pyristat), 200, note: 'bottle finished', userId: user), -50);
      expect((await get(pyristat)).stockUnits, 200);
      expect(await stock.correct(await get(pyristat), 200, userId: user), 0);
      final after = await reports.summary(today, tomorrow);
      expect((after.lossesC, after.profitC), (before.lossesC, before.profitC));
      final fixes = await stock.corrections(today, tomorrow);
      expect((fixes.single.units, fixes.single.note, fixes.single.product.code), (-50, 'bottle finished', 'PY'));
      expect((await stock.movements(pyristat)).first.type, 'adjust');
    });

    test('low is 2 or fewer sacks, boxes or pieces, or the level that was set', () async {
      Future<List<String>> codes({bool low = false, bool out = false}) async =>
          [for (final p in await catalog.products(ProductFilter(low: low, out: out))) p.code]..sort();
      expect(await codes(low: true), isEmpty);
      await stock.correct(await get(pyristat), 200, userId: user);
      await stock.correct(await get(feed), 2, userId: user);
      expect(await codes(low: true), ['HG', 'PY']);
      await stock.correct(await get(syringe), 0, userId: user);
      expect(await codes(out: true), ['SY']);
      expect(await codes(low: true, out: true), ['HG', 'PY', 'SY']);
      expect(await catalog.countLowOut(), (2, 1));
      for (final p in await catalog.products()) {
        expect((await codes(low: true)).contains(p.code), p.isLow, reason: p.code);
        expect((await codes(out: true)).contains(p.code), p.isOut, reason: p.code);
      }
      await app.db.update('products', {'reorder_level': 1}, where: 'code = ?', whereArgs: ['HG']);
      expect(await codes(low: true), ['PY']);
    });

    test('expenses can be dated back, edited, deleted and put back', () async {
      final e = ExpenseRepo(app);
      final lastMonth = DateTime(now.year, now.month - 1, 5);
      await e.save(day: today, category: 'Salaries', amountC: 500000, userId: user);
      await e.save(day: lastMonth, category: 'Van repair', amountC: 120000, note: 'tire', userId: user);
      final month = DateTime(now.year, now.month);
      expect(await e.totalC(month, tomorrow), 500000);
      expect(await e.totalC(DateTime(now.year, now.month - 1), tomorrow), 620000);
      expect(await e.kinds(), containsAll(['Salaries', 'Van repair']));
      expect(await e.firstDay(), lastMonth);
      final x = (await e.between(month, tomorrow)).single;
      await e.save(id: x.id, day: x.day, category: x.category, amountC: 450000, userId: user);
      expect(await e.totalC(month, tomorrow), 450000);
      await e.delete(x.id);
      expect(await e.totalC(month, tomorrow), 0);
      await e.restore(x.id);
      expect(await e.totalC(month, tomorrow), 450000);
      expect((await reports.summary(month, tomorrow)).profitC, 0);
    });

    test('the changed price and customer survive a restart', () async {
      final s = AppState(app);
      await s.load();
      expect(s.textSize, 120);
      await s.setTextSize(150);
      s.addToCart(await get(syringe), unit: 'piece', qty: 3);
      s.setPrice(s.cart.single, 800);
      s.setCustomer(' Aling Nena ');
      expect((s.cartTotalC, s.sale.discountC), (2400, 600));
      await s.heldSaved;
      final again = AppState(app);
      await again.load();
      expect((again.cartTotalC, again.sale.discountC, again.sale.customer), (2400, 600, 'Aling Nena'));
      expect(again.textSize, 150);
    });

    test('Excel says what is missing for a box, and reads ml', () async {
      final cat = (await get(syringe)).categoryName;
      final file = await writeBook([
        ('Products', ['Code', 'Name', 'Category', 'Unit', 'Cost', 'Price', 'Pieces per box', 'Cost per box', 'Price per box'], [
          ['A', 'Only the size', cat, 'Piece', 2, 5, 100, '', ''],
          ['B', 'Only the price', cat, 'Piece', 2, 5, '', '', 400],
          ['C', 'Both', cat, 'Piece', '', 5, 100, 200, 400],
          ['D', 'By the ml', cat, 'ml', '', 8, 100, '', ''],
        ])
      ]);
      final excel = ExcelService(catalog);
      final check = await excel.check(file, 'a.xlsx');
      expect([for (final r in check.rows) r.problems.length], [0, 0, 0, 0]);
      expect([for (final r in check.rows) r.notes.any((n) => n.toLowerCase().contains('box'))], [true, true, false, false]);
      await excel.apply(check, withStock: false, userId: user);
      final c = (await catalog.productByCode('C'))!, d = (await catalog.productByCode('D'))!;
      expect((c.boxSize, c.packCostC, c.costC, c.boxPriceC), (100, 20000, 200, 40000));
      expect((d.isMl, d.boxSize, d.sellUnits.join(',')), (true, 100, 'ml'));
      final again = await excel.check(await excel.template(), 'b.xlsx');
      expect(again.rows.where((r) => r.status != RowStatus.same), isEmpty);
    });

    test('the sales file adds up and leaves out voided sales', () async {
      await sell([await line(feed, 'sack', 2, price: 170000), await line(pyristat, 'box', 1)], customer: 'Aling Nena');
      await sell([await line(feed, 'kilo', 2500), await line(pyristat, 'piece', 3)]);
      final bad = await sell([await line(syringe, 'piece', 1)]);
      await sales.voidSale((await sales.sale(bad))!, reason: 'Duplicate sale', userId: user);
      final out = ExportService(app, catalog, ExcelService(catalog));
      final [list, items, products, voided] = await out.salesSheets(today, tomorrow);
      for (final (title, headers, rows) in [list, items, products, voided]) {
        for (final r in rows) {
          expect(r.length, headers.length, reason: title);
        }
      }
      final sum = await reports.summary(today, tomorrow);
      double add((String, List<String>, List<List<Object?>>) sheet, String col, {bool skipLast = false}) {
        final c = sheet.$2.indexOf(col);
        final rows = skipLast ? sheet.$3.sublist(0, sheet.$3.length - 1) : sheet.$3;
        return rows.fold<double>(0, (t, r) => t + ((r[c] as num?) ?? 0));
      }

      final total = sum.salesC / 100, profit = sum.profitC / 100;
      expect([add(list, 'Total', skipLast: true), add(items, 'Total'), add(products, 'Total')], [total, total, total]);
      expect([add(list, 'Profit', skipLast: true), add(items, 'Profit'), add(products, 'Profit')], [profit, profit, profit]);
      expect(list.$3.last[list.$2.indexOf('Total')], total);
      expect(voided.$3.single.last, 'Duplicate sale');
      expect([for (final r in products.$3) '${r[1]} ${r[4]} ${r[5]}'],
          ['Hog Grower Sack 2', 'Pyristat Box 1', 'Hog Grower Kilo 2.5', 'Pyristat Piece 3']);
      expect((await out.sales(today, tomorrow)).length, greaterThan(1000));
    });

    test('the inventory file is worth the same as Reports, and can be imported again', () async {
      final out = ExportService(app, catalog, ExcelService(catalog));
      final [sheet, _] = await out.inventorySheets();
      for (final r in sheet.$3) {
        expect(r.length, sheet.$2.length);
      }
      final worth = (await reports.stockValue(GroupBy.category)).fold<int>(0, (t, r) => t + r.costC);
      expect(sheet.$3.last[sheet.$2.indexOf('Stock value at cost')], worth / 100);
      final check = await ExcelService(catalog).check(await out.inventory(), 'inventory.xlsx');
      expect((check.rows.length, check.rows.every((r) => r.status == RowStatus.same), check.hasStock), (3, true, false));
    });

    test('a box can be added from Update prices', () async {
      await catalog.updatePrices([PriceChange(productId: syringe, field: 'box_price', oldC: null, newC: 9000)], boxSizes: [(syringe, 10)], userId: user);
      final p = await get(syringe);
      expect((p.boxSize, p.packCostC, p.boxPriceC, p.costC, p.sellUnits.length), (10, 5000, 9000, 500, 2));
    });
  });

  test('a store on the last version keeps its sales, and strips are gone', () async {
    sqfliteFfiInit();
    final dir = Directory.systemTemp.createTempSync('caspe');
    final path = '${dir.path}/old.db';
    final old = await databaseFactoryFfi.openDatabase(path,
        options: OpenDatabaseOptions(
            version: 6,
            onCreate: (db, _) async {
              for (final sql in [...schemaV1, ...schemaV2, ...schemaV3, ...schemaV4, ...schemaV5, ...schemaV6]) {
                await db.execute(sql);
              }
            }));
    const t = '2026-12-30T';
    await old.insert('users', {'id': 'u', 'name': 'Store', 'role': 'owner', 'pin_hash': '', 'pin_salt': '', 'created_at': t, 'updated_at': t});
    await old.insert('categories', {'id': 'c', 'name': 'Medicine', 'sold_by': 'piece', 'sort_order': 0, 'active': 1, 'created_at': t, 'updated_at': t});
    await old.insert('products', {
      'id': 'p', 'code': 'M', 'name': 'Strips', 'category_id': 'c', 'unit': 'piece', 'cost_c': 200, 'price_c': 500, 'sold_by_kilo': 0,
      'reorder_level': 0, 'active': 1, 'strip_size': 10, 'box_size': 100, 'pack_cost_c': 20000, 'strip_price_c': 4500, 'box_price_c': 40000,
      'created_at': t, 'updated_at': t, //
    });
    for (final (id, at) in [('a', '2026-12-30T09:00:00.000'), ('b', '2026-12-30T10:00:00.000'), ('c', '2026-12-31T08:00:00.000')]) {
      await old.insert('sales', {
        'id': id, 'receipt_no': 'T1-$id', 'user_id': 'u', 'status': 'completed', 'source': 'app', 'total_c': 4500, 'cost_c': 2000,
        'profit_c': 2500, 'payment_method': 'cash', 'edited': 0, 'created_at': at, 'updated_at': at, //
      });
      await old.insert('sale_items', {
        'id': 'i$id', 'sale_id': id, 'product_id': 'p', 'product_name': 'Strips', 'category_id': 'c', 'unit': 'piece', 'qty': 10, 'unit_price_c': 4500,
        'unit_cost_c': 2000, 'total_c': 4500, 'cost_c': 2000, 'profit_c': 2500, 'bucket': 'retail', 'pack': 'strip', 'pack_size': 10, //
      });
    }
    await old.close();

    databaseFactory = databaseFactoryFfi;
    final app = await AppDb.openFile(path);
    final p = (await CatalogRepo(app).product('p'))!;
    expect((p.boxSize, p.boxPriceC, p.packCostC, p.sellUnits.join(',')), (100, 40000, 20000, 'piece,box'));
    final sales = SalesRepo(app);
    expect([for (final id in ['a', 'b', 'c']) (await sales.sale(id))!.dayNo], [1, 2, 1]);
    final item = (await sales.items('a')).single;
    expect((item.pack, item.soldQty, item.totalC, item.discountC), ('strip', 1, 4500, 0));
    await app.db.close();
    dir.deleteSync(recursive: true);
  });
}
