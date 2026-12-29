import 'package:caspe_inventory/core/format.dart';
import 'package:caspe_inventory/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Product _feed({int costC = 160000, int priceC = 175000, int? kiloC = 4000}) => Product(
      id: 'p1',
      code: 'HG-01',
      name: 'Hog Grower',
      categoryId: 'c1',
      unit: 'sack',
      sackWeightG: 50000,
      costC: costC,
      priceC: priceC,
      soldByKilo: true,
      kiloPriceC: kiloC,
      reorderLevel: 3,
      active: true,
      stockUnits: 10,
      stockGrams: 14000,
    );

void main() {
  test('money is kept in centavos and shown in pesos', () {
    expect(parseMoney('1,750.50'), 175050);
    expect(parseMoney('₱ 40'), 4000);
    expect(peso(175050).contains('1,750.50'), isTrue);
  });

  test('kilos are kept in grams', () {
    expect(parseKgToGrams('0.25'), 250);
    expect(parseKgToGrams('14 kg'), 14000);
  });

  test('sack and kilo profit', () {
    final p = _feed();
    expect(p.costPerKgC, 3200); // 1,600 / 50 kg
    expect(p.profitPerUnitC, 15000); // 150 per sack
    expect(p.profitPerKgC, 800); // 8 per kilo
  });

  test('a kilo sale goes in the retail bucket and costs the right amount', () {
    final line = CartLine(product: _feed(), unit: 'kilo', qty: 2500, unitPriceC: 4000);
    expect(line.totalC, 10000); // 2.5 kg x 40
    expect(line.costC, 8000); // 2.5 kg x 32
    expect(line.bucket, 'retail');
  });

  test('a whole sack goes in the sack bucket', () {
    final line = CartLine(product: _feed(), unit: 'sack', qty: 2, unitPriceC: 175000);
    expect(line.totalC, 350000);
    expect(line.costC, 320000);
    expect(line.bucket, 'sack');
  });
}
