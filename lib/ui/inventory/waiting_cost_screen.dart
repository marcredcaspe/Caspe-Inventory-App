import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'product_form_screen.dart';

/// After a first cost is saved: asks whether it also counts for what was already sold.
Future<void> offerPastSales(BuildContext context, List<String> productIds) async {
  if (productIds.isEmpty) return;
  final s = context.read<AppState>();
  final waiting = await s.sales.waitingC(productIds);
  if (waiting == 0 || !context.mounted) return;
  final yes = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: const Text('Use this cost for past sales too?'),
      content: Text('${peso(waiting)} was sold before the cost was known. With this cost, the app can work out the profit of those sales '
          'and add it to the days they were sold.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Only from now on')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use it for past sales')),
      ],
    ),
  );
  if (yes != true) return;
  await s.sales.applyCost(productIds);
  await s.changed();
  if (context.mounted) toast(context, 'Past sales updated successfully');
}

/// Asks for one category, or all. Null when closed without a choice.
Future<(String?, String)?> pickCategory(BuildContext context, String title) async {
  final cats = await context.read<AppState>().catalog.categories(includeHidden: true);
  if (!context.mounted) return null;
  return showDialog<(String?, String)>(
    context: context,
    builder: (ctx) => SimpleDialog(title: Text(title), children: [
      SimpleDialogOption(onPressed: () => Navigator.pop(ctx, (null, 'All categories')), child: const Text('All categories')),
      for (final c in cats) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, (c.id, c.name)), child: Text(c.name)),
    ]),
  );
}

/// Products whose cost is not known, and what was sold of them. Their sales are
/// in the sales totals and never in profit.
class WaitingCostScreen extends StatefulWidget {
  const WaitingCostScreen({super.key});

  @override
  State<WaitingCostScreen> createState() => _WaitingCostScreenState();
}

class _WaitingCostScreenState extends State<WaitingCostScreen> {
  String? _categoryId;
  bool _busy = false;

  Future<(List<Product>, Map<String, int>)> _load(AppState s) async {
    final sold = await s.sales.waitingByProduct();
    final products = await s.catalog.needCost(sold.keys);
    products.sort((a, b) => (sold[b.id] ?? 0).compareTo(sold[a.id] ?? 0));
    return (products, sold);
  }

  Future<void> _use(Product p, int waiting) async {
    final s = context.read<AppState>();
    final yes = await confirm(context,
        title: 'Use the cost for past sales?',
        body: '${p.name} now costs ${peso(p.packCostC ?? p.costC)} a ${p.isSack ? 'sack' : (p.hasPacks ? p.bigPack : p.smallUnit)}. '
            'The ${peso(waiting)} sold before will use this cost, and its profit goes to the days it was sold.',
        yes: 'Use this cost');
    if (!yes || !mounted) return;
    setState(() => _busy = true);
    try {
      await s.sales.applyCost([p.id]);
      await s.changed();
      if (mounted) toast(context, 'Past sales of ${p.name} updated successfully');
    } catch (e) {
      if (mounted) showProblem(context, 'Nothing was changed. ${plainError(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('No cost yet'), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<(List<Product>, Map<String, int>)>(
          load: () => _load(s),
          builder: (context, data) {
            final (all, sold) = data;
            final cats = {for (final p in all) p.categoryId: p.categoryName ?? 'No category'};
            final picked = cats.containsKey(_categoryId) ? _categoryId : null;
            final shown = all.where((p) => picked == null || p.categoryId == picked).toList();
            final total = shown.fold<int>(0, (sum, p) => sum + (sold[p.id] ?? 0));
            return ListView(padding: const EdgeInsets.all(20), children: [
              Text('${peso(total)} sold, waiting for a cost', style: monoStyle(size: 24, weight: FontWeight.w600, color: C.wine900)),
              const SizedBox(height: 4),
              const Text('These sales are in your sales totals, but not in profit. Add the cost when you know it.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 16),
              if (cats.length > 1) ...[
                Wrap(spacing: 8, runSpacing: 8, children: [
                  ChoiceChip(label: const Text('All'), selected: picked == null, selectedColor: C.blush, onSelected: (_) => setState(() => _categoryId = null)),
                  for (final c in cats.entries)
                    ChoiceChip(label: Text(c.value), selected: picked == c.key, selectedColor: C.blush, onSelected: (_) => setState(() => _categoryId = c.key)),
                ]),
                const SizedBox(height: 16),
              ],
              if (shown.isEmpty) emptyState('Every product has a cost.', icon: Icons.check_circle_outline),
              for (final p in shown)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    child: Wrap(spacing: 16, runSpacing: 8, alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${p.code} · ${p.brandName ?? 'No brand'} · ${p.categoryName ?? ''}', style: const TextStyle(fontSize: 13, color: C.text2)),
                        Text((sold[p.id] ?? 0) == 0 ? 'Not sold yet' : '${peso(sold[p.id]!)} sold', style: monoStyle(size: 14)),
                      ]),
                      if (p.noCost)
                        FilledButton(
                          onPressed: _busy ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductFormScreen(product: p))),
                          child: const Text('Add the cost'),
                        )
                      else
                        OutlinedButton(onPressed: _busy ? null : () => _use(p, sold[p.id] ?? 0), child: Text('Use its cost, ${peso(p.packCostC ?? p.costC)}')),
                    ]),
                  ),
                ),
            ]);
          },
        ),
      ),
    );
  }
}
