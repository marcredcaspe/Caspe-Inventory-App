import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/catalog_repo.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'import_screen.dart';
import 'prices_screen.dart';
import 'product_form_screen.dart';
import 'product_screen.dart';
import 'sacks_screen.dart';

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
    return DataView<(FilterData, List<Product>)>(
      deps: [_filter.search, _filter.categoryId, _filter.brandId, _filter.animal],
      load: () async => (await FilterData.load(s), await s.catalog.products(_filter)),
      builder: (context, data) {
        final (fd, products) = data;
        return LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 900;
          return ListView.builder(
            padding: EdgeInsets.all(wide ? 32 : 16),
            itemCount: products.length + 1,
            itemBuilder: (context, i) {
              if (i > 0) {
                final p = products[i - 1];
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
              }
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  const Expanded(child: H1('Inventory')),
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
                          leadingIcon: const Icon(Icons.upload_file), onPressed: () => _open(const ImportScreen()), child: const Text('Import products or stock')),
                    ],
                  ),
                ]),
                const SizedBox(height: 16),
                FilterBar(
                  filter: _filter,
                  categories: fd.categories,
                  brands: fd.brands,
                  noBrandCount: fd.noBrandCount,
                  onChanged: (f) => setState(() => _filter = f),
                ),
                const SizedBox(height: 16),
                if (products.isEmpty)
                  _filter.isEmpty
                      ? emptyState('No products yet.', action: 'Import from Excel', onAction: () => _open(const ImportScreen()))
                      : emptyState('No products match these filters.', icon: Icons.search_off)
                else ...[
                  Text('${count(products.length)} product${products.length == 1 ? '' : 's'}', style: const TextStyle(color: C.text2)),
                  const SizedBox(height: 8),
                  if (wide) _header(),
                ],
              ]);
            },
          );
        });
      },
    );
  }

  Widget _header() => const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(children: [
          Expanded(flex: 4, child: Text('Product', style: labelStyle)),
          Expanded(flex: 3, child: Text('In stock', style: labelStyle)),
          Expanded(flex: 2, child: Text('Cost', style: labelStyle)),
          Expanded(flex: 2, child: Text('Price', style: labelStyle)),
          Expanded(flex: 2, child: Text('Profit', style: labelStyle)),
          Expanded(flex: 2, child: Text('Per kilo', style: labelStyle)),
          Expanded(flex: 2, child: Text('Profit per kilo', style: labelStyle)),
          SizedBox(width: 24),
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
      Expanded(flex: 3, child: stockStatus(p)),
      Expanded(flex: 2, child: Text(peso(p.costC), style: m(C.text2))),
      Expanded(flex: 2, child: Text(peso(p.priceC), style: m())),
      Expanded(flex: 2, child: Text(peso(p.profitPerUnitC), style: m(C.wine900).copyWith(fontWeight: FontWeight.w600))),
      Expanded(flex: 2, child: Text(p.canSellKilo ? peso(p.kiloPriceC!) : '', style: m())),
      Expanded(flex: 2, child: Text(p.canSellKilo ? peso(p.profitPerKgC) : '', style: m(C.wine900))),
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
              p.isSack
                  ? '${peso(p.priceC)}/sack (+${peso(p.profitPerUnitC)})${p.canSellKilo ? ' · ${peso(p.kiloPriceC!)}/kg (+${peso(p.profitPerKgC)})' : ''}'
                  : '${peso(p.priceC)} (+${peso(p.profitPerUnitC)})',
              style: monoStyle(size: 13, color: C.text2),
            ),
          ]),
        ),
        const Icon(Icons.chevron_right, color: C.text2),
      ]);
}
