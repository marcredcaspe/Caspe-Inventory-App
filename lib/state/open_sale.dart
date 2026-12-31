import '../data/models.dart';

/// One sale being rung up. The app holds a few at once, so a quick customer can be
/// served while another is still choosing. Nothing here is sold yet: stock and
/// profit change only when the sale is completed.
class OpenSale {
  final List<CartLine> lines = [];

  /// A short name to tell customers apart, such as "red shirt".
  String label = '';

  /// The customer's name, kept with the sale. Optional.
  String customer = '';

  /// When the first item went in. Used to remind about a forgotten sale.
  DateTime? startedAt;

  /// Set while adding a missed sale by hand: when that sale really happened.
  DateTime? manualAt;

  /// Changes each time the sale is emptied, so a late Undo cannot touch the next customer.
  int turn = 0;

  bool get isEmpty => lines.isEmpty && manualAt == null;
  int get totalC => lines.fold(0, (sum, l) => sum + l.totalC);

  int get discountC => lines.fold(0, (sum, l) => sum + l.discountC);

  void clear() {
    lines.clear();
    label = '';
    customer = '';
    startedAt = null;
    manualAt = null;
    turn++;
  }

  void copyFrom(OpenSale o) {
    lines
      ..clear()
      ..addAll(o.lines);
    label = o.label;
    customer = o.customer;
    startedAt = o.startedAt;
    manualAt = o.manualAt;
  }

  Map<String, Object?> toJson() => {
        'label': label,
        'customer': customer,
        'started': startedAt?.toIso8601String(),
        'manual': manualAt?.toIso8601String(),
        'lines': [
          for (final l in lines) {'product': l.product.id, 'unit': l.unit, 'qty': l.qty, 'price': l.unitPriceC, 'list': l.listPriceC, 'pack': l.packSize}
        ],
      };
}
