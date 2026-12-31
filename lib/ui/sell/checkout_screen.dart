import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/error_log.dart';
import '../../data/models.dart';
import '../../data/settings_repo.dart';
import '../../state/app_state.dart';
import '../inventory/sack_sheets.dart';
import '../widgets.dart';
import 'receipt_screen.dart';
import '../text_scale.dart';

/// Pay by cash or GCash (store QR plus reference), then complete the sale.
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  String _method = 'cash';
  final _cash = TextEditingController();
  final _ref = TextEditingController();
  late final _customer = TextEditingController(text: context.read<AppState>().sale.customer);
  bool _busy = false;

  @override
  void dispose() {
    _cash.dispose();
    _ref.dispose();
    _customer.dispose();
    super.dispose();
  }

  Future<void> _complete() async {
    final s = context.read<AppState>();
    final total = s.cartTotalC;
    int? tendered;
    String? ref;
    if (_method == 'cash') {
      tendered = _cash.text.trim().isEmpty ? total : parseMoney(_cash.text);
      if (tendered == null) {
        showProblem(context, 'Type the cash received as a number.');
        return;
      }
      if (tendered < total) {
        showProblem(context, 'Cash received is less than the total.');
        return;
      }
    } else {
      ref = _ref.text.replaceAll(RegExp(r'\s'), '');
      if (!RegExp(r'^\d{13}$').hasMatch(ref)) {
        showProblem(context, 'The GCash reference has 13 digits. Check the customer\'s GCash receipt.');
        return;
      }
    }
    setState(() => _busy = true);
    if (ref != null) {
      final used = await s.sales.gcashUsed(ref);
      if (!mounted) return;
      if (used != null) {
        setState(() => _busy = false);
        showProblem(context, 'This GCash payment was already used on receipt ${used.receiptNo}, ${dateTimeLabel(used.createdAt)}. Ask the customer for the new one.');
        return;
      }
    }
    if (!s.manualMode) {
      // The open sack may have changed since these kilos were added.
      for (final l in List.of(s.cart)) {
        if (!l.isKilo) continue;
        final ok = await kilosReady(context, l.product.id, l.qty, free: (now) => now.stockGrams);
        if (!mounted) return;
        if (!ok) {
          setState(() => _busy = false);
          return;
        }
      }
      final twin = await s.sales.recentTwin(s.cart);
      if (!mounted) return;
      if (twin != null) {
        final again = await confirm(context,
            title: 'Is this the same sale?',
            body: '${twin.receiptNo} has the same items and total, saved at ${timeLabel(twin.createdAt)}. '
                'Saving it again takes the feed out of stock twice.',
            yes: 'It is a new sale');
        if (!mounted) return;
        if (!again) {
          setState(() => _busy = false);
          return;
        }
      }
    }
    final done = s.sale;
    try {
      await s.heldSaved; // no older save may land after this sale
      final id = await s.sales.completeSale(
        cart: List.of(done.lines),
        paymentMethod: _method,
        paymentRef: ref,
        tenderedC: tendered,
        userId: s.user!.id,
        customer: done.customer,
        manual: s.manualMode,
        at: s.manualAt,
        heldSales: s.heldText(without: done),
      );
      s.finish(done);
      await s.changed();
      if (!mounted) return;
      toast(context, 'Sale completed successfully');
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ReceiptScreen(saleId: id, justSold: true)));
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, 'The sale was not saved. ${plainError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final total = s.cartTotalC;
    final tendered = parseMoney(_cash.text);
    final change = tendered == null ? null : tendered - total;
    final qrPath = s.settings[K.gcashQrPath] ?? '';
    final hasQr = qrPath.isNotEmpty && File(qrPath).existsSync() && (s.settings[K.showQr] ?? '1') == '1';

    final quick = <int>{total, ((total + 9999) ~/ 10000) * 10000, ((total + 49999) ~/ 50000) * 50000, ((total + 99999) ~/ 100000) * 100000}.toList()..sort();

    Widget payment() {
      switch (_method) {
        case 'gcash':
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (hasQr)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: C.borderSubtle), borderRadius: BorderRadius.circular(8)),
                  child: Image.memory(File(qrPath).readAsBytesSync(), width: 260, height: 260, fit: BoxFit.contain, semanticLabel: 'GCash QR code'),
                ),
              )
            else
              const StatusChip('No GCash QR uploaded yet. Add it in Settings, GCash.', kind: ChipKind.warn),
            const SizedBox(height: 8),
            if ((s.settings[K.gcashName] ?? '').isNotEmpty)
              Text('Pay to ${s.settings[K.gcashName]} ${s.settings[K.gcashNumber] ?? ''}',
                  textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            TextField(
              controller: _ref,
              keyboardType: TextInputType.number,
              maxLength: 13,
              style: monoStyle(size: 20),
              decoration: deco('GCash reference number', helper: 'The 13 digits on the customer\'s GCash receipt.'),
              onChanged: (_) => setState(() {}),
            ),
          ]);
        default:
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _cash,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: monoStyle(size: 22),
              decoration: deco('Cash received', helper: 'Leave empty for exact cash.'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final q in quick) ActionChip(label: Text(peso(q), style: mono), onPressed: () => setState(() => _cash.text = money(q).replaceAll(',', ''))),
            ]),
            const SizedBox(height: 16),
            if (change != null && change >= 0)
              Panel(
                color: C.okBg,
                child: Row(children: [
                  const Text('Change', style: TextStyle(color: C.ok, fontWeight: FontWeight.w600, fontSize: 17)),
                  const Spacer(),
                  Text(peso(change), style: monoStyle(size: 28, weight: FontWeight.w600, color: C.ok)),
                ]),
              ),
          ]);
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.manualMode ? 'Pay for a missed sale' : 'Checkout: ${s.nameOf(s.sale)}'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(620)),
            // The button sits outside the list, so the keyboard never covers it.
            child: Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.all(20), children: [
              Panel(
                padding: EdgeInsets.zero,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Fig(label: 'Amount due', value: peso(total), sub: s.sale.label.isEmpty ? '${s.cart.length} item${s.cart.length == 1 ? '' : 's'}' : 'for ${s.sale.label}', highlight: true, size: 40),
                  for (final l in s.cart)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(children: [
                        Expanded(
                            child: Text(
                                '${l.product.name} · ${l.isKilo ? kg(l.qty) : (l.unit == 'sack' || l.isPack ? packCount(l.unit, l.qty) : 'x${l.qty}')}')),
                        if (l.discountC > 0) ...[
                          Text(peso(l.totalC + l.discountC),
                              style: monoStyle(size: 13, color: C.text2).copyWith(decoration: TextDecoration.lineThrough)),
                          const SizedBox(width: 8),
                        ],
                        Text(peso(l.totalC), style: mono),
                      ]),
                    ),
                  if (s.sale.discountC > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      child: Row(children: [
                        const Expanded(child: Text('Discount', style: TextStyle(color: C.ok, fontWeight: FontWeight.w600))),
                        Text('-${peso(s.sale.discountC)}', style: monoStyle(weight: FontWeight.w600, color: C.ok)),
                      ]),
                    ),
                  const SizedBox(height: 8),
                ]),
              ),
              const SizedBox(height: 20),
              const Text('Paid by', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'cash', label: Text('Cash'), icon: Icon(Icons.payments_outlined)),
                  ButtonSegment(value: 'gcash', label: Text('GCash'), icon: Icon(Icons.qr_code_2)),
                ],
                selected: {_method},
                onSelectionChanged: (v) => setState(() {
                  _method = v.first;
                  _ref.clear();
                }),
              ),
              const SizedBox(height: 16),
              payment(),
              const SizedBox(height: 16),
              TextField(
                controller: _customer,
                textCapitalization: TextCapitalization.words,
                decoration: deco('Customer name (optional)', helper: 'Handy for a regular customer with a discount. It prints on the receipt.'),
                onChanged: s.setCustomer,
              ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: FilledButton(
                  onPressed: _busy || s.cart.isEmpty ? null : _complete,
                  style: FilledButton.styleFrom(backgroundColor: C.rose600, minimumSize: Size.fromHeight(context.grow(60))),
                  child: Text('Complete sale of ${peso(total)}', style: const TextStyle(fontSize: 17)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
