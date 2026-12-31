import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'waiting_cost_screen.dart';
import '../text_scale.dart';

class _Edit {
  _Edit(this.p)
      : cost = TextEditingController(text: p.noCost ? '' : _txt(p.packCostC ?? p.costC)),
        box = TextEditingController(text: p.boxPriceC == null ? '' : _txt(p.boxPriceC!)),
        price = TextEditingController(text: _txt(p.priceC)),
        kilo = TextEditingController(text: p.kiloPriceC == null ? '' : _txt(p.kiloPriceC!));
  final Product p;
  final TextEditingController cost, price, kilo, box;
  late final size = TextEditingController(text: '${p.boxSize ?? ''}');

  static String _txt(int c) => money(c).replaceAll(',', '');

  /// What is typed: the cost of a sack, a piece, or the biggest pack.
  int get typedCostC {
    final typed = parseMoney(cost.text) ?? 0;
    return typed > 0 ? typed : (p.packCostC ?? p.costC);
  }

  /// Still no cost: nothing on file and nothing typed.
  bool get noCost => p.noCost && typedCostC == 0;
  int get costC => p.hasPacks ? (typedCostC / p.bigSize).round() : typedCostC;

  /// Pieces in a box, or ml in a bottle. Typed here only while the product has none.
  int? get boxSize => p.boxSize ?? (parseInt(size.text) ?? 0).clamp(0, 1000000).toInt().nullIfZero;
  bool get _newBox => p.boxSize == null && size.text.trim().isNotEmpty;
  int? get boxC => box.text.trim().isEmpty ? p.boxPriceC : (parseMoney(box.text) ?? p.boxPriceC);
  int get _boxCostC => p.hasPacks ? typedCostC : costC * (boxSize ?? 1);
  bool get _costChanged => typedCostC != (p.packCostC ?? p.costC);
  int get priceC => parseMoney(price.text) ?? p.priceC;
  int? get kiloC => kilo.text.trim().isEmpty ? p.kiloPriceC : (parseMoney(kilo.text) ?? p.kiloPriceC);
  int get costKgC => (p.sackWeightG ?? 0) == 0 ? 0 : (costC * 1000 / p.sackWeightG!).round();

  bool get changed => _costChanged || priceC != p.priceC || kiloC != p.kiloPriceC || boxC != p.boxPriceC || _newBox;
  String? get problem {
    if (priceC < costC) return 'Price is below cost';
    if (p.canSellKilo && (kiloC ?? 0) < costKgC) return 'Kilo price is below ${peso(costKgC)}/kg cost';
    final big = p.bigPack;
    if (p.boxSize == null && size.text.trim().isNotEmpty && (boxSize ?? 0) < 2) return 'Type how many ${p.isMl ? 'ml' : 'pieces'} are in a $big';
    if (boxC != null && boxSize == null) return 'Add how many ${p.isMl ? 'ml' : 'pieces'} are in a $big';
    if (_newBox && boxC == null && !p.isMl) return 'Add the price per box too';
    if (boxSize != null && boxC != null && boxC! < _boxCostC) return '${p.isMl ? 'Bottle' : 'Box'} price is below ${peso(_boxCostC)} cost';
    return null;
  }

  List<PriceChange> changes() => [
        if (_costChanged) PriceChange(productId: p.id, field: 'cost', oldC: p.noCost ? null : p.costC, newC: costC, packCostC: p.hasPacks ? typedCostC : null),
        if (priceC != p.priceC) PriceChange(productId: p.id, field: 'price', oldC: p.priceC, newC: priceC),
        if (kiloC != p.kiloPriceC && kiloC != null) PriceChange(productId: p.id, field: 'kilo_price', oldC: p.kiloPriceC, newC: kiloC!),
        if (boxC != p.boxPriceC && boxC != null) PriceChange(productId: p.id, field: 'box_price', oldC: p.boxPriceC, newC: boxC!),
      ];

  /// The box size to save, for a product that had none.
  (String, int)? get newBox => _newBox ? (p.id, boxSize!) : null;
}

extension on int {
  int? get nullIfZero => this == 0 ? null : this;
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
  bool _noCostOnly = false;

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
    final boxes = [for (final e in edits) if (e.newBox != null) e.newBox!];
    if (changes.isEmpty && boxes.isEmpty) return;
    setState(() => _busy = true);
    await s.catalog.updatePrices(changes, boxSizes: boxes, userId: s.user!.id);
    await s.changed();
    if (!mounted) return;
    await offerPastSales(context, [for (final e in edits) if (e.p.noCost && !e.noCost) e.p.id]);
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
            if (_noCostOnly && !r.p.noCost) return false;
            final q = _search.toLowerCase();
            return q.isEmpty ||
                r.p.name.toLowerCase().contains(q) ||
                r.p.code.toLowerCase().contains(q) ||
                (r.p.brandName ?? '').toLowerCase().contains(q);
          }).toList();
    final noCostCount = rows?.where((r) => r.p.noCost).length ?? 0;
    final changedCount = rows?.where((r) => r.changed).length ?? 0;

    Widget field(TextEditingController c, String label, {bool enabled = true}) => SizedBox(
          width: context.grow(130),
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
                if (noCostCount > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        label: Text('No cost yet ($noCostCount)'),
                        selected: _noCostOnly,
                        selectedColor: C.blush,
                        onSelected: (v) => setState(() => _noCostOnly = v),
                      ),
                    ),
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
                              field(r.cost, 'Cost / ${r.p.isSack ? 'sack' : (r.p.hasPacks ? r.p.bigPack : r.p.smallUnit)}'),
                              field(r.price, 'Price / ${r.p.isSack ? 'sack' : r.p.smallUnit}'),
                              if (!r.p.isSack) ...[
                                field(r.size, r.p.isMl ? 'Ml in a bottle' : 'Pieces in a box', enabled: r.p.boxSize == null),
                                field(r.box, 'Price / ${r.p.bigPack}'),
                              ],
                              if (r.p.isSack) field(r.kilo, 'Price / kg', enabled: r.p.soldByKilo),
                            ]),
                            const SizedBox(height: 6),
                            Text(
                              r.noCost ? 'No cost yet, so no profit is counted' : 'Profit ${peso(r.priceC - r.costC)}${r.p.isSack ? '/sack' : '/${r.p.smallUnit}'}'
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
                    style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                    child: Text(changedCount == 0 ? 'No changes yet' : 'Save $changedCount change${changedCount == 1 ? '' : 's'}'),
                  ),
                ),
              ]),
      ),
    );
  }
}
