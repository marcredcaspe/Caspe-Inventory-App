import 'dart:convert';

import 'package:flutter/foundation.dart' show ChangeNotifier, VoidCallback;

import '../core/format.dart';
import '../data/catalog_repo.dart';
import '../data/db.dart';
import '../data/error_log.dart';
import '../data/excel_service.dart';
import '../data/export_service.dart';
import '../data/expense_repo.dart';
import '../data/models.dart';
import '../data/profit_import.dart';
import '../data/report_repo.dart';
import '../data/sack_repo.dart';
import '../data/sales_repo.dart';
import '../data/settings_repo.dart';
import '../data/stock_repo.dart';
import 'open_sale.dart';

/// The one app-wide state. Screens watch [version] and reload their data
/// whenever it changes, so totals refresh right after every sale or edit.
class AppState extends ChangeNotifier {
  AppState(this.db)
      : catalog = CatalogRepo(db),
        stock = StockRepo(db),
        sales = SalesRepo(db),
        reports = ReportRepo(db),
        expenses = ExpenseRepo(db),
        settingsRepo = SettingsRepo(db) {
    excel = ExcelService(catalog);
    pastProfit = ProfitImport(db, catalog);
    sacks = SackRepo(db, catalog, sales);
  }

  final AppDb db;
  final CatalogRepo catalog;
  final StockRepo stock;
  final SalesRepo sales;
  final ReportRepo reports;
  final ExpenseRepo expenses;
  final SettingsRepo settingsRepo;
  late final ExcelService excel;
  late final ProfitImport pastProfit;
  late final SackRepo sacks;

  Map<String, String> settings = {};
  bool hasUsers = false;
  AppUser? user;

  /// Goes up by one after every write.
  int version = 0;

  /// The sales being rung up. One is on screen; the others are held.
  static const maxSales = 3;
  final List<OpenSale> openSales = List.generate(maxSales, (_) => OpenSale());
  int saleIndex = 0;

  OpenSale get sale => openSales[saleIndex];
  List<CartLine> get cart => sale.lines;

  /// True while ringing up a missed sale typed in by hand.
  bool get manualMode => sale.manualAt != null;
  DateTime? get manualAt => sale.manualAt;

  /// The open area: home, sell, sales, inventory, reports, settings.
  String tab = 'home';

  void goTab(String t) {
    tab = t;
    notifyListeners();
  }

  /// Goes up when all data is replaced or cleared, so the pages open fresh. Their
  /// filters may point at brands that are gone.
  int pagesTurn = 0;

  /// Filters for Inventory to open with, set by a link from another page.
  ProductFilter? inventoryFilter;

  void showStock({bool low = false, bool out = false}) {
    inventoryFilter = ProductFilter(includeHidden: true, low: low, out: out);
    goTab('inventory');
  }

  late final exports = ExportService(db, catalog, excel);

  int get cartTotalC => sale.totalC;

  Future<void> load() async {
    settings = await settingsRepo.all();
    hasUsers = await settingsRepo.hasUsers();
    await _useStoreUser();
    await _readHeld();
  }

  /// There is no sign-in. Every sale and stock change is saved under the
  /// store's built-in user, made at setup.
  Future<void> _useStoreUser() async {
    if (!hasUsers) {
      user = null;
      return;
    }
    final users = await settingsRepo.users();
    if (users.isEmpty) return;
    user = users.firstWhere((u) => u.isOwner, orElse: () => users.first);
  }

  /// Call after any write. Reloads settings and tells every screen to refresh.
  Future<void> changed() async {
    settings = await settingsRepo.all();
    hasUsers = await settingsRepo.hasUsers();
    await _useStoreUser();
    await _refreshLines();
    version++;
    notifyListeners();
  }

  // ---------------- Open sales ----------------

  bool get hasOpenSales => openSales.any((x) => !x.isEmpty);

  String nameOf(OpenSale x) => x.label.isEmpty ? 'Sale ${openSales.indexOf(x) + 1}' : x.label;

