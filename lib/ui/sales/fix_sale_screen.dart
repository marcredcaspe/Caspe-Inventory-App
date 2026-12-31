import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/sales_repo.dart';
import '../../state/app_state.dart';
import '../inventory/sack_sheets.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// Correct a sale. The first version stays in the history.
class FixSaleScreen extends StatefulWidget {
  const FixSaleScreen({super.key, required this.sale, required this.items});
  final Sale sale;
  final List<SaleItem> items;

  @override
  State<FixSaleScreen> createState() => _FixSaleScreenState();
}

class _FixSaleScreenState extends State<FixSaleScreen> {
  late final List<FixLine> _lines = [for (final i in widget.items) FixLine(item: i, qty: i.qty, unitPriceC: i.unitPriceC)];
  late final List<TextEditingController> _qty = [
    for (final i in widget.items) TextEditingController(text: i.unit == 'kilo' ? (i.qty / 1000).toString() : '${i.soldQty}')
  ];
  late final List<TextEditingController> _price = [for (final i in widget.items) TextEditingController(text: money(i.unitPriceC).replaceAll(',', ''))];
  late String _method = widget.sale.paymentMethod;
  late final _ref = TextEditingController(text: widget.sale.paymentRef ?? '');
  String _reason = fixReasons.first;
  final _note = TextEditingController();
  bool _busy = false;

  int get _newTotal => _lines.fold(0, (sum, l) => sum + (l.qty > 0 ? l.totalC : 0));
  int get _newProfit => _lines.fold(0, (sum, l) => sum + (l.qty > 0 ? l.profitC : 0));

  void _read(int i) {
    final l = _lines[i];
    final n = parseInt(_qty[i].text);
    final q = l.item.unit == 'kilo' ? parseKgToGrams(_qty[i].text) : (n == null ? null : n * l.item.packSize);
    final p = parseMoney(_price[i].text);
    setState(() {
      l.qty = q ?? 0;
      if (p != null) l.unitPriceC = p;
    });
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    if (_lines.every((l) => l.qty <= 0)) {
      toast(context, 'A sale needs at least one line. To cancel the whole sale, void it instead.', error: true);
      return;
    }
    final uid = storeUserId(context);
    if (uid == null) return;
    if (_method == 'gcash' && _ref.text.trim().isNotEmpty) {
      final used = await s.sales.gcashUsed(_ref.text.trim(), exceptId: widget.sale.id);
      if (!mounted) return;
      if (used != null) {
        toast(context, 'This GCash payment was already used on receipt ${used.receiptNo}.', error: true);
        return;
      }
    }
    // Extra kilos come out of the open sack, the same as in a new sale.
    final extra = <String, int>{};
    for (final i in widget.items) {
      if (i.unit == 'kilo') extra[i.productId] = (extra[i.productId] ?? 0) - i.qty;
    }
    for (final l in _lines) {
      if (l.item.unit == 'kilo' && l.qty > 0) extra[l.item.productId] = (extra[l.item.productId] ?? 0) + l.qty;
    }
    for (final e in extra.entries) {
      if (e.value <= 0) continue;
      if (!await kilosReady(context, e.key, e.value, free: (now) => now.stockGrams)) return;
      if (!mounted) return;
    }
    setState(() => _busy = true);
    await s.sales.fixSale(
      widget.sale,
      _lines,
      paymentMethod: _method,
      paymentRef: _ref.text.trim().isEmpty ? null : _ref.text.trim(),
      reason: _reason,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      userId: uid,
    );
    await s.changed();
    if (!mounted) return;
    toast(context, '${widget.sale.receiptNo} fixed successfully');
    Navigator.pop(context);
  }

  String _unitLabel(SaleItem i) => switch (i.pack ?? i.unit) {
        'kilo' => 'Kilos',
        'sack' => 'Sacks',
        'box' => 'Boxes of ${i.packSize}',
        'bottle' => 'Bottles of ${i.packSize} ml',
        'ml' => 'Ml',
        'strip' => 'Strips of ${i.packSize}', // sold before 1.4
        _ => 'Pieces',
      };

