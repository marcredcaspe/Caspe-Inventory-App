import 'dart:io';

import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/excel_service.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/report_repo.dart';
import 'package:caspe_inventory/data/sales_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/data/stock_repo.dart';
import 'package:caspe_inventory/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Medicine that comes in boxes, counted in pieces, and bottles counted in ml.
void main() {
  late Directory dir;
  late AppDb app;
  late CatalogRepo catalog;
  late SalesRepo sales;
  late ReportRepo reports;
  late String user, categoryId, id;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);

  Future<Product> med() async => (await catalog.product(id))!;
  Future<ProfitSummary> sum() => reports.summary(today, tomorrow);

  /// 100 pieces a box. A box costs 500 and sells at 600, a piece at 7.
  ProductInput input({String? id, String code = 'MED', int? box = 100, int packCost = 50000, int? boxPrice = 60000, int stock = 243, String measure = 'piece'}) =>
      ProductInput(
          id: id, code: code, name: 'Vitamin B', categoryId: categoryId, unit: 'piece', costC: (packCost / (box ?? 1)).round(), priceC: 700,
          soldByKilo: false, reorderLevel: 100, initialUnits: stock, measure: measure, boxSize: box, packCostC: packCost, boxPriceC: boxPrice);

  Future<String> sell(String unit, int qty) async {
    final p = await med();
    return sales.completeSale(
        cart: [CartLine(product: p, unit: unit, qty: qty, unitPriceC: p.priceOf(unit)!)], paymentMethod: 'cash', userId: user);
  }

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
    categoryId = (await catalog.categories()).firstWhere((c) => c.soldBy == 'piece').id;
    id = await catalog.saveProduct(input(), userId: user);
  });

  tearDown(() async {
    await app.db.close();
    dir.deleteSync(recursive: true);
  });

  test('stock is said in boxes and pieces', () async {
    final p = await med();
    expect(p.stockUnits, 243);
    expect(p.packWords(243), '2 boxes + 43 pieces');
    expect(p.packWords(100), '1 box');
    expect(p.packWords(0), '0 pieces');
    expect(p.packWords(243, short: true), '2 boxes + 43 pcs');
  });

  test('a box and a piece each take the right stock and profit', () async {
    await sell('box', 1);
    expect((await med()).stockUnits, 143);
    expect((await sum()).profitC, 10000);
    await sell('piece', 3);
    expect((await med()).stockUnits, 140);
    expect((await sum()).profitC, 10000 + 600);
    expect((await sum()).salesC, 60000 + 2100);
  });

  test('a sale of boxes can be fixed and voided', () async {
    final sale = await sell('box', 2);
    final item = (await sales.items(sale)).single;
    expect((item.pack, item.packSize, item.qty, item.soldQty), ('box', 100, 200, 2));
    await sales.fixSale((await sales.sale(sale))!, [FixLine(item: item, qty: 100, unitPriceC: 60000)], paymentMethod: 'cash', reason: 'Other', userId: user);
    expect((await med()).stockUnits, 143);
    expect((await sum()).salesC, 60000);
    expect((await sum()).profitC, 10000);
    await sales.voidSale((await sales.sale(sale))!, reason: 'Other', userId: user);
    expect((await med()).stockUnits, 243);
    expect((await sum()).profitC, 0);
  });

  test('medicine by the ml is counted in bottles and ml', () async {
    // A 100 ml bottle costs 500. It sells at 8 per ml, or 700 for the bottle.
    id = await catalog.saveProduct(
        ProductInput(
            code: 'ML', name: 'Ivermectin', categoryId: categoryId, unit: 'piece', measure: 'ml', costC: 500, priceC: 800, soldByKilo: false,
            reorderLevel: 0, initialUnits: 250, boxSize: 100, packCostC: 50000, boxPriceC: 70000),
        userId: user);
    var p = await med();
    expect((p.isMl, p.sellUnits.join(','), p.packWords(250)), (true, 'ml,bottle', '2 bottles + 50 ml'));
    await sell('ml', 5);
    await sell('bottle', 1);
    p = await med();
    expect(p.stockUnits, 145);
    expect((await sum()).profitC, 5 * 300 + 20000);
    // Two bottles is where "low" starts, unless a level was set.
    expect((p.lowLevel, p.isLow), (200, true));
  });

  test('a delivery of boxes adds pieces and can change the cost', () async {
    final p = await med();
    await StockRepo(app).restock(p, units: 300, costC: 550, packCostC: 55000, userId: user);
    final after = await med();
    expect((after.stockUnits, after.costC, after.packCostC), (543, 550, 55000));
  });

  test('a box that does not divide evenly still costs the right amount', () async {
    id = await catalog.saveProduct(input(code: 'ODD', box: 24, packCost: 10000, boxPrice: 12000, stock: 48), userId: user);
    expect((await med()).costC, 417);
    await sell('box', 2);
    expect((await sum()).profitC, 4000);
    expect((await med()).stockUnits, 0);
  });

  test('wrong pack sizes and prices below cost are refused', () {
    expect(input().problem(), isNull);
    expect(input(box: 1).problem(), isNotNull);
    expect(input(box: null, packCost: 500).problem(), contains('how many pieces'));
    expect(input(boxPrice: 49900).problem(), isNotNull);
  });

  test('open sales count a box as its pieces, and survive a restart', () async {
    final s = AppState(app);
    await s.load();
    final p = await med();
    s.addToCart(p, unit: 'box', qty: 2);
    expect(s.shortage(s.cart.single), isNull);
    s.addToCart(p, unit: 'piece', qty: 50);
    expect(s.promised(id, kilo: false), 250);
    expect(s.shortage(s.cart.last), contains('2 boxes + 43 pieces'));
    await s.heldSaved;
    final again = AppState(app);
    await again.load();
    expect((again.cart.first.unit, again.cart.first.packSize, again.cartTotalC), ('box', 100, 120000 + 35000));
  });

  test('the Excel file carries packs and stock both ways', () async {
    final excel = ExcelService(catalog);
    final file = await excel.template(withStock: true);
    var check = await excel.check(file, 'same.xlsx');
    expect(check.rows.single.status, RowStatus.same);
    expect(check.rows.single.movesStock, isFalse);

    await catalog.deleteInventory();
    check = await excel.check(file, 'new.xlsx');
    expect(check.rows.single.problems, isEmpty);
    await excel.apply(check, withStock: true, userId: user);
    final p = (await catalog.productByCode('MED'))!;
    expect((p.stockUnits, p.boxSize, p.packCostC, p.boxPriceC), (243, 100, 50000, 60000));
  });

  test('a file without the pack columns leaves the packs alone', () async {
    final file = await writeBook([
      ('Products', ['Code', 'Name', 'Category', 'Unit', 'Cost', 'Price'], [
        ['MED', 'Vitamin B', (await med()).categoryName, 'Piece', 5, 8]
      ])
    ]);
    final excel = ExcelService(catalog);
    await excel.apply(await excel.check(file, 'prices.xlsx'), withStock: false, userId: user);
    final p = await med();
    expect((p.priceC, p.boxSize, p.packCostC, p.boxPriceC), (800, 100, 50000, 60000));
  });
}
