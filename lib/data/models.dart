// Plain data classes. Money in centavos, weight in grams.

int _i(Object? v) => v == null ? 0 : (v as num).toInt();
int? _ni(Object? v) => v == null ? null : (v as num).toInt();

/// "1 box", "2 boxes", "3 strips", "1 piece".
String packCount(String unit, int n) => '$n ${n == 1 ? unit : (unit == 'box' ? 'boxes' : '${unit}s')}';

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
    this.stripSize,
    this.boxSize,
    this.packCostC,
    this.stripPriceC,
    this.boxPriceC,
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
  final int? stripSize; // pieces in a strip
  final int? boxSize; // pieces in a box
  final int? packCostC; // cost of the biggest pack: the box, or the strip when there is no box
  final int? stripPriceC; // null when it is not sold by the strip
  final int? boxPriceC; // null when it is not sold by the box
  final int stockUnits; // sacks or pieces
  final int stockGrams; // open kilos, in grams

  bool get isSack => unit == 'sack';
  bool get canSellKilo => isSack && soldByKilo && (kiloPriceC ?? 0) > 0 && (sackWeightG ?? 0) > 0;

  /// Comes in strips, boxes or both. Stock is still counted in pieces.
  bool get hasPacks => !isSack && (stripSize != null || boxSize != null);
  String get bigPack => boxSize != null ? 'box' : 'strip';
  int get bigSize => boxSize ?? stripSize ?? 1;

  /// How many pieces are in a unit.
  int sizeOf(String unit) => switch (unit) { 'box' => boxSize ?? 1, 'strip' => stripSize ?? 1, _ => 1 };

  int? priceOf(String unit) => switch (unit) { 'kilo' => kiloPriceC, 'box' => boxPriceC, 'strip' => stripPriceC, _ => priceC };

  /// The units a customer can buy, smallest first, for a product sold by the piece.
  List<String> get sellUnits => ['piece', if (stripSize != null && stripPriceC != null) 'strip', if (boxSize != null && boxPriceC != null) 'box'];

  /// The units stock can be counted in, biggest first.
  List<String> get countUnits => [if (boxSize != null) 'box', if (stripSize != null) 'strip', 'piece'];

  /// Cost of a number of sacks or pieces.
  int costOfUnits(int n) => hasPacks && packCostC != null ? (packCostC! * n / bigSize).round() : costC * n;

  /// Pieces in words: "2 boxes + 4 strips + 3 pieces". [short] is "2 boxes + 43 pcs".
  String packWords(int pieces, {bool short = false}) {
    var left = pieces.abs();
    final parts = <String>[];
    void take(String unit, int size) {
      final n = left ~/ size;
      if (n > 0) parts.add(packCount(unit, n));
      left %= size;
    }

    if (boxSize != null) take('box', boxSize!);
    if (stripSize != null && !short) take('strip', stripSize!);
    if (left > 0 || parts.isEmpty) parts.add(short ? '$left pc${left == 1 ? '' : 's'}' : packCount('piece', left));
    return '${pieces < 0 ? 'minus ' : ''}${parts.join(' + ')}';
  }

  /// Cost of one kilo, from the cost per sack.
  int get costPerKgC => (sackWeightG == null || sackWeightG == 0) ? 0 : (costC * 1000 / sackWeightG!).round();

  int get profitPerUnitC => priceC - costC;
  int get profitPerKgC => (kiloPriceC ?? 0) - costPerKgC;

  bool get isLow => stockUnits <= reorderLevel;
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
        stripSize: _ni(r['strip_size']),
        boxSize: _ni(r['box_size']),
        packCostC: _ni(r['pack_cost_c']),
        stripPriceC: _ni(r['strip_price_c']),
        boxPriceC: _ni(r['box_price_c']),
        stockUnits: _i(r['stock_units']),
        stockGrams: _i(r['stock_grams']),
      );
}

/// One line in the cart before the sale is saved.
class CartLine {
  CartLine({required this.product, required this.unit, required this.qty, required this.unitPriceC, int? packSize})
      : packSize = packSize ?? product.sizeOf(unit);

  Product product; // refreshed after every change, so its cost and stock are current
  final String unit; // sack | kilo | piece | strip | box
  int qty; // sacks, grams, pieces, strips or boxes
  int unitPriceC; // per sack, per kilo, per piece, per strip or per box

  /// Pieces in one strip or box when it was added, otherwise 1.
  final int packSize;

  bool get isPack => unit == 'strip' || unit == 'box';

  /// What leaves stock: grams for kilos, otherwise sacks or pieces.
  int get stockQty => qty * packSize;

  bool get isKilo => unit == 'kilo';

  int get totalC => isKilo ? (unitPriceC * qty / 1000).round() : unitPriceC * qty;

  int get unitCostC => isKilo ? product.costPerKgC : product.costOfUnits(packSize);

  int get costC => isKilo ? product.costOfGrams(qty) : product.costOfUnits(stockQty);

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
    this.pack,
    this.packSize = 1,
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
  final int unitPriceC; // for one strip or box when sold as one
  final int unitCostC;
  final int totalC;
  final int costC;
  final int profitC;
  final String bucket;
  final String? pack; // strip | box, when sold as one
  final int packSize; // pieces in it, otherwise 1

  /// The quantity as it was sold: boxes, strips, pieces, sacks or grams.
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
        pack: r['pack'] as String?,
        packSize: _ni(r['pack_size']) ?? 1,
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
        'pack': pack,
        'pack_size': pack == null ? null : packSize,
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
  BreakdownRow({required this.key, required this.label, required this.salesC, required this.costC, required this.profitC, required this.lines});

  final String key;
  final String label;
  final int salesC;
  final int costC;
  final int profitC;
  final int lines;

  double get margin => salesC == 0 ? 0 : profitC / salesC;
}

class ProfitSummary {
  ProfitSummary({required this.salesC, required this.costC, required this.profitC, required this.sackProfitC, required this.retailProfitC, required this.receipts, required this.lossesC, this.unexplainedC = 0, this.importedC = 0});

  final int salesC;
  final int costC;
  final int profitC;
  final int sackProfitC;
  final int retailProfitC;
  final int receipts;
  final int lossesC; // money lost at cost, as a positive number

  final int unexplainedC; // short weight nobody has explained yet, at cost
  final int importedC; // the part of profit that came from an Excel import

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