  @override
  Widget build(BuildContext context) {
    final sale = widget.sale;
    Widget change(String label, int before, int after) {
      final diff = after - before;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 13, color: C.text2)),
          Row(children: [
            Text(peso(before), style: monoStyle(size: 14, color: C.text2).copyWith(decoration: TextDecoration.lineThrough)),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, size: 16, color: C.text3)),
            Text(peso(after), style: monoStyle(size: 16, weight: FontWeight.w600)),
          ]),
          if (diff != 0)
            Text(diff < 0 ? '${peso(-diff)} less' : '${peso(diff)} more',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: diff < 0 ? C.bad : C.ok)),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text('Fix ${sale.receiptNo}'), backgroundColor: C.surface),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Text('Sold ${dateTimeLabel(sale.createdAt)} for ${peso(sale.totalC)}',
              style: const TextStyle(color: C.text2)),
          const SizedBox(height: 16),
          for (var i = 0; i < _lines.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Panel(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(_lines[i].item.productName, style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _qty[i],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: mono,
                        decoration: deco(_unitLabel(_lines[i].item),
                            helper: _lines[i].qty != _lines[i].item.qty ? 'Was ${_lines[i].item.unit == 'kilo' ? kg(_lines[i].item.qty) : _lines[i].item.soldQty}' : '0 removes the line'),
                        onChanged: (_) => _read(i),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _price[i],
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: mono,
                        decoration: deco(_lines[i].item.unit == 'kilo' ? 'Price per kg' : (_lines[i].item.pack == null ? 'Price' : 'Price per ${_lines[i].item.pack}'),
                            helper: _lines[i].unitPriceC != _lines[i].item.unitPriceC ? 'Was ${peso(_lines[i].item.unitPriceC)}' : null),
                        onChanged: (_) => _read(i),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(width: context.grow(110), child: Text(peso(_lines[i].qty > 0 ? _lines[i].totalC : 0), textAlign: TextAlign.right, style: monoStyle(weight: FontWeight.w600))),
                  ]),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              const ButtonSegment(value: 'cash', label: Text('Cash')),
              const ButtonSegment(value: 'gcash', label: Text('GCash')),
              // Card is no longer taken; it shows only on an old sale that used it.
              if (sale.paymentMethod == 'card') const ButtonSegment(value: 'card', label: Text('Card')),
            ],
            selected: {_method},
            onSelectionChanged: (v) => setState(() => _method = v.first),
          ),
          if (_method != 'cash') ...[
            const SizedBox(height: 12),
            TextField(controller: _ref, decoration: deco(_method == 'gcash' ? 'GCash reference' : 'Card reference')),
          ],
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _reason,
            decoration: deco('Reason (required)', helper: 'Shows in the sale history and in Reports.'),
            items: [for (final r in fixReasons) DropdownMenuItem(value: r, child: Text(r))],
            onChanged: (v) => setState(() => _reason = v ?? _reason),
          ),
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: deco('Note (optional)')),
          const SizedBox(height: 16),
          Panel(
            accentTop: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const H2('What this changes'),
              change('This sale', sale.totalC, _newTotal),
              change('Profit from this sale', sale.profitC, _newProfit),
              if (_lines.any((l) => l.item.noCost))
                const Text('Items with no cost yet are not in profit.', style: TextStyle(fontSize: 13, color: C.info)),
              const Text('Stock moves by the difference in quantities. A reprinted receipt will say Corrected.',
                  style: TextStyle(fontSize: 13, color: C.info)),
            ]),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _save,
            style: FilledButton.styleFrom(backgroundColor: C.rose600, minimumSize: Size.fromHeight(context.grow(56))),
            icon: const Icon(Icons.check),
            label: const Text('Save the fix'),
          ),
        ]),
      ),
    );
  }
}
