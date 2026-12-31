import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../sell/receipt_screen.dart';
import '../widgets.dart';
import 'sack_sheets.dart';
import '../text_scale.dart';

const _trailLabels = {
  'initial': 'Starting stock',
  'open_sack': 'Opened a sack',
  'sale': 'Sold',
  'loss': 'Loss',
  'count': 'Closing count',
  'correction': 'Sale fixed',
  'void': 'Sale voided',
  'adjust': 'Adjusted',
};

/// Everything that went in and out of one product's open sack, with the weight the
/// system expected after each step. Tap a sale to see or fix its receipt.
class SackTrailScreen extends StatefulWidget {
  const SackTrailScreen({super.key, required this.productId});
  final String productId;

  @override
  State<SackTrailScreen> createState() => _SackTrailScreenState();
}

class _SackTrailScreenState extends State<SackTrailScreen> {
  int _limit = 60;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Open sack trail'), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<(Product, List<TrailLine>)?>(
          deps: [_limit],
          load: () async {
            final p = await s.catalog.product(widget.productId);
            return p == null ? null : (p, await s.sacks.trail(p, limit: _limit));
          },
          builder: (context, data) {
            if (data == null) return emptyState('This product was not found.');
            final (p, lines) = data;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.grow(860)),
                child: ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: lines.length + 2,
                  itemBuilder: (context, i) {
                    if (i == 0) return _head(p, lines.isEmpty);
                    if (i <= lines.length) return _line(lines[i - 1]);
                    if (lines.length < _limit) return const SizedBox(height: 24);
                    return Center(child: TextButton(onPressed: () => setState(() => _limit += 100), child: const Text('Show older')));
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _head(Product p, bool none) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(p.name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: C.wine900)),
        const SizedBox(height: 10),
        SackLevel(product: p, width: 180),
        const SizedBox(height: 4),
        Text('${p.stockUnits} full sack${p.stockUnits == 1 ? '' : 's'} besides this one', style: const TextStyle(color: C.text2)),
        const SizedBox(height: 16),
        Wrap(spacing: 12, runSpacing: 8, children: [
          FilledButton(onPressed: () => weighSheet(context, p), child: const Text('Weigh this sack')),
          OutlinedButton(onPressed: () => openSackSheet(context, p), child: const Text('Open a new sack')),
        ]),
        const SizedBox(height: 24),
        if (none)
          emptyState('No kilos have gone in or out yet.', icon: Icons.scale_outlined)
        else
          Row(children: [
            const Expanded(child: Text('What happened', style: labelStyle)),
            SizedBox(width: context.grow(90), child: const Text('Change', textAlign: TextAlign.right, style: labelStyle)),
            SizedBox(width: context.grow(100), child: const Text('Then open', textAlign: TextAlign.right, style: labelStyle)),
          ]),
        const SizedBox(height: 4),
        const Divider(height: 1),
      ]);

  Widget _line(TrailLine l) {
    final sale = l.saleId;
    final detail = [
      if ((l.reason ?? '').isNotEmpty && l.reason != _trailLabels[l.type]) l.reason!,
      if ((l.note ?? '').isNotEmpty) l.note!,
    ].join('. ');
    return Column(children: [
      InkWell(
        onTap: sale == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiptScreen(saleId: sale))),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${_trailLabels[l.type] ?? l.type}${detail.isEmpty ? '' : ': $detail'}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: sale == null ? C.ink : C.wine700)),
                Text(dateTimeLabel(l.at), style: const TextStyle(fontSize: 13, color: C.text2)),
              ]),
            ),
            SizedBox(
              width: context.grow(90),
              child: Text('${l.grams > 0 ? '+' : '-'}${kg(l.grams.abs())}',
                  textAlign: TextAlign.right, style: monoStyle(size: 14, color: l.grams > 0 ? C.ok : C.ink)),
            ),
            SizedBox(
              width: context.grow(100),
              child: Text(kg(l.balanceG),
                  textAlign: TextAlign.right, style: monoStyle(size: 14, weight: FontWeight.w600, color: l.balanceG < 0 ? C.bad : C.ink)),
            ),
          ]),
        ),
      ),
      const Divider(height: 1),
    ]);
  }
}
