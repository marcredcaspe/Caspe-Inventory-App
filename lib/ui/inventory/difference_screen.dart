import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/clues.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/stock_repo.dart';
import '../../state/app_state.dart';
import '../sell/receipt_screen.dart';
import '../widgets.dart';
import 'sack_trail_screen.dart';
import '../text_scale.dart';

class _DiffData {
  _DiffData(this.diff, this.product, this.sold, this.clues, this.steps);
  final Difference diff;
  final Product product;
  final List<SoldLine> sold;
  final List<Clue> clues;
  final List<Map<String, Object?>> steps;
}

const _stepLabels = {
  'loss': 'Recorded as a loss',
  'missed_sale': 'A missed sale was added',
  'sale_fixed': 'A wrong sale was fixed',
  'wrong_weight': 'The weight was wrong',
  'sack_opened': 'A sack was opened without recording it',
  'sack_undo': 'A sack was recorded as opened twice',
  'accept': 'The extra was kept',
};

/// One weight difference: likely causes, the sales behind it, and the ways to settle it.
class DifferenceScreen extends StatelessWidget {
  const DifferenceScreen({super.key, required this.id});
  final String id;

  Future<_DiffData?> _load(AppState s) async {
    final d = await s.sacks.difference(id);
    if (d == null) return null;
    final p = await s.catalog.product(d.productId);
    if (p == null) return null;
    final sold = await s.sacks.suspects(d);
    return _DiffData(d, p, sold, d.solved ? const [] : findClues(leftG: d.leftG, sackG: p.sackWeightG ?? 0, sold: sold), await s.sacks.steps(id));
  }

  void _receipt(BuildContext context, String saleId) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiptScreen(saleId: saleId)));

  Future<void> _solve(BuildContext context, _DiffData d, String kind) async {
    final s = context.read<AppState>();
    final r = await showFormSheet<(int, String?)>(context, _SolveSheet(data: d, kind: kind));
    if (r == null || !context.mounted) return;
    try {
      await s.sacks.solve(d.diff, kind: kind, grams: r.$1, reason: r.$2, userId: s.user!.id);
      await s.changed();
      if (context.mounted) toast(context, 'Difference updated successfully');
    } catch (e) {
      if (context.mounted) toast(context, 'This was not saved. ${plainError(e)}', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Weight difference'), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<_DiffData?>(
          load: () => _load(s),
          builder: (context, data) {
            if (data == null) return emptyState('This difference was not found.');
            final d = data.diff;
            final short = d.isShort;
            // More was sold by the kilo than was recorded as open, and then the sack was found empty.
            final oversold = d.expectedG < 0 && d.foundG == 0;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.grow(760)),
                child: ListView(padding: const EdgeInsets.all(20), children: [
                  Text(d.productName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  Text(oversold ? '${kg(-d.expectedG)} oversold' : '${kg(d.diffG.abs())} ${short ? 'missing' : 'extra'}',
                      style: TextStyle(fontSize: 40, height: 1.2, fontWeight: FontWeight.w600, color: short ? C.bad : C.info)),
                  Text(
                    d.expectedG < 0
                        ? 'The app recorded ${kg(-d.expectedG)} more sold by the kilo than was open. The real weight was then entered as ${kg(d.foundG)} on ${dateTimeLabel(d.createdAt)}. '
                            'Usually a sale was typed with too many kilos, or a sack was opened without recording it. '
                        : 'The system said ${kg(d.expectedG)} and the scale said ${kg(d.foundG)} on ${dateTimeLabel(d.createdAt)}. '
                    '${d.since == null ? 'It had not been checked before.' : 'It was last right on ${dateTimeLabel(d.since!)}.'}',
                    style: const TextStyle(color: C.text2),
                  ),
                  const SizedBox(height: 12),
                  if (d.solved)
                    const Align(alignment: Alignment.centerLeft, child: StatusChip('Explained', kind: ChipKind.ok))
                  else if (d.leftG != d.diffG)
                    Text('${kg(d.leftG.abs())} still to explain, worth ${peso(d.valueC)} at cost.', style: const TextStyle(fontWeight: FontWeight.w600))
                  else
                    Text('Worth ${peso(d.valueC)} at cost. Not counted as a loss.', style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (data.steps.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    for (final st in data.steps)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.check, color: C.ok),
                        title: Text('${_stepLabels[st['kind']] ?? st['kind']}: ${kg((st['grams'] as num).toInt())}'),
                        subtitle: Text([if (st['reason'] != null) st['reason'], dateTimeLabel(DateTime.parse(st['created_at'] as String))].join('. ')),
                        trailing: st['sale_id'] == null ? null : TextButton(onPressed: () => _receipt(context, st['sale_id'] as String), child: const Text('Receipt')),
                      ),
                  ],
                  if (!d.solved) ...[
                    if (data.clues.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      const H2('Likely causes'),
                      const SizedBox(height: 8),
                      for (final c in data.clues)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Panel(
                            color: C.blush,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(c.text),
                              const SizedBox(height: 8),
                              Wrap(spacing: 12, children: [
                                if (c.saleId != null) OutlinedButton(onPressed: () => _receipt(context, c.saleId!), child: const Text('Open that receipt')),
                                if (c.kind != 'sale_fixed') FilledButton(onPressed: () => _solve(context, data, c.kind), child: const Text('Yes, that is it')),
                              ]),
                            ]),
                          ),
                        ),
                    ],
                    const SizedBox(height: 24),
                    const H2('What happened?'),
                    const SizedBox(height: 4),
                    Panel(
                      padding: EdgeInsets.zero,
                      child: Column(children: [
                        if (short && data.product.canSellKilo)
                          _way(context, data, 'missed_sale', Icons.receipt_long_outlined, 'It was sold but not rung up', 'Adds the missed sale'),
                        _way(context, data, 'sale_fixed', Icons.edit_outlined, 'A sale was typed wrong', 'Fix or void it from the list below first'),
                        _way(context, data, 'wrong_weight', Icons.scale_outlined, 'The weight was typed or read wrong', 'Puts the old number back'),
                        if (short)
                          _way(context, data, 'loss', Icons.trending_down, 'It was lost', 'Rats, spills or spoilage. Comes off profit')
                        else ...[
                          _way(context, data, 'sack_opened', Icons.inventory_2_outlined, 'A sack was opened without recording it', 'Records it now'),
                          _way(context, data, 'accept', Icons.add, 'Keep the extra', 'The cause does not matter'),
                        ],
                      ]),
                    ),
                  ],
                  const SizedBox(height: 24),
                  H2('Sold by the kilo before this was found',
                      trailing: TextButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SackTrailScreen(productId: d.productId))),
                        child: const Text('Full trail'),
                      )),
                  if (data.sold.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No kilo sales were recorded in that time.')),
                  for (final x in data.sold)
                    InkWell(
                      onTap: () => _receipt(context, x.saleId),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(children: [
                          Expanded(child: Text(x.receiptNo, style: monoStyle(size: 14, weight: FontWeight.w600, color: C.wine700))),
                          Text(dateTimeLabel(x.at), style: const TextStyle(fontSize: 13, color: C.text2)),
                          SizedBox(width: context.grow(90), child: Text(kg(x.grams), textAlign: TextAlign.right, style: monoStyle(size: 14))),
                        ]),
                      ),
                    ),
                ]),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _way(BuildContext context, _DiffData d, String kind, IconData icon, String title, String sub) => ListTile(
        leading: Icon(icon, color: C.wine900),
        title: Text(title),
        subtitle: Text(sub),
        onTap: () => _solve(context, d, kind),
      );
}

