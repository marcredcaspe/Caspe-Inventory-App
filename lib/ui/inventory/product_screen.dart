import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'correct_stock.dart';
import 'product_form_screen.dart';
import 'record_loss_screen.dart';
import 'restock_dialog.dart';
import 'sack_sheets.dart';
import 'sack_trail_screen.dart';
import '../text_scale.dart';

class _ProductData {
  _ProductData(this.product, this.moves);
  final Product? product;
  final List<Movement> moves;
}

const _moveLabels = {
  'initial': 'Starting stock',
  'restock': 'Restock',
  'sale': 'Sale',
  'open_sack': 'Opened a sack',
  'loss': 'Loss',
  'count': 'Closing count',
  'correction': 'Sale fixed',
  'void': 'Sale voided',
  'adjust': 'Adjustment',
};

/// One product: stock, prices, profit, actions and the stock history.
class ProductScreen extends StatefulWidget {
  const ProductScreen({super.key, required this.productId});
  final String productId;

  @override
  State<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends State<ProductScreen> {
  String get productId => widget.productId;
  int _limit = 30;

  Future<void> _undo(BuildContext context, AppState s, Product p, Movement m) async {
    if (m.type == 'restock') {
      final yes = await confirm(context,
          title: 'Undo this restock?',
          body: '${p.isSack ? packCount('sack', m.units) : p.packWords(m.units)} added ${dateTimeLabel(m.createdAt)} will be taken back out of stock. '
              'If the cost was wrong too, change it with Edit.',
          yes: 'Undo it');
      if (!yes || !context.mounted) return;
    }
    final uid = storeUserId(context);
    if (uid == null) return;
    final done = await s.stock.undo(productId, m, userId: uid);
    await s.changed();
    if (!context.mounted) return;
    toast(context, !done ? 'This was already undone.' : (m.type == 'loss' ? 'Loss undone successfully' : 'Restock undone successfully'), error: !done);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Product'), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<_ProductData>(
          deps: [_limit],
          load: () async => _ProductData(await s.catalog.product(productId), await s.stock.movements(productId, limit: _limit)),
          builder: (context, d) {
            final p = d.product;
            if (p == null) return emptyState('This product was not found.');
            final figs = [
              Fig(label: 'In stock', value: p.isSack ? '${p.stockUnits} + ${kg(p.stockGrams)}' : '${p.stockUnits}', sub: p.isSack
                  ? 'sacks + open kilos · low at ${p.lowLevel}'
                  : p.hasPacks
                      ? '${p.isMl ? 'ml' : 'pieces'}, or ${p.packWords(p.stockUnits)} · low at ${p.packWords(p.lowLevel)}'
                      : '${p.isMl ? 'ml' : 'pieces'} · low at ${p.lowLevel}', size: 24),
              Fig(label: 'Cost', value: p.noCost ? 'Not known yet' : peso(p.costC), sub: p.noCost ? 'sales are recorded, not counted as profit' : p.isSack ? 'a sack · ${peso(p.costPerKgC)} a kilo' : (p.packCostC == null ? 'per ${p.smallUnit}' : 'per ${p.smallUnit} · ${peso(p.packCostC!)} a ${p.bigPack}'), size: 24),
              Fig(label: p.isSack ? 'Profit per sack' : 'Profit per ${p.smallUnit}', value: p.noCost ? 'No cost yet' : peso(p.profitPerUnitC), sub: 'sells at ${peso(p.priceC)}', size: 24, highlight: !p.canSellKilo),
              if (p.canSellKilo) Fig(label: 'Profit per kilo', value: p.noCost ? 'No cost yet' : peso(p.profitPerKgC), sub: 'sells at ${peso(p.kiloPriceC!)}', size: 24, highlight: true),
              for (final u in p.sellUnits.skip(1))
                if (!p.isSack)
                  Fig(label: 'Profit per $u', value: p.noCost ? 'No cost yet' : peso(p.priceOf(u)! - p.costOfUnits(p.sizeOf(u))), sub: '${packCount(p.smallUnit, p.sizeOf(u))}, sells at ${peso(p.priceOf(u)!)}', size: 24),
            ];
            return ListView(padding: const EdgeInsets.all(20), children: [
              Row(children: [
                if (p.animal == 'pigs') ...[const PigSticker(size: 48), const SizedBox(width: 12)],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: C.wine900)),
                    Text(
                      [p.code, p.brandName ?? 'No brand', p.categoryName ?? '', if (p.animal != null) animalLabel(p.animal), if (p.isSack) '${kg(p.sackWeightG ?? 0)} sack']
                          .join(' · '),
                      style: const TextStyle(color: C.text2),
                    ),
                    if (p.noCost) const Padding(padding: EdgeInsets.only(top: 4), child: noCostChip),
                    if (!p.active) const Padding(padding: EdgeInsets.only(top: 4), child: StatusChip('Hidden from selling', kind: ChipKind.warn)),
                  ]),
                ),
                OutlinedButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductFormScreen(product: p))),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
              ]),
              const SizedBox(height: 16),
              Panel(padding: EdgeInsets.zero, child: Wrap(children: [for (final f in figs) SizedBox(width: context.grow(240), child: f)])),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 12, children: [
                if (p.isSack)
                  FilledButton(onPressed: () => openSackSheet(context, p), child: const Text('Open a new sack')),
                OutlinedButton.icon(onPressed: () => showRestock(context, p), icon: const Icon(Icons.add_box_outlined), label: const Text('Restock')),
                OutlinedButton.icon(
                    onPressed: () => showCorrectStock(context, p), icon: const Icon(Icons.fact_check_outlined), label: const Text('Correct the stock')),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RecordLossScreen(product: p))),
                  icon: const Icon(Icons.trending_down),
                  label: const Text('Record a loss'),
                ),
                if (p.isSack)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SackTrailScreen(productId: p.id))),
                    icon: const Icon(Icons.scale_outlined),
                    label: const Text('Open sack trail'),
                  ),
              ]),
              const SizedBox(height: 20),
              Panel(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const H2('Stock history'),
                  const SizedBox(height: 8),
                  if (d.moves.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No stock changes yet.')),
                  for (final m in d.moves)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: context.grow(130), child: Text(dateTimeLabel(m.createdAt), style: monoStyle(size: 12, color: C.text2))),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(_moveLabels[m.type] ?? m.type, style: const TextStyle(fontWeight: FontWeight.w600)),
                            if ((m.reason ?? '').isNotEmpty || (m.note ?? '').isNotEmpty)
                              Text([m.reason, m.note].where((x) => (x ?? '').isNotEmpty).join(' · '), style: const TextStyle(fontSize: 13, color: C.text2)),
                          ]),
                        ),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                          if (m.units != 0)
                            Text('${m.units > 0 ? '+' : '-'}${packCount(p.isSack ? 'sack' : (p.isMl ? 'ml' : 'pc'), m.units.abs())}',
                                style: monoStyle(size: 13, color: m.units > 0 ? C.ok : C.ink)),
                          if (m.grams != 0)
                            Text('${m.grams > 0 ? '+' : '-'}${kg(m.grams.abs())}', style: monoStyle(size: 13, color: m.grams > 0 ? C.ok : C.ink)),
                          if (m.undone)
                            const Text('Undone', style: TextStyle(fontSize: 13, color: C.text2))
                          else if (m.type == 'loss' || m.type == 'restock')
                            TextButton(onPressed: () => _undo(context, s, p, m), child: const Text('Undo')),
                        ]),
                      ]),
                    ),
                  if (d.moves.length >= _limit)
                    TextButton(onPressed: () => setState(() => _limit += 60), child: const Text('Show older')),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }
}
