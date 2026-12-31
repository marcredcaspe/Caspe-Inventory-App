import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/stock_repo.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'restock_dialog.dart' show packLabel;
import '../text_scale.dart';

/// Record stock lost to rats, spills, damage or spoilage. Valued at cost.
class RecordLossScreen extends StatefulWidget {
  const RecordLossScreen({super.key, required this.product});
  final Product product;

  @override
  State<RecordLossScreen> createState() => _RecordLossScreenState();
}

class _RecordLossScreenState extends State<RecordLossScreen> {
  late final Product p = widget.product;
  late bool _openKilos = p.isSack && p.stockGrams > 0;
  late String _unit = p.countUnitsOrSack.last; // what the number counts
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _reason = lossReasons.first;
  bool _busy = false;

  int get _grams => _openKilos ? (parseKgToGrams(_amount.text) ?? 0) : 0;
  int get _units => _openKilos ? 0 : (parseInt(_amount.text) ?? 0) * p.sizeOf(_unit);
  int get _valueC => p.costOfUnits(_units) + p.costOfGrams(_grams);

  String? get _problem {
    if (_amount.text.trim().isEmpty) return null;
    if (_openKilos) {
      if (_grams <= 0) return 'Type how many kilos were lost.';
      if (_grams > p.stockGrams) return 'Only ${kg(p.stockGrams)} is open.';
    } else {
      if (_units <= 0) return 'Type how many were lost.';
      if (_units > p.stockUnits) return 'Only ${p.isSack ? p.stockUnits : p.packWords(p.stockUnits)} in stock.';
    }
    return null;
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final problem = _amount.text.trim().isEmpty ? 'Type how much was lost.' : _problem;
    if (problem != null) {
      showProblem(context, problem);
      return;
    }
    setState(() => _busy = true);
    final value = await s.stock.recordLoss(p,
        units: _units, grams: _grams, reason: _reason, note: _note.text.trim().isEmpty ? null : _note.text.trim(), userId: s.user!.id);
    await s.changed();
    if (!mounted) return;
    toast(context, p.noCost ? 'Loss recorded successfully' : 'Loss of ${peso(value)} recorded successfully');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final problem = _problem;
    final ready = _amount.text.trim().isNotEmpty && problem == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Record a loss'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(640)),
            child: ListView(padding: const EdgeInsets.all(20), children: [
              Text(p.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: C.wine900)),
              const SizedBox(height: 4),
              stockStatus(p),
              const SizedBox(height: 16),
              if (p.isSack) ...[
                const Text('What was lost?', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(value: true, label: const Text('From the open sack'), enabled: p.stockGrams > 0),
                    const ButtonSegment(value: false, label: Text('Whole sacks')),
                  ],
                  selected: {_openKilos},
                  onSelectionChanged: (v) => setState(() {
                    _openKilos = v.first;
                    _amount.clear();
                  }),
                ),
                const SizedBox(height: 16),
              ],
              if (p.hasPacks) ...[
                const Text('What was lost?', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, children: [
                  for (final u in p.countUnits.reversed)
                    ChoiceChip(label: Text(packLabel(u)), selected: _unit == u, selectedColor: C.blush, onSelected: (_) => setState(() => _unit = u)),
                ]),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: _amount,
                autofocus: true,
                keyboardType: TextInputType.numberWithOptions(decimal: _openKilos),
                style: mono.copyWith(fontSize: 20),
                decoration: deco(_openKilos ? 'Kilos lost' : '${packLabel(_unit)} lost',
                    error: problem, helper: _openKilos ? 'Weigh what is left if you can. 0.25 = 250 grams.' : null),
                onChanged: (_) => setState(() {}),
              ),
              if (_openKilos) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  for (final q in ['0.25', '0.5', '1', '2', '5'])
                    ActionChip(
                      label: Text('$q kg'),
                      onPressed: () => setState(() => _amount.text = q),
                    ),
                ]),
              ],
              const SizedBox(height: 16),
              const Text('Reason', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final r in lossReasons)
                  ChoiceChip(label: Text(r), selected: _reason == r, selectedColor: C.blush, onSelected: (_) => setState(() => _reason = r)),
              ]),
              const SizedBox(height: 12),
              TextField(controller: _note, decoration: deco('Note (optional)')),
              const SizedBox(height: 16),
              Panel(
                color: C.badBg,
                child: Row(children: [
                  const Icon(Icons.trending_down, color: C.bad),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(p.noCost ? 'Money lost: not known, no cost yet' : 'Money lost: ${peso(ready ? _valueC : 0)}', style: monoStyle(size: 16, weight: FontWeight.w600, color: C.bad)),
                      const Text('Counted at cost. It comes off profit in Reports, under Losses.', style: TextStyle(fontSize: 13, color: C.ink)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _save,
                style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                child: const Text('Record loss'),
              ),
              const SizedBox(height: 8),
              const Text('You can undo a loss from the product\'s stock history.',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: C.text2)),
            ]),
          ),
        ),
      ),
    );
  }
}
