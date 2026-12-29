import 'package:flutter/foundation.dart' show Uint8List;
import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'catalog_repo.dart';
import 'db.dart';
import 'excel_service.dart';

/// Columns of the past profit file. Only Date and two of Sales, Cost and Profit
/// are needed; one row can be a whole day, or one product on one day.
const profitHeaders = ['Date', 'Code', 'Product', 'Category', 'Brand', 'Sold as', 'Quantity', 'Sales', 'Cost', 'Profit', 'Losses'];

enum PastStatus { ready, already, error }

/// One checked row of a past profit file.
class PastRow {
  PastRow({required this.rowNumber, required this.status, this.day, this.label = '', this.salesC = 0, this.profitC = 0, this.lossC = 0, this.problems = const [], this.values = const {}});

  final int rowNumber;
  final PastStatus status;
  final DateTime? day;
  final String label;
  final int salesC;
  final int profitC;
  final int lossC;
  final List<String> problems;
  final Map<String, Object?> values;
}

class PastCheck {
  PastCheck(this.rows, this.fileName);
  final List<PastRow> rows;
  final String fileName;

  late final List<PastRow> ready = rows.where((r) => r.status == PastStatus.ready).toList();
  int count(PastStatus s) => rows.where((r) => r.status == s).length;
  int get salesC => ready.fold(0, (sum, r) => sum + r.salesC);
  int get profitC => ready.fold(0, (sum, r) => sum + r.profitC);
  int get lossC => ready.fold(0, (sum, r) => sum + r.lossC);
}

class ImportBatch {
  ImportBatch({required this.id, required this.fileName, required this.rowCount, required this.profitC, required this.first, required this.last, required this.createdAt});
  final String id;
  final String fileName;
  final int rowCount;
  final int profitC;
  final DateTime first;
  final DateTime last;
  final DateTime createdAt;
}

/// Imports profit from before the app, so reports and the loss forecast can use it.
class ProfitImport {
  ProfitImport(this.app, this.catalog);

  final AppDb app;
  final CatalogRepo catalog;
  Database get db => app.db;

  Future<Uint8List> template() => writeBook([
        ('Past profit', profitHeaders, const []),
        (
          'How to fill this in',
          const ['Column', 'What to type'],
          const [
            ['Date', 'Needed. 2026-11-30 or 11/30/2026 (month first).'],
            ['Code', 'The product code, if the row is for one product. It fills in the name, category and brand.'],
            ['Product', 'The product name, if there is no code. Leave both blank for a whole day.'],
            ['Category', 'Optional. Spelled as in the app.'],
            ['Brand', 'Optional. Spelled as in the app.'],
            ['Sold as', 'Sack, Kilo or Piece. Leave blank if not known.'],
            ['Quantity', 'Optional. Kilos for Kilo rows.'],
            ['Sales', 'Fill in at least two of Sales, Cost and Profit. The app works out the third.'],
            ['Cost', 'See Sales.'],
            ['Profit', 'See Sales. A row with only Profit also works.'],
            ['Losses', 'Optional. Money lost that day, at cost. The loss forecast uses it.'],
          ]
        ),
      ]);