  /// The sale that has waited longest, or null when none is open.
  OpenSale? get longestOpen {
    final open = openSales.where((x) => !x.isEmpty).toList()
      ..sort((a, b) => (a.startedAt ?? DateTime(9999)).compareTo(b.startedAt ?? DateTime(9999)));
    return open.isEmpty ? null : open.first;
  }

  void switchSale(OpenSale x) {
    saleIndex = openSales.indexOf(x);
    _keep();
  }

  void nameSale(String label) {
    sale.label = label.trim();
    _keep();
  }

  /// Goes to an empty sale. Returns false when all of them are in use.
  bool startNewSale() {
    final free = sale.isEmpty ? saleIndex : openSales.indexWhere((x) => x.isEmpty);
    if (free < 0) return false;
    saleIndex = free;
    _keep();
    return true;
  }

  /// Rings up a missed sale in an empty slot, so no open sale is lost.
  bool startManualSale(DateTime at) {
    if (!startNewSale()) return false;
    sale.manualAt = at;
    _keep();
    return true;
  }

  /// How much of a product is in all the open sales together: grams for kilos,
  /// otherwise sacks or pieces.
  int promised(String productId, {required bool kilo}) {
    var sum = 0;
    for (final x in openSales) {
      for (final l in x.lines) {
        if (l.product.id == productId && l.isKilo == kilo) sum += l.stockQty;
      }
    }
    return sum;
  }

  /// Open kilos that no open sale is using yet, in grams. [except] is a line about to
  /// be changed, so its own kilos do not count.
  int openLeft(Product p, {CartLine? except}) => p.stockGrams - promised(p.id, kilo: true) + (except?.stockQty ?? 0);

  /// A warning when the open sales together need more than there is, or null.
  String? shortage(CartLine l) {
    final need = promised(l.product.id, kilo: l.isKilo);
    final have = l.isKilo ? l.product.stockGrams : l.product.stockUnits;
    if (need <= have) return null;
    final where = need > l.stockQty ? ', and other open sales need some too' : '';
    if (l.isKilo) return 'Only ${kg(have)} is open$where';
    if (have <= 0) return 'None in stock, so this is a reservation';
    return 'Only ${l.product.hasPacks ? l.product.packWords(have) : count(have)} in stock$where';
  }

  void addToCart(Product p, {required String unit, required int qty}) {
    final price = p.priceOf(unit) ?? 0;
    for (final l in cart) {
      if (l.product.id == p.id && l.unit == unit && l.packSize == p.sizeOf(unit)) {
        l.qty += qty;
        _keep();
        return;
      }
    }
    cart.add(CartLine(product: p, unit: unit, qty: qty, unitPriceC: price));
    _keep();
  }

  void setQty(CartLine l, int qty) {
    if (qty <= 0) {
      cart.remove(l);
    } else {
      l.qty = qty;
    }
    _keep();
  }

  /// A new price for this line in this sale only. The product keeps its own price.
  void setPrice(CartLine l, int priceC) {
    l.unitPriceC = priceC;
    _keep();
  }

  void setCustomer(String name) {
    sale.customer = name.trim();
    _keep();
  }

  /// Takes a line out. Call what it returns to put the line back.
  VoidCallback removeLine(CartLine l) {
    final from = sale, turn = sale.turn, at = sale.lines.indexOf(l);
    if (at < 0) return () {};
    from.lines.removeAt(at);
    _keep();
    return () {
      if (from.turn != turn) return; // that customer is done
      from.lines.insert(at > from.lines.length ? from.lines.length : at, l);
      _keep();
    };
  }

  /// Empties the sale on screen. Call what it returns to bring it back.
  VoidCallback clearCart() {
    final from = sale;
    final old = OpenSale()..copyFrom(from);
    from.clear();
    _keep();
    return () {
      // If the slot is taken by now, use another empty one.
      final to = from.isEmpty ? from : openSales.where((x) => x.isEmpty).firstOrNull;
      if (to == null) return;
      to.copyFrom(old);
      saleIndex = openSales.indexOf(to);
      _keep();
    };
  }

