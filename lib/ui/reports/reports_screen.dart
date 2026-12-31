import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/forecast.dart';
import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/excel_service.dart';
import '../../data/models.dart';
import '../../data/profit_import.dart';
import '../../data/report_repo.dart';
import '../../state/app_state.dart';
import '../excel_export.dart';
import '../expenses_screen.dart';
import '../inventory/sacks_screen.dart';
import '../inventory/waiting_cost_screen.dart';
import '../widgets.dart';
import 'past_profit_screen.dart';
import '../text_scale.dart';

enum _Period { today, week, month, year, all, custom }

const _periodLabels = {
  _Period.today: 'Today',
  _Period.week: 'This week',
  _Period.month: 'This month',
  _Period.year: 'This year',
  _Period.all: 'All time',
};

enum _Tab { profit, noCost, discounts, losses, expenses, retail, stock }

/// Only what the open tab needs is loaded.
class _ReportData {
  _ReportData({
    required this.tab,
    required this.from,
    required this.to,
    required this.summary,
    this.rows = const [],
    this.daily = const [],
    this.byMonth = false,
    this.lossReasons = const [],
    this.lossProducts = const [],
    this.forecast,
    this.retail = const [],
    this.stock = const [],
    this.waiting = const [],
    this.noCostProducts = 0,
    this.discounts = const [],
    this.fixes = const [],
    this.expenses = const [],
    this.expensesC = 0,
  });

  final _Tab tab; // the tab this was loaded for
  final DateTime from;
  final DateTime to;
  final ProfitSummary summary;
  final List<BreakdownRow> rows;
  final List<DayProfit> daily;
  final bool byMonth;
  final List<LossRow> lossReasons;
  final List<LossRow> lossProducts;
  final LossForecast? forecast;
  final List<LossRow> retail;
  final List<BreakdownRow> stock;
  final List<BreakdownRow> waiting; // sales with no cost yet
  final int noCostProducts;
  final List<(String, int, int)> discounts; // customer, sales, amount
  final List<StockFix> fixes;
  final List<Expense> expenses;
  final int expensesC;
}

