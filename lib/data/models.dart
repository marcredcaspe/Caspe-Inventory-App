// Plain data classes. Money in centavos, weight in grams.

int _i(Object? v) => v == null ? 0 : (v as num).toInt();
int? _ni(Object? v) => v == null ? null : (v as num).toInt();

/// "1 box", "2 boxes", "3 bottles", "1 piece", "5 ml".
String packCount(String unit, int n) => '$n ${n == 1 || unit == 'ml' ? unit : (unit == 'box' ? 'boxes' : '${unit}s')}';

class AppUser {
  AppUser({required this.id, required this.name, required this.role, required this.pinHash, required this.pinSalt, required this.active});

  final String id;
  final String name;
  final String role; // owner | cashier
  final String pinHash;
  final String pinSalt;
  final bool active;

  bool get isOwner => role == 'owner';

  factory AppUser.fromRow(Map<String, Object?> r) => AppUser(
        id: r['id'] as String,
        name: r['name'] as String,
        role: r['role'] as String,
        pinHash: r['pin_hash'] as String,
        pinSalt: r['pin_salt'] as String,
        active: _i(r['active']) == 1,
      );
}

class Category {
  Category({required this.id, required this.name, required this.soldBy, required this.sortOrder, required this.active, this.productCount = 0});

  final String id;
  final String name;
  final String soldBy; // sack | kilo | piece
  final int sortOrder;
  final bool active;
  final int productCount;

  factory Category.fromRow(Map<String, Object?> r) => Category(
        id: r['id'] as String,
        name: r['name'] as String,
        soldBy: r['sold_by'] as String,
        sortOrder: _i(r['sort_order']),
        active: _i(r['active']) == 1,
        productCount: _i(r['product_count']),
      );
}

class Brand {
  Brand({required this.id, required this.name, required this.active, this.productCount = 0});

  final String id;
  final String name;
  final bool active;
  final int productCount;

  factory Brand.fromRow(Map<String, Object?> r) => Brand(
        id: r['id'] as String,
        name: r['name'] as String,
        active: _i(r['active']) == 1,
        productCount: _i(r['product_count']),
      );
}

class Product {
  Product({
    required this.id,
    required this.code,
    required this.name,
    required this.categoryId,
    this.categoryName,
    this.brandId,
    this.brandName,
    this.animal,
    required this.unit,
    this.sackWeightG,
    required this.costC,
    required this.priceC,
    required this.soldByKilo,
    this.kiloPriceC,
    required this.reorderLevel,
    required this.active,
    this.measure = 'piece',
    this.boxSize,
    this.packCostC,
    this.boxPriceC,
    this.noCost = false,
    this.stockUnits = 0,
    this.stockGrams = 0,
  });

  final String id;
  final String code;
  final String name;
  final String categoryId;
  final String? categoryName;
  final String? brandId;
  final String? brandName;
  final String? animal;
  final String unit; // sack | piece
  final int? sackWeightG;
  final int costC; // per sack, or per piece
  final int priceC; // per sack, or per piece
  final bool soldByKilo;
  final int? kiloPriceC; // per kilo
  final int reorderLevel; // in sacks or pieces
  final bool active;
  final String measure; // piece | ml. With ml, one unit of stock is 1 ml and a box is a bottle
  final int? boxSize; // pieces in a box, or ml in a bottle
  final int? packCostC; // cost of one box or bottle
  final int? boxPriceC; // null when it is not sold by the box or bottle

  /// Nobody knows what it cost yet. [costC] is 0, and its sales do not count as profit.
  final bool noCost;
  final int stockUnits; // sacks or pieces
  final int stockGrams; // open kilos, in grams

  bool get isSack => unit == 'sack';
  bool get canSellKilo => isSack && soldByKilo && (kiloPriceC ?? 0) > 0 && (sackWeightG ?? 0) > 0;

  bool get isMl => !isSack && measure == 'ml';

  /// Comes in boxes or bottles. Stock is still counted in pieces or ml.
  bool get hasPacks => !isSack && boxSize != null;
  String get smallUnit => isMl ? 'ml' : 'piece';
  String get bigPack => isMl ? 'bottle' : 'box';
  int get bigSize => boxSize ?? 1;

