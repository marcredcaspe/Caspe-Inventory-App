import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/format.dart';

/// Schema version 1. Money in centavos (INTEGER), weight in grams (INTEGER),
/// times as local ISO text. Matches "Backend schema" in the planning pack.
const List<String> schemaV1 = [
  '''CREATE TABLE settings (
    key TEXT PRIMARY KEY,
    value TEXT
  )''',
  '''CREATE TABLE users (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    role TEXT NOT NULL CHECK (role IN ('owner','cashier')),
    pin_hash TEXT NOT NULL,
    pin_salt TEXT NOT NULL,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''',
  '''CREATE TABLE categories (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    sold_by TEXT NOT NULL DEFAULT 'piece' CHECK (sold_by IN ('sack','kilo','piece')),
    sort_order INTEGER NOT NULL DEFAULT 0,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''',
  '''CREATE TABLE brands (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''',
  '''CREATE TABLE products (
    id TEXT PRIMARY KEY,
    code TEXT NOT NULL UNIQUE COLLATE NOCASE,
    name TEXT NOT NULL,
    category_id TEXT NOT NULL REFERENCES categories(id),
    brand_id TEXT REFERENCES brands(id),
    animal TEXT,
    unit TEXT NOT NULL CHECK (unit IN ('sack','piece')),
    sack_weight_g INTEGER,
    cost_c INTEGER NOT NULL,
    price_c INTEGER NOT NULL,
    sold_by_kilo INTEGER NOT NULL DEFAULT 0,
    kilo_price_c INTEGER,
    reorder_level INTEGER NOT NULL DEFAULT 0,
    active INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''',
  'CREATE INDEX idx_products_category ON products(category_id)',
  'CREATE INDEX idx_products_brand ON products(brand_id)',
  '''CREATE TABLE stock_movements (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    type TEXT NOT NULL CHECK (type IN ('initial','restock','sale','open_sack','loss','count','correction','void','adjust')),
    units INTEGER NOT NULL DEFAULT 0,
    grams INTEGER NOT NULL DEFAULT 0,
    value_c INTEGER NOT NULL DEFAULT 0,
    reason TEXT,
    note TEXT,
    ref_id TEXT,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
  'CREATE INDEX idx_moves_product ON stock_movements(product_id)',
  'CREATE INDEX idx_moves_type_time ON stock_movements(type, created_at)',
  '''CREATE TABLE sales (
    id TEXT PRIMARY KEY,
    receipt_no TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL DEFAULT 'completed' CHECK (status IN ('completed','voided')),
    source TEXT NOT NULL DEFAULT 'app' CHECK (source IN ('app','manual')),
    total_c INTEGER NOT NULL,
    cost_c INTEGER NOT NULL,
    profit_c INTEGER NOT NULL,
    payment_method TEXT NOT NULL CHECK (payment_method IN ('cash','gcash','card')),
    payment_ref TEXT,
    tendered_c INTEGER,
    change_c INTEGER,
    user_id TEXT NOT NULL,
    note TEXT,
    edited INTEGER NOT NULL DEFAULT 0,
    void_reason TEXT,
    voided_at TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  )''',
  'CREATE INDEX idx_sales_created ON sales(created_at)',
  '''CREATE TABLE sale_items (
    id TEXT PRIMARY KEY,
    sale_id TEXT NOT NULL REFERENCES sales(id),
    product_id TEXT NOT NULL,
    product_name TEXT NOT NULL,
    category_id TEXT,
    brand_id TEXT,
    animal TEXT,
    unit TEXT NOT NULL CHECK (unit IN ('sack','kilo','piece')),
    qty INTEGER NOT NULL,
    unit_price_c INTEGER NOT NULL,
    unit_cost_c INTEGER NOT NULL,
    total_c INTEGER NOT NULL,
    cost_c INTEGER NOT NULL,
    profit_c INTEGER NOT NULL,
    bucket TEXT NOT NULL CHECK (bucket IN ('sack','retail'))
  )''',
  'CREATE INDEX idx_items_sale ON sale_items(sale_id)',
  '''CREATE TABLE sale_corrections (
    id TEXT PRIMARY KEY,
    sale_id TEXT NOT NULL REFERENCES sales(id),
    kind TEXT NOT NULL CHECK (kind IN ('fix','void')),
    reason TEXT NOT NULL,
    note TEXT,
    before_json TEXT NOT NULL,
    user_id TEXT NOT NULL,
    created_at TEXT NOT NULL
  )''',
  '''CREATE TABLE stock_counts (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    allowance_g INTEGER NOT NULL,
    created_at TEXT NOT NULL
  )''',
  '''CREATE TABLE stock_count_lines (
    id TEXT PRIMARY KEY,
    count_id TEXT NOT NULL REFERENCES stock_counts(id),
    product_id TEXT NOT NULL,
    expected_g INTEGER NOT NULL,
    counted_g INTEGER NOT NULL,
    diff_g INTEGER NOT NULL,
    reason TEXT
  )''',
  '''CREATE TABLE price_history (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    field TEXT NOT NULL CHECK (field IN ('cost','price','kilo_price')),
    old_c INTEGER,
    new_c INTEGER,
    source TEXT NOT NULL CHECK (source IN ('manual','excel','restock')),
    file_name TEXT,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
];

/// Schema version 2. Everything here can be rebuilt from the version 1 tables,
/// except imported past profit and weight differences, which are new records.
///
/// - stock_totals: stock per product, kept by triggers, so screens never add up
///   years of movements.
/// - daily_profit: one row per day, product and unit. Rebuilt for the one
///   day a sale belongs to, so a report over five years stays quick.
/// - past_profit: profit from before the app, imported from Excel.
/// - open_sacks, sack_checks, differences: the trail behind every open sack.
const List<String> schemaV2 = [
  '''CREATE TABLE stock_totals (
    product_id TEXT PRIMARY KEY,
    units INTEGER NOT NULL DEFAULT 0,
    grams INTEGER NOT NULL DEFAULT 0
  )''',
  '''INSERT INTO stock_totals (product_id, units, grams)
    SELECT product_id, SUM(units), SUM(grams) FROM stock_movements GROUP BY product_id''',
  '''CREATE TRIGGER trg_moves_insert AFTER INSERT ON stock_movements BEGIN
    INSERT OR IGNORE INTO stock_totals (product_id, units, grams) VALUES (NEW.product_id, 0, 0);
    UPDATE stock_totals SET units = units + NEW.units, grams = grams + NEW.grams WHERE product_id = NEW.product_id;
  END''',
  '''CREATE TRIGGER trg_moves_delete AFTER DELETE ON stock_movements BEGIN
    UPDATE stock_totals SET units = units - OLD.units, grams = grams - OLD.grams WHERE product_id = OLD.product_id;
  END''',
  'DROP INDEX IF EXISTS idx_moves_product',
  'CREATE INDEX idx_moves_product_time ON stock_movements(product_id, created_at)',
  '''CREATE TABLE daily_profit (
    day TEXT NOT NULL,
    product_id TEXT NOT NULL,
    category_id TEXT,
    brand_id TEXT,
    animal TEXT,
    unit TEXT NOT NULL,
    bucket TEXT NOT NULL,
    qty INTEGER NOT NULL,
    sales_c INTEGER NOT NULL,
    cost_c INTEGER NOT NULL,
    profit_c INTEGER NOT NULL,
    lines INTEGER NOT NULL
  )''',
  'CREATE INDEX idx_daily_day ON daily_profit(day)',
  '''INSERT INTO daily_profit
    SELECT substr(s.created_at, 1, 10), si.product_id, si.category_id, si.brand_id, si.animal,
      si.unit, si.bucket, SUM(si.qty), SUM(si.total_c), SUM(si.cost_c), SUM(si.profit_c), COUNT(*)
    FROM sales s JOIN sale_items si ON si.sale_id = s.id
    WHERE s.status = 'completed'
    GROUP BY substr(s.created_at, 1, 10), si.product_id, si.category_id, si.brand_id, si.animal, si.unit, si.bucket''',
  '''CREATE TABLE import_batches (
    id TEXT PRIMARY KEY,
    kind TEXT NOT NULL,
    file_name TEXT NOT NULL,
    row_count INTEGER NOT NULL,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
  '''CREATE TABLE past_profit (
    id TEXT PRIMARY KEY,
    batch_id TEXT NOT NULL REFERENCES import_batches(id),
    day TEXT NOT NULL,
    product_id TEXT,
    product_name TEXT,
    category_id TEXT,
    brand_id TEXT,
    animal TEXT,
    unit TEXT NOT NULL DEFAULT '',
    bucket TEXT NOT NULL DEFAULT '' CHECK (bucket IN ('sack','retail','')),
    qty INTEGER NOT NULL DEFAULT 0,
    sales_c INTEGER NOT NULL DEFAULT 0,
    cost_c INTEGER NOT NULL DEFAULT 0,
    profit_c INTEGER NOT NULL DEFAULT 0,
    loss_c INTEGER NOT NULL DEFAULT 0
  )''',
  'CREATE INDEX idx_past_day ON past_profit(day)',
  'CREATE INDEX idx_past_batch ON past_profit(batch_id)',
  '''CREATE VIEW profit_lines AS
    SELECT day, product_id, '' AS product_name, category_id, brand_id, animal, unit, bucket,
      qty, sales_c, cost_c, profit_c, lines FROM daily_profit
    UNION ALL
    SELECT day, COALESCE(product_id, ''), COALESCE(product_name, ''), category_id, brand_id, animal, unit, bucket,
      qty, sales_c, cost_c, profit_c, 1 FROM past_profit''',
  '''CREATE TABLE open_sacks (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    sack_g INTEGER NOT NULL,
    leftover_g INTEGER NOT NULL DEFAULT 0,
    leftover_mode TEXT NOT NULL DEFAULT 'keep' CHECK (leftover_mode IN ('add','empty','keep')),
    user_id TEXT,
    opened_at TEXT NOT NULL,
    closed_at TEXT
  )''',
  'CREATE INDEX idx_open_sacks_product ON open_sacks(product_id, opened_at)',
  '''INSERT INTO open_sacks (id, product_id, sack_g, user_id, opened_at)
    SELECT id, product_id, grams, user_id, created_at FROM stock_movements WHERE type = 'open_sack' ''',
  '''CREATE TABLE sack_checks (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    method TEXT NOT NULL CHECK (method IN ('look','weigh','open')),
    expected_g INTEGER NOT NULL,
    found_g INTEGER NOT NULL,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
  'CREATE INDEX idx_checks_product ON sack_checks(product_id, created_at)',
  'CREATE INDEX idx_checks_time ON sack_checks(created_at)',
  '''CREATE TABLE differences (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    source TEXT NOT NULL CHECK (source IN ('weigh','open')),
    expected_g INTEGER NOT NULL,
    found_g INTEGER NOT NULL,
    diff_g INTEGER NOT NULL,
    left_g INTEGER NOT NULL,
    since TEXT,
    status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','solved')),
    user_id TEXT,
    created_at TEXT NOT NULL,
    solved_at TEXT
  )''',
  'CREATE INDEX idx_diff_status ON differences(status, created_at)',
  'CREATE INDEX idx_diff_product ON differences(product_id, created_at)',
  '''CREATE TABLE difference_steps (
    id TEXT PRIMARY KEY,
    difference_id TEXT NOT NULL REFERENCES differences(id),
    kind TEXT NOT NULL,
    grams INTEGER NOT NULL,
    reason TEXT,
    sale_id TEXT,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
  'CREATE INDEX idx_steps_diff ON difference_steps(difference_id)',
];

/// Schema version 3. A deleted product with sales or losses keeps its row, so
/// reports still know its name. [deleted_at] hides it everywhere else.
const List<String> schemaV3 = [
  'ALTER TABLE products ADD COLUMN deleted_at TEXT',
];

/// Schema version 4. Medicines come in boxes and strips. Stock stays in single
/// pieces; these say how many pieces a pack holds and what it sells for.
/// [pack_cost_c] is the cost of the biggest pack, so the cost stays exact when a
/// box does not divide evenly. A sale line keeps its quantity in pieces too, and
/// remembers the pack it was sold as.
const List<String> schemaV4 = [
  'ALTER TABLE products ADD COLUMN strip_size INTEGER',
  'ALTER TABLE products ADD COLUMN box_size INTEGER',
  'ALTER TABLE products ADD COLUMN pack_cost_c INTEGER',
  'ALTER TABLE products ADD COLUMN strip_price_c INTEGER',
  'ALTER TABLE products ADD COLUMN box_price_c INTEGER',
  'ALTER TABLE sale_items ADD COLUMN pack TEXT',
  'ALTER TABLE sale_items ADD COLUMN pack_size INTEGER',
  '''CREATE TABLE price_history_new (
    id TEXT PRIMARY KEY,
    product_id TEXT NOT NULL REFERENCES products(id),
    field TEXT NOT NULL CHECK (field IN ('cost','price','kilo_price','strip_price','box_price')),
    old_c INTEGER,
    new_c INTEGER,
    source TEXT NOT NULL CHECK (source IN ('manual','excel','restock')),
    file_name TEXT,
    user_id TEXT,
    created_at TEXT NOT NULL
  )''',
  '''INSERT INTO price_history_new (id, product_id, field, old_c, new_c, source, file_name, user_id, created_at)
    SELECT id, product_id, field, old_c, new_c, source, file_name, user_id, created_at FROM price_history''',
  'DROP TABLE price_history',
  'ALTER TABLE price_history_new RENAME TO price_history',
];

/// Schema version 5. Finds a GCash reference quickly, so the same payment is
/// never accepted twice.
const List<String> schemaV5 = [
  'CREATE INDEX IF NOT EXISTS idx_sales_ref ON sales(payment_ref) WHERE payment_ref IS NOT NULL',
];

/// Schema version 6. A product can be sold before anyone knows what it cost.
/// Its sale lines are marked [no_cost], with cost and profit at 0, so every total
/// of profit leaves them out by itself. [no_cost_c] is how much was sold that way.
const List<String> schemaV6 = [
  'ALTER TABLE products ADD COLUMN no_cost INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE sale_items ADD COLUMN no_cost INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE sales ADD COLUMN no_cost_c INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE daily_profit ADD COLUMN no_cost_c INTEGER NOT NULL DEFAULT 0',
  'UPDATE products SET no_cost = 1, pack_cost_c = NULL WHERE cost_c = 0',
  'CREATE INDEX idx_items_no_cost ON sale_items(product_id) WHERE no_cost = 1',
  'DROP VIEW profit_lines',
  '''CREATE VIEW profit_lines AS
    SELECT day, product_id, '' AS product_name, category_id, brand_id, animal, unit, bucket,
      qty, sales_c, cost_c, profit_c, lines, no_cost_c FROM daily_profit
    UNION ALL
    SELECT day, COALESCE(product_id, ''), COALESCE(product_name, ''), category_id, brand_id, animal, unit, bucket,
      qty, sales_c, cost_c, profit_c, 1, 0 FROM past_profit''',
];

/// Schema version 7.
/// - Strips are gone: a product comes in single pieces, and in boxes if it has them.
///   Stock was always in single pieces, so nothing is recounted. Old sale lines keep
///   the word "strip".
/// - [measure] is 'ml' for medicine sold by the ml. One unit of stock is then 1 ml,
///   and a box is a bottle.
/// - A discounted line keeps the normal price in [list_price_c].
/// - [day_no] is the short number of a sale on its day: #1, #2, #3.
/// - Expenses are kept apart from profit.
const List<String> schemaV7 = [
  "ALTER TABLE products ADD COLUMN measure TEXT NOT NULL DEFAULT 'piece'",
  'UPDATE products SET pack_cost_c = NULL WHERE box_size IS NULL',
  'UPDATE products SET strip_size = NULL, strip_price_c = NULL',
  'ALTER TABLE sale_items ADD COLUMN list_price_c INTEGER',
  'ALTER TABLE sale_items ADD COLUMN discount_c INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE sales ADD COLUMN discount_c INTEGER NOT NULL DEFAULT 0',
  'ALTER TABLE sales ADD COLUMN customer TEXT',
  'ALTER TABLE sales ADD COLUMN day_no INTEGER',
  '''UPDATE sales SET day_no = (SELECT COUNT(*) FROM sales x
    WHERE x.created_at >= substr(sales.created_at, 1, 10) AND x.created_at <= sales.created_at
      AND (x.created_at < sales.created_at OR x.rowid <= sales.rowid))''',
  '''CREATE TABLE expenses (
    id TEXT PRIMARY KEY,
    day TEXT NOT NULL,
    category TEXT NOT NULL,
    amount_c INTEGER NOT NULL,
    note TEXT,
    user_id TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    deleted_at TEXT
  )''',
  'CREATE INDEX idx_expenses_day ON expenses(day)',
];

/// Runs a big delete of stock movements without updating the totals row by row,
/// then works the totals out once. Everything happens in the caller's transaction.
Future<void> bulkMoves(DatabaseExecutor t, Future<void> Function() work) async {
  final trigger = (await t.rawQuery("SELECT sql FROM sqlite_master WHERE type = 'trigger' AND name = 'trg_moves_delete'")).first['sql'] as String;
  await t.execute('DROP TRIGGER trg_moves_delete');
  await work();
  await t.execute('DELETE FROM stock_totals');
  await t.execute('INSERT INTO stock_totals (product_id, units, grams) SELECT product_id, SUM(units), SUM(grams) FROM stock_movements GROUP BY product_id');
  await t.execute(trigger);
}

/// Rebuilds [daily_profit] for one day. Run inside the same transaction as the sale.
Future<void> rebuildDay(DatabaseExecutor t, String day) async {
  final next = dayKey(DateTime.parse(day).add(const Duration(hours: 36)));
  await t.delete('daily_profit', where: 'day = ?', whereArgs: [day]);
  await t.execute('''INSERT INTO daily_profit
    SELECT ?, si.product_id, si.category_id, si.brand_id, si.animal,
      si.unit, si.bucket, SUM(si.qty), SUM(si.total_c), SUM(si.cost_c), SUM(si.profit_c), COUNT(*),
      SUM(CASE WHEN si.no_cost = 1 THEN si.total_c ELSE 0 END)
    FROM sales s JOIN sale_items si ON si.sale_id = s.id
    WHERE s.created_at >= ? AND s.created_at < ? AND s.status = 'completed'
    GROUP BY si.product_id, si.category_id, si.brand_id, si.animal, si.unit, si.bucket''', [day, day, next]);
}

const List<List<String>> defaultCategories = [
  ['Sack feeds', 'sack'],
  ['Medicine and vitamins', 'piece'],
  ['Pet food and supplies', 'piece'],
  ['Farm supplies', 'piece'],
  ['Others', 'piece'],
];

class AppDb {
  AppDb._(this.db, this.path);

  Database db;
  final String path;

  static const fileName = 'caspe_inventory.db';

  static const version = 7;

  static Future<AppDb> open() async {
    // Android keeps it in the app's database folder. On the Windows test build it goes in
    // the app's own data folder (AppData\Roaming\com.caspe\caspe_inventory).
    final dir = Platform.isAndroid || Platform.isIOS ? await getDatabasesPath() : (await getApplicationSupportDirectory()).path;
    final path = p.join(dir, fileName);
    await _copyBeforeUpgrade(path);
    final db = await _openAt(path);
    return AppDb._(db, path);
  }

  /// Opens a database file at any path. Used by the tests.
  static Future<AppDb> openFile(String path) async {
    await _copyBeforeUpgrade(path);
    return AppDb._(await _openAt(path), path);
  }

  /// Keeps a copy of the old file before the tables change, so an update can be undone.
  static Future<void> _copyBeforeUpgrade(String path) async {
    final file = File(path);
    if (!file.existsSync()) return;
    final old = await openDatabase(path, singleInstance: false);
    final v = await old.getVersion();
    await old.close();
    if (v > 0 && v < version) await file.copy('$path.before-v$version');
  }

  static Future<Database> _openAt(String path) {
    return openDatabase(
      path,
      version: version,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, v) async {
        final batch = db.batch();
        for (final sql in [...schemaV1, ...schemaV2, ...schemaV3, ...schemaV4, ...schemaV5, ...schemaV6, ...schemaV7]) {
          batch.execute(sql);
        }
        await batch.commit(noResult: true);
      },
      onUpgrade: (db, from, to) async {
        if (from < 2) {
          await _mergeKiloCategories(db);
          final batch = db.batch();
          for (final sql in schemaV2) {
            batch.execute(sql);
          }
          await batch.commit(noResult: true);
        }
        if (from < 3) {
          for (final sql in schemaV3) {
            await db.execute(sql);
          }
        }
        if (from < 4) {
          for (final sql in schemaV4) {
            await db.execute(sql);
          }
        }
        if (from < 5) {
          for (final sql in schemaV5) {
            await db.execute(sql);
          }
        }
        if (from < 6) {
          for (final sql in schemaV6) {
            await db.execute(sql);
          }
        }
        if (from < 7) {
          for (final sql in schemaV7) {
            await db.execute(sql);
          }
        }
      },
    );
  }

  /// Feeds have one category now: every sack product already carries both a sack
  /// price and a kilo price. Products and past sales move to the sack category.
  static Future<void> _mergeKiloCategories(DatabaseExecutor t) async {
    final target = await t.rawQuery("SELECT id FROM categories WHERE sold_by = 'sack' ORDER BY active DESC, sort_order LIMIT 1");
    if (target.isEmpty) {
      await t.execute("UPDATE categories SET sold_by = 'sack' WHERE sold_by = 'kilo'");
      return;
    }
    final to = target.first['id'];
    for (final c in await t.rawQuery("SELECT id FROM categories WHERE sold_by = 'kilo'")) {
      await t.rawUpdate('UPDATE products SET category_id = ? WHERE category_id = ?', [to, c['id']]);
      await t.rawUpdate('UPDATE sale_items SET category_id = ? WHERE category_id = ?', [to, c['id']]);
      await t.rawDelete('DELETE FROM categories WHERE id = ?', [c['id']]);
    }
  }

  /// Adds the default categories once, on first launch.
  Future<void> seedCategories() async {
    final existing = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM categories')) ?? 0;
    if (existing > 0) return;
    final now = nowIso();
    final batch = db.batch();
    for (var i = 0; i < defaultCategories.length; i++) {
      batch.insert('categories', {
        'id': newId(),
        'name': defaultCategories[i][0],
        'sold_by': defaultCategories[i][1],
        'sort_order': i,
        'active': 1,
        'created_at': now,
        'updated_at': now,
      });
    }
    await batch.commit(noResult: true);
  }

  /// Copies the whole database to [dest] without loading it into memory.
  /// The transaction keeps every other write out until the copy is done.
  Future<void> copyTo(String dest) async {
    await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    await db.transaction((_) => File(path).copy(dest));
  }

  /// Everything recorded in the app, in an order that deletes the details first.
  /// The store's settings, its categories and its built-in user are not in here.
  static const dataTables = [
    'difference_steps', 'differences', 'sack_checks', 'open_sacks', 'price_history', 'stock_count_lines', 'stock_counts', //
    'sale_corrections', 'sale_items', 'sales', 'daily_profit', 'past_profit', 'import_batches', 'expenses', 'stock_movements', 'products', 'brands',
  ];

  /// How many records [clearAll] would delete.
  Future<int> countData() async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT ${[for (final t in dataTables) '(SELECT COUNT(*) FROM $t)'].join(' + ')}')) ?? 0;

  /// Deletes everything that was recorded, all of it or nothing. [restartReceipts]
  /// starts the receipt numbers at 1 again.
  Future<void> clearAll({required bool restartReceipts}) {
    return db.transaction((t) async {
      await bulkMoves(t, () async {
        for (final table in dataTables) {
          await t.delete(table);
        }
      });
      if (restartReceipts) await t.delete('settings', where: "key IN ('next_receipt_no', 'next_manual_no')");
    });
  }

  /// Gives the space of deleted records back to the device. The file does not
  /// shrink without this.
  Future<void> compact() => db.execute('VACUUM');

  /// The database file size in bytes.
  int get sizeBytes => File(path).existsSync() ? File(path).lengthSync() : 0;

  /// Replaces the database with a backup file and opens it again. The file is
  /// checked first; if it is damaged, the current data is put back.
  Future<void> restoreFrom(String backupPath) async {
    // A SQLite file always starts with this header.
    const header = 'SQLite format 3';
    final start = await File(backupPath).openRead(0, header.length).expand((b) => b).toList();
    if (String.fromCharCodes(start) != header) {
      throw const FormatException('That file is not a Caspe Inventory backup.');
    }
    await db.close();
    final keep = '$path.keep';
    await File(path).copy(keep);
    try {
      _dropJournals();
      await File(backupPath).copy(path);
      db = await _openAt(path);
      final ok = await db.rawQuery('PRAGMA quick_check(1)');
      if (ok.isEmpty || ok.first.values.first != 'ok') throw const FormatException('That backup file is damaged.');
      await db.rawQuery('SELECT COUNT(*) FROM products');
      await db.rawQuery('SELECT COUNT(*) FROM sales');
    } catch (e) {
      try {
        await db.close();
      } catch (_) {}
      _dropJournals();
      await File(keep).copy(path);
      db = await _openAt(path);
      throw e is FormatException ? e : FormatException('That backup could not be opened. Your current data was kept. ($e)');
    } finally {
      final f = File(keep);
      if (f.existsSync()) f.deleteSync();
    }
  }

  /// Removes old journal files, or SQLite could replay them over the restored data.
  void _dropJournals() {
    for (final extra in ['$path-wal', '$path-shm', '$path-journal']) {
      final f = File(extra);
      if (f.existsSync()) f.deleteSync();
    }
  }
}
