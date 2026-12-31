import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'waiting_cost_screen.dart';

/// "Boxes", "Bottles", "Ml", "Pieces" or "Sacks".
String packLabel(String unit) => switch (unit) { 'box' => 'Boxes', 'bottle' => 'Bottles', 'ml' => 'Ml', 'sack' => 'Sacks', _ => 'Pieces' };

/// Adds a delivery to stock: sacks, pieces, boxes, ml or bottles.
Future<void> showRestock(BuildContext context, Product p) async {
  final s = context.read<AppState>();
  final r = await showDialog<(int, int?)>(context: context, builder: (_) => _RestockDialog(product: p));
  if (r == null || !context.mounted) return;
  final (units, cost) = r;
  final words = p.isSack ? packCount('sack', units) : p.packWords(units);
  final before = await s.stock.recentRestock(p.id, units);
  if (!context.mounted) return;
  if (before != null) {
    final another = await confirm(context,
        title: 'Is this the same delivery?',
        body: '$words of ${p.name} was already added at ${timeLabel(before)}. Adding it again counts the stock twice.',
        yes: 'It is another delivery');
    if (!another || !context.mounted) return;
  }
  await s.stock.restock(p,
      units: units,
      costC: p.hasPacks && cost != null ? (cost / p.bigSize).round() : cost,
      packCostC: p.hasPacks ? cost : null,
      userId: s.user!.id);
  await s.changed();
  if (!context.mounted) return;
  if (p.noCost && cost != null) {
    await offerPastSales(context, [p.id]);
    if (!context.mounted) return;
  }
  toast(context, '$words added to stock successfully');
}

class _RestockDialog extends StatefulWidget {
  const _RestockDialog({required this.product});
  final Product product;

  @override
  State<_RestockDialog> createState() => _RestockDialogState();
}

class _RestockDialogState extends State<_RestockDialog> {
  Product get p => widget.product;
  late String _unit = p.countUnitsOrSack.first;
  final _qty = TextEditingController(text: '1');
  late final _cost = TextEditingController(text: p.noCost ? '' : money(p.packCostC ?? p.costC).replaceAll(',', ''));

  int get _units => (parseInt(_qty.text) ?? 0) * p.sizeOf(_unit);

  @override
  void dispose() {
    _qty.dispose();
    _cost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final typed = parseMoney(_cost.text);
    // Blank or 0 is fine only while the cost is not known.
    final blank = _cost.text.trim().isEmpty || typed == 0;
    final cost = blank ? null : typed;
    final units = _units;
    final ready = units > 0 && (cost != null || (blank && p.noCost));
    final costUnit = p.countUnitsOrSack.first;
    return AlertDialog(
      scrollable: true,
      title: Text('Restock ${p.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (p.hasPacks) ...[
          Wrap(spacing: 8, children: [
            for (final u in p.countUnits)
              ChoiceChip(label: Text(packLabel(u)), selected: _unit == u, selectedColor: C.blush, onSelected: (_) => setState(() => _unit = u)),
          ]),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _qty,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: mono,
          decoration: deco('${packLabel(_unit)} received', helper: p.sizeOf(_unit) > 1 ? '${packCount(p.smallUnit, p.sizeOf(_unit))} in each' : null),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _cost,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: mono,
          decoration: deco('Cost per $costUnit', helper: p.noCost ? 'Leave blank if not known yet.' : 'A new cost updates the product.'),
          onChanged: (_) => setState(() {}),
        ),
        if (ready) ...[
          const SizedBox(height: 12),
          Text(
            'Adds ${packCount(p.isSack ? 'sack' : p.smallUnit, units)}${cost == null ? '' : ', worth ${peso((cost * units / (p.hasPacks ? p.bigSize : 1)).round())}'}.',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: ready ? () => Navigator.pop(context, (units, cost)) : null, child: const Text('Add to stock')),
      ],
    );
  }
}
