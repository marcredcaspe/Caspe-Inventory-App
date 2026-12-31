import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../inventory/waiting_cost_screen.dart';
import '../sell/receipt_screen.dart';
import '../excel_export.dart';
import '../widgets.dart';
import '../text_scale.dart';

class _SalesData {
  _SalesData(this.sales, this.summary, this.categories, this.lines);
  final List<Sale> sales;
  final ProfitSummary summary;
  final List<Category> categories;

  /// Sales and profit of only the lines that match the filters.
  final (int, int) lines;
}

/// Sales by day, newest first. Totals go up the moment a sale is completed.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

enum _When { any, half, hour, custom }

class _SalesScreenState extends State<SalesScreen> {
  DateTime? _picked; // null follows today, also past midnight
  DateTime get _day => _picked ?? startOfDay(DateTime.now());
  final _searchBox = TextEditingController();
  Timer? _typing;
  String _search = '';
  _When _when = _When.any;
  TimeOfDay _fromTime = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _toTime = const TimeOfDay(hour: 12, minute: 0);

  /// Finding one sale: by words, amount, number or time.
  bool get _finding => _search.isNotEmpty || _when != _When.any;

  @override
  void dispose() {
    _typing?.cancel();
    _searchBox.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _typing?.cancel();
    _searchBox.clear();
    setState(() {
      _search = '';
      _when = _When.any;
      _categoryId = null;
      _noCost = false;
      _allDays = false;
    });
  }

  /// The times to show, inside [from] and [to].
  (DateTime, DateTime) _times(DateTime from, DateTime to) {
    final now = DateTime.now();
    DateTime at(TimeOfDay t, [int plus = 0]) => DateTime(_day.year, _day.month, _day.day, t.hour, t.minute + plus);
    return switch (_when) {
      _When.any => (from, to),
      _When.half => (now.subtract(const Duration(minutes: 30)), to),
      _When.hour => (now.subtract(const Duration(hours: 1)), to),
      _When.custom => (at(_fromTime), at(_toTime, 1)),
    };
  }

  Future<void> _pickTimes() async {
    final a = await showTimePicker(context: context, initialTime: _fromTime, helpText: 'Sold from');
    if (a == null || !mounted) return;
    final b = await showTimePicker(context: context, initialTime: _toTime, helpText: 'Sold until');
    if (b == null || !mounted) return;
    if (b.hour * 60 + b.minute < a.hour * 60 + a.minute) {
      showProblem(context, 'The end time is before the start time. Check AM and PM.');
      return;
    }
    setState(() {
      _fromTime = a;
      _toTime = b;
      _when = _When.custom;
    });
  }

  String? _categoryId;
  bool _noCost = false;
  bool _allDays = false; // only while looking for sales with no cost

  bool get _filtered => _noCost || _categoryId != null;

