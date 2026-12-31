import 'package:excel/excel.dart' as xl;
import 'package:flutter/foundation.dart' show Uint8List, compute;

import '../core/format.dart';
import 'catalog_repo.dart';
import 'models.dart';
import 'stock_repo.dart';

/// Column headers of the product template. Order matters only for the template;
/// imports find columns by header name.
const templateHeaders = [
  'Code',
  'Name',
  'Category',
  'Brand',
  'Animal',
  'Unit',
  'Sack weight (kg)',
  'Cost',
  'Price',
  'Sold by kilo',
  'Price per kg',
  'Reorder at',
  'Stock',
  'Open kg',
  'Pieces per box',
  'Cost per box',
  'Price per box',
  'Boxes in stock',
];

enum RowStatus { added, changed, same, error }

/// One checked row from an Excel file.
class ImportRow {
  ImportRow({required this.rowNumber, required this.status, this.categoryId, this.input, this.existing, this.problems = const [], this.warnings = const [], this.notes = const [], this.changes = const [], this.newBrand, this.stockUnits, this.stockGrams});

  final int rowNumber;
  final RowStatus status;
  final String? categoryId; // null when the category in the file is not known
  final ProductInput? input;
  final Product? existing;
  final List<String> problems;
  final List<String> warnings; // worth a look, but it can still be imported
  final List<String> notes; // what is still missing, such as a cost
  final List<String> changes;
  final String? newBrand; // a brand name to create on import

  /// The counts typed in the file for a product that already exists. Null when blank.
  final int? stockUnits;
  final int? stockGrams;

  /// How far the file's stock is from the app's. Zero when the cells were blank.
  int get unitsDiff => existing == null || stockUnits == null ? 0 : stockUnits! - existing!.stockUnits;
  int get gramsDiff => existing == null || stockGrams == null ? 0 : stockGrams! - existing!.stockGrams;
  bool get movesStock => status != RowStatus.error && (unitsDiff != 0 || gramsDiff != 0);

  String get stockText {
    final e = existing!;
    return [
      if (unitsDiff != 0 && e.hasPacks) 'Stock ${e.packWords(e.stockUnits)} → ${e.packWords(stockUnits!)}',
      if (unitsDiff != 0 && !e.hasPacks) '${e.isSack ? 'Sacks' : 'Stock'} ${e.stockUnits} → $stockUnits',
      if (gramsDiff != 0) 'Open ${kg(e.stockGrams)} → ${kg(stockGrams!)}',
    ].join(' · ');
  }

  /// The status with stock included or left out.
  RowStatus shown(bool withStock) => status == RowStatus.same && withStock && movesStock ? RowStatus.changed : status;
}

class ImportCheck {
  ImportCheck(this.rows, this.fileName);
  final List<ImportRow> rows;
  final String fileName;

  /// Only the rows of one category, or all of them when it is null.
  ImportCheck only(String? categoryId) => categoryId == null ? this : ImportCheck(rows.where((r) => r.categoryId == categoryId).toList(), fileName);

  /// Products that will be saved with no cost.
  int get noCost => rows.where((r) => r.status != RowStatus.error && (r.input?.noCost ?? false)).length;

  /// Products already in the app that get their first cost from this file.
  List<String> get costAdded => [
        for (final r in rows)
          if (r.status == RowStatus.changed && r.existing!.noCost && !r.input!.noCost) r.existing!.id,
      ];

  bool get hasStock => rows.any((r) => r.movesStock);
  int get warned => rows.where((r) => r.status == RowStatus.added && r.warnings.isNotEmpty).length;
  int count(RowStatus status, bool withStock) => rows.where((r) => r.shown(withStock) == status).length;
}

/// What a cell shows when it holds a formula. The file stores the formula, not its result.
const formulaMark = '(formula)';
const formulaHelp = 'has a formula. In Excel, copy the column, then use Paste Special, Values';

String _cellText(xl.CellValue? v) {
  if (v == null) return '';
  if (v is xl.FormulaCellValue) return formulaMark;
  if (v is xl.DateCellValue) return dayKey(DateTime(v.year, v.month, v.day));
  if (v is xl.DateTimeCellValue) return dayKey(DateTime(v.year, v.month, v.day));
  return v.toString().trim();
}

/// The rows of a sheet as plain text. Runs in the background so a big file does
/// not freeze the screen. Uses the sheet named [prefer] when there is one.
Future<List<List<String>>> readSheet(Uint8List bytes, {String prefer = ''}) => compute(_readSheet, (bytes, prefer));