/// Reports: profit by any group, losses with a forecast, kilos sold, and stock value.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  _Period _period = _Period.month;
  DateTimeRange? _custom;
  GroupBy _by = GroupBy.category;
  GroupBy _stockBy = GroupBy.category;
  GroupBy _waitingBy = GroupBy.category;
  _Tab _tab = _Tab.profit;
  bool _exporting = false;

  Future<(DateTime, DateTime)> _range(AppState s) async {
    final today = startOfDay(DateTime.now());
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    switch (_period) {
      case _Period.today:
        return (today, tomorrow);
      case _Period.week:
        return (DateTime(today.year, today.month, today.day - (today.weekday - 1)), tomorrow);
      case _Period.month:
        return (DateTime(today.year, today.month), tomorrow);
      case _Period.year:
        return (DateTime(today.year), tomorrow);
      case _Period.all:
        final first = await s.reports.firstDay() ?? today;
        final spent = s.expensesOn ? await s.expenses.firstDay() : null;
        return (spent != null && spent.isBefore(first) ? spent : first, tomorrow);
      case _Period.custom:
        final r = _custom!;
        return (startOfDay(r.start), DateTime(r.end.year, r.end.month, r.end.day + 1));
    }
  }

  Future<_ReportData> _load(AppState s) async {
    final (from, to) = await _range(s);
    final r = s.reports;
    final summary = await r.summary(from, to);
    final spentC = s.expensesOn || _tab == _Tab.expenses ? await s.expenses.totalC(from, to) : 0;
    switch (_tab) {
      case _Tab.profit:
        // Past two months, one bar per day would be too many to read.
        final byMonth = to.difference(from).inDays > 62;
        return _ReportData(
          tab: _Tab.profit,
          from: from,
          to: to,
          summary: summary,
          expensesC: spentC,
          rows: await r.breakdown(from, to, _by),
          daily: await r.daily(from, to, byMonth: byMonth),
          byMonth: byMonth,
        );
      case _Tab.noCost:
        return _ReportData(tab: _Tab.noCost, from: from, to: to, summary: summary, expensesC: spentC, waiting: await r.waiting(from, to, _waitingBy));
      case _Tab.losses:
        return _ReportData(
          tab: _Tab.losses,
          from: from,
          to: to,
          summary: summary,
          expensesC: spentC,
          lossReasons: await r.lossesByReason(from, to),
          lossProducts: await r.lossesByProduct(from, to),
          forecast: await r.lossForecast(),
          fixes: await s.stock.corrections(from, to),
        );
      case _Tab.discounts:
        return _ReportData(tab: _Tab.discounts, from: from, to: to, summary: summary, expensesC: spentC, discounts: await r.discounts(from, to));
      case _Tab.expenses:
        return _ReportData(tab: _Tab.expenses, from: from, to: to, summary: summary, expensesC: spentC, expenses: await s.expenses.between(from, to));
      case _Tab.retail:
        return _ReportData(tab: _Tab.retail, from: from, to: to, summary: summary, expensesC: spentC, retail: await r.retailSold(from, to));
      case _Tab.stock:
        return _ReportData(tab: _Tab.stock, from: from, to: to, summary: summary, expensesC: spentC, stock: await r.stockValue(_stockBy), noCostProducts: await s.catalog.countNoCost());
    }
  }

  Future<void> _pickCustom() async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDateRange: _custom ?? DateTimeRange(start: DateTime(now.year, now.month), end: now),
    );
    if (r != null) {
      setState(() {
        _custom = r;
        _period = _Period.custom;
      });
    }
  }

  Future<void> _exportWith(Future<(String, SheetData)> Function() build) async {
    setState(() => _exporting = true);
    try {
      final (name, sheet) = await build();
      final bytes = await writeBook([sheet]);
      if (mounted) await saveFile(context, bytes, name);
    } catch (e) {
      if (mounted) toast(context, 'The export did not work: $e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<(String, SheetData)> _table(_ReportData d) async {
    final group = groupByLabel(_by);
    final total = d.summary.profitC;
    return (
      'Caspe profit by ${group.toLowerCase()} ${dayKey(d.from)}.xlsx',
      (
        'Profit by ${group.toLowerCase()}',
        [group, 'Sales', 'Cost', 'Profit', 'Margin %', 'Share of profit %', 'Sales with no cost yet'],
        <List<Object?>>[
          for (final r in d.rows)
            [r.label, r.salesC / 100, r.costC / 100, r.profitC / 100, _round(r.margin * 100), total == 0 ? 0.0 : _round(r.profitC * 100 / total), r.noCostC / 100],
          ['Total', d.summary.salesC / 100, d.summary.costC / 100, total / 100, null, null, d.summary.noCostC / 100],
          ['Losses at cost', null, null, -d.summary.lossesC / 100, null, null],
          ['Profit after losses', null, null, d.summary.afterLossesC / 100, null, null],
          if (context.read<AppState>().expensesOn) ...[
            ['Expenses', null, null, -d.expensesC / 100, null, null],
            ['Profit after expenses', null, null, (d.summary.afterLossesC - d.expensesC) / 100, null, null],
          ],
        ]
      )
    );
  }

  static double _round(double v) => (v * 10).round() / 10;

  /// The same columns as the past profit import, so the file can be read back in.
  Future<(String, SheetData)> _allLines(AppState s, _ReportData d, String? categoryId, String name) async => (
        'Caspe profit data ${categoryId == null ? '' : '${name.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), '')} '}${dayKey(d.from)}.xlsx',
        ('Past profit', const [...profitHeaders, 'Sales with no cost yet'], await s.reports.exportLines(d.from, d.to, categoryId: categoryId))
      );

  Future<void> _exportLines(AppState s, _ReportData d) async {
    final picked = await pickCategory(context, 'Export which category?');
    if (picked == null || !mounted) return;
    await _exportWith(() => _allLines(s, d, picked.$1, picked.$2));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return DataView<_ReportData>(
      deps: [_period, _custom, _by, _stockBy, _waitingBy, _tab, startOfDay(DateTime.now())],
      load: () => _load(s),
      builder: (context, d) => LayoutBuilder(builder: (context, c) {
        final wide = isWide(context, c.maxWidth);
        final last = d.to.subtract(const Duration(hours: 12));
        final side = wide ? 32.0 : 16.0;
        return CustomScrollView(slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, side, side, 0),
            sliver: SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(child: H1('Reports')),
            if (_exporting) const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
            MenuAnchor(
              builder: (context, menu, _) => IconButton(
                tooltip: 'Import and export',
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                icon: const Icon(Icons.more_vert),
              ),
              menuChildren: [
                MenuItemButton(leadingIcon: const Icon(Icons.receipt_long_outlined), onPressed: () => exportSales(context), child: const Text('Save sales to Excel')),
                MenuItemButton(leadingIcon: const Icon(Icons.inventory_2_outlined), onPressed: () => exportInventory(context), child: const Text('Save inventory to Excel')),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.upload_file),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PastProfitScreen())),
                  child: const Text('Import past profit'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.download),
                  onPressed: _exporting ? null : () => _exportLines(s, d),
                  child: const Text('Export profit data (can be imported again)'),
                ),
                if (d.tab == _Tab.profit)
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.table_view_outlined),
                    onPressed: _exporting || d.rows.isEmpty ? null : () => _exportWith(() => _table(d)),
                    child: Text('Export profit by ${groupByLabel(_by).toLowerCase()}'),
                  ),
              ],
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in _periodLabels.entries)
              ChoiceChip(label: Text(e.value), selected: _period == e.key, selectedColor: C.blush, onSelected: (_) => setState(() => _period = e.key)),
            ChoiceChip(label: const Text('Pick dates'), selected: _period == _Period.custom, selectedColor: C.blush, onSelected: (_) => _pickCustom()),
          ]),
          const SizedBox(height: 20),
          _summary(d, dayKey(d.from) == dayKey(last) ? dateLabel(d.from) : '${dateLabel(d.from)} to ${dateLabel(last)}', wide, s.expensesOn),
          const SizedBox(height: 24),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<_Tab>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Tab.profit, label: Text('Profit')),
                ButtonSegment(value: _Tab.noCost, label: Text('No cost yet')),
                ButtonSegment(value: _Tab.discounts, label: Text('Discounts')),
                ButtonSegment(value: _Tab.losses, label: Text('Losses')),
                ButtonSegment(value: _Tab.expenses, label: Text('Expenses')),
                ButtonSegment(value: _Tab.retail, label: Text('Sold by the kilo')),
                ButtonSegment(value: _Tab.stock, label: Text('Stock value')),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ),
          const SizedBox(height: 16),
              ]),
            ),
          ),
          ...switch (d.tab) {
            _Tab.profit => [_profitBy(d, side, wide), _gap, _dailyPanel(d, side)],
            _Tab.noCost => [_waiting(d, side)],
            _Tab.discounts => [_discounts(d, side)],
            _Tab.losses => _losses(d, side),
            _Tab.expenses => [_expenses(s, d, side)],
            _Tab.retail => [_retail(d, side)],
            _Tab.stock => [_stockPanel(d.stock, d.noCostProducts, side)],
          },
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ]);
      }),
    );
  }

  /// One big number, then the ones behind it on a plain line.
  Widget _summary(_ReportData d, String dates, bool wide, bool expensesOn) {
    final m = d.summary;
    Widget part(String label, String value, {Color? color}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: labelStyle),
          Text(value, style: monoStyle(size: 20, weight: FontWeight.w600, color: color ?? C.ink)),
        ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Profit after losses, $dates', style: const TextStyle(color: C.text2)),
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(peso(m.afterLossesC), style: monoStyle(size: wide ? 56 : 40, weight: FontWeight.w600, color: m.afterLossesC < 0 ? C.bad : C.wine900)),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 32, runSpacing: 12, children: [
        part('Sales', peso(m.salesC)),
        part('Profit from whole sacks', peso(m.sackProfitC)),
        part('Profit from retail', peso(m.retailProfitC)),
        part('Losses', peso(m.lossesC), color: m.lossesC > 0 ? C.bad : null),
      ]),
      if (expensesOn) ...[
        const SizedBox(height: 16),
        Panel(
          color: C.blush,
          child: Wrap(spacing: 32, runSpacing: 12, children: [
            part('Profit after losses', peso(m.afterLossesC)),
            part('Expenses', peso(d.expensesC), color: d.expensesC > 0 ? C.bad : null),
            part('Profit after expenses', peso(m.afterLossesC - d.expensesC), color: m.afterLossesC - d.expensesC < 0 ? C.bad : C.wine900),
          ]),
        ),
      ],
      if (m.importedC != 0) ...[
        const SizedBox(height: 8),
        Text('Includes ${peso(m.importedC)} profit imported from Excel.', style: const TextStyle(color: C.text2)),
      ],
      if (m.noCostC > 0) ...[
        const SizedBox(height: 8),
        Text('${peso(m.noCostC)} of these sales has no cost yet, so it is not in profit.', style: const TextStyle(color: C.text2)),
      ],
      if (m.unexplainedC > 0) ...[
        const SizedBox(height: 12),
        Panel(
          color: C.warnBg,
          child: Row(children: [
            Expanded(
              child: Text('${peso(m.unexplainedC)} of feed is missing and not explained yet. It is not counted as a loss.',
                  style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 12),
            OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SacksScreen(tab: 2))), child: const Text('Trace it')),
          ]),
        ),
      ],
    ]);
  }

  static const _gap = SliverToBoxAdapter(child: SizedBox(height: 16));

  /// A white table: a title, column names that stay on top while its rows scroll, then the rows.
  /// Each column is its name and width; every column after the first is on the right.
  Widget _section(double side,
      {required Widget title, required List<(String, int)> cols, required int rows, required List<Widget> Function(int i) cells, Widget? empty, Widget? Function(int i)? under}) {
    Widget line(List<Widget> cells) => Row(children: [
          for (final (i, w) in cells.indexed)
            Expanded(
              flex: cols[i].$2,
              child: i == 0
                  ? w
                  : Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Align(alignment: Alignment.centerRight, child: FittedBox(fit: BoxFit.scaleDown, child: w)),
                    ),
            ),
        ]);
    Widget sheet(Widget child, EdgeInsets padding) => Padding(
          padding: EdgeInsets.symmetric(horizontal: side),
          child: Material(color: C.surface, child: Padding(padding: padding, child: child)),
        );
    final scale = MediaQuery.textScalerOf(context).scale(20) / 20;
    return SliverMainAxisGroup(slivers: [
      SliverToBoxAdapter(child: sheet(title, const EdgeInsets.fromLTRB(16, 16, 16, 8))),
      if (rows == 0)
        SliverToBoxAdapter(child: sheet(empty ?? const SizedBox.shrink(), const EdgeInsets.fromLTRB(16, 0, 16, 16)))
      else ...[
        SliverPersistentHeader(
          pinned: true,
          delegate: PinnedHeader(
            height: 40 * (scale < 1 ? 1 : scale),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Container(
                decoration: const BoxDecoration(color: C.surface, border: Border(bottom: BorderSide(color: C.borderInput))),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: line([for (final c in cols) Text(c.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: labelStyle)]),
              ),
            ),
          ),
        ),
        SliverList.builder(
          itemCount: rows,
          itemBuilder: (context, i) {
            final below = under?.call(i);
            return sheet(
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [line(cells(i)), if (below != null) below]),
              EdgeInsets.fromLTRB(16, 8, 16, i == rows - 1 ? 16 : 8),
            );
          },
        ),
      ],
    ]);
  }

  Widget _money(int c, {Color color = C.ink, FontWeight weight = FontWeight.w500}) => Text(peso(c), style: monoStyle(size: 14, color: color, weight: weight));

  Widget _profitBy(_ReportData d, double side, bool wide) {
    final total = d.summary.profitC;
    final maxP = d.rows.fold<int>(0, (m, r) => r.profitC > m ? r.profitC : m);
    return _section(
      side,
      title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('Profit by ${groupByLabel(_by).toLowerCase()}'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final g in GroupBy.values)
            ChoiceChip(label: Text(groupByLabel(g)), selected: _by == g, selectedColor: C.blush, onSelected: (_) => setState(() => _by = g)),
        ]),
      ]),
      empty: emptyState('No sales in this period.', icon: Icons.bar_chart),
      cols: [(groupByLabel(_by), 4), ('Sales', 3), if (wide) ('Cost', 3), ('Profit', 3), if (wide) ('Margin', 2), if (wide) ('Of all profit', 2)],
      rows: d.rows.length,
      cells: (i) {
        final r = d.rows[i];
        return [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.label, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (!wide) Text('margin ${(r.margin * 100).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 13, color: C.text2)),
          ]),
          _money(r.salesC),
          if (wide) _money(r.costC, color: C.text2),
          _money(r.profitC, color: r.profitC < 0 ? C.bad : C.wine900, weight: FontWeight.w600),
          if (wide) Text('${(r.margin * 100).toStringAsFixed(1)}%', style: monoStyle(size: 14)),
          if (wide) Text(total > 0 ? '${(r.profitC * 100 / total).toStringAsFixed(0)}%' : '', style: monoStyle(size: 14)),
        ];
      },
      under: (i) {
        final r = d.rows[i];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (r.noCostC > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                noCostChip,
                Text('${peso(r.noCostC)} of these sales is not in profit', style: const TextStyle(fontSize: 13, color: C.text2)),
              ]),
            ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Container(
              height: 6,
              color: C.borderSubtle,
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: maxP <= 0 || r.profitC <= 0 ? 0 : r.profitC / maxP,
                heightFactor: 1,
                child: Container(color: C.rose500),
              ),
            ),
          ),
        ]);
      },
    );
  }

  /// Rows with a name, one amount in the middle, and money on the right.
  Widget _simple(double side,
          {required Widget title, required (String, String, String) cols, required List<(String, String, int, Color)> rows, required Widget empty, bool noCost = false}) =>
      _section(
        side,
        title: title,
        empty: empty,
        cols: [(cols.$1, 5), (cols.$2, 3), (cols.$3, 3)],
        rows: rows.length,
        cells: (i) => [
          noCost
              ? Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [Text(rows[i].$1), noCostChip])
              : Text(rows[i].$1),
          Text(rows[i].$2, style: monoStyle(size: 13, color: C.text2)),
          _money(rows[i].$3, color: rows[i].$4),
        ],
      );

  /// Sales waiting for a cost, in groups.
  Widget _waiting(_ReportData d, double side) => _simple(
        side,
        noCost: true,
        title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          H2('${peso(d.summary.noCostC)} sold with no cost yet',
              trailing: TextButton(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WaitingCostScreen())),
                child: const Text('Add costs'),
              )),
          const Text('It is in your sales, not in profit.', style: TextStyle(color: C.text2)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final g in const [GroupBy.category, GroupBy.brand, GroupBy.animal, GroupBy.product])
              ChoiceChip(label: Text(groupByLabel(g)), selected: _waitingBy == g, selectedColor: C.blush, onSelected: (_) => setState(() => _waitingBy = g)),
          ]),
        ]),
        empty: emptyState('Every sale in this period has a cost.', icon: Icons.check_circle_outline),
        cols: (groupByLabel(_waitingBy), _waitingBy == GroupBy.product ? '' : 'Products', 'Sales'),
        rows: [for (final r in d.waiting) (r.label, _waitingBy == GroupBy.product ? '' : '${r.lines}', r.noCostC, C.ink)],
      );

  Widget _discounts(_ReportData d, double side) => _simple(
        side,
        title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          H2('${peso(d.discounts.fold<int>(0, (t, r) => t + r.$3))} given as discounts'),
          const Text('Already taken out of sales and profit.', style: TextStyle(color: C.text2)),
        ]),
        empty: emptyState('No discounts in this period.', icon: Icons.sell_outlined),
        cols: ('Customer', 'Sales', 'Discount'),
        rows: [for (final r in d.discounts) (r.$1, '${r.$2}', r.$3, C.ink)],
      );

  Widget _expenses(AppState s, _ReportData d, double side) {
    final kinds = <String, (int, int)>{};
    for (final e in d.expenses) {
      final (n, c) = kinds[e.category] ?? (0, 0);
      kinds[e.category] = (n + 1, c + e.amountC);
    }
    final rows = kinds.entries.toList()..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    return _simple(
      side,
      title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('${peso(d.expensesC)} in expenses',
            trailing: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExpensesScreen())),
              child: const Text('Add or change'),
            )),
        const ExpenseSwitch(),
      ]),
      empty: emptyState('No expenses in this period.', icon: Icons.payments_outlined),
      cols: ('Expense', 'Entries', 'Amount'),
      rows: [for (final e in rows) (e.key, '${e.value.$1}', e.value.$2, C.bad)],
    );
  }

  Widget _dailyPanel(_ReportData d, double side) {
    final maxT = d.daily.fold<int>(0, (m, x) => x.barC > m ? x.barC : m);
    final hasOther = d.daily.any((x) => x.otherC != 0);
    final days = d.daily.reversed.toList();
    return _section(
      side,
      title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2(d.byMonth ? 'Profit by month' : 'Profit by day'),
        const SizedBox(height: 4),
        Wrap(spacing: 16, runSpacing: 4, children: [
          const _Key(color: C.wine900, text: 'Whole sacks'),
          const _Key(color: C.rose500, text: 'Retail'),
          if (hasOther) const _Key(color: C.rose400, text: 'Imported, not split'),
        ]),
      ]),
      cols: [(d.byMonth ? 'Month' : 'Day', 8), ('Profit', 3)],
      rows: days.length,
      cells: (i) {
        final x = days[i];
        return [
          Row(children: [
            SizedBox(width: context.grow(84), child: Text(d.byMonth ? monthLabel(x.day) : shortDate(x.day), style: monoStyle(size: 13, color: C.text2))),
            Expanded(child: LayoutBuilder(builder: (context, c) {
              double w(int v) => maxT <= 0 || v <= 0 ? 0 : c.maxWidth * 0.99 * v / maxT;
              return Row(children: [
                Container(width: w(x.sackC), height: 14, color: C.wine900),
                Container(width: w(x.retailC), height: 14, color: C.rose500),
                Container(width: w(x.otherC), height: 14, color: C.rose400),
              ]);
            })),
          ]),
          Text(peso(x.totalC), style: monoStyle(size: 13)),
        ];
      },
    );
  }

  List<Widget> _losses(_ReportData d, double side) {
    Widget list(String title, String first, List<LossRow> rows) => _simple(
          side,
          title: H2(title),
          empty: const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No losses in this period.', style: TextStyle(color: C.text2))),
          cols: (first, 'Amount', 'Money lost'),
          rows: [
            for (final r in rows)
              (r.label, [if (r.units != 0) '${r.units}', if (r.grams != 0) kg(r.grams)].join(' + '), r.valueC, r.valueC > 0 ? C.bad : C.ok),
          ],
        );
    String words(StockFix f) =>
        '${f.units < 0 ? '-' : '+'}${f.product.isSack ? packCount('sack', f.units.abs()) : f.product.packWords(f.units.abs())}';
    return [
      SliverPadding(padding: EdgeInsets.symmetric(horizontal: side), sliver: SliverToBoxAdapter(child: _forecast(d.forecast))),
      _gap,
      list('Losses by reason', 'Reason', d.lossReasons),
      _gap,
      list('Products that lost the most', 'Product', d.lossProducts),
      _gap,
      _section(
        side,
        title: const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          H2('Stock corrections'),
          Text('Counts that were set right by hand. Not counted as losses.', style: TextStyle(color: C.text2)),
        ]),
        empty: const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No corrections in this period.', style: TextStyle(color: C.text2))),
        cols: const [('Product', 5), ('When', 3), ('Change', 3)],
        rows: d.fixes.length,
        cells: (i) {
          final f = d.fixes[i];
          return [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(f.product.name),
              if ((f.note ?? '').isNotEmpty) Text(f.note!, style: const TextStyle(fontSize: 13, color: C.text2)),
            ]),
            Text(dateTimeLabel(f.at), style: monoStyle(size: 12, color: C.text2)),
            Text(words(f), style: monoStyle(size: 13, color: f.units < 0 ? C.ink : C.ok)),
          ];
        },
      ),
    ];
  }

  Widget _amountRow(String label, String amount, String value, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(amount, style: monoStyle(size: 13, color: C.text2)),
          SizedBox(width: context.grow(130), child: Text(value, textAlign: TextAlign.right, style: monoStyle(size: 14, color: color))),
        ]),
      );

  Widget _forecast(LossForecast? f) {
    if (f == null) {
      return const Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          H2('Loss forecast'),
          SizedBox(height: 4),
          Text('This starts after ${LossForecast.minWeeks} full weeks of records. Importing past profit with a Losses column starts it sooner.', style: TextStyle(color: C.text2)),
        ]),
      );
    }
    final t = f.trend;
    final trend = t == null
        ? null
        : t.abs() < 0.05
            ? 'Losses are about the same as the month before.'
            : 'Losses are ${(t.abs() * 100).round()}% ${t > 0 ? 'higher' : 'lower'} than the month before.';
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('Likely losses in the next ${f.days} days'),
        Text(peso(f.expectedC), style: monoStyle(size: 36, weight: FontWeight.w600, color: C.bad)),
        Text('Most likely between ${peso(f.lowC)} and ${peso(f.highC)}, if nothing changes. Based on the last ${f.weeks} weeks, with recent weeks counting more.',
            style: const TextStyle(color: C.text2)),
        if (trend != null) ...[const SizedBox(height: 8), Text(trend, style: const TextStyle(fontWeight: FontWeight.w600))],
        if (f.products.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Where to look first', style: labelStyle),
          for (final p in f.products) _amountRow(p.label, p.grams > 0 ? kg(p.grams) : '', peso(p.valueC), C.bad),
        ],
      ]),
    );
  }

  Widget _retail(_ReportData d, double side) {
    final grams = d.retail.fold<int>(0, (sum, r) => sum + r.grams);
    return _simple(
      side,
      title: H2('${kg(grams)} sold loose',
          trailing: TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SacksScreen(tab: 1))),
            child: const Text('Open sacks'),
          )),
      empty: emptyState('Nothing was sold by the kilo in this period.', icon: Icons.scale_outlined),
      cols: ('Product', 'Kilos', 'Sales'),
      rows: [for (final r in d.retail) (r.label, kg(r.grams), r.valueC, C.ink)],
    );
  }

  Widget _stockPanel(List<BreakdownRow> rows, int noCost, double side) {
    final total = rows.fold<int>(0, (t, r) => t + r.costC);
    return _simple(
      side,
      title: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('${peso(total)} of stock at today\'s cost'),
        if (noCost > 0)
          Text('$noCost product${noCost == 1 ? ' has' : 's have'} no cost yet and count${noCost == 1 ? 's' : ''} as zero here.', style: const TextStyle(color: C.text2)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final g in const [GroupBy.category, GroupBy.brand])
            ChoiceChip(label: Text('By ${groupByLabel(g).toLowerCase()}'), selected: _stockBy == g, selectedColor: C.blush, onSelected: (_) => setState(() => _stockBy = g)),
        ]),
      ]),
      empty: emptyState('No products yet.'),
      cols: (groupByLabel(_stockBy), 'Products', 'Value'),
      rows: [for (final r in rows) (r.label, '${r.lines}', r.costC, C.ink)],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 12, height: 12, color: color),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(fontSize: 13, color: C.text2)),
      ]);
}
