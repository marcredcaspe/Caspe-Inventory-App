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

/// The same thing entered twice, and products set up as the wrong kind.
void main() {
  late Directory dir;
  late AppDb app;
  late CatalogRepo catalog;
  late SalesRepo sales;
  late StockRepo stock;
  late ReportRepo reports;
  late String user, feeds, id;

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(now.year, now.month, now.day + 1);

  ProductInput sack({String? id, String code = 'HG', String name = 'Hog Grower', int units = 5}) => ProductInput(
      id: id, code: code, name: name, categoryId: feeds, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
      soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: units);
  ProductInput piece({String? id, int units = 20}) => ProductInput(
      id: id, code: 'HG', name: 'Hog Grower', categoryId: feeds, unit: 'piece', costC: 3200, priceC: 4000, soldByKilo: false, reorderLevel: 1, initialUnits: units);

  Future<Product> product() async => (await catalog.product(id))!;
  Future<String> sell({String method = 'cash', String? ref}) async {
    final p = await product();
    return sales.completeSale(
        cart: [CartLine(product: p, unit: p.unit, qty: 1, unitPriceC: p.priceC)], paymentMethod: method, paymentRef: ref, userId: user);
  }

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = Directory.systemTemp.createTempSync('caspe');
    app = await AppDb.openFile('${dir.path}/test.db');
    catalog = CatalogRepo(app);
    sales = SalesRepo(app);
    stock = StockRepo(app);
    reports = ReportRepo(app);
    final settings = SettingsRepo(app);
    await settings.firstSetup(storeName: 'Test', deviceCode: 'T1');
    user = (await settings.users()).first.id;
    feeds = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack').id;
    id = await catalog.saveProduct(sack(), userId: user);
  });

  tearDown(() async {
    await app.db.close();
    dir.deleteSync(recursive: true);
  });

  test('a repeated product name is found, whatever the capitals and spaces', () async {
    expect((await catalog.sameName('  hog   GROWER '))?.id, id);
    expect(await catalog.sameName('Hog Grower', exceptId: id), isNull);
    expect(await catalog.sameName('Hog Starter'), isNull);
  });

  test('a brand typed twice is one brand', () async {
    final a = await catalog.brandByName('B-MEG');
    await catalog.setBrandActive(a, false);
    expect(await catalog.nameTaken('brands', 'b-meg'), isFalse);
    expect(await catalog.brandByName('b-meg'), a);
    expect(await catalog.nameTaken('brands', 'B-MEG '), isTrue);
    expect(await catalog.nameTaken('brands', 'B-MEG', exceptId: a), isNull);
  });

  test('a GCash payment is used once, unless its sale is voided', () async {
    const ref = '1234567890123';
    expect(await sales.gcashUsed(ref), isNull);
    final sale = await sell(method: 'gcash', ref: ref);
    expect((await sales.gcashUsed(ref))?.id, sale);
    expect(await sales.gcashUsed(ref, exceptId: sale), isNull);
    await sales.voidSale((await sales.sale(sale))!, reason: 'Other', userId: user);
    expect(await sales.gcashUsed(ref), isNull);
  });

  test('the same delivery is noticed, and a restock is undone only once', () async {
    await stock.restock(await product(), units: 3, costC: 160000, userId: user);
    expect(await stock.recentRestock(id, 3), isNotNull);
    expect(await stock.recentRestock(id, 4), isNull);
    final m = (await stock.movements(id)).firstWhere((x) => x.type == 'restock');
    expect(await stock.undo(id, m, userId: user), isTrue);
    expect(await stock.undo(id, m, userId: user), isFalse);
    expect((await product()).stockUnits, 5);
    expect(await stock.recentRestock(id, 3), isNull);
    expect((await stock.movements(id)).firstWhere((x) => x.id == m.id).undone, isTrue);
    expect((await reports.summary(today, tomorrow)).lossesC, 0);
  });

  test('a loss is undone only once', () async {
    await stock.recordLoss(await product(), units: 1, reason: 'Wet or spoiled', userId: user);
    final m = (await stock.movements(id)).firstWhere((x) => x.type == 'loss');
    expect(await stock.undo(id, m, userId: user), isTrue);
    expect(await stock.undo(id, m, userId: user), isFalse);
    expect((await product()).stockUnits, 5);
    expect((await reports.summary(today, tomorrow)).lossesC, 0);
  });

  test('Sack and Piece can change before the first sale, and the stock starts over', () async {
    await catalog.saveProduct(piece(id: id), userId: user);
    var p = await product();
    expect((p.unit, p.stockUnits, p.stockGrams), ('piece', 20, 0));
    await catalog.saveProduct(sack(id: id, units: 2), userId: user);
    p = await product();
    expect((p.unit, p.stockUnits), ('sack', 2));
  });

  test('after a sale, a product is replaced instead, and its sales stay', () async {
    await sell();
    final before = await reports.summary(today, tomorrow);
    await expectLater(catalog.saveProduct(piece(id: id), userId: user), throwsStateError);
    expect((await product()).unit, 'sack');

    final newId = await catalog.replaceProduct(id, piece(), userId: user);
    final old = await product();
    expect((old.code, old.active, old.stockUnits), ('HG-OLD', false, 0));
    expect((await catalog.productByCode('HG'))!.id, newId);
    expect((await catalog.products()).single.stockUnits, 20);
    final after = await reports.summary(today, tomorrow);
    expect((after.salesC, after.profitC, after.lossesC), (before.salesC, before.profitC, 0));
  });

  test('an Excel file warns about a repeated name and refuses a changed unit', () async {
    final category = (await product()).categoryName;
    final file = await writeBook([
      ('Products', ['Code', 'Name', 'Category', 'Unit', 'Sack weight (kg)', 'Cost', 'Price'], [
        ['HG', 'Hog Grower', category, 'Piece', '', 1600, 1750],
        ['H2', 'hog grower', category, 'Sack', 25, 850, 950],
        ['H3', 'Hog Starter', category, 'Sack', 50, 1700, 1850],
        ['H4', 'Hog Starter', category, 'Piece', '', 34, 40],
      ])
    ]);
    final check = await ExcelService(catalog).check(file, 'test.xlsx');
    expect(check.rows.map((r) => r.status), [RowStatus.error, RowStatus.added, RowStatus.added, RowStatus.added]);
    expect(check.rows.map((r) => r.warnings.length), [0, 1, 0, 2]);
    expect(check.warned, 2);
  });
}
