import 'format.dart';

/// A kilo sale that could explain a weight difference.
class SoldLine {
  const SoldLine({required this.saleId, required this.receiptNo, required this.grams, required this.at});

  final String saleId;
  final String receiptNo;
  final int grams;
  final DateTime at;
}

/// A likely cause of a weight difference, with the fix it points to.
class Clue {
  const Clue({required this.text, required this.kind, required this.offG, this.saleId});

  final String text;
  final String kind; // a key of the fixes in SackRepo.solve
  final int offG; // how far the guess is from the real gap; smaller is a better match
  final String? saleId;
}

/// Looks for the usual typing mistakes behind a gap: a sale typed once instead of
/// twice, a slipped decimal point, a duplicate, or a sack opened without recording it.
/// [leftG] is found minus expected, so it is negative when the sack is short.
List<Clue> findClues({required int leftG, required int sackG, required List<SoldLine> sold, int max = 3}) {
  final gap = leftG.abs();
  if (gap == 0) return const [];
  final tolerance = gap * 5 ~/ 100 > 100 ? gap * 5 ~/ 100 : 100;
  final out = <Clue>[];
  void add(int guess, String kind, String text, {String? saleId}) {
    final off = (gap - guess).abs();
    if (off <= tolerance) out.add(Clue(text: text, kind: kind, offG: off, saleId: saleId));
  }

  if (sackG > 0) {
    if (leftG > 0) {
      add(sackG, 'sack_opened', 'The extra is about one full sack. A sack was probably opened without recording it.');
    } else {
      add(sackG, 'sack_undo', 'The gap is about one full sack. "Open a sack" may have been recorded twice.');
    }
  }
  for (final s in sold) {
    if (leftG < 0) {
      add(s.grams * 9, 'sale_fixed', '${s.receiptNo} says ${kg(s.grams)}. If it was really ${kg(s.grams * 10)}, that explains the gap.', saleId: s.saleId);
      add(s.grams, 'missed_sale', 'The gap matches a ${kg(s.grams)} sale like ${s.receiptNo}. One just like it may not have been rung up.', saleId: s.saleId);
    } else {
      add(s.grams * 9 ~/ 10, 'sale_fixed', '${s.receiptNo} says ${kg(s.grams)}. If it was really ${kg(s.grams ~/ 10)}, that explains the extra.', saleId: s.saleId);
      final twin = sold.any((o) => o.saleId != s.saleId && o.grams == s.grams && o.at.difference(s.at).inMinutes.abs() <= 10);
      if (twin) {
        add(s.grams, 'sale_fixed', '${s.receiptNo} and another sale both say ${kg(s.grams)}, minutes apart. One may be a duplicate to void.', saleId: s.saleId);
      }
    }
  }
  out.sort((a, b) => a.offG.compareTo(b.offG));
  final seen = <String>{};
  return [
    for (final c in out)
      if (seen.add(c.text)) c
  ].take(max).toList();
}

/// How full a sack looks, in words anyone can check without a scale.
String levelWords(int grams, int sackG) {
  if (grams < 0) return 'below zero';
  if (sackG <= 0) return kg(grams);
  final f = grams / sackG;
  if (f < 0.05) return 'almost empty';
  if (f < 0.19) return 'a little left';
  if (f < 0.38) return 'about a quarter';
  if (f < 0.63) return 'about half';
  if (f < 0.88) return 'about three quarters';
  if (f <= 1.05) return 'about full';
  return 'more than one sack';
}