List<List<String>> _readSheet((Uint8List, String) job) {
  final book = xl.Excel.decodeBytes(job.$1);
  if (book.tables.isEmpty) return [];
  final name = book.tables.containsKey(job.$2) ? job.$2 : book.tables.keys.first;
  return [
    for (final row in book.tables[name]!.rows) [for (final c in row) _cellText(c?.value)]
  ];
}

/// One sheet to write: its name, header row and data rows.
typedef SheetData = (String, List<String>, List<List<Object?>>);

/// Builds an .xlsx file in the background.
Future<Uint8List> writeBook(List<SheetData> sheets) => compute(_writeBook, sheets);

Uint8List _writeBook(List<SheetData> sheets) {
  final book = xl.Excel.createExcel();
  final first = book.getDefaultSheet() ?? 'Sheet1';
  for (var i = 0; i < sheets.length; i++) {
    final (title, headers, rows) = sheets[i];
    final name = title.length > 30 ? title.substring(0, 30) : title;
    if (i == 0) book.rename(first, name);
    final sheet = book[name];
    sheet.appendRow([for (final h in headers) xl.TextCellValue(h)]);
    // A colored first row, and columns wide enough to read without dragging them.
    final top = xl.CellStyle(bold: true, fontColorHex: xl.ExcelColor.white, backgroundColorHex: xl.ExcelColor.fromHexString('FF4B0F1E'));
    for (var c = 0; c < headers.length; c++) {
      sheet.cell(xl.CellIndex.indexByColumnRow(columnIndex: c, rowIndex: 0)).cellStyle = top;
      var width = headers[c].length;
      for (final r in rows.take(400)) {
        final n = c < r.length ? '${r[c] ?? ''}'.length : 0;
        if (n > width) width = n;
      }
      sheet.setColumnWidth(c, (width > 48 ? 48 : width) + 3.0);
    }
    for (final r in rows) {
      sheet.appendRow([
        for (final v in r)
          switch (v) {
            null => null,
            int() => xl.IntCellValue(v),
            double() => xl.DoubleCellValue(v),
            _ => xl.TextCellValue(v.toString()),
          }
      ]);
    }
  }
  return Uint8List.fromList(book.save() ?? <int>[]);
}

bool _yes(String s) {
  final t = s.toLowerCase();
  return t == 'yes' || t == 'y' || t == 'true' || t == '1' || t == 'oo';
}

String? _animalFrom(String s) {
  final t = s.trim().toLowerCase();
  if (t.isEmpty || t == 'none') return null;
  for (final a in animals) {
    if (t == a || t == a.substring(0, a.length - 1) || animalLabel(a).toLowerCase() == t) return a;
  }
  if (t == 'chicken' || t == 'chickens' || t == 'birds') return 'poultry';
  if (t == 'pig' || t == 'hog' || t == 'hogs' || t == 'swine') return 'pigs';
  return 'other';
}

class ExcelService {
  ExcelService(this.catalog);

  final CatalogRepo catalog;

  /// The template, filled with every current product, so the same file works as a
  /// price list. [withStock] also fills in what is in stock now, for a stock count.
  /// [categoryId] keeps it to one category.
  Future<Uint8List> template({bool withStock = false, String? categoryId}) async =>
      writeBook([await templateSheet(withStock: withStock, categoryId: categoryId)]);

  Future<SheetData> templateSheet({bool withStock = false, String? categoryId}) async {
    final products = await catalog.products(ProductFilter(categoryId: categoryId));
    return (

        'Products',
        templateHeaders,
        [
          for (final p in products)
            [
              p.code,
              p.name,
              p.categoryName ?? '',
              p.brandName ?? '',
              p.animal == null ? '' : animalLabel(p.animal),
              p.isSack ? 'Sack' : (p.isMl ? 'ml' : 'Piece'),
              p.isSack ? (p.sackWeightG ?? 0) / 1000 : '',
              p.noCost ? '' : p.costC / 100,
              p.priceC / 100,
              p.soldByKilo ? 'Yes' : 'No',
              p.soldByKilo ? (p.kiloPriceC ?? 0) / 100 : '',
              p.reorderLevel,
              // With boxes, whole boxes go in the last column and this holds the loose pieces.
              !withStock ? '' : (p.boxSize != null && p.stockUnits >= 0 ? p.stockUnits % p.boxSize! : p.stockUnits),
              withStock && p.isSack ? p.stockGrams / 1000 : '',
              p.boxSize ?? '',
              p.packCostC == null ? '' : p.packCostC! / 100,
              p.boxPriceC == null ? '' : p.boxPriceC! / 100,
              withStock && p.boxSize != null && p.stockUnits >= 0 ? p.stockUnits ~/ p.boxSize! : '',
            ]
        ]
    );
  }

