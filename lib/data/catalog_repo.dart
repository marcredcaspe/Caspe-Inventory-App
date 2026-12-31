import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'db.dart';
import 'models.dart';
import 'report_repo.dart' show lossWhere;

/// Brand filter value for products with no brand.
const noBrand = '__none__';

class ProductFilter {
  const ProductFilter({this.search = '', this.categoryId, this.brandId, this.animal, this.includeHidden = false, this.noCost = false, this.low = false, this.out = false});

  final String search;
  final String? categoryId;
  final String? brandId; // a brand id, noBrand, or null for all
  final String? animal;
  final bool includeHidden;
  final bool noCost; // only products whose cost is not known yet
  final bool low; // low on stock. With [out], products that are either one
  final bool out; // nothing left

  bool get isEmpty => search.isEmpty && categoryId == null && brandId == null && animal == null && !noCost && !low && !out;

  ProductFilter copyWith({String? search, String? categoryId, String? brandId, String? animal, bool? noCost, bool? low, bool? out, bool clearCategory = false, bool clearBrand = false, bool clearAnimal = false}) {
    return ProductFilter(
      search: search ?? this.search,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      brandId: clearBrand ? null : (brandId ?? this.brandId),
      animal: clearAnimal ? null : (animal ?? this.animal),
      includeHidden: includeHidden,
      noCost: noCost ?? this.noCost,
      low: low ?? this.low,
      out: out ?? this.out,
    );
  }
}

/// A price change waiting to be saved.
class PriceChange {
  PriceChange({required this.productId, required this.field, required this.oldC, required this.newC, this.packCostC});

  final String productId;
  final String field; // cost | price | kilo_price | box_price
  final int? oldC;
  final int newC;
  final int? packCostC; // the exact cost of the box or bottle, with a cost change
}

/// The values on the product form.
class ProductInput {
  ProductInput({
    this.id,
    required this.code,
    required this.name,
    required this.categoryId,
    this.brandId,
    this.animal,
    required this.unit,
    this.sackWeightG,
    required this.costC,
    required this.priceC,
    required this.soldByKilo,
    this.kiloPriceC,
    required this.reorderLevel,
    this.active = true,
    this.initialUnits = 0,
    this.initialGrams = 0,
    this.measure = 'piece',
    this.boxSize,
    this.packCostC,
    this.boxPriceC,
    this.noCost = false,
  });

  final String? id;
  final String code;
  final String name;
  final String categoryId;
  final String? brandId;
  final String? animal;
  final String unit;
  final int? sackWeightG;
  final int costC;
  final int priceC;
  final bool soldByKilo;
  final int? kiloPriceC;
  final int reorderLevel;
  final bool active;
  final int initialUnits;
  final int initialGrams;
  final String measure; // piece | ml
  final int? boxSize; // pieces in a box, or ml in a bottle
  final int? packCostC; // cost of one box or bottle
  final int? boxPriceC;

  /// The cost is not known yet. [costC] is then 0.
  final bool noCost;

  bool get isMl => unit == 'piece' && measure == 'ml';
  bool get hasPacks => unit == 'piece' && boxSize != null;
  int get bigSize => boxSize ?? 1;

  /// Cost of a number of sacks or pieces.
  int costOfUnits(int n) => hasPacks && packCostC != null ? (packCostC! * n / bigSize).round() : costC * n;

  /// The same product with another brand.
  ProductInput withBrand(String brand) => ProductInput(
        id: id,
        code: code,
        name: name,
        categoryId: categoryId,
        brandId: brand,
        animal: animal,
        unit: unit,
        sackWeightG: sackWeightG,
        costC: costC,
        priceC: priceC,
        soldByKilo: soldByKilo,
        kiloPriceC: kiloPriceC,
        reorderLevel: reorderLevel,
        active: active,
        initialUnits: initialUnits,
        initialGrams: initialGrams,
        measure: measure,
        boxSize: boxSize,
        packCostC: packCostC,
        boxPriceC: boxPriceC,
        noCost: noCost,
      );

