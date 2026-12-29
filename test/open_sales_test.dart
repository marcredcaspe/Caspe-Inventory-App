import 'dart:io';

import 'package:caspe_inventory/data/catalog_repo.dart';
import 'package:caspe_inventory/data/db.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:caspe_inventory/data/sack_repo.dart';
import 'package:caspe_inventory/data/settings_repo.dart';
import 'package:caspe_inventory/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  late AppDb app;
  late AppState s;
  late String feedId;
  late String itemId;

  Future<Product> product(String id) async => (await s.catalog.product(id))!;

  /// What a restart of the app does.
  Future<AppState> restart() async {
    await s.heldSaved;
    final next = AppState(app);
    await next.load();
    return next;
  }

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dir = Directory.systemTemp.createTempSync('caspe');
    app = await AppDb.openFile('${dir.path}/test.db');
    await SettingsRepo(app).firstSetup(storeName: 'Test', deviceCode: 'T1');
    s = AppState(app);
    await s.load();
    final cats = await s.catalog.categories();
    feedId = await s.catalog.saveProduct(
        ProductInput(
            code: 'HG', name: 'Hog Grower', categoryId: cats.firstWhere((c) => c.soldBy == 'sack').id, unit: 'sack', sackWeightG: 50000,
            costC: 160000, priceC: 175000, soldByKilo: true, kiloPriceC: 4000, reorderLevel: 1, initialUnits: 5, initialGrams: 10000),
        userId: s.user!.id);
    itemId = await s.catalog.saveProduct(
        ProductInput(
            code: 'VT', name: 'Vitamins', categoryId: cats.firstWhere((c) => c.soldBy == 'piece').id, unit: 'piece', costC: 5000, priceC: 7000,
            soldByKilo: false, reorderLevel: 1, initialUnits: 20),
        userId: s.user!.id);
  });

  tearDown(() async {
    await s.heldSaved;
    await app.db.close();
    dir.deleteSync(recursive: true);
  });

  test('kilos free to sell count every open sale, but not the line being changed', () async {
    s.addToCart(await product(feedId), unit: 'kilo', qty: 4000);
    s.switchSale(s.openSales[1]);
    s.addToCart(await product(feedId), unit: 'kilo', qty: 5000);
    final p = await product(feedId);
    expect(s.openLeft(p), 1000);
    expect(s.openLeft(p, except: s.cart.single), 6000);
    await s.sacks.openSack(p, leftovers: Leftovers.add, leftoverG: 10000, userId: s.user!.id);
    expect(s.openLeft(await product(feedId)), 51000);
  });

  test('two sales keep their own items, and holding one changes no stock', () async {
    s.addToCart(await product(feedId), unit: 'kilo', qty: 5000);
    s.switchSale(s.openSales[1]);
    s.addToCart(await product(itemId), unit: 'piece', qty: 1);
    expect(s.cartTotalC, 7000);
    s.switchSale(s.openSales[0]);
    expect(s.cartTotalC, 20000);
    expect((await product(feedId)).stockGrams, 10000);
  });

  test('completing one sale leaves the other alone, even after a restart', () async {
    s.addToCart(await product(feedId), unit: 'kilo', qty: 5000);
    s.nameSale('Red shirt');
    s.switchSale(s.openSales[1]);
    s.addToCart(await product(itemId), unit: 'piece', qty: 2);
    final done = s.sale;
    await s.heldSaved;
    await s.sales.completeSale(cart: List.of(done.lines), paymentMethod: 'cash', userId: s.user!.id, heldSales: s.heldText(without: done));

    // The power goes out here, before the screen could clear the paid sale.
    final next = AppState(app);
    await next.load();
    expect(next.openSales[1].isEmpty, isTrue);
    expect(next.openSales[0].label, 'Red shirt');
    expect(next.openSales[0].totalC, 20000);
    expect((await product(itemId)).stockUnits, 18);
  });

  test('open sales survive a restart, with the price the customer was told', () async {
    s.addToCart(await product(feedId), unit: 'sack', qty: 1);
    await s.catalog.updatePrices([PriceChange(productId: feedId, field: 'cost', oldC: 160000, newC: 165000)], userId: s.user!.id);
    final next = await restart();
    expect(next.sale.totalC, 175000);
    expect(next.cart.single.costC, 165000); // the cost is the current one
    expect(next.sale.startedAt, isNotNull);
  });

  test('warnings add up every open sale', () async {
    s.addToCart(await product(feedId), unit: 'kilo', qty: 5000);
    expect(s.shortage(s.cart.single), isNull);
    s.switchSale(s.openSales[1]);
    s.addToCart(await product(feedId), unit: 'kilo', qty: 8000);
    expect(s.shortage(s.cart.single), contains('other open sales'));
  });

  test('undo never touches the next customer', () async {
    s.addToCart(await product(itemId), unit: 'piece', qty: 1);
    final undoLine = s.removeLine(s.cart.single);
    s.addToCart(await product(feedId), unit: 'sack', qty: 1);
    s.finish(s.sale); // paid; the slot is now for someone else
    undoLine();
    expect(s.cart, isEmpty);

    s.addToCart(await product(itemId), unit: 'piece', qty: 3);
    s.clearCart()();
    expect(s.cartTotalC, 21000);
  });

  test('a missed sale takes an empty slot, or says there is none', () async {
    for (final x in s.openSales) {
      s.switchSale(x);
      s.addToCart(await product(itemId), unit: 'piece', qty: 1);
    }
    expect(s.startNewSale(), isFalse);
    expect(s.startManualSale(DateTime(2026, 12, 1)), isFalse);
    expect(s.openSales.every((x) => x.lines.length == 1), isTrue);
    s.clearCart();
    expect(s.startManualSale(DateTime(2026, 12, 1)), isTrue);
    expect(s.manualMode, isTrue);
  });

  test('unreadable held sales do not stop the app', () async {
    await s.settingsRepo.set(K.heldSales, '{broken');
    final next = AppState(app);
    await next.load();
    expect(next.hasOpenSales, isFalse);
  });
}
