import 'package:flutter/material.dart';
import 'package:printing/printing.dart' show Printing;
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/printer.dart';
import '../../data/receipt_service.dart';
import '../../data/settings_repo.dart';
import '../../state/app_state.dart';
import '../sales/fix_sale_screen.dart';
import '../settings/printer_settings.dart';
import '../widgets.dart';
import '../text_scale.dart';

class _ReceiptData {
  _ReceiptData(this.sale, this.items, this.today, this.corrections);
  final Sale sale;
  final List<SaleItem> items;
  final ProfitSummary? today;
  final List<Map<String, Object?>> corrections;
}

/// A receipt: preview, print, share as PDF. After a sale it also shows what the
/// sale added to today's totals. From Sales it also offers Fix and Void.
class ReceiptScreen extends StatefulWidget {
  const ReceiptScreen({super.key, required this.saleId, this.justSold = false});
  final String saleId;
  final bool justSold;

  @override
  State<ReceiptScreen> createState() => _ReceiptScreenState();
}

class _ReceiptScreenState extends State<ReceiptScreen> {
  bool _printing = false;
  bool _autoTried = false;
  int _printed = 0;
  String? _problem;

  Future<_ReceiptData?> _load(AppState s) async {
    final sale = await s.sales.sale(widget.saleId);
    if (sale == null) return null;
    final now = DateTime.now();
    final today = widget.justSold ? await s.reports.summary(startOfDay(now), DateTime(now.year, now.month, now.day + 1)) : null;
    final data = _ReceiptData(sale, await s.sales.items(sale.id), today, await s.sales.corrections(sale.id));
    // Right after a sale, print without a tap when the store has a printer set up.
    if (widget.justSold && !_autoTried && (s.settings[K.autoPrint] ?? '1') == '1' && Printer.isSetUp(s.settings)) {
      _autoTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _print(s, data);
      });
    }
    return data;
  }

  Future<void> _print(AppState s, _ReceiptData d) async {
    if (_printing) return;
    setState(() {
      _printing = true;
      _problem = null;
    });
    // A receipt printed from Sales, or a second copy, is marked REPRINT.
    final reprint = !widget.justSold || _printed > 0;
    final lines = ReceiptService.build(
        sale: d.sale, items: d.items, settings: s.settings, width: ReceiptService.widthFor(s.settings), reprint: reprint);
    final problem = await ReceiptService.printBytes(ReceiptService.escpos(lines), s.settings);
    if (!mounted) return;
    setState(() {
      _printing = false;
      _problem = problem;
      if (problem == null) _printed++;
    });
    if (problem == null) {
      toast(context, 'Receipt ${reprint ? 'reprinted' : 'printed'} successfully');
    } else {
      showProblem(context, '$problem The sale is saved, so do not ring it up again.');
    }
  }

  Future<void> _share(AppState s, _ReceiptData d) async {
    final lines = ReceiptService.build(sale: d.sale, items: d.items, settings: s.settings, width: 40);
    final bytes = await ReceiptService.pdf(lines, title: d.sale.receiptNo);
    await Printing.sharePdf(bytes: bytes, filename: 'Receipt ${d.sale.receiptNo}.pdf');
  }

  Future<void> _void(AppState s, Sale sale) async {
    String reason = voidReasonsList.first;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('Void ${sale.receiptNo}?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('The sale stays in the list but stops counting, and its stock comes back.'),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: reason,
              decoration: deco('Reason'),
              items: [for (final r in voidReasonsList) DropdownMenuItem(value: r, child: Text(r))],
              onChanged: (v) => setLocal(() => reason = v ?? reason),
            ),
            const SizedBox(height: 12),
            TextField(controller: note, decoration: deco('Note (optional)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep the sale')),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: C.bad), onPressed: () => Navigator.pop(ctx, true), child: const Text('Void it')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final uid = storeUserId(context);
    if (uid == null) return;
    await s.sales.voidSale(sale, reason: reason, note: note.text.trim().isEmpty ? null : note.text.trim(), userId: uid);
    await s.changed();
    if (mounted) toast(context, '${sale.receiptNo} voided successfully');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.justSold ? 'Sale complete' : 'Receipt'),
        backgroundColor: C.surface,
        automaticallyImplyLeading: !widget.justSold,
      ),
      body: SafeArea(
        child: DataView<_ReceiptData?>(
          load: () => _load(s),
          builder: (context, d) {
            if (d == null) return emptyState('This sale was not found.');
            final sale = d.sale;
            final lines = ReceiptService.build(sale: sale, items: d.items, settings: s.settings, width: ReceiptService.widthFor(s.settings));
            final preview = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: C.borderSubtle),
                borderRadius: BorderRadius.circular(8),
                boxShadow: const [BoxShadow(color: C.shadow, blurRadius: 12, offset: Offset(0, 4))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final l in lines)
                  Text(
                    l.text,
                    textAlign: l.align == RAlign.center ? TextAlign.center : (l.align == RAlign.right ? TextAlign.right : TextAlign.left),
                    style: monoStyle(size: l.big ? 16 : 12.5, weight: l.bold ? FontWeight.w600 : FontWeight.w400),
                  ),
              ]),
            );

            final actions = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (widget.justSold && d.today != null)
                Panel(
                  color: C.okBg,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (sale.dayNo != null) ...[
                      Text('Sale #${sale.dayNo}', style: monoStyle(size: 44, weight: FontWeight.w600, color: C.wine900)),
                      const Text('Use this number to find the sale today.', style: TextStyle(color: C.text2)),
                      const SizedBox(height: 12),
                    ],
                    Row(children: [
                      const Icon(Icons.check_circle, color: C.ok),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('${sale.receiptNo} saved · ${peso(sale.totalC)} by ${paymentLabel(sale.paymentMethod)}',
                            style: const TextStyle(color: C.ok, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    Wrap(spacing: 24, runSpacing: 8, children: [
                      _mini('Sales today now', peso(d.today!.salesC), '${d.today!.receipts} receipts'),
                      _mini('Profit from this sale', peso(sale.profitC), 'Profit today ${peso(d.today!.profitC)}'),
                      if (sale.discountC > 0) _mini('Discount given', peso(sale.discountC), 'already out of the total'),
                      if (sale.noCostC > 0) _mini('No cost yet', peso(sale.noCostC), 'in sales, not in profit'),
                    ]),
                  ]),
                ),
              if (!widget.justSold && sale.dayNo != null)
                Text('Sale #${sale.dayNo}', style: monoStyle(size: 28, weight: FontWeight.w600, color: C.wine900)),
              if (!widget.justSold && sale.noCostC > 0) const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: noCostChip),
              if (sale.isVoided) StatusChip('Voided: ${sale.voidReason ?? ''}', kind: ChipKind.bad),
              if (sale.edited && !sale.isVoided) const StatusChip('Edited', kind: ChipKind.info),
              if (sale.source == 'manual') const Padding(padding: EdgeInsets.only(top: 6), child: StatusChip('Added by hand', kind: ChipKind.warn)),
              const SizedBox(height: 16),
              if (_problem != null) ...[
                Panel(
                  color: C.badBg,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Icon(Icons.print_disabled_outlined, color: C.bad),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_problem!, style: const TextStyle(color: C.ink))),
                    ]),
                    const SizedBox(height: 4),
                    const Text('The sale is saved either way. You can print it later from Sales.', style: TextStyle(fontSize: 13, color: C.text2)),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettings())),
                        child: const Text('Printer help'),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton.icon(
                onPressed: _printing
                    ? null
                    : !Printer.isSetUp(s.settings)
                        ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PrinterSettings()))
                        : () => _print(s, d),
                style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                icon: _printing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.print_outlined),
                label: Text(_printing
                    ? 'Printing…'
                    : !Printer.isSetUp(s.settings)
                        ? 'Set up a printer'
                        : (_problem != null ? 'Try printing again' : (_printed > 0 || !widget.justSold ? 'Reprint receipt' : 'Print receipt'))),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _share(s, d),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share as PDF'),
              ),
              const SizedBox(height: 8),
              if (widget.justSold && s.longestOpen != null) ...[
                FilledButton(
                  onPressed: () {
                    s.switchSale(s.longestOpen!);
                    s.goTab('sell');
                    Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(backgroundColor: C.rose600, minimumSize: Size.fromHeight(context.grow(52))),
                  child: Text('Back to ${s.nameOf(s.longestOpen!)}, ${peso(s.longestOpen!.totalC)}'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () {
                    s.startNewSale();
                    s.goTab('sell');
                    Navigator.of(context).pop();
                  },
                  child: const Text('New sale'),
                ),
              ] else if (widget.justSold)
                FilledButton.icon(
                  onPressed: () {
                    s.goTab('sell');
                    Navigator.of(context).pop();
                  },
                  style: FilledButton.styleFrom(backgroundColor: C.rose600, minimumSize: Size.fromHeight(context.grow(52))),
                  icon: const Icon(Icons.add),
                  label: const Text('New sale'),
                )
              else if (!sale.isVoided) ...[
                const Divider(height: 32),
                const Text('Corrections', style: labelStyle),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FixSaleScreen(sale: sale, items: d.items))),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Fix this sale'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _void(s, sale),
                  style: OutlinedButton.styleFrom(foregroundColor: C.bad),
                  icon: const Icon(Icons.block),
                  label: const Text('Void this sale'),
                ),
              ],
              if (d.corrections.isNotEmpty) ...[
                const Divider(height: 32),
                const Text('History', style: labelStyle),
                for (final c in d.corrections)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '${dateTimeLabel(DateTime.parse(c['created_at'] as String))}: ${c['kind'] == 'void' ? 'Voided' : 'Fixed'}. ${c['reason']}${(c['note'] as String?)?.isNotEmpty == true ? ' (${c['note']})' : ''}',
                      style: const TextStyle(fontSize: 13, color: C.text2),
                    ),
                  ),
              ],
            ]);

            return LayoutBuilder(builder: (context, c) {
              if (isWide(context, c.maxWidth)) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(32),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: context.grow(420), child: preview),
                    const SizedBox(width: 32),
                    Expanded(child: actions),
                  ]),
                );
              }
              return ListView(padding: const EdgeInsets.all(16), children: [actions, const SizedBox(height: 16), preview]);
            });
          },
        ),
      ),
    );
  }

  Widget _mini(String label, String value, String sub) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Caps(label),
        Text(value, style: monoStyle(size: 20, weight: FontWeight.w600, color: C.wine900)),
        Text(sub, style: const TextStyle(fontSize: 13, color: C.text2)),
      ]);
}

const voidReasonsList = ['Customer cancelled', 'Rang up by mistake', 'Duplicate sale', 'Customer returned everything', 'Other'];
