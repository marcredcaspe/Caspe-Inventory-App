import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../sell/receipt_screen.dart';
import '../widgets.dart';

class _SalesData {
  _SalesData(this.sales, this.summary);
  final List<Sale> sales;
  final ProfitSummary summary;
}

/// Sales by day, newest first. Totals go up the moment a sale is completed.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  DateTime _day = startOfDay(DateTime.now());

  Future<_SalesData> _load(AppState s) async {
    final next = DateTime(_day.year, _day.month, _day.day + 1);
    return _SalesData(await s.sales.salesBetween(_day, next), await s.reports.summary(_day, next));
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2000), lastDate: DateTime.now());
    if (d != null) setState(() => _day = startOfDay(d));
  }

  Future<void> _addMissed(AppState s) async {
    final uid = storeUserId(context);
    if (uid == null || !mounted) return;
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 60)),
      lastDate: DateTime.now(),
      helpText: 'When was the missed sale?',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.now());
    if (time == null || !mounted) return;
    if (!s.startManualSale(DateTime(date.year, date.month, date.day, time.hour, time.minute))) {
      toast(context, 'All ${AppState.maxSales} sales are in use. Finish or clear one first.', error: true);
      return;
    }
    s.goTab('sell');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final isToday = _day == startOfDay(DateTime.now());
    return DataView<_SalesData>(
      deps: [_day],
      load: () => _load(s),
      builder: (context, d) {
        final edited = d.sales.where((x) => x.edited && !x.isVoided).length;
        final voided = d.sales.where((x) => x.isVoided).length;
        return LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 900;
          final top = <Widget>[
            Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const H1('Sales'),
              OutlinedButton.icon(onPressed: _pickDay, icon: const Icon(Icons.calendar_today_outlined), label: Text(isToday ? 'Today' : dateLabel(_day))),
              if (!isToday) TextButton(onPressed: () => setState(() => _day = startOfDay(DateTime.now())), child: const Text('Back to today')),
              OutlinedButton.icon(onPressed: () => _addMissed(s), icon: const Icon(Icons.edit_note), label: const Text('Add a missed sale')),
            ]),
            const SizedBox(height: 4),
            Text(dateLabel(_day), style: const TextStyle(color: C.text2)),
            const SizedBox(height: 16),
            Panel(
              padding: EdgeInsets.zero,
              child: Wrap(children: [
                SizedBox(width: wide ? 280 : 200, child: Fig(label: 'Sales', value: peso(d.summary.salesC), sub: '${d.summary.receipts} receipts', highlight: true)),
                SizedBox(width: wide ? 260 : 200, child: Fig(label: 'Profit', value: peso(d.summary.profitC), sub: 'Sack ${peso(d.summary.sackProfitC)} · Retail ${peso(d.summary.retailProfitC)}')),
                SizedBox(width: wide ? 220 : 200, child: Fig(label: 'Corrections', value: '${edited + voided}', sub: '$edited edited, $voided voided')),
                SizedBox(
                    width: wide ? 220 : 200,
                    child: Fig(label: 'Average sale', value: d.summary.receipts == 0 ? peso(0) : peso(d.summary.salesC ~/ d.summary.receipts), sub: 'per receipt')),
              ]),
            ),
            const SizedBox(height: 16),
            if (d.sales.isEmpty) emptyState('No sales on this day yet.', icon: Icons.receipt_long_outlined),
          ];
          // Rows are built as they scroll into view, so a busy day stays smooth.
          return ListView.builder(
            padding: EdgeInsets.all(wide ? 32 : 16),
            itemCount: top.length + d.sales.length,
            itemBuilder: (context, i) => i < top.length ? top[i] : _SaleRow(sale: d.sales[i - top.length]),
          );
        });
      },
    );
  }
}

class _SaleRow extends StatelessWidget {
  const _SaleRow({required this.sale});
  final Sale sale;

  @override
  Widget build(BuildContext context) {
    final v = sale.isVoided;
    final chip = v
        ? StatusChip('Voided · ${sale.voidReason ?? ''}', kind: ChipKind.bad, icon: Icons.block)
        : sale.edited
            ? const StatusChip('Edited', kind: ChipKind.info, icon: Icons.edit_outlined)
            : sale.source == 'manual'
                ? const StatusChip('Added by hand', kind: ChipKind.warn, icon: Icons.edit_note)
                : const StatusChip('Completed', kind: ChipKind.ok);
    final strike = v ? const TextStyle(decoration: TextDecoration.lineThrough, color: C.text3) : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiptScreen(saleId: sale.id))),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              SizedBox(width: 72, child: Text(timeLabel(sale.createdAt), style: monoStyle(size: 13, color: C.text2))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(sale.receiptNo, style: monoStyle(size: 15, weight: FontWeight.w600)),
                    chip,
                  ]),
                  const SizedBox(height: 2),
                  Text(paymentLabel(sale.paymentMethod), style: const TextStyle(fontSize: 13, color: C.text2)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(peso(sale.totalC), style: monoStyle(size: 15, weight: FontWeight.w600).merge(strike)),
                Text('profit ${peso(sale.profitC)}', style: monoStyle(size: 12, color: C.wine900).merge(strike)),
              ]),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: C.text2),
            ]),
          ),
        ),
      ),
    );
  }
}
