import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../inventory/import_screen.dart';
import '../widgets.dart';
import 'cart_panel.dart';
import 'sale_tabs.dart';
import 'pack_sheet.dart';
import 'unit_sheet.dart';

/// Find products by search, category, animal and brand; tap to add; pay.
class SellScreen extends StatefulWidget {
  const SellScreen({super.key});

  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  ProductFilter _filter = const ProductFilter();

  Future<void> _tap(Product p) async {
    final s = context.read<AppState>();
    if (p.isSack) {
      await showUnitSheet(context, p);
    } else if (p.sellUnits.length > 1) {
      await showPackSheet(context, p);
    } else {
      s.addToCart(p, unit: 'piece', qty: 1);
    }
  }

  Future<(FilterData, List<Product>)> _load(AppState s) async {
    return (await FilterData.load(s), await s.catalog.products(_filter));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 900;
      final list = DataView<(FilterData, List<Product>)>(
        deps: [_filter.search, _filter.categoryId, _filter.brandId, _filter.animal],
        load: () => _load(s),
        builder: (context, data) {
          final (fd, products) = data;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (s.manualMode)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Panel(
                  color: C.infoBg,
                  child: Row(children: [
                    const Icon(Icons.edit_note, color: C.info),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                          'Adding a missed sale for ${s.manualAt == null ? 'now' : dateTimeLabel(s.manualAt!)}. It will be marked as added by hand.',
                          style: const TextStyle(color: C.info, fontWeight: FontWeight.w600)),
                    ),
                    TextButton(onPressed: s.clearCart, child: const Text('Cancel')),
                  ]),
                ),
              ),
            FilterBar(
              filter: _filter,
              categories: fd.categories,
              brands: fd.brands,
              noBrandCount: fd.noBrandCount,
              onChanged: (f) => setState(() => _filter = f),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: products.isEmpty
                  ? (_filter.isEmpty
                      ? emptyState('No products yet.', action: 'Import from Excel', onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ImportScreen())))
                      : emptyState('No products match these filters.', icon: Icons.search_off))
                  : GridView.builder(
                      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: wide ? 240 : 200,
                        // Room for the name, two prices and the stock line. Grows with the device's text size.
                        mainAxisExtent: 28 + MediaQuery.textScalerOf(context).scale(128),
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: products.length,
                      itemBuilder: (context, i) => _Tile(product: products[i], inCart: s.cart.any((l) => l.product.id == products[i].id), onTap: () => _tap(products[i])),
                    ),
            ),
          ]);
        },
      );

      if (wide) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(32, 24, 16, 24), child: list)),
          Container(
            width: 380,
            decoration: const BoxDecoration(color: C.surface, border: Border(left: BorderSide(color: C.borderSubtle))),
            child: const CartPanel(),
          ),
        ]);
      }
      return Column(children: [
        Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: list)),
        if (s.hasOpenSales) const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: SaleTabs()),
        if (s.cart.isNotEmpty)
          Material(
            color: C.rose600,
            child: InkWell(
              onTap: () => showModalBottomSheet(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => const FractionallySizedBox(heightFactor: 0.9, child: CartPanel()),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Row(children: [
                  Expanded(
                    child: Text('${s.nameOf(s.sale)}, ${itemsText(s.cart.length)}',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 12),
                  Text('Pay ${peso(s.cartTotalC)}', style: monoStyle(size: 18, weight: FontWeight.w600, color: Colors.white)),
                  const Icon(Icons.chevron_right, color: Colors.white),
                ]),
              ),
            ),
          ),
      ]);
    });
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.product, required this.inCart, required this.onTap});
  final Product product;
  final bool inCart;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = product;
    return Material(
      color: inCart ? C.blush : C.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: inCart ? C.wine700 : C.borderSubtle, width: inCart ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (p.isSack) ...[
              Text('${peso(p.priceC)} / sack', maxLines: 1, overflow: TextOverflow.ellipsis, style: monoStyle(size: 14, weight: FontWeight.w600)),
              if (p.canSellKilo) Text('${peso(p.kiloPriceC!)} / kg', maxLines: 1, overflow: TextOverflow.ellipsis, style: monoStyle(size: 13, color: C.text2)),
            ] else ...[
              Text('${peso(p.priceC)}${p.hasPacks ? ' / piece' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: monoStyle(size: 14, weight: FontWeight.w600)),
              if (p.sellUnits.length > 1)
                Text(p.boxPriceC != null && p.boxSize != null ? '${peso(p.boxPriceC!)} / box' : '${peso(p.stripPriceC!)} / strip',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: monoStyle(size: 13, color: C.text2)),
            ],
            const SizedBox(height: 4),
            stockStatus(p, compact: true),
          ]),
        ),
      ),
    );
  }
}
