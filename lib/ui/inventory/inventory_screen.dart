import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../excel_export.dart';
import '../widgets.dart';
import 'import_screen.dart';
import 'prices_screen.dart';
import 'product_form_screen.dart';
import 'product_screen.dart';
import 'sacks_screen.dart';
import 'waiting_cost_screen.dart';
import '../text_scale.dart';

/// Products by category and brand, with stock in sacks plus open kilos.
class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen> {
  // Inventory also lists hidden products, so they can be shown them again.
  ProductFilter _filter = const ProductFilter(includeHidden: true);

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    if (s.inventoryFilter != null) {
      _filter = s.inventoryFilter!;
      s.inventoryFilter = null;
    }
    return DataView<(FilterData, List<Product>)>(
      deps: [_filter.search, _filter.categoryId, _filter.brandId, _filter.animal, _filter.noCost, _filter.low, _filter.out],
      load: () async => (await FilterData.load(s), await s.catalog.products(_filter)),
      builder: (context, data) {
        final (fd, products) = data;
        return LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= context.grow(840); // seven columns side by side
          // The product count and column names stay in place while the list scrolls.
          final scale = MediaQuery.textScalerOf(context).scale(20) / 20;
          return CustomScrollView(slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(wide ? 32 : 16, wide ? 32 : 16, wide ? 32 : 16, 8),
              sliver: SliverToBoxAdapter(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: H1('Inventory'))),
                    FilledButton(onPressed: () => _open(const ProductFormScreen()), child: const Text('Add product')),
                    const SizedBox(width: 4),
                    MenuAnchor(
                      builder: (context, menu, _) => IconButton(
                        tooltip: 'More inventory actions',
                        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                        icon: const Icon(Icons.more_vert),
                      ),
                      menuChildren: [
                        MenuItemButton(leadingIcon: const Icon(Icons.scale_outlined), onPressed: () => _open(const SacksScreen()), child: const Text('Open sacks')),
                        MenuItemButton(leadingIcon: const Icon(Icons.sell_outlined), onPressed: () => _open(const PricesScreen()), child: const Text('Update prices')),
                        MenuItemButton(
                            leadingIcon: const Icon(Icons.hourglass_empty), onPressed: () => _open(const WaitingCostScreen()), child: const Text('Products with no cost yet')),
                        MenuItemButton(leadingIcon: const Icon(Icons.table_view_outlined), onPressed: () => exportInventory(context), child: const Text('Save inventory to Excel')),
                        MenuItemButton(
                            leadingIcon: const Icon(Icons.upload_file), onPressed: () => _open(const ImportScreen()), child: const Text('Import products from Excel')),
                      ],
                    ),
                  ]),
                  const SizedBox(height: 16),
                  FilterBar(
                    filter: _filter,
                    categories: fd.categories,
                    brands: fd.brands,
                    noBrandCount: fd.noBrandCount,
                    noCostCount: fd.noCostCount,
                    lowCount: fd.low,
                    outCount: fd.out,
                    compact: c.maxHeight < context.grow(620) || c.maxWidth < 600,
                    onChanged: (f) => setState(() => _filter = f),
                  ),
                ]),
              ),
            ),
            if (products.isEmpty)
              SliverToBoxAdapter(
                child: _filter.isEmpty
                    ? emptyState('No products yet.', action: 'Import from Excel', onAction: () => _open(const ImportScreen()))
                    : emptyState('No products match these filters.', icon: Icons.search_off),
              )
            else ...[
              SliverPersistentHeader(
                pinned: true,
                delegate: PinnedHeader(
                  height: (wide ? 84 : 48) * (scale < 1 ? 1 : scale),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: wide ? 32 : 16),
                    child: Column(children: [
                      SizedBox(
                        height: context.grow(48),
                        child: Row(children: [
                          Expanded(
                            child: Text('${count(products.length)} product${products.length == 1 ? '' : 's'}',
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: C.text2)),
                          ),
                          if (!_filter.isEmpty) ...[
                            const StatusChip('Filters on', kind: ChipKind.accent, icon: Icons.filter_alt),
                            TextButton(onPressed: () => setState(() => _filter = const ProductFilter(includeHidden: true)), child: const Text('Clear')),
                          ],
                        ]),
                      ),
                      if (wide) Expanded(child: _header()),
                    ]),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 0, wide ? 32 : 16, 32),
                sliver: SliverList.builder(
                  itemCount: products.length,
                  itemBuilder: (context, i) {
                    final p = products[i];
                    return Material(
                      color: C.surface,
                      child: InkWell(
                        onTap: () => _open(ProductScreen(productId: p.id)),
                        child: Container(
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.borderSubtle))),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          child: wide ? _wideRow(p) : _narrowRow(p),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ]);
        });
      },
    );
  }

  Widget _header() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          const Expanded(flex: 4, child: Text('Product', style: labelStyle)),
          const Expanded(flex: 3, child: Text('In stock', style: labelStyle)),
          const Expanded(flex: 2, child: Text('Cost', style: labelStyle)),
          const Expanded(flex: 2, child: Text('Price', style: labelStyle)),
          const Expanded(flex: 2, child: Text('Profit', style: labelStyle)),
          const Expanded(flex: 2, child: Text('Kilo or box', style: labelStyle)),
          const Expanded(flex: 2, child: Text('Its profit', style: labelStyle)),
          SizedBox(width: context.grow(24)),
        ]),
      );

  Widget _name(Product p) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(child: Text(p.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: p.active ? C.ink : C.text3))),
          if (!p.active) const Padding(padding: EdgeInsets.only(left: 8), child: StatusChip('Hidden', kind: ChipKind.quiet)),
        ]),
        Text(
          [p.brandName ?? 'No brand', p.categoryName ?? '', if (p.animal != null) animalLabel(p.animal), if (p.isSack) kg(p.sackWeightG ?? 0)]
              .join(' · '),
          style: const TextStyle(fontSize: 13, color: C.text2),
        ),
      ]);

  Widget _wideRow(Product p) {
    TextStyle m([Color c = C.ink]) => monoStyle(size: 14, color: c);
    return Row(children: [
      Expanded(flex: 4, child: _name(p)),
      Expanded(flex: 3, child: Padding(padding: const EdgeInsets.only(right: 8), child: Align(alignment: Alignment.centerLeft, child: stockStatus(p)))),
      Expanded(flex: 2, child: p.noCost ? const Align(alignment: Alignment.centerLeft, child: noCostChip) : Text(peso(p.costC), style: m(C.text2))),
      Expanded(flex: 2, child: Text(peso(p.priceC), style: m())),
      Expanded(flex: 2, child: Text(p.noCost ? '' : peso(p.profitPerUnitC), style: m(C.wine900).copyWith(fontWeight: FontWeight.w600))),
      Expanded(
          flex: 2,
          child: Text(p.canSellKilo ? '${peso(p.kiloPriceC!)}/kg' : (p.boxPriceC == null ? '' : '${peso(p.boxPriceC!)}/${p.bigPack}'),
              style: m().copyWith(fontSize: 13))),
      Expanded(
          flex: 2,
          child: Text(
              p.noCost
                  ? ''
                  : p.canSellKilo
                      ? peso(p.profitPerKgC)
                      : (p.boxPriceC == null ? '' : peso(p.boxPriceC! - p.costOfUnits(p.bigSize))),
              style: m(C.wine900))),
      const Icon(Icons.chevron_right, color: C.text2),
    ]);
  }

  Widget _narrowRow(Product p) => Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _name(p),
            const SizedBox(height: 4),
            stockStatus(p),
            const SizedBox(height: 2),
            Text(
              [
                '${peso(p.priceC)}/${p.isSack ? 'sack' : p.smallUnit}${p.noCost ? '' : ' (+${peso(p.profitPerUnitC)})'}',
                if (p.canSellKilo) '${peso(p.kiloPriceC!)}/kg${p.noCost ? '' : ' (+${peso(p.profitPerKgC)})'}',
                if (p.hasPacks && p.boxPriceC != null) '${peso(p.boxPriceC!)}/${p.bigPack}',
              ].join(' · '),
              style: monoStyle(size: 13, color: C.text2),
            ),
            if (p.noCost) const Padding(padding: EdgeInsets.only(top: 4), child: noCostChip),
          ]),
        ),
        const Icon(Icons.chevron_right, color: C.text2),
      ]);
}