  /// How many pieces or ml are in a unit.
  int sizeOf(String unit) => unit == 'box' || unit == 'bottle' ? boxSize ?? 1 : 1;

  int? priceOf(String unit) => switch (unit) { 'kilo' => kiloPriceC, 'box' || 'bottle' => boxPriceC, _ => priceC };

  /// The units a customer can buy, smallest first, for a product sold by the piece.
  List<String> get sellUnits => [smallUnit, if (boxSize != null && boxPriceC != null) bigPack];

  /// The units stock can be counted in, biggest first.
  List<String> get countUnits => [if (boxSize != null) bigPack, smallUnit];

  /// The same, with sacks for a feed.
  List<String> get countUnitsOrSack => isSack ? const ['sack'] : countUnits;

  /// Cost of a number of sacks or pieces.
  int costOfUnits(int n) => hasPacks && packCostC != null ? (packCostC! * n / bigSize).round() : costC * n;

  /// Pieces in words: "2 boxes + 43 pieces". [short] is "2 boxes + 43 pcs".
  String packWords(int pieces, {bool short = false}) {
    var left = pieces.abs();
    final parts = <String>[];
    void take(String unit, int size) {
      final n = left ~/ size;
      if (n > 0) parts.add(packCount(unit, n));
      left %= size;
    }

    if (boxSize != null) take(bigPack, boxSize!);
    if (left > 0 || parts.isEmpty) parts.add(short && !isMl ? '$left pc${left == 1 ? '' : 's'}' : packCount(smallUnit, left));
    return '${pieces < 0 ? 'minus ' : ''}${parts.join(' + ')}';
  }

  /// Cost of one kilo, from the cost per sack.
  int get costPerKgC => (sackWeightG == null || sackWeightG == 0) ? 0 : (costC * 1000 / sackWeightG!).round();

  int get profitPerUnitC => priceC - costC;
  int get profitPerKgC => (kiloPriceC ?? 0) - costPerKgC;

  /// Low stock starts here: your own reorder level, or 2 sacks, boxes, bottles or pieces.
  int get lowLevel => reorderLevel > 0 ? reorderLevel : 2 * bigSize;
  bool get isLow => stockUnits <= lowLevel && !isOut;
  bool get isOut => stockUnits <= 0 && stockGrams <= 0;

  /// Cost of a number of grams from this product's sacks.
  int costOfGrams(int grams) => (sackWeightG == null || sackWeightG == 0) ? 0 : (costC * grams / sackWeightG!).round();

  factory Product.fromRow(Map<String, Object?> r) => Product(
        id: r['id'] as String,
        code: r['code'] as String,
        name: r['name'] as String,
        categoryId: r['category_id'] as String,
        categoryName: r['category_name'] as String?,
        brandId: r['brand_id'] as String?,
        brandName: r['brand_name'] as String?,
        animal: r['animal'] as String?,
        unit: r['unit'] as String,
        sackWeightG: _ni(r['sack_weight_g']),
        costC: _i(r['cost_c']),
        priceC: _i(r['price_c']),
        soldByKilo: _i(r['sold_by_kilo']) == 1,
        kiloPriceC: _ni(r['kilo_price_c']),
        reorderLevel: _i(r['reorder_level']),
        active: _i(r['active']) == 1,
        measure: r['measure'] as String? ?? 'piece',
        boxSize: _ni(r['box_size']),
        packCostC: _ni(r['pack_cost_c']),
        boxPriceC: _ni(r['box_price_c']),
        noCost: _i(r['no_cost']) == 1,
        stockUnits: _i(r['stock_units']),
        stockGrams: _i(r['stock_grams']),
      );
}

/// One line in the cart before the sale is saved.
class CartLine {
  CartLine({required this.product, required this.unit, required this.qty, required this.unitPriceC, int? packSize, int? listPriceC})
      : packSize = packSize ?? product.sizeOf(unit),
        listPriceC = listPriceC ?? unitPriceC;

