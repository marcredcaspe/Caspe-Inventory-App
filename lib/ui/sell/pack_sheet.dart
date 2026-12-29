import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';

/// Sell a medicine by the piece, the strip or the box.
Future<void> showPackSheet(BuildContext context, Product p) => showFormSheet<void>(context, _PackSheet(product: p));

class _PackSheet extends StatefulWidget {
  const _PackSheet({required this.product});
  final Product product;

  @override
  State<_PackSheet> createState() => _PackSheetState();
}

class _PackSheetState extends State<_PackSheet> {
  Product get p => widget.product;
  String _unit = 'piece';
  final _qty = TextEditingController(text: '1');

  int get _n => parseInt(_qty.text) ?? 0;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  void _set(int n) => setState(() => _qty.text = '$n');

  /// Points out when the same pieces cost less as a strip or a box.
  String? get _cheaper {
    if (_unit == 'box') return null;
    for (final u in p.sellUnits.reversed) {
      final size = p.sizeOf(u), each = p.sizeOf(_unit);
      if (size <= each || _n * each < size) continue;
      final now = p.priceOf(_unit)! * (size ~/ each);
      if (p.priceOf(u)! < now) return 'A $u of $size is cheaper: ${peso(p.priceOf(u)!)} instead of ${peso(now)}.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final size = p.sizeOf(_unit), price = p.priceOf(_unit)!;
    final free = p.stockUnits - s.promised(p.id, kilo: false);
    final short = _n * size > free;
    final cheaper = _cheaper;

    Widget card(String u) {
      final on = u == _unit;
      return Expanded(
        child: Material(
          color: on ? C.blush : C.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: on ? C.wine900 : C.borderInput, width: on ? 2 : 1),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _unit = u),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Caps(switch (u) { 'box' => 'Box', 'strip' => 'Strip', _ => 'Piece' }),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(peso(p.priceOf(u)!), style: monoStyle(size: 20, weight: FontWeight.w600, color: C.wine900)),
                ),
                Text(u == 'piece' ? 'one piece' : '${p.sizeOf(u)} pieces', style: const TextStyle(fontSize: 13, color: C.text2)),
              ]),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: C.wine900)),
              const SizedBox(height: 4),
              stockStatus(p),
            ]),
          ),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
        ]),
        const SizedBox(height: 16),
        const Text('How is it being sold?', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(children: [
          for (final (i, u) in p.sellUnits.indexed) ...[if (i > 0) const SizedBox(width: 12), card(u)],
        ]),
        const SizedBox(height: 16),
        Row(children: [
          IconButton.outlined(onPressed: _n > 1 ? () => _set(_n - 1) : null, icon: const Icon(Icons.remove), tooltip: 'One less'),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: _qty,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: monoStyle(size: 22),
              decoration: deco(switch (_unit) { 'box' => 'Boxes', 'strip' => 'Strips', _ => 'Pieces' }),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: 12),
          IconButton.outlined(onPressed: () => _set(_n + 1), icon: const Icon(Icons.add), tooltip: 'One more'),
        ]),
        if (short) ...[
          const SizedBox(height: 12),
          Text('Only ${p.packWords(free)} ${free == p.stockUnits ? 'in stock' : 'left after your open sales'}.',
              style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
        ],
        if (cheaper != null) ...[
          const SizedBox(height: 8),
          Text(cheaper, style: const TextStyle(fontSize: 13, color: C.info)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _n > 0
              ? () {
                  s.addToCart(p, unit: _unit, qty: _n);
                  Navigator.pop(context);
                }
              : null,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
          child: Text('Add ${peso(price * _n)} to the cart'),
        ),
      ]),
    );
  }
}
