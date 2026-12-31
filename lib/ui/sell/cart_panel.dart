import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../inventory/sack_sheets.dart';
import '../widgets.dart';
import 'change_price.dart';
import 'checkout_screen.dart';
import 'sale_tabs.dart';
import '../text_scale.dart';

/// The open sales, then the one on screen: its lines, total, and the Charge button.
class CartPanel extends StatelessWidget {
  const CartPanel({super.key});

  Future<void> _editKilos(BuildContext context, AppState s, CartLine l) async {
    final ctl = TextEditingController(text: (l.qty / 1000).toString());
    final grams = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Kilos of ${l.product.name}'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: monoStyle(size: 20),
          decoration: deco('Kilos'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 0), child: const Text('Remove')),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseKgToGrams(ctl.text)), child: const Text('Save')),
        ],
      ),
    );
    if (grams == null || !context.mounted) return;
    if (grams <= 0) {
      _remove(context, s, l);
    } else {
      if (!s.manualMode && grams > l.qty && !await kilosReady(context, l.product.id, grams, free: (now) => s.openLeft(now, except: l))) return;
      s.setQty(l, grams);
    }
  }

  void _remove(BuildContext context, AppState s, CartLine l) {
    final undo = s.removeLine(l);
    toast(context, '${l.product.name} removed', undo: undo);
  }

  Widget _swipe(Alignment side) => Container(
        color: C.badBg,
        alignment: side,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: const Text('Remove', style: TextStyle(color: C.bad, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    String unitText(CartLine l) {
      switch (l.unit) {
        case 'kilo':
          return '${kg(l.qty)} at ${peso(l.unitPriceC)}/kg';
        case 'sack':
          return '${l.qty} sack${l.qty == 1 ? '' : 's'} at ${peso(l.unitPriceC)}';
        case 'strip': // a sale left open before 1.4
        case 'box':
        case 'bottle':
          return '${packCount(l.unit, l.qty)} of ${l.packSize}${l.unit == 'bottle' ? ' ml' : ''} at ${peso(l.unitPriceC)}';
        case 'ml':
          return '${l.qty} ml at ${peso(l.unitPriceC)}/ml';
        default:
          return '${l.qty} at ${peso(l.unitPriceC)}';
      }
    }

    return LayoutBuilder(builder: (context, c) {
      // On a small screen or with double text, the room goes to the items. The button still says the total.
      final short = c.maxHeight < 300 + context.grow(220), tiny = c.maxHeight < 300 + context.grow(140);
      final edge = tiny ? 12.0 : 20.0;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: EdgeInsets.fromLTRB(20, edge, 20, 0), child: const SaleTabs()),
      Padding(
        padding: EdgeInsets.fromLTRB(20, tiny ? 0 : 8, 12, tiny ? 0 : 4),
        child: SizedBox(
          height: context.grow(48),
          child: Row(children: [
            Expanded(
                child: Text(s.nameOf(s.sale), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
            if (!s.sale.isEmpty) ...[
              TextButton(onPressed: () => nameSale(context), child: Text(s.sale.label.isEmpty ? 'Add a name' : 'Rename')),
              TextButton(
                onPressed: () {
                  final undo = s.clearCart();
                  toast(context, 'Sale cleared', undo: undo);
                },
                child: const Text('Clear'),
              ),
            ],
          ]),
        ),
      ),
      Expanded(
        child: s.cart.isEmpty
            ? emptyState('Tap a product to add it.', icon: Icons.shopping_basket_outlined)
            : ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: s.cart.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final l = s.cart[i];
                  final short = s.shortage(l);
                  return Dismissible(
                    key: ObjectKey(l),
                    background: _swipe(Alignment.centerLeft),
                    secondaryBackground: _swipe(Alignment.centerRight),
                    onDismissed: (_) => _remove(context, s, l),
                    child: InkWell(
                    onTap: () => showChangePrice(context, l),
                    child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(child: Text(l.product.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                        Text(peso(l.totalC), style: monoStyle(size: 15, weight: FontWeight.w600)),
                      ]),
                      const SizedBox(height: 2),
                      Row(children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: l.unit == 'sack' ? C.wine900 : C.blush, borderRadius: BorderRadius.circular(3)),
                          child: Text(l.unit == 'sack' ? 'Sack' : switch (l.unit) { 'kilo' => 'Kilo', 'strip' => 'Strip', 'box' => 'Box', 'bottle' => 'Bottle', 'ml' => 'Ml', _ => 'Piece' },
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: l.unit == 'sack' ? Colors.white : C.wine900)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(unitText(l), style: const TextStyle(fontSize: 13, color: C.text2))),
                        if (l.isKilo)
                          IconButton(onPressed: () => _editKilos(context, s, l), icon: const Icon(Icons.edit_outlined), tooltip: 'Change kilos')
                        else ...[
                          IconButton(
                              onPressed: () => l.qty > 1 ? s.setQty(l, l.qty - 1) : _remove(context, s, l),
                              icon: const Icon(Icons.remove),
                              tooltip: l.qty > 1 ? 'One less' : 'Remove'),
                          IconButton(onPressed: () => s.setQty(l, l.qty + 1), icon: const Icon(Icons.add), tooltip: 'One more'),
                        ],
                      ]),
                      if (l.discountC > 0)
                        Text.rich(TextSpan(children: [
                          TextSpan(text: '${peso(l.listPriceC)} ', style: const TextStyle(decoration: TextDecoration.lineThrough, color: C.text2)),
                          TextSpan(text: 'Discount ${peso(l.discountC)}', style: const TextStyle(fontWeight: FontWeight.w600, color: C.ok)),
                        ]), style: const TextStyle(fontSize: 13))
                      else if (l.unitPriceC > l.listPriceC)
                        Text('Normal price ${peso(l.listPriceC)}', style: const TextStyle(fontSize: 13, color: C.text2)),
                      if (short != null) Text(short, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.warn)),
                    ]),
                    ),
                    ),
                  );
                },
              ),
      ),
      Container(
        padding: EdgeInsets.fromLTRB(20, edge, 20, edge),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: C.borderSubtle))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (s.sale.discountC > 0)
            Row(children: [
              const Expanded(child: Text('Discount', style: TextStyle(color: C.ok, fontWeight: FontWeight.w600))),
              Text('-${peso(s.sale.discountC)}', style: monoStyle(size: 15, weight: FontWeight.w600, color: C.ok)),
            ])
          else if (s.cart.isNotEmpty && !short)
            const Text('Tap an item to change its price for this sale.', style: TextStyle(fontSize: 13, color: C.text2)),
          if (!tiny) ...[
          const SizedBox(height: 4),
          Row(children: [
            const Text('Total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(peso(s.cartTotalC), style: monoStyle(size: 28, weight: FontWeight.w600, color: C.wine900)),
          ]),
          const SizedBox(height: 12),
          ],
          FilledButton(
            onPressed: s.cart.isEmpty
                ? null
                : () {
                    final nav = Navigator.of(context);
                    if (nav.canPop()) nav.pop(); // close the phone cart sheet first
                    nav.push(MaterialPageRoute(builder: (_) => const CheckoutScreen()));
                  },
            style: FilledButton.styleFrom(backgroundColor: C.rose600, minimumSize: Size.fromHeight(context.grow(56))),
            child: Text(s.cart.isEmpty ? 'Charge' : 'Charge ${peso(s.cartTotalC)}'),
          ),
        ]),
      ),
      ]);
    });
  }
}