  Product product; // refreshed after every change, so its cost and stock are current
  final String unit; // sack | kilo | piece | box | ml | bottle
  int qty; // sacks, grams, pieces, boxes, ml or bottles
  int unitPriceC; // per sack, per kilo, per piece, per box, per ml or per bottle

  /// Pieces in one box, or ml in one bottle, when it was added. Otherwise 1.
  final int packSize;

  /// Saved with its own unit word next to the plain quantity.
  bool get isPack => const ['box', 'bottle', 'ml', 'strip'].contains(unit);

  /// The normal price when it was added. Differs from [unitPriceC] after a discount.
  final int listPriceC;

  int _total(int price) => isKilo ? (price * qty / 1000).round() : price * qty;

  /// What the customer saves on this line. 0 at the normal price or above it.
  int get discountC => unitPriceC < listPriceC ? _total(listPriceC) - totalC : 0;

  /// What leaves stock: grams for kilos, otherwise sacks or pieces.
  int get stockQty => qty * packSize;

  bool get isKilo => unit == 'kilo';

  int get totalC => _total(unitPriceC);

  int get unitCostC => isKilo ? product.costPerKgC : product.costOfUnits(packSize);

  int get costC => isKilo ? product.costOfGrams(qty) : product.costOfUnits(stockQty);

  bool get noCost => product.noCost;
  int get profitC => noCost ? 0 : totalC - costC;

  String get bucket => unit == 'sack' ? 'sack' : 'retail';
}

class Sale {
  Sale({
    required this.id,
    required this.receiptNo,
    required this.status,
    required this.source,
    required this.totalC,
    required this.costC,
    required this.profitC,
    this.noCostC = 0,
    this.discountC = 0,
    this.customer,
    this.dayNo,
    this.itemNames = '',
    required this.paymentMethod,
    this.paymentRef,
    this.tenderedC,
    this.changeC,
    required this.userId,
    this.userName,
    this.note,
    required this.edited,
    this.voidReason,
    required this.createdAt,
  });

  final String id;
  final String receiptNo;
  final String status; // completed | voided
  final String source; // app | manual
  final int totalC;
  final int costC;
  final int profitC;
  final int noCostC; // the part of the total whose cost is not known yet
  final int discountC; // what the customer saved, already out of the total
  final String? customer;
  final int? dayNo; // the short number on its day: 47 for #47
  final String itemNames; // only filled in lists
  final String paymentMethod;
  final String? paymentRef;
  final int? tenderedC;
  final int? changeC;
  final String userId;
  final String? userName;
  final String? note;
  final bool edited;
  final String? voidReason;
  final DateTime createdAt;

  bool get isVoided => status == 'voided';

  factory Sale.fromRow(Map<String, Object?> r) => Sale(
        id: r['id'] as String,
        receiptNo: r['receipt_no'] as String,
        status: r['status'] as String,
        source: r['source'] as String,
        totalC: _i(r['total_c']),
        costC: _i(r['cost_c']),
        profitC: _i(r['profit_c']),
        noCostC: _i(r['no_cost_c']),
        discountC: _i(r['discount_c']),
        customer: r['customer'] as String?,
        dayNo: _ni(r['day_no']),
        itemNames: r['item_names'] as String? ?? '',
        paymentMethod: r['payment_method'] as String,
        paymentRef: r['payment_ref'] as String?,
        tenderedC: _ni(r['tendered_c']),
        changeC: _ni(r['change_c']),
        userId: r['user_id'] as String,
        userName: r['user_name'] as String?,
        note: r['note'] as String?,
        edited: _i(r['edited']) == 1,
        voidReason: r['void_reason'] as String?,
        createdAt: DateTime.parse(r['created_at'] as String),
      );
}

class SaleItem {
  SaleItem({
    required this.id,
    required this.saleId,
    required this.productId,
    required this.productName,
    this.categoryId,
    this.brandId,
    this.animal,
    required this.unit,
    required this.qty,
    required this.unitPriceC,
    required this.unitCostC,
    required this.totalC,
    required this.costC,
    required this.profitC,
    required this.bucket,
    this.noCost = false,
    this.pack,
    this.packSize = 1,
    this.listPriceC,
    this.discountC = 0,
  });

