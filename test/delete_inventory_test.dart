import 'dart:io';

import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/expense_repo.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/report_repo.dart';
import 'package:caspe_inventory/data/sack_repo.dart';
import 'package:caspe_inventory/data/sales_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/data/stock_repo.dart';
import 'package:caspe_inventory/ui/settings/delete_inventory.dart';
import 'package:caspe_inventory/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Deleting the whole inventory: the two checks, and what stays behind.
void main() {
  group('the data', () {
    late Directory dir;
    late AppDb app;
    late CatalogRepo catalog;
    late SalesRepo sales;
    late SackRepo sacks;
    late ReportRepo reports;
    late String user, categoryId, sold;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);

    ProductInput feed(String code) => ProductInput(
        code: code, name: 'Feed $code', categoryId: categoryId, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
        soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: 5, initialGrams: 10000);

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
      categoryId = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack').id;
      sold = await catalog.saveProduct(feed('A1'), userId: user);
      await catalog.saveProduct(feed('B2'), userId: user);
    });

    tearDown(() async {
      await app.db.close();
      dir.deleteSync(recursive: true);
    });

    test('products and stock go; sales, profit and losses stay', () async {
      Future<Product> a1() async => (await catalog.product(sold))!;
      final sale = await sales.completeSale(
          cart: [CartLine(product: await a1(), unit: 'kilo', qty: 2500, unitPriceC: 4000)], paymentMethod: 'cash', userId: user);
      await StockRepo(app).recordLoss(await a1(), grams: 1000, reason: 'Spilled while serving', userId: user);
      await sacks.openSack(await a1(), leftovers: Leftovers.empty, userId: user);
      final before = await reports.summary(today, tomorrow);

      expect(await catalog.deleteInventory(), 2);

      expect(await catalog.products(const ProductFilter(includeHidden: true)), isEmpty);
      expect(await catalog.productByCode('A1'), isNull);
      expect((await catalog.lowStock()).$2, 0);
      expect(await sacks.openSacks(), isEmpty);
      expect(await sacks.openDifferences(), 0);
      expect(await reports.stockValue(GroupBy.category), isEmpty);
      expect(await catalog.categories(), isNotEmpty);

      final after = await reports.summary(today, tomorrow);
      expect((after.salesC, after.profitC, after.lossesC), (before.salesC, before.profitC, before.lossesC));
      expect(after.lossesC, 3200);
      expect((await reports.breakdown(today, tomorrow, GroupBy.product)).single.label, 'Feed A1');
      expect((await reports.exportLines(today, tomorrow)).single[1], 'A1');

      // A product that never had a sale or a loss leaves nothing behind.
      expect((await app.db.rawQuery('SELECT COUNT(*) AS n FROM products')).first['n'], 1);

      // An old sale can still be voided.
      await sales.voidSale((await sales.sale(sale))!, reason: 'Duplicate sale', userId: user);
      expect((await reports.summary(today, tomorrow)).profitC, 0);
      expect(await catalog.products(const ProductFilter(includeHidden: true)), isEmpty);
    });

    test('the same codes can be used again, and deleted again', () async {
      for (var i = 0; i < 2; i++) {
        final p = (await catalog.productByCode('A1'))!;
        await sales.completeSale(cart: [CartLine(product: p, unit: 'sack', qty: 1, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
        await catalog.deleteInventory();
        final id = await catalog.saveProduct(feed('A1'), userId: user);
        expect((await catalog.product(id))!.stockUnits, 5);
      }
      expect((await catalog.products()).length, 1);
    });
  });

  group('clearing the sales', () {
    late Directory dir;
    late AppDb app;
    late CatalogRepo catalog;
    late SalesRepo sales;
    late SackRepo sacks;
    late ReportRepo reports;
    late String user, id;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    Future<Product> feed() async => (await catalog.product(id))!;
    Future<int> rows(String table) async => (await app.db.rawQuery('SELECT COUNT(*) AS n FROM $table')).first['n'] as int;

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
      final category = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack').id;
      id = await catalog.saveProduct(
          ProductInput(
              code: 'A1', name: 'Feed', categoryId: category, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
              soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: 5, initialGrams: 10000),
          userId: user);
      final p = await feed();
      await sales.completeSale(cart: [CartLine(product: p, unit: 'sack', qty: 2, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
      await sales.completeSale(cart: [CartLine(product: p, unit: 'kilo', qty: 2500, unitPriceC: 4000)], paymentMethod: 'cash', userId: user);
      await StockRepo(app).recordLoss(p, grams: 1000, reason: 'Wet or spoiled', userId: user);
    });

    tearDown(() async {
      await app.db.close();
      dir.deleteSync(recursive: true);
    });

    test('sales and profit go; stock, losses and new sales keep working', () async {
      expect(await sales.deleteAll(putStockBack: false, userId: user), 2);
      await app.compact();
      for (final t in ['sales', 'sale_items', 'sale_corrections', 'daily_profit']) {
        expect(await rows(t), 0, reason: t);
      }
      expect(((await feed()).stockUnits, (await feed()).stockGrams), (3, 6500));
      final after = await reports.summary(today, tomorrow);
      expect((after.salesC, after.profitC, after.lossesC, after.receipts), (0, 0, 3200, 0));

      // Totals still follow every change, and receipt numbers carry on.
      final sale = await sales.completeSale(
          cart: [CartLine(product: await feed(), unit: 'sack', qty: 1, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
      expect((await sales.sale(sale))!.receiptNo, 'T1-000003');
      expect((await feed()).stockUnits, 2);
      await app.db.delete('stock_movements', where: "type = 'sale'");
      expect((await feed()).stockUnits, 3);
    });

    test('clearing all data leaves nothing recorded, and the app still works', () async {
      final e = ExpenseRepo(app);
      await e.save(day: today, category: 'Salaries', amountC: 500000, userId: user);
      await catalog.brandByName('GMP');
      await sales.voidSale((await sales.salesBetween(today, tomorrow)).first, reason: 'Other', userId: user);
      await sacks.openSack(await feed(), leftovers: Leftovers.keep, userId: user);
      final categories = await rows('categories');
      expect(await app.countData(), greaterThan(10));

      await app.clearAll(restartReceipts: false);
      await app.compact();
      expect(await app.countData(), 0);
      // Only these may still hold anything, so a table added later cannot be forgotten.
      const kept = ['settings', 'users', 'categories', 'android_metadata'];
      for (final t in await app.db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")) {
        if (!kept.contains(t['name'])) expect(await rows(t['name'] as String), 0, reason: '${t['name']}');
      }
      expect(await rows('categories'), categories);
      expect((await SettingsRepo(app).all())['store_name'], 'Test');
      final empty = await reports.summary(today, tomorrow);
      expect((empty.salesC, empty.profitC, empty.lossesC), (0, 0, 0));

      // The same code works again, stock still follows every change, and receipts carry on.
      final category = (await catalog.categories()).firstWhere((c) => c.soldBy == 'sack').id;
      id = await catalog.saveProduct(
          ProductInput(
              code: 'A1', name: 'Feed', categoryId: category, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
              soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: 5),
          userId: user);
      final sale = await sales.completeSale(
          cart: [CartLine(product: await feed(), unit: 'sack', qty: 1, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
      expect((await sales.sale(sale))!.receiptNo, 'T1-000003');
      expect((await feed()).stockUnits, 4);
    });

    test('clearing all data can start the receipt numbers over', () async {
      final p = await feed();
      await app.clearAll(restartReceipts: true);
      id = await catalog.saveProduct(
          ProductInput(
              code: 'A1', name: 'Feed', categoryId: p.categoryId, unit: 'sack', sackWeightG: 50000, costC: 160000, priceC: 175000,
              soldByKilo: false, reorderLevel: 1, initialUnits: 5),
          userId: user);
      final sale = await sales.completeSale(
          cart: [CartLine(product: await feed(), unit: 'sack', qty: 1, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
      expect((await sales.sale(sale))!.receiptNo, 'T1-000001');
    });

    test('the sold stock can be put back', () async {
      await sales.deleteAll(putStockBack: true, userId: user);
      expect(((await feed()).stockUnits, (await feed()).stockGrams), (5, 9000));
    });

    test('a deleted product leaves nothing once its sales and losses are gone', () async {
      final m = (await StockRepo(app).movements(id)).firstWhere((x) => x.type == 'loss');
      await app.db.delete('stock_movements', where: 'id = ?', whereArgs: [m.id]);
      await catalog.deleteInventory();
      expect(await rows('products'), 1);
      await sales.deleteAll(putStockBack: false, userId: user);
      expect((await rows('products'), await rows('stock_movements'), await rows('stock_totals')), (0, 0, 0));
    });

    test('whole sacks can be sold ahead, but a sack that is not there cannot be opened', () async {
      await sales.completeSale(cart: [CartLine(product: await feed(), unit: 'sack', qty: 5, unitPriceC: 175000)], paymentMethod: 'cash', userId: user);
      expect((await feed()).stockUnits, -2);
      await expectLater(sacks.openSack(await feed(), leftovers: Leftovers.keep, userId: user), throwsStateError);
      expect((await feed()).stockUnits, -2);
      expect(await rows('open_sacks'), 0);
    });
  });

  group('the messages', () {
    Future<void> show(WidgetTester tester, {required bool error}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => toast(c, 'A long message', error: error), child: const Text('Go'))))));
      await tester.tap(find.text('Go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('A long message'), findsOneWidget);
    }

    testWidgets('a success goes away after two seconds', (tester) async {
      await show(tester, error: false);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('A long message'), findsNothing);
    });

    testWidgets('an error stays until X is tapped', (tester) async {
      await show(tester, error: true);
      await tester.pump(const Duration(seconds: 30));
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('A long message'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('A long message'), findsNothing);
    });
  });

  group('the checks', () {
    testWidgets('the button needs a full three seconds', (tester) async {
      var held = 0;
      await tester.pumpWidget(MaterialApp(home: Center(child: HoldButton(label: 'Hold to delete', onHeld: () => held++))));
      final at = tester.getCenter(find.byType(HoldButton));

      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(held, 0);

      var finger = await tester.startGesture(at);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2800));
      await finger.up();
      await tester.pumpAndSettle();
      expect(held, 0);

      finger = await tester.startGesture(at);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3100));
      expect(held, 1);
      await finger.up();
      await tester.pumpAndSettle();
      expect(held, 1);
    });

    testWidgets('only the exact words turn on the last button', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DeletePhraseDialog())));
      bool on() => tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;
      expect(on(), isFalse);
      for (final wrong in ['delete', 'delete inventory', 'Delete-Inventory']) {
        await tester.enterText(find.byType(TextField), wrong);
        await tester.pump();
        expect(on(), isFalse);
      }
      await tester.enterText(find.byType(TextField), deletePhrase);
      await tester.pump();
      expect(on(), isTrue);
    });
  });
}
