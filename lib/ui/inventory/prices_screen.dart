import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';

class _Edit {
  _Edit(this.p)
      : cost = TextEditingController(text: _txt(p.packCostC ?? p.costC)),
        strip = TextEditingController(text: p.stripPriceC == null ? '' : _txt(p.stripPriceC!)),
        box = TextEditingController(text: p.boxPriceC == null ? '' : _txt(p.boxPriceC!)),
        price = TextEditingController(text: _txt(p.priceC)),
        kilo = TextEditingController(text: p.kiloPriceC == null ? '' : _txt(p.kiloPriceC!));
  final Product p;
  final TextEditingController cost, price, kilo, strip, box;

  static String _txt(int c) => money(c).replaceAll(',', '');

  /// What is typed: the cost of a sack, a piece, or the biggest pack.
  int get typedCostC => parseMoney(cost.text) ?? p.packCostC ?? p.costC;
  int get costC => p.hasPacks ? (typedCostC / p.bigSize).round() : typedCostC;
  int? get stripC => strip.text.trim().isEmpty ? p.stripPriceC : (parseMoney(strip.text) ?? p.stripPriceC);
  int? get boxC => box.text.trim().isEmpty ? p.boxPriceC : (parseMoney(box.text) ?? p.boxPriceC);
  int _costOf(int pieces) => (typedCostC * pieces / p.bigSize).round();
  bool get _costChanged => typedCostC != (p.packCostC ?? p.costC);
  int get priceC => parseMoney(price.text) ?? p.priceC;
  int? get kiloC => kilo.text.trim().isEmpty ? p.kiloPriceC : (parseMoney(kilo.text) ?? p.kiloPriceC);
  int get costKgC => (p.sackWeightG ?? 0) == 0 ? 0 : (costC * 1000 / p.sackWeightG!).round();

  bool get changed => _costChanged || priceC != p.priceC || kiloC != p.kiloPriceC || stripC != p.stripPriceC || boxC != p.boxPriceC;
  String? get problem {
    if (priceC < costC) return 'Price is below cost';
    if (p.canSellKilo && (kiloC ?? 0) < costKgC) return 'Kilo price is below ${peso(costKgC)}/kg cost';
    if (p.stripSize != null && stripC != null && stripC! < _costOf(p.stripSize!)) return 'Strip price is below ${peso(_costOf(p.stripSize!))} cost';
    if (p.boxSize != null && boxC != null && boxC! < _costOf(p.boxSize!)) return 'Box price is below ${peso(_costOf(p.boxSize!))} cost';
    return null;
  }

  List<PriceChange> changes() => [
        if (_costChanged) PriceChange(productId: p.id, field: 'cost', oldC: p.costC, newC: costC, packCostC: p.hasPacks ? typedCostC : null),
        if (priceC != p.priceC) PriceChange(productId: p.id, field: 'price', oldC: p.priceC, newC: priceC),
        if (kiloC != p.kiloPriceC && kiloC != null) PriceChange(productId: p.id, field: 'kilo_price', oldC: p.kiloPriceC, newC: kiloC!),
        if (stripC != p.stripPriceC && stripC != null) PriceChange(productId: p.id, field: 'strip_price', oldC: p.stripPriceC, newC: stripC!),
        if (boxC != p.boxPriceC && boxC != null) PriceChange(productId: p.id, field: 'box_price', oldC: p.boxPriceC, newC: boxC!),
      ];
}

/// Change costs and prices for many products at once.
class PricesScreen extends StatefulWidget {
  const PricesScreen({super.key});

  @override
  State<PricesScreen> createState() => _PricesScreenState();
}

class _PricesScreenState extends State<PricesScreen> {
  List<_Edit>? _rows;
  String _search = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().catalog.products().then((ps) {
      if (mounted) setState(() => _rows = [for (final p in ps) _Edit(p)]);
    });
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final edits = _rows!.where((r) => r.changed).toList();
    final bad = edits.where((r) => r.problem != null).toList();
    if (bad.isNotEmpty) {
      toast(context, '${bad.first.p.name}: ${bad.first.problem}.', error: true);
      return;
    }
    final changes = [for (final e in edits) ...e.changes()];
    if (changes.isEmpty) return;
    setState(() => _busy = true);
    await s.catalog.updatePrices(changes, userId: s.user!.id);
    await s.changed();
    if (!mounted) return;
    toast(context, 'Prices of ${edits.length} product${edits.length == 1 ? '' : 's'} updated successfully');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final shown = rows == null
        ? <_Edit>[]
        : rows.where((r) {
            final q = _search.toLowerCase();
            return q.isEmpty ||
                r.p.name.toLowerCase().contains(q) ||
                r.p.code.toLowerCase().contains(q) ||
                (r.p.brandName ?? '').toLowerCase().contains(q);
          }).toList();
    final changedCount = rows?.where((r) => r.changed).length ?? 0;

    Widget field(TextEditingController c, String label, {bool enabled = true}) => SizedBox(
          width: 130,
          child: TextField(
            controller: c,
            enabled: enabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: mono,
            decoration: deco(label),
            onChanged: (_) => setState(() {}),
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Update prices'), backgroundColor: C.surface),
      body: SafeArea(
        child: rows == null
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: TextField(
                    decoration: deco('Search by name, code or brand', prefix: const Icon(Icons.search)),
                    onChanged: (v) => setState(() => _search = v.trim()),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Text('Past sales keep the price they were sold at. Every change is kept in price history.',
                      style: TextStyle(fontSize: 13, color: C.text2)),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.all(20),
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final r = shown[i];
                      final problem = r.changed ? r.problem : null;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Panel(
                          color: r.changed ? C.blush : C.surface,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(r.p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                            Text('${r.p.code} · ${r.p.brandName ?? 'No brand'}${r.p.isSack ? ' · ${kg(r.p.sackWeightG ?? 0)}' : ''}',
                                style: const TextStyle(fontSize: 13, color: C.text2)),
                            const SizedBox(height: 8),
                            Wrap(spacing: 12, runSpacing: 12, children: [
                              field(r.cost, r.p.isSack ? 'Cost / sack' : (r.p.hasPacks ? 'Cost / ${r.p.bigPack}' : 'Cost')),
                              field(r.price, r.p.isSack ? 'Price / sack' : (r.p.hasPacks ? 'Price / piece' : 'Price')),
                              if (r.p.stripSize != null) field(r.strip, 'Price / strip'),
                              if (r.p.boxSize != null) field(r.box, 'Price / box'),
                              if (r.p.isSack) field(r.kilo, 'Price / kg', enabled: r.p.soldByKilo),
                            ]),
                            const SizedBox(height: 6),
                            Text(
                              'Profit ${peso(r.priceC - r.costC)}${r.p.isSack ? '/sack' : (r.p.hasPacks ? '/piece' : '')}'
                              '${r.p.canSellKilo ? ' · ${peso((r.kiloC ?? 0) - r.costKgC)}/kg' : ''}',
                              style: monoStyle(size: 13, color: C.wine900),
                            ),
                            if (problem != null) ...[const SizedBox(height: 6), StatusChip(problem, kind: ChipKind.bad)],
                          ]),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: FilledButton(
                    onPressed: changedCount == 0 || _busy ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    child: Text(changedCount == 0 ? 'No changes yet' : 'Save $changedCount change${changedCount == 1 ? '' : 's'}'),
                  ),
                ),
              ]),
      ),
    );
  }
}