  /// A problem with the box or bottle, or null.
  String? _packProblem() {
    if (unit != 'piece') return null;
    final (small, big) = isMl ? ('ml', 'bottle') : ('pieces', 'box');
    if (boxPriceC != null && boxSize == null) return 'Add how many $small are in a $big.';
    if (boxSize != null && boxSize! < 2) return 'A $big needs at least 2 $small.';
    if (boxPriceC != null && boxPriceC! < costOfUnits(boxSize!)) {
      return 'The $big price is below its cost (${peso(costOfUnits(boxSize!))}).';
    }
    return null;
  }

  /// Returns a problem in plain words, or null when the product can be saved.
  String? problem() {
    if (code.trim().isEmpty) return 'Add a product code.';
    if (name.trim().isEmpty) return 'Add a product name.';
    if (unit == 'sack' && (sackWeightG == null || sackWeightG! <= 0)) return 'Add the sack weight in kilos.';
    if (priceC < costC) return 'The selling price is below cost.';
    final pack = _packProblem();
    if (pack != null) return pack;
    if (unit == 'sack' && soldByKilo) {
      if (kiloPriceC == null || kiloPriceC! <= 0) return 'Add the price per kilo.';
      final costKg = (costC * 1000 / sackWeightG!).round();
      if (kiloPriceC! < costKg) return 'The price per kilo is below the cost per kilo (${peso(costKg)}).';
    }
    return null;
  }
}

class CatalogRepo {
  CatalogRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  // ---------------- Categories ----------------

  Future<List<Category>> categories({bool includeHidden = false}) async {
    final rows = await db.rawQuery('''
      SELECT c.*, (SELECT COUNT(*) FROM products p WHERE p.category_id = c.id AND p.active = 1) AS product_count
      FROM categories c
      ${includeHidden ? '' : 'WHERE c.active = 1'}
      ORDER BY c.sort_order, c.name COLLATE NOCASE
    ''');
    return rows.map(Category.fromRow).toList();
  }