  Future<_SalesData> _load(AppState s) async {
    final next = DateTime(_day.year, _day.month, _day.day + 1);
    final from = _noCost && _allDays ? DateTime(2000) : _day;
    final (start, end) = _times(from, next);
    return _SalesData(
      await s.sales.salesBetween(start, end, categoryId: _categoryId, noCostOnly: _noCost, search: _search),
      await s.reports.summary(_day, next),
      await s.catalog.categories(includeHidden: true),
      _filtered ? await s.sales.linesTotal(from, next, categoryId: _categoryId, noCostOnly: _noCost) : (0, 0),
    );
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2000), lastDate: DateTime.now());
    if (d == null) return;
    final day = startOfDay(d);
    setState(() {
      _picked = day == startOfDay(DateTime.now()) ? null : day;
      if (_picked != null && (_when == _When.half || _when == _When.hour)) _when = _When.any;
    });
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
      deps: [_day, _categoryId, _noCost, _allDays, _search, _when, _fromTime, _toTime, if (_when == _When.half || _when == _When.hour) DateTime.now().minute],
      load: () => _load(s),
      builder: (context, d) {
        final edited = d.sales.where((x) => x.edited && !x.isVoided).length;
        final voided = d.sales.where((x) => x.isVoided).length;
        return LayoutBuilder(builder: (context, c) {
          final wide = isWide(context, c.maxWidth);
          final top = <Widget>[
            Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const H1('Sales'),
              OutlinedButton.icon(onPressed: _pickDay, icon: const Icon(Icons.calendar_today_outlined), label: Text(isToday ? 'Today' : dateLabel(_day))),
              if (!isToday) TextButton(onPressed: () => setState(() => _picked = null), child: const Text('Back to today')),
              OutlinedButton.icon(onPressed: () => _addMissed(s), icon: const Icon(Icons.edit_note), label: const Text('Add a missed sale')),
              OutlinedButton.icon(onPressed: () => exportSales(context, day: _day), icon: const Icon(Icons.table_view_outlined), label: const Text('Save to Excel')),
            ]),
            const SizedBox(height: 4),
            Text(dateLabel(_day), style: const TextStyle(color: C.text2)),
            const SizedBox(height: 16),
            TextField(
              controller: _searchBox,
              decoration: deco('Find a sale', helper: 'Product, amount, #number, customer or receipt', prefix: const Icon(Icons.search)),
              onChanged: (t) {
                _typing?.cancel();
                _typing = Timer(const Duration(milliseconds: 220), () {
                  if (mounted) setState(() => _search = t.trim());
                });
              },
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final (w, text) in [(_When.any, 'Any time'), if (isToday) (_When.half, 'Last 30 minutes'), if (isToday) (_When.hour, 'Last hour')])
                ChoiceChip(label: Text(text), selected: _when == w, selectedColor: C.blush, onSelected: (_) => setState(() => _when = w)),
              ChoiceChip(
                  label: Text(_when == _When.custom ? '${_fromTime.format(context)} to ${_toTime.format(context)}' : 'Choose the time'),
                  selected: _when == _When.custom,
                  selectedColor: C.blush,
                  onSelected: (_) => _pickTimes()),
            ]),
            const SizedBox(height: 12),
            Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SizedBox(
                width: context.grow(240),
                child: DropdownButtonFormField<String?>(
                  key: ValueKey('category-$_categoryId'),
                  initialValue: d.categories.any((x) => x.id == _categoryId) ? _categoryId : null,
                  isExpanded: true,
                  decoration: deco('Category'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('All categories')),
                    for (final x in d.categories) DropdownMenuItem<String?>(value: x.id, child: Text(x.name)),
                  ],
                  onChanged: (v) => setState(() => _categoryId = v),
                ),
              ),
              FilterChip(label: const Text('No cost yet'), selected: _noCost, selectedColor: C.blush, onSelected: (v) => setState(() => _noCost = v)),
              if (_noCost)
                FilterChip(label: const Text('All days'), selected: _allDays, selectedColor: C.blush, onSelected: (v) => setState(() => _allDays = v)),
              if (_noCost)
                TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WaitingCostScreen())), child: const Text('Add costs')),
              if (_filtered || _finding) ...[
                const StatusChip('Filters on', kind: ChipKind.accent, icon: Icons.filter_alt),
                TextButton.icon(onPressed: _clearFilters, icon: const Icon(Icons.close), label: const Text('Clear')),
              ],
            ]),
            const SizedBox(height: 16),
            if (_finding)
              Text('${d.sales.length} sale${d.sales.length == 1 ? '' : 's'} found', style: const TextStyle(fontWeight: FontWeight.w600))
            else if (_filtered)
              Panel(
                padding: EdgeInsets.zero,
                child: Wrap(children: [
                  SizedBox(
                      width: context.grow(wide ? 320 : 240),
                      child: Fig(
                          label: _noCost ? 'Sold with no cost yet' : 'Sales in this category',
                          value: peso(d.lines.$1),
                          sub: 'on ${d.sales.where((x) => !x.isVoided).length} receipts',
                          highlight: true)),
                  if (!_noCost) SizedBox(width: context.grow(wide ? 260 : 200), child: Fig(label: 'Profit in this category', value: peso(d.lines.$2))),
                ]),
              )
            else
              Panel(
              padding: EdgeInsets.zero,
              child: Wrap(children: [
                SizedBox(width: context.grow(wide ? 280 : 200), child: Fig(label: 'Sales', value: peso(d.summary.salesC), sub: '${d.summary.receipts} receipts${d.summary.noCostC > 0 ? '\n${peso(d.summary.noCostC)} has no cost yet' : ''}', highlight: true)),
                SizedBox(width: context.grow(wide ? 260 : 200), child: Fig(label: 'Profit', value: peso(d.summary.profitC), sub: 'Sack ${peso(d.summary.sackProfitC)} · Retail ${peso(d.summary.retailProfitC)}')),
                SizedBox(width: context.grow(wide ? 220 : 200), child: Fig(label: 'Corrections', value: '${edited + voided}', sub: '$edited edited, $voided voided')),
                SizedBox(
                    width: context.grow(wide ? 220 : 200),
                    child: Fig(label: 'Average sale', value: d.summary.receipts == 0 ? peso(0) : peso(d.summary.salesC ~/ d.summary.receipts), sub: 'per receipt')),
              ]),
            ),
            const SizedBox(height: 16),
            if (d.sales.isEmpty) emptyState(_filtered || _finding ? 'No sales match these filters.' : 'No sales on this day yet.', icon: Icons.receipt_long_outlined),
          ];
          // Rows are built as they scroll into view, so a busy day stays smooth.
          return ListView.builder(
            padding: EdgeInsets.all(wide ? 32 : 16),
            itemCount: top.length + d.sales.length,
            itemBuilder: (context, i) => i < top.length ? top[i] : _SaleRow(sale: d.sales[i - top.length], showDay: _noCost && _allDays),
          );
        });
      },
    );
  }
}

class _SaleRow extends StatelessWidget {
  const _SaleRow({required this.sale, this.showDay = false});
  final Sale sale;
  final bool showDay;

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
              SizedBox(width: context.grow(72), child: Text(timeLabel(sale.createdAt), style: monoStyle(size: 13, color: C.text2))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (sale.dayNo != null) Text('#${sale.dayNo}', style: monoStyle(size: 17, weight: FontWeight.w600, color: C.wine900)),
                    Text(sale.receiptNo, style: monoStyle(size: 13, color: C.text2)),
                    chip,
                    if (sale.noCostC > 0) noCostChip,
                  ]),
                  const SizedBox(height: 2),
                  if (sale.itemNames.isNotEmpty)
                    Text(sale.itemNames, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                      [
                        if (showDay) dateLabel(sale.createdAt),
                        paymentLabel(sale.paymentMethod),
                        if ((sale.customer ?? '').isNotEmpty) sale.customer!,
                        if (sale.discountC > 0) 'discount ${peso(sale.discountC)}',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 13, color: C.text2)),
                ]),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(peso(sale.totalC), style: monoStyle(size: 15, weight: FontWeight.w600).merge(strike)),
                if (sale.noCostC < sale.totalC || sale.noCostC == 0)
                  Text('profit ${peso(sale.profitC)}', style: monoStyle(size: 12, color: C.wine900).merge(strike)),
                if (sale.noCostC > 0) Text('no cost yet ${peso(sale.noCostC)}', style: monoStyle(size: 12, color: C.warn).merge(strike)),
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