  /// Reads a file and checks every row. Nothing is saved here.
  Future<ImportCheck> check(Uint8List bytes, String fileName) async {
    final rows = await readSheet(bytes, prefer: 'Products');
    if (rows.isEmpty) throw const FormatException('The first sheet is empty.');

    final header = rows.first.map((c) => c.toLowerCase()).toList();
    int col(String name) => header.indexOf(name.toLowerCase());
    final idx = {for (final h in templateHeaders) h: col(h)};
    for (final need in ['Code', 'Name', 'Category', 'Cost', 'Price']) {
      if (idx[need]! < 0) throw FormatException('The file needs a "$need" column in the first row.');
    }

    final categories = await catalog.categories(includeHidden: true);
    final brands = await catalog.brands(includeHidden: true);
    // Files made before version 2 may still say "Retail feeds", which is now part of the sack category.
    final feeds = categories.where((c) => c.soldBy == 'sack').toList();
    final byCode = {for (final p in await catalog.products(const ProductFilter(includeHidden: true))) p.code.toLowerCase(): p};
    final byName = {for (final p in byCode.values) nameKey(p.name): p};
    final seenCodes = <String>{};
    final seenNames = <String, int>{};
    final out = <ImportRow>[];

    for (var r = 1; r < rows.length; r++) {
      final row = rows[r];
      String v(String h) {
        final i = idx[h]!;
        if (i < 0 || i >= row.length) return '';
        return row[i];
      }

      final code = v('Code');
      final name = v('Name');
      if (code.isEmpty && name.isEmpty) continue; // blank line
      final problems = <String>[];
      if (code.isEmpty) problems.add('No code');
      if (name.isEmpty) problems.add('No name');
      if (code.isNotEmpty && !seenCodes.add(code.toLowerCase())) problems.add('Code $code appears twice in the file');

      final catName = v('Category');
      Category? cat;
      for (final c in categories) {
        if (c.name.toLowerCase() == catName.toLowerCase()) cat = c;
      }
      if (cat == null && catName.toLowerCase() == 'retail feeds' && feeds.isNotEmpty) cat = feeds.first;
      if (cat == null) problems.add(catName.isEmpty ? 'No category' : 'Category "$catName" not found. Add it in Settings first');

      final brandName = v('Brand').toLowerCase() == 'no brand' ? '' : v('Brand');
      String? brandId;
      String? newBrand;
      if (brandName.isNotEmpty) {
        for (final b in brands) {
          if (b.name.toLowerCase() == brandName.toLowerCase()) brandId = b.id;
        }
        if (brandId == null) newBrand = brandName;
      }

      final unitText = v('Unit').toLowerCase();
      final existing = code.isEmpty ? null : byCode[code.toLowerCase()];
      final unit = unitText.isEmpty && existing != null ? existing.unit : (unitText.startsWith('s') ? 'sack' : 'piece');
      // "ml" is medicine sold by the ml. Its box is a bottle.
      final measure = unitText.isEmpty && existing != null ? existing.measure : (unitText.startsWith('ml') ? 'ml' : 'piece');
      final ml = unit == 'piece' && measure == 'ml';
      if (existing != null && unit != existing.unit) {
        problems.add('Unit cannot change from ${existing.unit} to $unit in a file. Open the product in the app and tap Edit');
      }
      final warnings = <String>[], notes = <String>[];
      if (existing == null && name.isNotEmpty) {
        final twin = byName[nameKey(name)], twinRow = seenNames[nameKey(name)];
        if (twin != null) {
          warnings.add('Same name as ${twin.code}, already in the app. To change that one, use its code');
        } else if (twinRow != null) {
          warnings.add('Same name as row $twinRow');
        }
        if (unit == 'piece' && cat?.soldBy == 'sack') warnings.add('Set to Piece in a feed category. Should it be Sack?');
      }
      seenNames.putIfAbsent(nameKey(name), () => r + 1);
      final weightG = idx['Sack weight (kg)']! >= 0 ? parseKgToGrams(v('Sack weight (kg)')) : null;
      // A blank cost, or 0, means nobody knows it yet. A product whose cost the app
      // already has keeps it.
      var cost = parseMoney(v('Cost'));
      if (cost == 0) cost = null;
      final costBlank = v('Cost').isEmpty || parseMoney(v('Cost')) == 0;
      final keepCost = costBlank && v('Cost per box').isEmpty && existing != null && !existing.noCost;
      if (keepCost) cost = existing.costC;
      final price = parseMoney(v('Price'));
      final byKilo = _yes(v('Sold by kilo'));
      final kiloPrice = parseMoney(v('Price per kg'));
      final reorder = parseInt(v('Reorder at')) ?? 0;
      var stock = parseInt(v('Stock'));
      final openG = parseKgToGrams(v('Open kg'));
      for (final h in templateHeaders) {
        if (v(h) == formulaMark) problems.add('$h $formulaHelp');
      }
      if (price == null) problems.add('Price is not a number');
      if (v('Stock').isNotEmpty && stock == null) problems.add('Stock is not a whole number');
      if (v('Open kg').isNotEmpty && openG == null) problems.add('Open kg is not a number');

      // Boxes and bottles. A file without these columns leaves them as they are.
      int? box, packCost, boxPrice;
      if (unit == 'piece') {
        int? whole(String h) {
          final n = parseInt(v(h));
          if (v(h).isNotEmpty && (n == null || n < 0)) problems.add('$h is not a whole number');
          return n;
        }

        int? amount(String h) {
          final n = parseMoney(v(h));
          if (v(h).isNotEmpty && n == null) problems.add('$h is not a number');
          return n;
        }

        if (idx['Pieces per box']! >= 0) {
          box = whole('Pieces per box');
          packCost = amount('Cost per box');
          boxPrice = amount('Price per box');
          if (box == 0) box = null;
          if (packCost == 0) packCost = null;
          // A pack price means nothing until the pack is counted, so it waits.
          if (box == null && boxPrice != null) {
            boxPrice = null;
            notes.add('Price per box is left out until you add Pieces per box');
          }
          if (box == null && packCost != null) {
            packCost = null;
            notes.add('Cost per box is left out until you add Pieces per box');
          }
          if (box != null && boxPrice == null && !ml) notes.add('No price per box yet, so it sells by the piece only');
          if (box == null && ml) notes.add('Add the ml in one bottle under Pieces per box, so stock shows in bottles');
        } else if (existing != null) {
          box = existing.boxSize;
          boxPrice = existing.boxPriceC;
          if (cost == existing.costC) packCost = existing.packCostC;
        }
        if (box == null) {
          // Single pieces: there is no pack to work out.
        } else if (packCost == null) {
          if (keepCost && existing.hasPacks && existing.bigSize == box && existing.packCostC != null) {
            packCost = existing.packCostC;
          } else if (cost != null) {
            packCost = cost * box;
          }
        } else {
          final each = (packCost / box).round();
          if (cost == null) {
            cost = each;
          } else if (cost != each) {
            problems.add('Cost and Cost per box do not match. Clear the one that is wrong');
          }
        }
        final boxes = whole('Boxes in stock');
        if (boxes != null) {
          if (box == null) {
            problems.add('Boxes in stock needs Pieces per box');
          } else {
            stock = boxes * box + (stock ?? 0);
          }
        }
      }
      final noCost = cost == null && costBlank;
      if (cost == null && !noCost && v('Cost') != formulaMark) problems.add('Cost is not a number');
      if (noCost) notes.add('No cost yet. Sales are recorded, but not counted as profit');

      if (problems.isNotEmpty || cat == null || (cost == null && !noCost) || price == null) {
        out.add(ImportRow(rowNumber: r + 1, status: RowStatus.error, categoryId: cat?.id, problems: problems, existing: existing));
        continue;
      }

      final input = ProductInput(
        id: existing?.id,
        code: code,
        name: name,
        categoryId: cat.id,
        brandId: brandId,
        animal: _animalFrom(v('Animal')),
        unit: unit,
        sackWeightG: unit == 'sack' ? (weightG ?? existing?.sackWeightG) : null,
        costC: cost ?? 0,
        noCost: noCost,
        priceC: price,
        soldByKilo: unit == 'sack' && byKilo,
        kiloPriceC: unit == 'sack' && byKilo ? kiloPrice : null,
        reorderLevel: reorder,
        active: existing?.active ?? true,
        initialUnits: existing == null ? (stock ?? 0) : 0,
        initialGrams: existing == null ? (openG ?? 0) : 0,
        measure: ml ? 'ml' : 'piece',
        boxSize: box,
        packCostC: packCost,
        boxPriceC: boxPrice,
      );
      final problem = input.problem();
      if (problem != null) {
        out.add(ImportRow(rowNumber: r + 1, status: RowStatus.error, categoryId: cat.id, problems: [problem], existing: existing));
        continue;
      }

      if (existing == null) {
        out.add(ImportRow(rowNumber: r + 1, status: RowStatus.added, categoryId: cat.id, input: input, newBrand: newBrand, warnings: warnings, notes: notes));
        continue;
      }
      final changes = <String>[];
      if (existing.name != input.name) changes.add('Name: ${existing.name} → ${input.name}');
      if (existing.categoryId != input.categoryId) changes.add('Category → ${cat.name}');
      if (existing.brandId != input.brandId || newBrand != null) changes.add('Brand → ${brandName.isEmpty ? 'none' : brandName}');
      if (existing.animal != input.animal) changes.add('Animal → ${animalLabel(input.animal)}');
      if (existing.noCost && !input.noCost) {
        changes.add('Cost added: ${peso(input.costC)}');
      } else if (existing.costC != input.costC) {
        changes.add('Cost ${peso(existing.costC)} → ${peso(input.costC)}');
      }
      if (existing.priceC != input.priceC) changes.add('Price ${peso(existing.priceC)} → ${peso(input.priceC)}');
      if ((existing.kiloPriceC ?? 0) != (input.kiloPriceC ?? 0)) {
        changes.add('Per kg ${peso(existing.kiloPriceC ?? 0)} → ${peso(input.kiloPriceC ?? 0)}');
      }
      String each(int? n) => n == null ? 'none' : '$n';
      String cash(int? c) => c == null ? 'none' : peso(c);
      if (existing.measure != input.measure) changes.add(ml ? 'Now sold by the ml' : 'Now sold by the piece');
      if (existing.boxSize != input.boxSize) changes.add('Pieces per box ${each(existing.boxSize)} → ${each(input.boxSize)}');
      if (existing.packCostC != input.packCostC && existing.costC == input.costC && !input.noCost) {
        changes.add('Cost per box ${cash(existing.packCostC)} → ${cash(input.packCostC)}');
      }
      if (existing.boxPriceC != input.boxPriceC) changes.add('Per box ${cash(existing.boxPriceC)} → ${cash(input.boxPriceC)}');
      if (existing.soldByKilo != input.soldByKilo) changes.add(input.soldByKilo ? 'Now sold by the kilo' : 'No longer sold by the kilo');
      if (existing.reorderLevel != input.reorderLevel) changes.add('Reorder at ${existing.reorderLevel} → ${input.reorderLevel}');
      if (existing.sackWeightG != input.sackWeightG && input.unit == 'sack') changes.add('Sack weight → ${kg(input.sackWeightG ?? 0)}');
      out.add(ImportRow(
        rowNumber: r + 1,
        status: changes.isEmpty ? RowStatus.same : RowStatus.changed,
        categoryId: cat.id,
        notes: notes,
        input: input,
        existing: existing,
        changes: changes,
        newBrand: newBrand,
        stockUnits: stock,
        stockGrams: existing.isSack ? openG : null,
      ));
    }
    return ImportCheck(out, fileName);
  }