  /// Empties a sale that was just completed. The database already knows.
  void finish(OpenSale done) {
    done.clear();
    _keep();
  }

  // ---------------- Keeping open sales through a restart ----------------

  /// Finishes when every change so far is on disk.
  Future<void> heldSaved = Future.value();

  /// The open sales as text, leaving out [without].
  String heldText({OpenSale? without}) => jsonEncode({
        'at': saleIndex,
        'sales': [for (final x in openSales) x == without ? OpenSale().toJson() : x.toJson()],
      });

  /// Saves the open sales and refreshes the screen. Saves run one after another,
  /// so an older one can never land on top of a newer one.
  void _keep() {
    for (final x in openSales) {
      x.startedAt = x.isEmpty ? null : (x.startedAt ?? DateTime.now());
    }
    final text = heldText();
    heldSaved = heldSaved.then((_) => settingsRepo.set(K.heldSales, text)).catchError((Object e, StackTrace st) => ErrorLog.add(e, st));
    notifyListeners();
  }

  /// Brings back the open sales saved before the app closed.
  Future<void> _readHeld() async {
    for (final x in openSales) {
      x.clear();
    }
    saleIndex = 0;
    final text = settings[K.heldSales] ?? '';
    if (text.isEmpty) return;
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      final list = j['sales'] as List<dynamic>;
      for (var i = 0; i < list.length && i < maxSales; i++) {
        final m = list[i] as Map<String, dynamic>;
        final x = openSales[i];
        for (final l in (m['lines'] as List<dynamic>).cast<Map<String, dynamic>>()) {
          final p = await catalog.product(l['product'] as String);
          if (p == null) continue;
          x.lines.add(CartLine(product: p, unit: l['unit'] as String, qty: l['qty'] as int, unitPriceC: l['price'] as int, listPriceC: l['list'] as int?, packSize: l['pack'] as int?));
        }
        x.label = m['label'] as String? ?? '';
        x.customer = m['customer'] as String? ?? '';
        x.startedAt = DateTime.tryParse(m['started'] as String? ?? '');
        x.manualAt = DateTime.tryParse(m['manual'] as String? ?? '');
      }
      final at = j['at'] as int? ?? 0;
      saleIndex = at >= 0 && at < maxSales ? at : 0;
    } catch (e, st) {
      // Unreadable held sales must never stop the app from opening.
      ErrorLog.add(e, st);
    }
  }

  /// Gives every open line its product's current cost and stock. The price stays
  /// what the customer was told.
  Future<void> _refreshLines() async {
    final fresh = <String, Product?>{};
    for (final x in openSales) {
      for (final l in [...x.lines]) {
        final id = l.product.id;
        if (!fresh.containsKey(id)) fresh[id] = await catalog.product(id);
        final p = fresh[id];
        if (p != null) l.product = p;
      }
    }
  }

  // ---------------- Settings used in several places ----------------

  /// Whether expenses are taken off profit on screen. Off until someone turns it on.
  /// How big the words are, in percent. It starts a little bigger than normal.
  int get textSize => (int.tryParse(settings[K.textSize] ?? '') ?? 120).clamp(100, 150).toInt();

  Future<void> setTextSize(int percent) async {
    settings = {...settings, K.textSize: '$percent'};
    notifyListeners(); // the change shows at once
    await settingsRepo.set(K.textSize, '$percent');
  }

  bool get expensesOn => settings[K.expensesOn] == '1';

  Future<void> setExpensesOn(bool on) async {
    await settingsRepo.set(K.expensesOn, on ? '1' : '0');
    await changed();
  }

  /// Open sacks to check by eye each day, and the waste allowed per sack.
  int get checksPerDay => int.tryParse(settings[K.checksPerDay] ?? '') ?? 3;
  int get allowanceG => int.tryParse(settings[K.lossAllowanceG] ?? '') ?? 500;
}
