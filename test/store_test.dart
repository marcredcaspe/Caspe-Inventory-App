import 'dart:io';

import 'package:caspe_inventory/core/format.dart';
import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/report_repo.dart';
import 'package:caspe_inventory/data/sack_repo.dart';
import 'package:caspe_inventory/data/sales_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Runs the real data code against a real database file: the rules the store relies on.
void main() {
  late Directory dir;
  late AppDb app;
  late CatalogRepo catalog;
  late SalesRepo sales;
  late SackRepo sacks;
  late ReportRepo reports;
  late String user;
  late String productId;

  final today = startOfDay(DateTime.now());
  final tomorrow = DateTime(today.year, today.month, today.day + 1);

  Future<Product> feed() async => (await catalog.product(productId))!;
  Future<ProfitSummary> sum() => reports.summary(today, tomorrow);
  Future<String> sellKilos(int grams) async =>
      sales.completeSale(cart: [CartLine(product: await feed(), unit: 'kilo', qty: grams, unitPriceC: 4000)], paymentMethod: 'cash', userId: user);

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = Directory.systemTemp.createTempSync('caspe');
    app = await AppDb.openFile('${dir.path}/test.db');
    catalog = CatalogRepo(app);
    sales = SalesRepo(app);
    sacks = SackRepo(app, catalog, sales);
    reports = ReportRepo(app);
    final settings = SettingsRepo(app);
    await settings.firstSetup(storeName: 'Test', deviceCode: 'T1');
    user = (await settings.users()).first.id;
    final cat = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack');
    // 50 kg sack, cost 1,600 (32 a kilo), sold at 40 a kilo. 5 sacks and 10 kg open.
    productId = await catalog.saveProduct(
        ProductInput(
            code: 'HG', name: 'Hog Grower', categoryId: cat.id, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
            soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: 5, initialGrams: 10000),
        userId: user);
  });

  tearDown(() async {
    await app.db.close();
    dir.deleteSync(recursive: true);
  });

  test('there is no Retail feeds category', () async {
    expect((await catalog.categories()).any((c) => c.name == 'Retail feeds' || c.soldBy == 'kilo'), isFalse);
  });

  test('a sale changes stock and profit, and a void takes both back', () async {
    final id = await sellKilos(2500);
    expect((await feed()).stockGrams, 7500);
    expect((await sum()).profitC, 2000);
    await sales.voidSale((await sales.sale(id))!, reason: 'Duplicate sale', userId: user);
    expect((await feed()).stockGrams, 10000);
    expect((await sum()).profitC, 0);
  });

  test('just opening a new sack never records a loss', () async {
    await sacks.openSack(await feed(), leftovers: Leftovers.keep, userId: user);
    final p = await feed();
    expect((p.stockUnits, p.stockGrams), (4, 60000));
    expect((await sum()).lossesC, 0);
    expect(await sacks.openDifferences(), 0);
  });

  test('leftovers are added to the new sack', () async {
    await sacks.openSack(await feed(), leftovers: Leftovers.add, leftoverG: 10000, userId: user);
    expect((await feed()).stockGrams, 60000);
    expect((await sum()).lossesC, 0);
  });

  test('an empty old sack leaves a difference to trace, not a loss', () async {
    await sacks.openSack(await feed(), leftovers: Leftovers.empty, userId: user);
    expect((await feed()).stockGrams, 50000);
    final d = (await sacks.differences(solved: false)).single;
    expect(d.leftG, -10000);
    final m = await sum();
    expect((m.lossesC, m.unexplainedC), (0, 32000));
  });

  test('a difference can be split between a missed sale and a loss, and stock keeps matching the scale', () async {
    await sacks.recordWeight(await feed(), 7000, outcome: GapOutcome.later, userId: user);
    var d = (await sacks.differences(solved: false)).single;
    await sacks.solve(d, kind: 'missed_sale', grams: 2000, userId: user);
    d = (await sacks.differences(solved: false)).single;
    expect(d.leftG, -1000);
    await sacks.solve(d, kind: 'loss', grams: 1000, reason: 'Eaten by rats or pests', userId: user);
    expect(await sacks.openDifferences(), 0);
    expect((await feed()).stockGrams, 7000);
    final m = await sum();
    expect((m.salesC, m.profitC, m.lossesC), (8000, 1600, 3200));
  });

  test('fixing a wrong sale explains a difference', () async {
    final id = await sellKilos(500); // 5 kg was really sold
    await sacks.recordWeight(await feed(), 5000, outcome: GapOutcome.later, userId: user);
    final sale = (await sales.sale(id))!;
    final item = (await sales.items(id)).single;
    await sales.fixSale(sale, [FixLine(item: item, qty: 5000, unitPriceC: 4000)], paymentMethod: 'cash', reason: 'Wrong quantity typed', userId: user);
    final d = (await sacks.differences(solved: false)).single;
    await sacks.solve(d, kind: 'sale_fixed', grams: 4500, userId: user);
    expect((await feed()).stockGrams, 5000);
    expect((await sum()).lossesC, 0);
  });

  test('a wrong weight puts the old number back', () async {
    await sacks.recordWeight(await feed(), 1000, outcome: GapOutcome.later, userId: user);
    await sacks.solve((await sacks.differences(solved: false)).single, kind: 'wrong_weight', grams: 9000, userId: user);
    expect((await feed()).stockGrams, 10000);
  });

  test('an unrecorded opening is recorded, and stock keeps matching the scale', () async {
    await sacks.recordWeight(await feed(), 59800, outcome: GapOutcome.later, userId: user);
    await sacks.solve((await sacks.differences(solved: false)).single, kind: 'sack_opened', grams: 49800, userId: user);
    final p = await feed();
    expect((p.stockUnits, p.stockGrams), (4, 59800));
    expect((await sacks.differences(solved: false)).single.leftG, -200);
  });

  test('running totals always equal the sum of the movements', () async {
    await sellKilos(1200);
    await sacks.openSack(await feed(), leftovers: Leftovers.add, leftoverG: 8500, outcome: GapOutcome.loss, reason: 'Serving waste', userId: user);
    final r = (await app.db.rawQuery('SELECT SUM(units) AS u, SUM(grams) AS g FROM stock_movements WHERE product_id = ?', [productId])).first;
    final p = await feed();
    expect((p.stockUnits, p.stockGrams), (r['u'], r['g']));
    expect(p.stockGrams, 58500);
  });

  test('a backup can be restored, and a damaged one leaves the data alone', () async {
    await sellKilos(1000);
    final copy = '${dir.path}/copy.db';
    await app.copyTo(copy);
    await sellKilos(1000);
    File('${dir.path}/bad.db').writeAsBytesSync([...'SQLite format 3'.codeUnits, 0, 1, 2, 3]);
    await expectLater(app.restoreFrom('${dir.path}/bad.db'), throwsFormatException);
    expect((await feed()).stockGrams, 8000);
    await app.restoreFrom(copy);
    expect((await feed()).stockGrams, 9000);
  });
}