  /// Saves every added and changed row in one transaction. Rows with errors are skipped.
  /// [withStock] also sets stock to the counts in the file.
  Future<int> apply(ImportCheck check, {required bool withStock, required String userId}) async {
    var saved = 0;
    final createdBrands = <String, String>{};
    await catalog.db.transaction((t) async {
      for (final row in check.rows) {
        final moves = withStock && row.movesStock;
        if (row.status != RowStatus.added && row.status != RowStatus.changed && !moves) continue;
        var input = row.input!;
        if (row.newBrand != null) {
          final key = row.newBrand!.toLowerCase();
          var id = createdBrands[key];
          if (id == null) {
            id = newId();
            final now = nowIso();
            await t.insert('brands', {'id': id, 'name': row.newBrand!.trim(), 'active': 1, 'created_at': now, 'updated_at': now});
            createdBrands[key] = id;
          }
          input = input.withBrand(id);
        }
        if (row.status != RowStatus.same) {
          await catalog.saveProduct(input, userId: userId, source: 'excel', fileName: check.fileName, ex: t);
        }
        if (moves) {
          final p = row.existing!;
          await insertMove(t,
              productId: p.id,
              type: 'adjust',
              units: row.unitsDiff,
              grams: row.gramsDiff,
              valueC: p.costOfUnits(row.unitsDiff) + row.gramsDiff.sign * p.costOfGrams(row.gramsDiff.abs()),
              reason: 'Stock count from Excel',
              note: check.fileName,
              userId: userId);
          if (row.stockGrams != null) {
            // The open kilos were counted, so tracing starts again from here.
            await t.insert('sack_checks', {
              'id': newId(),
              'product_id': p.id,
              'method': 'weigh',
              'expected_g': p.stockGrams,
              'found_g': row.stockGrams,
              'user_id': userId,
              'created_at': nowIso(),
            });
          }
        }
        saved++;
      }
    });
    return saved;
  }
}