  final String id;
  final String saleId;
  final String productId;
  final String productName;
  final String? categoryId;
  final String? brandId;
  final String? animal;
  final String unit;
  final int qty; // sacks, grams or pieces
  final int unitPriceC; // for one box or bottle when sold as one
  final int unitCostC;
  final int totalC;
  final int costC;
  final int profitC;
  final String bucket;
  final bool noCost; // sold before its cost was known, so it is not in profit
  final String? pack; // box, bottle or ml. Old sales may say strip
  final int packSize; // pieces or ml in it, otherwise 1
  final int? listPriceC; // the normal price, when this line was discounted
  final int discountC;

  /// The receipt number, when the row was read together with its sale.
  String receiptOf(Map<String, Object?> r) => r['receipt_no'] as String? ?? '';

  /// The quantity as it was sold: boxes, bottles, pieces, ml, sacks or grams.
  int get soldQty => qty ~/ packSize;

  factory SaleItem.fromRow(Map<String, Object?> r) => SaleItem(
        id: r['id'] as String,
        saleId: r['sale_id'] as String,
        productId: r['product_id'] as String,
        productName: r['product_name'] as String,
        categoryId: r['category_id'] as String?,
        brandId: r['brand_id'] as String?,
        animal: r['animal'] as String?,
        unit: r['unit'] as String,
        qty: _i(r['qty']),
        unitPriceC: _i(r['unit_price_c']),
        unitCostC: _i(r['unit_cost_c']),
        totalC: _i(r['total_c']),
        costC: _i(r['cost_c']),
        profitC: _i(r['profit_c']),
        bucket: r['bucket'] as String,
        noCost: _i(r['no_cost']) == 1,
        pack: r['pack'] as String?,
        packSize: _ni(r['pack_size']) ?? 1,
        listPriceC: _ni(r['list_price_c']),
        discountC: _i(r['discount_c']),
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'sale_id': saleId,
        'product_id': productId,
        'product_name': productName,
        'category_id': categoryId,
        'brand_id': brandId,
        'animal': animal,
        'unit': unit,
        'qty': qty,
        'unit_price_c': unitPriceC,
        'unit_cost_c': unitCostC,
        'total_c': totalC,
        'cost_c': costC,
        'profit_c': profitC,
        'bucket': bucket,
        'no_cost': noCost ? 1 : 0,
        'pack': pack,
        'pack_size': pack == null ? null : packSize,
        'list_price_c': listPriceC,
        'discount_c': discountC,
      };
}

class Movement {
  Movement({required this.id, required this.type, required this.units, required this.grams, required this.valueC, this.reason, this.note, this.userName, this.undone = false, required this.createdAt});

  final String id;
  final String type;
  final bool undone; // a restock or loss that was already taken back
  final int units;
  final int grams;
  final int valueC;
  final String? reason;
  final String? note;
  final String? userName;
  final DateTime createdAt;

  factory Movement.fromRow(Map<String, Object?> r) => Movement(
        id: r['id'] as String,
        type: r['type'] as String,
        units: _i(r['units']),
        grams: _i(r['grams']),
        valueC: _i(r['value_c']),
        reason: r['reason'] as String?,
        note: r['note'] as String?,
        userName: r['user_name'] as String?,
        undone: _i(r['undone']) == 1,
        createdAt: DateTime.parse(r['created_at'] as String),
      );
}

/// An open sack: what the system thinks is in it and how long since anyone looked.
class OpenSack {
  OpenSack({required this.product, this.openedAt, this.checkedAt, required this.soldG});

  final Product product;
  final DateTime? openedAt;
  final DateTime? checkedAt;

  /// Kilos sold since the last check (up to 30 days back), in grams.
  final int soldG;

  /// Money that could be hiding here: cost of the kilos sold since anyone checked.
  int get riskC => product.costOfGrams(soldG);
}