  /// Reads and checks a file. Nothing is saved here.
  Future<PastCheck> check(Uint8List bytes, String fileName) async {
    final rows = await readSheet(bytes, prefer: 'Past profit');
    if (rows.isEmpty) throw const FormatException('The first sheet is empty.');
    final header = rows.first.map((c) => c.toLowerCase()).toList();
    final idx = {for (final h in profitHeaders) h: header.indexOf(h.toLowerCase())};
    if (idx['Date']! < 0) throw const FormatException('The file needs a "Date" column in the first row.');
    if (idx['Sales']! < 0 && idx['Profit']! < 0 && idx['Losses']! < 0) {
      throw const FormatException('The file needs a "Sales", "Profit" or "Losses" column in the first row.');
    }

    final products = await catalog.products(const ProductFilter(includeHidden: true));
    final byCode = {for (final p in products) p.code.toLowerCase(): p};
    final byName = {for (final p in products) p.name.toLowerCase(): p};
    final cats = {for (final c in await catalog.categories(includeHidden: true)) c.name.toLowerCase(): c.id};
    final brands = {for (final b in await catalog.brands(includeHidden: true)) b.name.toLowerCase(): b.id};
    // Days the app already has its own sales for. Importing them would count them twice.
    final appDays = {for (final r in await db.rawQuery('SELECT DISTINCT day FROM daily_profit')) r['day'] as String};
    String keyOf(Object? day, Object? name, Object? unit, Object? sales, Object? profit, Object? loss) => '$day|${name ?? ''}|$unit|$sales|$profit|$loss';
    final already = {
      for (final r in await db.rawQuery('SELECT day, product_name, unit, sales_c, profit_c, loss_c FROM past_profit'))
        keyOf(r['day'], r['product_name'], r['unit'], r['sales_c'], r['profit_c'], r['loss_c'])
    };

    final out = <PastRow>[];
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      String v(String h) {
        final c = idx[h]!;
        return c < 0 || c >= row.length ? '' : row[c];
      }

      if (profitHeaders.every((h) => v(h).isEmpty)) continue; // blank line
      final problems = <String>[];
      int? amount(String h) {
        final text = v(h);
        if (text.isEmpty) return null;
        if (text == formulaMark) {
          problems.add('$h $formulaHelp');
          return null;
        }
        final n = parseMoney(text);
        if (n == null) problems.add('$h is not a number');
        return n;
      }

      final day = parseDate(v('Date'));
      if (day == null) {
        problems.add(v('Date') == formulaMark ? 'Date $formulaHelp' : 'Date "${v('Date')}" was not understood');
      } else if (!day.isBefore(DateTime.now())) {
        problems.add('The date is in the future');
      } else if (appDays.contains(dayKey(day))) {
        problems.add('The app already has its own sales for this day, so this would count them twice');
      }
      var sales = amount('Sales');
      var cost = amount('Cost');
      var profit = amount('Profit');
      final loss = amount('Losses') ?? 0;
      if (profit == null && sales != null && cost != null) profit = sales - cost;
      if (sales == null && profit != null && cost != null) sales = profit + cost;
      if (cost == null && sales != null && profit != null) cost = sales - profit;
      if (problems.isEmpty && profit == null && loss == 0) problems.add('Needs Profit, or both Sales and Cost');
      if (sales != null && cost != null && profit != null && sales - cost != profit && problems.isEmpty) {
        problems.add('Sales minus Cost is ${peso(sales - cost)}, but Profit says ${peso(profit)}');
      }

      final code = v('Code'), name = v('Product');
      final p = byCode[code.toLowerCase()] ?? byName[name.toLowerCase()];
      if (code.isNotEmpty && p == null && name.isEmpty) problems.add('No product has the code $code');
      final soldAs = v('Sold as').toLowerCase();
      final unit = soldAs.startsWith('s')
          ? 'sack'
          : (soldAs.startsWith('k') || soldAs.startsWith('r'))
              ? 'kilo'
              : soldAs.startsWith('p')
                  ? 'piece'
                  : '';
      if (soldAs.isNotEmpty && unit.isEmpty) problems.add('Sold as must be Sack, Kilo or Piece');

      final label = p?.name ?? name;
      if (problems.isNotEmpty) {
        out.add(PastRow(rowNumber: i + 1, status: PastStatus.error, day: day, label: label, problems: problems));
        continue;
      }
      final d = dayKey(day!);
      final qty = unit == 'kilo' ? (parseKgToGrams(v('Quantity')) ?? 0) : (parseInt(v('Quantity')) ?? 0);
      final catName = v('Category').toLowerCase();
      final values = <String, Object?>{
        'day': d,
        'product_id': p?.id,
        'product_name': label.isEmpty ? null : label,
        'category_id': p?.categoryId ?? cats[catName],
        'brand_id': p?.brandId ?? brands[v('Brand').toLowerCase()],
        'animal': p?.animal,
        'unit': unit,
        'bucket': unit.isEmpty ? '' : (unit == 'sack' ? 'sack' : 'retail'),
        'qty': qty,
        'sales_c': sales ?? 0,
        'cost_c': cost ?? 0,
        'profit_c': profit ?? 0,
        'loss_c': loss,
      };
      final seen = already.contains(keyOf(d, label.isEmpty ? null : label, unit, sales ?? 0, profit ?? 0, loss));
      out.add(PastRow(
        rowNumber: i + 1,
        status: seen ? PastStatus.already : PastStatus.ready,
        day: day,
        label: label,
        salesC: sales ?? 0,
        profitC: profit ?? 0,
        lossC: loss,
        values: values,
      ));
    }
    return PastCheck(out, fileName);
  }

  /// Saves the ready rows as one batch, which can be removed again later.
  Future<int> apply(PastCheck check, {required String userId}) async {
    final rows = check.ready;
    if (rows.isEmpty) return 0;
    await db.transaction((t) async {
      final batchId = newId();
      await t.insert('import_batches', {
        'id': batchId,
        'kind': 'past_profit',
        'file_name': check.fileName,
        'row_count': rows.length,
        'user_id': userId,
        'created_at': nowIso(),
      });
      for (var i = 0; i < rows.length; i += 500) {
        final b = t.batch();
        for (final r in rows.skip(i).take(500)) {
          b.insert('past_profit', {'id': newId(), 'batch_id': batchId, ...r.values});
        }
        await b.commit(noResult: true);
      }
    });
    return rows.length;
  }

  Future<List<ImportBatch>> batches() async {
    final rows = await db.rawQuery('''
      SELECT b.*, SUM(p.profit_c) AS profit_c, MIN(p.day) AS first, MAX(p.day) AS last
      FROM import_batches b JOIN past_profit p ON p.batch_id = b.id
      WHERE b.kind = 'past_profit' GROUP BY b.id ORDER BY b.created_at DESC
    ''');
    return [
      for (final r in rows)
        ImportBatch(
          id: r['id'] as String,
          fileName: r['file_name'] as String,
          rowCount: (r['row_count'] as num).toInt(),
          profitC: (r['profit_c'] as num?)?.toInt() ?? 0,
          first: DateTime.parse(r['first'] as String),
          last: DateTime.parse(r['last'] as String),
          createdAt: DateTime.parse(r['created_at'] as String),
        )
    ];
  }

  /// Takes one import out of every report.
  Future<void> remove(String batchId) async {
    await db.transaction((t) async {
      await t.delete('past_profit', where: 'batch_id = ?', whereArgs: [batchId]);
      await t.delete('import_batches', where: 'id = ?', whereArgs: [batchId]);
    });
  }
}
