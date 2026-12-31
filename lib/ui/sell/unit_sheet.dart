import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../inventory/sack_sheets.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// Sell a feed by the whole sack or by the kilo. Both prices are shown side by side.
Future<void> showUnitSheet(BuildContext context, Product p) {
  return showFormSheet<void>(context, _UnitSheet(product: p));
}

class _UnitSheet extends StatefulWidget {
  const _UnitSheet({required this.product});
  final Product product;

  @override
  State<_UnitSheet> createState() => _UnitSheetState();
}

class _UnitSheetState extends State<_UnitSheet> {
  late Product _p = widget.product;
  late String _unit = widget.product.canSellKilo && widget.product.stockUnits <= 0 && widget.product.stockGrams > 0 ? 'kilo' : 'sack';
  int _sacks = 1;
  final _kg = TextEditingController();
  bool _busy = false;

  int? get _grams => parseKgToGrams(_kg.text);

  int get _total {
    final p = _p;
    if (_unit == 'sack') return p.priceC * _sacks;
    final g = _grams ?? 0;
    return ((p.kiloPriceC ?? 0) * g / 1000).round();
  }

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  /// Records the opened sack first, so the kilos sold come out of a real sack.
  Future<void> _openSack() async {
    final s = context.read<AppState>();
    if (!await openSackSheet(context, _p)) return;
    final fresh = await s.catalog.product(_p.id);
    if (fresh != null && mounted) setState(() => _p = fresh);
  }

  Future<void> _add() async {
    final s = context.read<AppState>();
    var p = _p;
    if (_unit == 'sack') {
      s.addToCart(p, unit: 'sack', qty: _sacks);
    } else {
      final g = _grams;
      if (g == null || g <= 0) return;
      // A missed sale already happened, so it is saved as it was.
      if (!s.manualMode) {
        setState(() => _busy = true);
        final ok = await kilosReady(context, p.id, g, free: s.openLeft);
        final fresh = await s.catalog.product(p.id);
        if (!mounted) return;
        setState(() {
          _busy = false;
          if (fresh != null) _p = fresh;
        });
        if (!ok) return;
        p = _p;
      }
      s.addToCart(p, unit: 'kilo', qty: g);
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final kiloOk = p.canSellKilo;
    final perKgOfSack = (p.sackWeightG ?? 0) > 0 ? (p.priceC * 1000 / p.sackWeightG!).round() : 0;
    final grams = _grams;
    final kgError = _unit == 'kilo' && _kg.text.isNotEmpty && (grams == null || grams <= 0) ? 'Type the kilos as a number' : null;
    // Kilos in any open sale come out of the same open sack, and sacks out of the same pile.
    final s = context.watch<AppState>();
    final openG = s.openLeft(p);
    final sacksHeld = s.promised(p.id, kilo: false);
    final fewSacks = _unit == 'sack' && _sacks > p.stockUnits - sacksHeld;
    final notEnough = _unit == 'kilo' && (openG <= 0 || (grams ?? 0) > openG);
    final canAdd = _unit == 'sack' ? _sacks > 0 : (grams != null && grams > 0);

    Widget priceCard(String value, String label, String sub, bool on, VoidCallback? tap) => Expanded(
          child: Material(
            color: on ? C.blush : C.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: on ? C.wine900 : C.borderInput, width: on ? 2 : 1),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: tap,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Caps(label),
                  const SizedBox(height: 4),
                  Text(value, style: monoStyle(size: 22, weight: FontWeight.w600, color: C.wine900)),
                  Text(sub, style: const TextStyle(fontSize: 13, color: C.text2)),
                ]),
              ),
            ),
          ),
        );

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
          priceCard(peso(p.priceC), 'Whole sack', '${kg(p.sackWeightG ?? 0)} · ${peso(perKgOfSack)} a kilo', _unit == 'sack',
              () => setState(() => _unit = 'sack')),
          const SizedBox(width: 12),
          if (kiloOk)
            priceCard('${peso(p.kiloPriceC!)}/kg', 'By the kilo', '${kg(p.stockGrams)} open now', _unit == 'kilo',
                () => setState(() => _unit = 'kilo'))
          else
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text('Not sold by the kilo. Turn it on in the product page.', style: TextStyle(fontSize: 13, color: C.text2)),
              ),
            ),
        ]),
        const SizedBox(height: 16),
        if (_unit == 'sack')
          Row(children: [
            const Text('Sacks', style: TextStyle(fontWeight: FontWeight.w600)),
            const Spacer(),
            IconButton.outlined(
              onPressed: _sacks > 1 ? () => setState(() => _sacks--) : null,
              icon: const Icon(Icons.remove),
              tooltip: 'One less sack',
            ),
            SizedBox(width: context.grow(64), child: Center(child: Text('$_sacks', style: monoStyle(size: 24, weight: FontWeight.w600)))),
            IconButton.outlined(onPressed: () => setState(() => _sacks++), icon: const Icon(Icons.add), tooltip: 'One more sack'),
          ])
        else ...[
          TextField(
            controller: _kg,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: monoStyle(size: 22),
            decoration: deco('Kilos', error: kgError, suffix: const Padding(padding: EdgeInsets.all(14), child: Text('kg'))),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final q in ['0.25', '0.5', '1', '2', '5', '10'])
              ActionChip(label: Text('$q kg'), onPressed: () => setState(() => _kg.text = q)),
          ]),
          if (notEnough) ...[
            const SizedBox(height: 12),
            Panel(
              color: C.warnBg,
              child: Row(children: [
                Expanded(
                  child: Text(
                      p.stockGrams <= 0
                          ? 'No open sack is recorded.${p.stockUnits > 0 ? '' : ' There are no full sacks left to open.'}'
                          : openG <= 0
                              ? 'Your open sales already need all ${kg(p.stockGrams)} that is open.'
                              : 'Only ${kg(openG)} is open${openG < p.stockGrams ? ' after your open sales' : ''}. ${p.stockUnits > 0 ? 'Did you open a new sack?' : 'There are no full sacks left to open.'}',
                      style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
                ),
                if (p.stockUnits > 0) ...[
                  const SizedBox(width: 12),
                  FilledButton(onPressed: _openSack, child: const Text('Open a sack')),
                ],
              ]),
            ),
          ],
          if (p.kiloPriceC != null && perKgOfSack > 0 && perKgOfSack < p.kiloPriceC!)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('A whole sack works out cheaper: ${peso(perKgOfSack)} a kilo against ${peso(p.kiloPriceC!)}.',
                  style: const TextStyle(fontSize: 13, color: C.info)),
            ),
        ],
        if (fewSacks) ...[
          const SizedBox(height: 12),
          Text(
              p.stockUnits - sacksHeld <= 0
                  ? 'None left in stock. This saves it as a reservation, to hand over when the stock arrives.'
                  : sacksHeld > 0
                  ? 'Only ${count(p.stockUnits)} in stock, and ${count(sacksHeld)} already in your open sales.'
                  : 'Only ${count(p.stockUnits)} in stock.',
              style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: canAdd && !_busy ? _add : null,
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(56))),
          child: Text('Add ${peso(_total)} to the cart'),
        ),
      ]),
    );
  }
}