/// Asks how many kilos this explains, and the reason when it is a loss.
class _SolveSheet extends StatefulWidget {
  const _SolveSheet({required this.data, required this.kind});
  final _DiffData data;
  final String kind;

  @override
  State<_SolveSheet> createState() => _SolveSheetState();
}

class _SolveSheetState extends State<_SolveSheet> {
  late final int _max = widget.data.diff.leftG.abs();
  late final _kg = TextEditingController(text: '${_max / 1000}');
  String _reason = servingWaste;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.data.product;
    final kind = widget.kind;
    final wholeSack = kind == 'sack_opened' || kind == 'sack_undo';
    final g = wholeSack ? _max : parseKgToGrams(_kg.text);
    final bad = g == null || g <= 0 || g > _max;
    final grams = g ?? 0;
    final effect = switch (kind) {
      'loss' when p.noCost => 'Stock goes down. Its cost is not known yet, so no money is counted.',
      'loss' => '${peso(p.costOfGrams(grams))} at cost comes off profit.',
      'missed_sale' => 'Adds a cash sale of ${peso(((p.kiloPriceC ?? 0) * grams / 1000).round())}, dated when the gap was found.',
      'sale_fixed' => 'Do this after fixing or voiding the wrong sale. Stock stays at the weight on the scale.',
      'wrong_weight' => 'Stock goes back to what the system said before.',
      'sack_opened' => 'Takes one full sack out of stock and adds ${kg(p.sackWeightG ?? 0)} to open kilos.',
      'sack_undo' => 'Puts one full sack back in stock.',
      _ => 'Stock stays at the weight on the scale.',
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(_stepLabels[kind] ?? kind, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: C.wine900)),
        const SizedBox(height: 16),
        if (!wholeSack)
          TextField(
            controller: _kg,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: monoStyle(size: 22),
            decoration: deco('Kilos this explains', helper: 'Lower it if only part of the gap has this cause.', error: bad ? 'Between 0 and ${kg(_max)}' : null),
            onChanged: (_) => setState(() {}),
          ),
        if (kind == 'loss') ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in const [servingWaste, ...lossReasons])
              ChoiceChip(label: Text(r), selected: _reason == r, selectedColor: C.blush, onSelected: (_) => setState(() => _reason = r)),
          ]),
        ],
        const SizedBox(height: 12),
        Text(effect, style: const TextStyle(color: C.text2)),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: bad ? null : () => Navigator.pop(context, (grams, kind == 'loss' ? _reason : null)),
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(56))),
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
