import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/sack_repo.dart';
import '../../data/stock_repo.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// What to do with a gap between the system and the scale.
class GapChoice {
  const GapChoice(this.outcome, [this.reason]);
  final GapOutcome outcome;
  final String? reason;

  /// A small shortage is serving waste. Anything bigger is left open to trace,
  /// so a missed sale is never written off as a loss by default.
  static GapChoice suggest(int diffG, int allowanceG) =>
      diffG < 0 && diffG.abs() <= allowanceG ? const GapChoice(GapOutcome.loss, servingWaste) : const GapChoice(GapOutcome.later);

  @override
  bool operator ==(Object other) => other is GapChoice && other.outcome == outcome && other.reason == reason;
  @override
  int get hashCode => Object.hash(outcome, reason);
}

/// Shows the gap and asks where it went. Says plainly whether a loss is recorded.
class GapPicker extends StatelessWidget {
  const GapPicker({super.key, required this.product, required this.diffG, required this.choice, required this.onChanged});

  final Product product;
  final int diffG;
  final GapChoice choice;
  final ValueChanged<GapChoice> onChanged;

  @override
  Widget build(BuildContext context) {
    final short = diffG < 0;
    final g = diffG.abs();
    final options = <(String, GapChoice)>[
      ('Find out later', const GapChoice(GapOutcome.later)),
      if (short) ...[
        if (product.canSellKilo) ('A sale was not rung up', const GapChoice(GapOutcome.missedSale)),
        for (final r in const [servingWaste, ...lossReasons]) (r, GapChoice(GapOutcome.loss, r)),
      ] else
        ('Keep the extra', const GapChoice(GapOutcome.accept)),
    ];
    final result = switch (choice.outcome) {
      GapOutcome.later => 'No loss is recorded. It goes to Differences, where you can trace it.',
      GapOutcome.loss when product.noCost => 'Recorded as a loss. Its cost is not known yet, so no money is counted.',
      GapOutcome.loss => 'Recorded as a loss: ${peso(product.costOfGrams(g))} at cost.',
      GapOutcome.missedSale => 'Adds a missed cash sale of ${kg(g)} for ${peso(((product.kiloPriceC ?? 0) * g / 1000).round())}. Not a loss.',
      GapOutcome.accept => 'Stock goes up by ${kg(g)}.',
    };
    return Panel(
      color: C.canvas,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(short ? '${kg(g)} less than the system says' : '${kg(g)} more than the system says',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: short ? C.bad : C.info)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (label, value) in options)
            ChoiceChip(label: Text(label), selected: choice == value, selectedColor: C.blush, onSelected: (_) => onChanged(value)),
        ]),
        const SizedBox(height: 10),
        Text(result, style: const TextStyle(color: C.ink)),
      ]),
    );
  }
}

/// Opens the "Open a new sack" sheet. Returns true when a sack was opened.
Future<bool> openSackSheet(BuildContext context, Product p) async {
  if (p.stockUnits <= 0) {
    await showProblem(context, noSacks(p.name));
    return false;
  }
  return await showFormSheet<bool>(context, _OpenSackSheet(product: p)) ?? false;
}

/// Opens the "Weigh this sack" sheet. Returns true when a weight was saved.
Future<bool> weighSheet(BuildContext context, Product p) async => await showFormSheet<bool>(context, _WeighSheet(product: p)) ?? false;

/// Kilos can only come out of a sack that is open. When [needG] is more than what is
/// free, this asks to open a new sack (or to weigh the old one, if the count is wrong)
/// and asks again until there is enough. Returns false when the person stops.
/// [free] says how much is free, given the product as it is now.
Future<bool> kilosReady(BuildContext context, String productId, int needG, {required int Function(Product now) free}) async {
  final s = context.read<AppState>();
  while (true) {
    final now = await s.catalog.product(productId);
    if (!context.mounted) return false;
    if (now == null) return true; // deleted since it was sold: there is no sack to open
    final openG = free(now);
    if (needG <= openG) return true;
    final weigh = await showDialog<bool>(context: context, builder: (ctx) => _NotEnoughOpen(product: now, needG: needG, openG: openG));
    if (weigh == null || !context.mounted) return false;
    final done = weigh ? await weighSheet(context, now) : await openSackSheet(context, now);
    if (!done || !context.mounted) return false;
  }
}

/// Pops true to weigh the old sack, false to open a new one.
class _NotEnoughOpen extends StatelessWidget {
  const _NotEnoughOpen({required this.product, required this.needG, required this.openG});
  final Product product;
  final int needG;
  final int openG;

  @override
  Widget build(BuildContext context) {
    final p = product;
    final sacks = p.stockUnits > 0;
    final others = openG < p.stockGrams;
    final left = openG <= 0
        ? (others ? 'Your other open sales already need all the ${p.name} that is open.' : 'No ${p.name} is open.')
        : 'Only ${kg(openG)} of ${p.name} is open${others ? ', after your other open sales' : ''}.';
    return AlertDialog(
      scrollable: true,
      title: Text(sacks ? 'Open a new sack first' : 'Not enough ${p.name}', style: const TextStyle(color: C.wine900, fontWeight: FontWeight.w600)),
      content: Text(
          '$left You need ${kg(needG)}.\n\n'
          '${sacks ? '' : 'There are no full sacks left to open. If a delivery arrived, tap Restock on the product first.\n\n'}'
          'Does the old sack really have more? Tap "The count is wrong" and weigh it.',
          style: const TextStyle(fontSize: 16, height: 1.4)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('The count is wrong')),
        if (sacks) FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Open a new sack')),
      ],
    );
  }
}

class _OpenSackSheet extends StatefulWidget {
  const _OpenSackSheet({required this.product});
  final Product product;