/// A gap between the weight in the system and the weight in the sack.
class Difference {
  Difference({
    required this.id,
    required this.productId,
    required this.productName,
    required this.expectedG,
    required this.foundG,
    required this.diffG,
    required this.leftG,
    required this.valueC,
    this.since,
    required this.solved,
    required this.createdAt,
  });

  final String id;
  final String productId;
  final String productName;
  final int expectedG;
  final int foundG;
  final int diffG; // found minus expected
  final int leftG; // the part not explained yet, same sign as diffG
  final int valueC; // cost of the unexplained part, positive
  final DateTime? since; // last time the weight was known to be right
  final bool solved;
  final DateTime createdAt;

  bool get isShort => diffG < 0;

  factory Difference.fromRow(Map<String, Object?> r) {
    final left = _i(r['left_g']);
    final sack = _i(r['sack_weight_g']);
    return Difference(
      id: r['id'] as String,
      productId: r['product_id'] as String,
      productName: r['product_name'] as String,
      expectedG: _i(r['expected_g']),
      foundG: _i(r['found_g']),
      diffG: _i(r['diff_g']),
      leftG: left,
      valueC: sack <= 0 ? 0 : (_i(r['cost_c']) * left.abs() / sack).round(),
      since: r['since'] == null ? null : DateTime.parse(r['since'] as String),
      solved: r['status'] == 'solved',
      createdAt: DateTime.parse(r['created_at'] as String),
    );
  }
}

/// One line in the trail of an open sack.
class TrailLine {
  TrailLine({required this.type, required this.grams, required this.balanceG, this.reason, this.note, this.saleId, required this.at});

  final String type;
  final int grams;
  final int balanceG; // open kilos right after this line
  final String? reason;
  final String? note;
  final String? saleId;
  final DateTime at;
}

/// One group in a profit breakdown.
class BreakdownRow {
  BreakdownRow({required this.key, required this.label, required this.salesC, required this.costC, required this.profitC, required this.lines, this.noCostC = 0});

  final String key;
  final String label;
  final int salesC;
  final int costC;
  final int profitC;
  final int lines;
  final int noCostC; // sales whose cost is not known yet, not in profit

  /// Of the sales with a known cost.
  double get margin => salesC - noCostC == 0 ? 0 : profitC / (salesC - noCostC);
}

class ProfitSummary {
  ProfitSummary({required this.salesC, required this.costC, required this.profitC, required this.sackProfitC, required this.retailProfitC, required this.receipts, required this.lossesC, this.unexplainedC = 0, this.importedC = 0, this.noCostC = 0});

  final int salesC;
  final int costC;
  final int profitC;
  final int sackProfitC;
  final int retailProfitC;
  final int receipts;
  final int lossesC; // money lost at cost, as a positive number

  final int unexplainedC; // short weight nobody has explained yet, at cost
  final int importedC; // the part of profit that came from an Excel import

  /// Sales of products whose cost is not known yet. In [salesC], never in [profitC].
  final int noCostC;

  int get afterLossesC => profitC - lossesC;

  static ProfitSummary empty() => ProfitSummary(salesC: 0, costC: 0, profitC: 0, sackProfitC: 0, retailProfitC: 0, receipts: 0, lossesC: 0);
}

class LossRow {
  LossRow({required this.label, required this.valueC, required this.grams, required this.units});

  final String label;
  final int valueC; // positive
  final int grams;
  final int units;
}

/// Money paid out for the store, such as a salary. Never part of product cost.
class Expense {
  Expense({required this.id, required this.day, required this.category, required this.amountC, this.note});

  final String id;
  final DateTime day;
  final String category;
  final int amountC;
  final String? note;

  factory Expense.fromRow(Map<String, Object?> r) => Expense(
        id: r['id'] as String,
        day: DateTime.parse(r['day'] as String),
        category: r['category'] as String,
        amountC: _i(r['amount_c']),
        note: r['note'] as String?,
      );
}

/// One hand-made stock correction, for the list in Reports.
class StockFix {
  StockFix({required this.product, required this.units, this.note, required this.at});

  final Product product;
  final int units; // added, or taken away when negative
  final String? note;
  final DateTime at;
}
