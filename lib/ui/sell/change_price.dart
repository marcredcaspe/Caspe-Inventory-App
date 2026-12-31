import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';

/// Changes the price of one line in this sale only. The product's own price stays.
Future<void> showChangePrice(BuildContext context, CartLine l) async {
  final s = context.read<AppState>();
  final price = await showDialog<int>(context: context, builder: (_) => _ChangePrice(line: l));
  if (price == null || !context.mounted || !s.cart.contains(l)) return;
  s.setPrice(l, price);
}

class _ChangePrice extends StatefulWidget {
  const _ChangePrice({required this.line});
  final CartLine line;

  @override
  State<_ChangePrice> createState() => _ChangePriceState();
}

class _ChangePriceState extends State<_ChangePrice> {
  CartLine get l => widget.line;
  late final _price = TextEditingController(text: money(l.unitPriceC).replaceAll(',', ''));

  @override
  void initState() {
    super.initState();
    _price.selection = TextSelection(baseOffset: 0, extentOffset: _price.text.length);
  }

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  int _total(int price) => l.isKilo ? (price * l.qty / 1000).round() : price * l.qty;

  @override
  Widget build(BuildContext context) {
    final price = parseMoney(_price.text);
    final ok = price != null && price > 0;
    final saved = ok ? _total(l.listPriceC) - _total(price) : 0;
    final belowCost = ok && !l.noCost && _total(price) < l.costC;
    final per = switch (l.unit) { 'kilo' => 'kilo', 'ml' => 'ml', _ => l.unit };
    return AlertDialog(
      scrollable: true,
      title: Text('Price of ${l.product.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Normal price: ${peso(l.listPriceC)} per $per. The new price is for this sale only.'),
        const SizedBox(height: 16),
        TextField(
          controller: _price,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: monoStyle(size: 22),
          decoration: deco('Price per $per', error: ok ? null : 'Type a price above zero'),
          onChanged: (_) => setState(() {}),
        ),
        if (ok) ...[
          const SizedBox(height: 12),
          Text('This item becomes ${peso(_total(price))}.${saved > 0 ? ' The customer saves ${peso(saved)}.' : ''}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
        if (belowCost) ...[
          const SizedBox(height: 12),
          Panel(
            color: C.warnBg,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.warning_amber_rounded, color: C.warn),
              const SizedBox(width: 8),
              Expanded(
                child: Text('This is below cost. The store loses ${peso(l.costC - _total(price))} on it.',
                    style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ],
      ]),
      actions: [
        if (l.unitPriceC != l.listPriceC)
          TextButton(onPressed: () => Navigator.pop(context, l.listPriceC), child: const Text('Back to normal price')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: ok ? () => Navigator.pop(context, price) : null, child: Text(belowCost ? 'Sell below cost' : 'Use this price')),
      ],
    );
  }
}
