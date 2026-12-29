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

/// Medicine that comes in boxes and strips, counted in pieces.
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

  /// 10 pieces a strip, 10 strips a box. A box costs 500 and sells at 600, a strip at 65, a piece at 7.
  ProductInput input({String? id, String code = 'MED', int? strip = 10, int? box = 100, int packCost = 50000, int? stripPrice = 6500, int? boxPrice = 60000, int stock = 243}) =>
      ProductInput(
          id: id, code: code, name: 'Vitamin B', categoryId: categoryId, unit: 'piece', costC: (packCost / (box ?? strip ?? 1)).round(), priceC: 700,
          soldByKilo: false, reorderLevel: 100, initialUnits: stock, stripSize: strip, boxSize: box, packCostC: packCost, stripPriceC: stripPrice, boxPriceC: boxPrice);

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

  test('stock is said in boxes, strips and pieces', () async {
    final p = await med();
    expect(p.stockUnits, 243);
    expect(p.packWords(243), '2 boxes + 4 strips + 3 pieces');
    expect(p.packWords(100), '1 box');
    expect(p.packWords(0), '0 pieces');
    expect(p.packWords(243, short: true), '2 boxes + 43 pcs');
  });

  test('a box, a strip and a piece each take the right stock and profit', () async {
    await sell('box', 1);
    expect((await med()).stockUnits, 143);
    expect((await sum()).profitC, 10000);
    await sell('strip', 2);
    expect((await med()).stockUnits, 123);
    expect((await sum()).profitC, 10000 + 3000);
    await sell('piece', 3);
    expect((await med()).stockUnits, 120);
    expect((await sum()).profitC, 10000 + 3000 + 600);
    expect((await sum()).salesC, 60000 + 13000 + 2100);
  });

  test('a sale of strips can be fixed and voided', () async {
    final sale = await sell('strip', 5);
    final item = (await sales.items(sale)).single;
    expect((item.pack, item.packSize, item.qty, item.soldQty), ('strip', 10, 50, 5));
    await sales.fixSale((await sales.sale(sale))!, [FixLine(item: item, qty: 20, unitPriceC: 6500)], paymentMethod: 'cash', reason: 'Other', userId: user);
    expect((await med()).stockUnits, 223);
    expect((await sum()).salesC, 13000);
    expect((await sum()).profitC, 3000);
    await sales.voidSale((await sales.sale(sale))!, reason: 'Other', userId: user);
    expect((await med()).stockUnits, 243);
    expect((await sum()).profitC, 0);
  });

  test('a delivery of boxes adds pieces and can change the cost', () async {
    final p = await med();
    await StockRepo(app).restock(p, units: 300, costC: 550, packCostC: 55000, userId: user);
    final after = await med();
    expect((after.stockUnits, after.costC, after.packCostC), (543, 550, 55000));
  });

  test('a box that does not divide evenly still costs the right amount', () async {
    id = await catalog.saveProduct(input(code: 'ODD', strip: null, box: 24, packCost: 10000, stripPrice: null, boxPrice: 12000, stock: 48), userId: user);
    expect((await med()).costC, 417);
    await sell('box', 2);
    expect((await sum()).profitC, 4000);
    expect((await med()).stockUnits, 0);
  });

  test('wrong pack sizes and prices below cost are refused', () {
    expect(input().problem(), isNull);
    expect(input(strip: 10, box: 105).problem(), isNotNull);
    expect(input(strip: 1).problem(), isNotNull);
    expect(input(stripPrice: 4900).problem(), isNotNull);
    expect(input(boxPrice: 49900).problem(), isNotNull);
  });

  test('open sales count a box as its pieces, and survive a restart', () async {
    final s = AppState(app);
    await s.load();
    final p = await med();
    s.addToCart(p, unit: 'box', qty: 2);
    expect(s.shortage(s.cart.single), isNull);
    s.addToCart(p, unit: 'strip', qty: 5);
    expect(s.promised(id, kilo: false), 250);
    expect(s.shortage(s.cart.last), contains('2 boxes + 4 strips + 3 pieces'));
    await s.heldSaved;
    final again = AppState(app);
    await again.load();
    expect((again.cart.first.unit, again.cart.first.packSize, again.cartTotalC), ('box', 100, 120000 + 32500));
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
    expect((p.stockUnits, p.stripSize, p.boxSize, p.packCostC, p.stripPriceC, p.boxPriceC), (243, 10, 100, 50000, 6500, 60000));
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
