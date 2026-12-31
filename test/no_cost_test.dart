import 'dart:io';

import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/excel_service.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/report_repo.dart';
import 'package:caspe_inventory/data/sales_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/data/stock_repo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Products sold before their cost is known: in sales, never in profit.
void main() {
  late Directory dir;
  late AppDb app;
  late CatalogRepo catalog;
  late SalesRepo sales;
  late ReportRepo reports;
  late String user, pieceCat, sackCat, known, unknown, sack;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);

  Future<Product> get(String id) async => (await catalog.product(id))!;
  Future<ProfitSummary> sum() => reports.summary(today, tomorrow);
  Future<CartLine> line(String id, String unit, int qty) async {
    final p = await get(id);
    return CartLine(product: p, unit: unit, qty: qty, unitPriceC: p.priceOf(unit)!);
  }

  Future<String> sell(List<CartLine> cart) => sales.completeSale(cart: cart, paymentMethod: 'cash', userId: user);

  ProductInput piece(String code, String name, {String? id, int? cost}) => ProductInput(
      id: id, code: code, name: name, categoryId: pieceCat, unit: 'piece', costC: cost ?? 0, noCost: cost == null, priceC: 1800,
      soldByKilo: false, reorderLevel: 0, initialUnits: id == null ? 50 : 0);

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = Directory.systemTemp.createTempSync('caspe');
    app = await AppDb.openFile('${dir.path}/test.db');
    catalog = CatalogRepo(app);
    sales = SalesRepo(app);
    reports = ReportRepo(app);
    final settings = SettingsRepo(app);
    await settings.firstSetup(storeName: 'Test', deviceCode: 'T1');
    user = (await settings.users()).first.id;
    final cats = await catalog.categories();
    pieceCat = cats.firstWhere((c) => c.soldBy == 'piece').id;
    sackCat = cats.firstWhere((c) => c.soldBy == 'sack').id;
    known = await catalog.saveProduct(piece('K', 'Known', cost: 1000), userId: user);
    unknown = await catalog.saveProduct(piece('U', 'Unknown'), userId: user);
    sack = await catalog.saveProduct(
        ProductInput(
            code: 'S', name: 'Hog Feed', categoryId: sackCat, unit: 'sack', sackWeightG: 50000, costC: 0, noCost: true, priceC: 175000,
            soldByKilo: true, kiloPriceC: 4000, reorderLevel: 0, initialUnits: 5, initialGrams: 20000),
        userId: user);
  });

  tearDown(() async {
    await app.db.close();
    dir.deleteSync(recursive: true);
  });

  test('its sales are in sales and not in profit', () async {
    final id = await sell([await line(known, 'piece', 2), await line(unknown, 'piece', 3)]);
    final s = await sum();
    expect((s.salesC, s.profitC, s.noCostC), (9000, 1600, 5400));
    final sale = (await sales.sale(id))!;
    expect((sale.totalC, sale.profitC, sale.noCostC), (9000, 1600, 5400));
  });

  test('fixing and voiding keep it out of profit', () async {
    final id = await sell([await line(unknown, 'piece', 3)]);
    final item = (await sales.items(id)).single;
    await sales.fixSale((await sales.sale(id))!, [FixLine(item: item, qty: 1, unitPriceC: 1800)], paymentMethod: 'cash', reason: 'Other', userId: user);
    expect(((await sum()).salesC, (await sum()).profitC, (await sum()).noCostC), (1800, 0, 1800));
    await sales.voidSale((await sales.sale(id))!, reason: 'Other', userId: user);
    expect(((await sum()).salesC, (await sum()).noCostC), (0, 0));
    expect((await get(unknown)).stockUnits, 50);
  });

  test('a new cost can stay for new sales only', () async {
    await sell([await line(unknown, 'piece', 1)]);
    await catalog.saveProduct(piece('U', 'Unknown', id: unknown, cost: 1000), userId: user);
    expect((await get(unknown)).noCost, isFalse);
    await sell([await line(unknown, 'piece', 1)]);
    final s = await sum();
    expect((s.salesC, s.profitC, s.noCostC), (3600, 800, 1800));
    expect(await sales.waitingC([unknown]), 1800);
  });

  test('a new cost can also be used for past sales', () async {
    final id = await sell([await line(known, 'piece', 1), await line(unknown, 'piece', 2), await line(sack, 'kilo', 5000)]);
    await StockRepo(app).restock(await get(unknown), units: 10, costC: 1000, userId: user);
    await sales.applyCost([unknown]);
    var s = await sum();
    expect((s.salesC, s.profitC, s.noCostC), (1800 + 3600 + 20000, 800 + 1600, 20000));
    await catalog.updatePrices([PriceChange(productId: sack, field: 'cost', oldC: null, newC: 160000)], userId: user);
    await sales.applyCost([sack]);
    s = await sum();
    expect((s.profitC, s.noCostC), (2400 + 4000, 0));
    final sale = (await sales.sale(id))!;
    expect((sale.costC, sale.profitC, sale.noCostC), (1000 + 2000 + 16000, 6400, 0));
    expect(await sales.waitingC([unknown, sack]), 0);
  });

  test('a delivery can arrive with no cost', () async {
    await StockRepo(app).restock(await get(unknown), units: 10, costC: null, userId: user);
    final p = await get(unknown);
    expect((p.stockUnits, p.noCost), (60, true));
  });

  test('sales can be filtered by category and by no cost yet', () async {
    await sell([await line(known, 'piece', 1)]);
    await sell([await line(unknown, 'piece', 1), await line(known, 'piece', 1)]);
    await sell([await line(sack, 'sack', 1)]);
    expect((await sales.salesBetween(today, tomorrow)).length, 3);
    expect((await sales.salesBetween(today, tomorrow, noCostOnly: true)).length, 2);
    expect((await sales.salesBetween(today, tomorrow, categoryId: pieceCat)).length, 2);
    expect((await sales.salesBetween(today, tomorrow, categoryId: pieceCat, noCostOnly: true)).length, 1);
    expect(await sales.linesTotal(today, tomorrow, categoryId: pieceCat, noCostOnly: true), (1800, 0));
    final groups = await reports.waiting(today, tomorrow, GroupBy.category);
    expect([for (final g in groups) g.noCostC], [175000, 1800]);
    expect((await catalog.products(const ProductFilter(noCost: true))).length, 2);
  });

  test('Excel accepts a blank cost and never erases a known one', () async {
    final cat = (await get(known)).categoryName;
    final file = await writeBook([
      ('Products', ['Code', 'Name', 'Category', 'Unit', 'Cost', 'Price', 'Pieces per strip', 'Pieces per box', 'Cost per box', 'Price per strip', 'Price per box'], [
        ['K', 'Known', cat, 'Piece', '', 18, '', '', '', '', ''],
        ['N', 'New one', cat, 'Piece', '', 18, '', '', 285, 180, 396],
        ['U', 'Unknown', cat, 'Piece', 10, 18, '', '', '', '', ''],
      ])
    ]);
    final excel = ExcelService(catalog);
    final check = await excel.check(file, 'a.xlsx');
    expect([for (final r in check.rows) r.status], [RowStatus.same, RowStatus.added, RowStatus.changed]);
    expect((check.noCost, check.rows[1].notes.length), (1, 3));
    expect(check.costAdded, [unknown]);
    await excel.apply(check, withStock: false, userId: user);
    expect((await get(known)).costC, 1000);
    final n = (await catalog.productByCode('N'))!;
    expect((n.noCost, n.priceC, n.boxPriceC), (true, 1800, null));
  });

  test('one category can be taken out to Excel, and only one brought in', () async {
    final excel = ExcelService(catalog);
    final feeds = await excel.check(await excel.template(categoryId: sackCat), 'feeds.xlsx');
    expect([for (final r in feeds.rows) r.existing!.code], ['S']);
    final file = await excel.template();
    await catalog.deleteInventory();
    final check = (await excel.check(file, 'all.xlsx')).only(sackCat);
    expect(check.rows.length, 1);
    await excel.apply(check, withStock: false, userId: user);
    expect([for (final p in await catalog.products()) p.code], ['S']);
  });
}