  @override
  State<_OpenSackSheet> createState() => _OpenSackSheetState();
}

class _OpenSackSheetState extends State<_OpenSackSheet> {
  late final Product p = widget.product;
  late Leftovers _mode = p.stockGrams > 0 ? Leftovers.add : Leftovers.keep;
  late final _left = TextEditingController(text: p.stockGrams > 0 ? '${p.stockGrams / 1000}' : '0');
  GapChoice? _choice;
  bool _busy = false;

  @override
  void dispose() {
    _left.dispose();
    super.dispose();
  }

  int? get _found => switch (_mode) {
        Leftovers.keep => p.stockGrams,
        Leftovers.empty => 0,
        Leftovers.add => parseKgToGrams(_left.text),
      };

  Future<void> _save() async {
    final s = context.read<AppState>();
    final found = _found;
    if (found == null || found < 0) return;
    final choice = _choice ?? GapChoice.suggest(found - p.stockGrams, s.allowanceG);
    setState(() => _busy = true);
    try {
      await s.sacks.openSack(p, leftovers: _mode, leftoverG: found, outcome: choice.outcome, reason: choice.reason, userId: s.user!.id);
      await s.changed();
      if (!mounted) return;
      toast(context, 'Sack opened successfully. ${kg(found + (p.sackWeightG ?? 0))} is open now.');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, 'The sack was not opened. ${plainError(e)}', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final sackG = p.sackWeightG ?? 0;
    final found = _found;
    final diff = found == null ? 0 : found - p.stockGrams;
    final choice = _choice ?? GapChoice.suggest(diff, s.allowanceG);

    Widget option(Leftovers mode, String title, String sub, {Widget? extra}) {
      final on = _mode == mode;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: on ? C.blush : C.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: on ? C.wine900 : C.borderInput, width: on ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => setState(() {
              _mode = mode;
              _choice = null;
            }),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Icon(on ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: on ? C.wine900 : C.text2),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(sub, style: const TextStyle(fontSize: 13, color: C.text2)),
                  ]),
                ),
                if (on && extra != null) ...[const SizedBox(width: 12), extra],
              ]),
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Open a new sack', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: C.wine900)),
        Text('${p.name}, ${kg(sackG)}', style: const TextStyle(color: C.text2)),
        const SizedBox(height: 16),
        if (p.stockGrams != 0) ...[
          Text('The system says ${kg(p.stockGrams)} is left in the old sack.', style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          option(
            Leftovers.add,
            'Add the leftovers to the new sack',
            'Weigh them only if the number looks wrong.',
            extra: SizedBox(
              width: context.grow(120),
              child: TextField(
                controller: _left,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: mono,
                decoration: deco('Kilos', error: found == null || found < 0 ? 'Type kilos' : null),
                onChanged: (_) => setState(() => _choice = null),
              ),
            ),
          ),
          option(Leftovers.empty, 'The old sack is empty', 'Nothing was left over.'),
          option(Leftovers.keep, 'Just open a new sack', 'Leaves the old number as it is. Never records a loss.'),
          if (diff != 0) ...[
            const SizedBox(height: 4),
            GapPicker(product: p, diffG: diff, choice: choice, onChanged: (c) => setState(() => _choice = c)),
          ],
          const SizedBox(height: 12),
        ],
        if (found != null)
          Text('After this: ${p.stockUnits - 1} full sack${p.stockUnits - 1 == 1 ? '' : 's'} and ${kg(found + sackG)} open.',
              style: const TextStyle(color: C.text2)),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy || found == null || found < 0 ? null : _save,
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(56))),
          child: const Text('Open the sack'),
        ),
      ]),
    );
  }
}

class _WeighSheet extends StatefulWidget {
  const _WeighSheet({required this.product});
  final Product product;

  @override
  State<_WeighSheet> createState() => _WeighSheetState();
}

class _WeighSheetState extends State<_WeighSheet> {
  late final Product p = widget.product;
  final _kg = TextEditingController();
  GapChoice? _choice;
  bool _busy = false;

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  Future<void> _save(int found, GapChoice choice) async {
    final s = context.read<AppState>();
    setState(() => _busy = true);
    try {
      await s.sacks.recordWeight(p, found, outcome: choice.outcome, reason: choice.reason, userId: s.user!.id);
      await s.changed();
      if (!mounted) return;
      toast(context, 'Weight saved successfully');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      toast(context, 'The weight was not saved. ${plainError(e)}', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final found = _kg.text.trim().isEmpty ? null : parseKgToGrams(_kg.text);
    final diff = found == null ? 0 : found - p.stockGrams;
    final choice = _choice ?? GapChoice.suggest(diff, s.allowanceG);
    final bad = _kg.text.trim().isNotEmpty && (found == null || found < 0);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Weigh this sack', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: C.wine900)),
        Text('${p.name}. The system says ${kg(p.stockGrams)}.', style: const TextStyle(color: C.text2)),
        const SizedBox(height: 16),
        TextField(
          controller: _kg,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: monoStyle(size: 24),
          decoration: deco('Kilos on the scale', helper: 'Type what the scale says, without the container.', error: bad ? 'Type the kilos as a number' : null),
          onChanged: (_) => setState(() => _choice = null),
        ),
        if (found != null && !bad && diff != 0) ...[
          const SizedBox(height: 12),
          GapPicker(product: p, diffG: diff, choice: choice, onChanged: (c) => setState(() => _choice = c)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy
              ? null
              : () => found == null || bad ? showProblem(context, 'Type the kilos shown on the scale.') : _save(found, choice),
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(56))),
          child: const Text('Save the weight'),
        ),
      ]),
    );
  }
}
