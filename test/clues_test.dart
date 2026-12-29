import 'package:caspe_inventory/core/clues.dart';
import 'package:caspe_inventory/core/forecast.dart';
import 'package:caspe_inventory/core/format.dart';
import 'package:flutter_test/flutter_test.dart';

SoldLine _sold(String no, int grams, {int minute = 0}) => SoldLine(saleId: 's$no', receiptNo: no, grams: grams, at: DateTime(2026, 12, 29, 9, minute));

void main() {
  test('a slipped decimal point is found', () {
    // 0.5 kg typed, 5 kg sold: 4.5 kg is missing.
    final c = findClues(leftG: -4500, sackG: 50000, sold: [_sold('T1-1', 500), _sold('T1-2', 2000)]);
    expect(c.first.saleId, 'sT1-1');
    expect(c.first.kind, 'sale_fixed');
  });

  test('a duplicate sale is found when there is extra feed', () {
    final c = findClues(leftG: 3000, sackG: 50000, sold: [_sold('T1-1', 3000), _sold('T1-2', 3000, minute: 2)]);
    expect(c.any((x) => x.kind == 'sale_fixed'), isTrue);
  });

  test('a full sack of extra points to an unrecorded opening', () {
    expect(findClues(leftG: 49500, sackG: 50000, sold: const []).single.kind, 'sack_opened');
  });

  test('nothing is guessed when nothing fits', () {
    expect(findClues(leftG: -7000, sackG: 50000, sold: [_sold('T1-1', 2000)]), isEmpty);
  });

  test('the forecast waits for three weeks, then stays inside its range', () {
    expect(forecastLosses([1000, 1200], const []), isNull);
    final f = forecastLosses([1000, 1200, 900, 1100], const [])!;
    expect(f.expectedC, inInclusiveRange(4200, 4700));
    expect(f.lowC <= f.expectedC && f.expectedC <= f.highC, isTrue);
  });

  test('dates from Excel', () {
    expect(parseDate('2026-11-30'), DateTime(2026, 11, 30));
    expect(parseDate('11/30/2026'), DateTime(2026, 11, 30));
    expect(parseDate('30 Nov 2026'), DateTime(2026, 11, 30));
    expect(parseDate('Nov 30, 2026'), DateTime(2026, 11, 30));
    expect(parseDate('46356'), DateTime(2026, 11, 30));
    expect(parseDate('30/11/2026'), isNull);
    expect(parseInt('12.0'), 12);
  });
}