  Future<void> saveCategory({String? id, required String name, required String soldBy}) async {
    final now = nowIso();
    if (id == null) {
      final maxOrder = Sqflite.firstIntValue(await db.rawQuery('SELECT COALESCE(MAX(sort_order), -1) FROM categories')) ?? -1;
      await db.insert('categories', {
        'id': newId(),
        'name': name.trim(),
        'sold_by': soldBy,
        'sort_order': maxOrder + 1,
        'active': 1,
        'created_at': now,
        'updated_at': now,
      });
    } else {
      await db.update('categories', {'name': name.trim(), 'sold_by': soldBy, 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    }
  }

  Future<void> setCategoryActive(String id, bool active) async {
    await db.update('categories', {'active': active ? 1 : 0, 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [id]);
  }

  /// Moves a category one place up (-1) or down (+1).
  Future<void> moveCategory(String id, int direction) async {
    final list = await categories(includeHidden: true);
    final i = list.indexWhere((c) => c.id == id);
    final j = i + direction;
    if (i < 0 || j < 0 || j >= list.length) return;
    final ids = list.map((c) => c.id).toList();
    final moved = ids.removeAt(i);
    ids.insert(j, moved);
    final batch = db.batch();
    for (var k = 0; k < ids.length; k++) {
      batch.update('categories', {'sort_order': k}, where: 'id = ?', whereArgs: [ids[k]]);
    }
    await batch.commit(noResult: true);
  }

  // ---------------- Brands ----------------

  Future<List<Brand>> brands({bool includeHidden = false}) async {
    final rows = await db.rawQuery('''
      SELECT b.*, (SELECT COUNT(*) FROM products p WHERE p.brand_id = b.id AND p.active = 1) AS product_count
      FROM brands b
      ${includeHidden ? '' : 'WHERE b.active = 1'}
      ORDER BY b.name COLLATE NOCASE
    ''');
    return rows.map(Brand.fromRow).toList();
  }

  Future<int> countNoBrand() async {
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products WHERE brand_id IS NULL AND active = 1')) ?? 0;
  }

  /// Whether a brand or category name is in use: null when it is free, true when
  /// it is in use, false when it belongs to a hidden one.
  Future<bool?> nameTaken(String table, String name, {String? exceptId}) async {
    for (final r in await db.query(table, columns: ['id', 'name', 'active'])) {
      if (r['id'] != exceptId && nameKey(r['name'] as String) == nameKey(name)) return (r['active'] as num).toInt() == 1;
    }
    return null;
  }

  /// The id of the brand with this name. Makes the brand if it is new, and shows it again if it was hidden.
  Future<String> brandByName(String name) async {
    for (final b in await brands(includeHidden: true)) {
      if (nameKey(b.name) != nameKey(name)) continue;
      if (!b.active) await setBrandActive(b.id, true);
      return b.id;
    }
    return saveBrand(name: name);
  }

  Future<String> saveBrand({String? id, required String name}) async {
    final now = nowIso();
    if (id == null) {
      final newBrandId = newId();
      await db.insert('brands', {'id': newBrandId, 'name': name.trim(), 'active': 1, 'created_at': now, 'updated_at': now});
      return newBrandId;
    }
    await db.update('brands', {'name': name.trim(), 'updated_at': now}, where: 'id = ?', whereArgs: [id]);
    return id;
  }

  Future<void> setBrandActive(String id, bool active) async {
    await db.update('brands', {'active': active ? 1 : 0, 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [id]);
  }

  // ---------------- Products ----------------

  static const productSelect = '''
    SELECT p.*, c.name AS category_name, b.name AS brand_name,
      COALESCE(s.units, 0) AS stock_units, COALESCE(s.grams, 0) AS stock_grams
    FROM products p
    JOIN categories c ON c.id = p.category_id
    LEFT JOIN brands b ON b.id = p.brand_id
    LEFT JOIN stock_totals s ON s.product_id = p.id
  ''';

  /// Nothing left to sell, not even open kilos. Matches [Product.isOut].
  static const outWhere = '(COALESCE(s.units, 0) <= 0 AND COALESCE(s.grams, 0) <= 0)';

  /// At or below the reorder level, or 2 sacks, boxes, bottles or pieces when none is
  /// set. Matches [Product.isLow].
  static const lowWhere =
      '(COALESCE(s.units, 0) <= CASE WHEN p.reorder_level > 0 THEN p.reorder_level ELSE 2 * COALESCE(p.box_size, 1) END AND NOT $outWhere)';

  /// How many products are low, and how many have no stock.
  Future<(int, int)> countLowOut() async {
    final r = (await db.rawQuery('''
      SELECT SUM($lowWhere) AS low, SUM($outWhere) AS out FROM products p LEFT JOIN stock_totals s ON s.product_id = p.id
      WHERE p.active = 1 AND p.deleted_at IS NULL
    ''')).first;
    return ((r['low'] as num?)?.toInt() ?? 0, (r['out'] as num?)?.toInt() ?? 0);
  }

  Future<List<Product>> products([ProductFilter f = const ProductFilter()]) async {
    final where = <String>['p.deleted_at IS NULL'];
    final args = <Object?>[];
    if (!f.includeHidden || f.low || f.out) where.add('p.active = 1');
    if (f.categoryId != null) {
      where.add('p.category_id = ?');
      args.add(f.categoryId);
    }
    if (f.brandId == noBrand) {
      where.add('p.brand_id IS NULL');
    } else if (f.brandId != null) {
      where.add('p.brand_id = ?');
      args.add(f.brandId);
    }
    if (f.animal != null) {
      where.add('p.animal = ?');
      args.add(f.animal);
    }
    if (f.noCost) where.add('p.no_cost = 1');
    if (f.low || f.out) where.add('(${[if (f.low) lowWhere, if (f.out) outWhere].join(' OR ')})');
    final q = f.search.trim();
    if (q.isNotEmpty) {
      where.add('(p.name LIKE ? OR p.code LIKE ? OR b.name LIKE ?)');
      args.addAll(['%$q%', '%$q%', '%$q%']);
    }
    final sql = '$productSelect WHERE ${where.join(' AND ')} ORDER BY c.sort_order, p.name COLLATE NOCASE';
    final rows = await db.rawQuery(sql, args);
    return rows.map(Product.fromRow).toList();
  }

  /// Products with no cost, and those in [alsoIds], even when hidden.
  Future<List<Product>> needCost(Iterable<String> alsoIds) async {
    final ids = alsoIds.toSet();
    final rows = await db.rawQuery('$productSelect WHERE p.no_cost = 1 AND p.deleted_at IS NULL ORDER BY p.name COLLATE NOCASE');
    final out = rows.map(Product.fromRow).toList();
    ids.removeAll(out.map((p) => p.id));
    for (final id in ids) {
      final p = await product(id);
      if (p != null) out.add(p);
    }
    return out;
  }

  Future<int> countNoCost() async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products WHERE no_cost = 1 AND deleted_at IS NULL')) ?? 0;

  /// Products that are low on stock, fewest first, and how many there are. Products
  /// with nothing left are counted on their own by [countLowOut].
  Future<(List<Product>, int)> lowStock({int limit = 6}) async {
    const where = 'WHERE p.active = 1 AND p.deleted_at IS NULL AND $lowWhere';
    final rows = await db.rawQuery('$productSelect $where ORDER BY stock_units, p.name COLLATE NOCASE LIMIT ?', [limit]);
    final n = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM products p LEFT JOIN stock_totals s ON s.product_id = p.id $where')) ??
        0;
    return (rows.map(Product.fromRow).toList(), n);
  }

  Future<Product?> product(String id, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? db).rawQuery('$productSelect WHERE p.id = ?', [id]);
    return rows.isEmpty ? null : Product.fromRow(rows.first);
  }

  Future<Product?> productByCode(String code, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? db).rawQuery('$productSelect WHERE p.code = ? COLLATE NOCASE AND p.deleted_at IS NULL', [code.trim()]);
    return rows.isEmpty ? null : Product.fromRow(rows.first);
  }

  /// Another product with the same name, hidden ones included, or null.
  Future<Product?> sameName(String name, {String? exceptId}) async {
    for (final p in await products(const ProductFilter(includeHidden: true))) {
      if (p.id != exceptId && nameKey(p.name) == nameKey(name)) return p;
    }
    return null;
  }

  /// True once a product has a sale or a loss. Its unit cannot change after that.
  Future<bool> hasRecords(String id, {DatabaseExecutor? ex}) async =>
      (await (ex ?? db).rawQuery("SELECT 1 FROM stock_movements WHERE product_id = ? AND type IN ('sale','loss','count') LIMIT 1", [id])).isNotEmpty;

  /// Swaps a product that was set up wrongly for a corrected one. The old one is
  /// hidden with no stock and "-OLD" on its code; its past sales stay as they are.
  Future<String> replaceProduct(String oldId, ProductInput input, {required String userId}) {
    return db.transaction((t) async {
      final now = nowIso();
      final old = (await t.query('products', where: 'id = ?', whereArgs: [oldId])).first;
      var code = '${old['code']}-OLD';
      for (var n = 2; (await t.rawQuery('SELECT 1 FROM products WHERE code = ? COLLATE NOCASE', [code])).isNotEmpty; n++) {
        code = '${old['code']}-OLD$n';
      }
      final stock = await t.query('stock_totals', where: 'product_id = ?', whereArgs: [oldId]);
      final units = stock.isEmpty ? 0 : (stock.first['units'] as num).toInt(), grams = stock.isEmpty ? 0 : (stock.first['grams'] as num).toInt();
      if (units != 0 || grams != 0) {
        await t.insert('stock_movements', {
          'id': newId(),
          'product_id': oldId,
          'type': 'adjust',
          'units': -units,
          'grams': -grams,
          'reason': 'Replaced by a corrected product',
          'user_id': userId,
          'created_at': now,
        });
      }
      await t.update('products', {'code': code, 'active': 0, 'updated_at': now}, where: 'id = ?', whereArgs: [oldId]);
      return saveProduct(input, userId: userId, ex: t);
    });
  }

  Future<String> nextCode() async {
    final n = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products WHERE deleted_at IS NULL')) ?? 0;
    var i = n + 1;
    while (true) {
      final code = 'P${i.toString().padLeft(4, '0')}';
      final hit = await db.rawQuery('SELECT 1 FROM products WHERE code = ? COLLATE NOCASE', [code]);
      if (hit.isEmpty) return code;
      i++;
    }
  }

  /// Adds or updates a product. Price changes on an existing product are kept in price history.
  Future<String> saveProduct(ProductInput input, {required String userId, String source = 'manual', String? fileName, DatabaseExecutor? ex}) async {
    Future<String> run(DatabaseExecutor t) async {
      final now = nowIso();
      final values = <String, Object?>{
        'code': input.code.trim(),
        'name': input.name.trim(),
        'category_id': input.categoryId,
        'brand_id': input.brandId,
        'animal': input.animal,
        'unit': input.unit,
        'sack_weight_g': input.unit == 'sack' ? input.sackWeightG : null,
        'cost_c': input.costC,
        'price_c': input.priceC,
        'sold_by_kilo': input.unit == 'sack' && input.soldByKilo ? 1 : 0,
        'kilo_price_c': input.unit == 'sack' && input.soldByKilo ? input.kiloPriceC : null,
        'reorder_level': input.reorderLevel,
        'active': input.active ? 1 : 0,
        'measure': input.isMl ? 'ml' : 'piece',
        'box_size': input.hasPacks ? input.boxSize : null,
        'pack_cost_c': input.hasPacks && !input.noCost ? (input.packCostC ?? input.costC * input.bigSize) : null,
        'no_cost': input.noCost ? 1 : 0,
        'box_price_c': input.hasPacks ? input.boxPriceC : null,
        'updated_at': now,
      };
      if (input.id == null) {
        final id = newId();
        values['id'] = id;
        values['created_at'] = now;
        await t.insert('products', values);
        await _startingStock(t, id, input, userId: userId, now: now);
        return id;
      }
      final old = await t.query('products', where: 'id = ?', whereArgs: [input.id]);
      final newUnit = old.isNotEmpty && old.first['unit'] != input.unit;
      if (newUnit) {
        // Set up as the wrong kind, and nothing sold or lost yet: start its stock over.
        if (await hasRecords(input.id!, ex: t)) {
          throw StateError('It already has sales or losses, so its unit cannot change. Use Replace this product.');
        }
        await t.execute('DELETE FROM difference_steps WHERE difference_id IN (SELECT id FROM differences WHERE product_id = ?)', [input.id]);
        for (final table in const ['differences', 'sack_checks', 'open_sacks', 'stock_movements']) {
          await t.delete(table, where: 'product_id = ?', whereArgs: [input.id]);
        }
      }
      if (old.isNotEmpty) {
        final o = old.first;
        final changes = <PriceChange>[];
        final oldCost = o['no_cost'] == 1 ? null : (o['cost_c'] as num).toInt();
        if (!input.noCost && oldCost != input.costC) {
          changes.add(PriceChange(productId: input.id!, field: 'cost', oldC: oldCost, newC: input.costC));
        }
        if ((o['price_c'] as num).toInt() != input.priceC) {
          changes.add(PriceChange(productId: input.id!, field: 'price', oldC: (o['price_c'] as num).toInt(), newC: input.priceC));
        }
        final oldKilo = (o['kilo_price_c'] as num?)?.toInt();
        final newKilo = values['kilo_price_c'] as int?;
        if (newKilo != null && oldKilo != newKilo) {
          changes.add(PriceChange(productId: input.id!, field: 'kilo_price', oldC: oldKilo, newC: newKilo));
        }
        final oldBox = (o['box_price_c'] as num?)?.toInt();
        final newBox = values['box_price_c'] as int?;
        if (newBox != null && oldBox != newBox) {
          changes.add(PriceChange(productId: input.id!, field: 'box_price', oldC: oldBox, newC: newBox));
        }
        for (final c in changes) {
          await _history(t, c, source: source, fileName: fileName, userId: userId, now: now);
        }
      }
      await t.update('products', values, where: 'id = ?', whereArgs: [input.id]);
      if (newUnit) await _startingStock(t, input.id!, input, userId: userId, now: now);
      return input.id!;
    }

    if (ex != null) return run(ex);
    return db.transaction((t) => run(t));
  }

  Future<void> _startingStock(DatabaseExecutor t, String id, ProductInput input, {required String userId, required String now}) async {
    if (input.initialUnits == 0 && input.initialGrams == 0) return;
    final value = input.costOfUnits(input.initialUnits) +
        (input.unit == 'sack' && (input.sackWeightG ?? 0) > 0 ? (input.costC * input.initialGrams / input.sackWeightG!).round() : 0);
    await t.insert('stock_movements', {
      'id': newId(),
      'product_id': id,
      'type': 'initial',
      'units': input.initialUnits,
      'grams': input.initialGrams,
      'value_c': value,
      'reason': 'Starting stock',
      'user_id': userId,
      'created_at': now,
    });
  }

  Future<void> setProductActive(String id, bool active) async {
    await db.update('products', {'active': active ? 1 : 0, 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [id]);
  }

  /// Removes the hidden rows of deleted products that no sale, loss or import needs any more.
  static Future<void> purgeDeleted(DatabaseExecutor t) => t.execute('''
        DELETE FROM products WHERE deleted_at IS NOT NULL AND id NOT IN (
          SELECT product_id FROM sale_items UNION SELECT product_id FROM stock_movements
          UNION SELECT product_id FROM past_profit WHERE product_id IS NOT NULL)
      ''');

  /// Deletes every product, with its stock, prices, stock history and sack checks.
  /// Sales, profit and recorded losses stay, so a product that has any keeps a
  /// hidden row with its name. Its code gets a 9-character ending, so the same
  /// code can be used again. Returns how many products were deleted.
  Future<int> deleteInventory() {
    return db.transaction((t) async {
      final now = nowIso();
      for (final table in const ['difference_steps', 'differences', 'sack_checks', 'open_sacks', 'price_history']) {
        await t.delete(table);
      }
      // The condition is empty for a movement with no reason, which must go too.
      await bulkMoves(t, () => t.execute('DELETE FROM stock_movements WHERE COALESCE(${lossWhere.replaceAll('m.', '')}, 0) = 0'));
      final n = await t.rawUpdate(
          "UPDATE products SET active = 0, deleted_at = ?, updated_at = ?, code = code || '~' || substr(id, -8) WHERE deleted_at IS NULL", [now, now]);
      await purgeDeleted(t);
      return n;
    });
  }

  /// Saves several price changes at once, each kept in price history.
  /// Saves new prices, and the pieces in a box for products that had none ([boxSizes]).
  Future<void> updatePrices(List<PriceChange> changes, {List<(String, int)> boxSizes = const [], required String userId, String source = 'manual', String? fileName}) async {
    if (changes.isEmpty && boxSizes.isEmpty) return;
    await db.transaction((t) async {
      final now = nowIso();
      for (final c in changes) {
        await t.update('products', {'${c.field}_c': c.newC, if (c.field == 'cost') 'no_cost': 0, if (c.packCostC != null) 'pack_cost_c': c.packCostC, 'updated_at': now}, where: 'id = ?', whereArgs: [c.productId]);
        await _history(t, c, source: source, fileName: fileName, userId: userId, now: now);
      }
      for (final (id, size) in boxSizes) {
        await t.rawUpdate('UPDATE products SET box_size = ?, pack_cost_c = CASE WHEN no_cost = 1 THEN NULL ELSE cost_c * ? END, updated_at = ? WHERE id = ?',
            [size, size, now, id]);
      }
    });
  }

  Future<void> _history(DatabaseExecutor t, PriceChange c, {required String source, String? fileName, required String userId, required String now}) {
    return t.insert('price_history', {
      'id': newId(),
      'product_id': c.productId,
      'field': c.field,
      'old_c': c.oldC,
      'new_c': c.newC,
      'source': source,
      'file_name': fileName,
      'user_id': userId,
      'created_at': now,
    });
  }

  Future<List<Map<String, Object?>>> priceHistory(String productId) {
    return db.rawQuery('''
      SELECT h.*, u.name AS user_name FROM price_history h
      LEFT JOIN users u ON u.id = h.user_id
      WHERE h.product_id = ? ORDER BY h.created_at DESC LIMIT 50
    ''', [productId]);
  }
}
