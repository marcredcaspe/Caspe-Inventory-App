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
import '../inventory/sacks_screen.dart';
import '../widgets.dart';
import 'past_profit_screen.dart';

enum _Period { today, week, month, year, all, custom }

const _periodLabels = {
  _Period.today: 'Today',
  _Period.week: 'This week',
  _Period.month: 'This month',
  _Period.year: 'This year',
  _Period.all: 'All time',
};

enum _Tab { profit, losses, retail, stock }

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
        return (await s.reports.firstDay() ?? today, tomorrow);
      case _Period.custom:
        final r = _custom!;
        return (startOfDay(r.start), DateTime(r.end.year, r.end.month, r.end.day + 1));
    }
  }

  Future<_ReportData> _load(AppState s) async {
    final (from, to) = await _range(s);
    final r = s.reports;
    final summary = await r.summary(from, to);
    switch (_tab) {
      case _Tab.profit:
        // Past two months, one bar per day would be too many to read.
        final byMonth = to.difference(from).inDays > 62;
        return _ReportData(
          tab: _Tab.profit,
          from: from,
          to: to,
          summary: summary,
          rows: await r.breakdown(from, to, _by),
          daily: await r.daily(from, to, byMonth: byMonth),
          byMonth: byMonth,
        );
      case _Tab.losses:
        return _ReportData(
          tab: _Tab.losses,
          from: from,
          to: to,
          summary: summary,
          lossReasons: await r.lossesByReason(from, to),
          lossProducts: await r.lossesByProduct(from, to),
          forecast: await r.lossForecast(),
        );
      case _Tab.retail:
        return _ReportData(tab: _Tab.retail, from: from, to: to, summary: summary, retail: await r.retailSold(from, to));
      case _Tab.stock:
        return _ReportData(tab: _Tab.stock, from: from, to: to, summary: summary, stock: await r.stockValue(_stockBy));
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
        [group, 'Sales', 'Cost', 'Profit', 'Margin %', 'Share of profit %'],
        <List<Object?>>[
          for (final r in d.rows)
            [r.label, r.salesC / 100, r.costC / 100, r.profitC / 100, _round(r.margin * 100), total == 0 ? 0.0 : _round(r.profitC * 100 / total)],
          ['Total', d.summary.salesC / 100, d.summary.costC / 100, total / 100, null, null],
          ['Losses at cost', null, null, -d.summary.lossesC / 100, null, null],
          ['Profit after losses', null, null, d.summary.afterLossesC / 100, null, null],
        ]
      )
    );
  }

  static double _round(double v) => (v * 10).round() / 10;

  /// The same columns as the past profit import, so the file can be read back in.
  Future<(String, SheetData)> _allLines(AppState s, _ReportData d) async =>
      ('Caspe profit data ${dayKey(d.from)}.xlsx', ('Past profit', profitHeaders, await s.reports.exportLines(d.from, d.to)));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return DataView<_ReportData>(
      deps: [_period, _custom, _by, _stockBy, _tab],
      load: () => _load(s),
      builder: (context, d) => LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 900;
        final last = d.to.subtract(const Duration(hours: 12));
        return ListView(padding: EdgeInsets.all(wide ? 32 : 16), children: [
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
                MenuItemButton(
                  leadingIcon: const Icon(Icons.upload_file),
                  onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PastProfitScreen())),
                  child: const Text('Import past profit'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.download),
                  onPressed: _exporting ? null : () => _exportWith(() => _allLines(s, d)),
                  child: const Text('Export all profit data'),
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
          _summary(d, dayKey(d.from) == dayKey(last) ? dateLabel(d.from) : '${dateLabel(d.from)} to ${dateLabel(last)}', wide),
          const SizedBox(height: 24),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<_Tab>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: _Tab.profit, label: Text('Profit')),
                ButtonSegment(value: _Tab.losses, label: Text('Losses')),
                ButtonSegment(value: _Tab.retail, label: Text('Sold by the kilo')),
                ButtonSegment(value: _Tab.stock, label: Text('Stock value')),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ),
          const SizedBox(height: 16),
          ...switch (d.tab) {
            _Tab.profit => [_profitBy(d), const SizedBox(height: 16), _dailyPanel(d)],
            _Tab.losses => _losses(d),
            _Tab.retail => [_retail(d)],
            _Tab.stock => [_stockPanel(d.stock)],
          },
        ]);
      }),
    );
  }

  /// One big number, then the ones behind it on a plain line.
  Widget _summary(_ReportData d, String dates, bool wide) {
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
      if (m.importedC != 0) ...[
        const SizedBox(height: 8),
        Text('Includes ${peso(m.importedC)} profit imported from Excel.', style: const TextStyle(color: C.text2)),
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

  Widget _profitBy(_ReportData d) {
    final total = d.summary.profitC;
    final shown = d.rows.take(30).toList();
    final maxP = d.rows.fold<int>(0, (m, r) => r.profitC > m ? r.profitC : m);
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('Profit by ${groupByLabel(_by).toLowerCase()}'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final g in GroupBy.values)
            ChoiceChip(label: Text(groupByLabel(g)), selected: _by == g, selectedColor: C.blush, onSelected: (_) => setState(() => _by = g)),
        ]),
        const SizedBox(height: 12),
        if (d.rows.isEmpty) emptyState('No sales in this period.', icon: Icons.bar_chart),
        for (final r in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(r.label, style: const TextStyle(fontWeight: FontWeight.w600))),
                Text(peso(r.profitC), style: monoStyle(weight: FontWeight.w600, color: r.profitC < 0 ? C.bad : C.wine900)),
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Container(
                  height: 8,
                  color: C.borderSubtle,
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: maxP <= 0 || r.profitC <= 0 ? 0 : r.profitC / maxP,
                    heightFactor: 1,
                    child: Container(color: C.rose500),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Sales ${peso(r.salesC)}, margin ${(r.margin * 100).toStringAsFixed(1)}%'
                '${total > 0 ? ', ${(r.profitC * 100 / total).toStringAsFixed(0)}% of all profit' : ''}',
                style: const TextStyle(fontSize: 13, color: C.text2),
              ),
            ]),
          ),
        if (d.rows.length > shown.length)
          Text('And ${d.rows.length - shown.length} more. Export the table to see them all.', style: const TextStyle(color: C.text2)),
      ]),
    );
  }

  Widget _dailyPanel(_ReportData d) {
    final maxT = d.daily.fold<int>(0, (m, x) => x.barC > m ? x.barC : m);
    final hasOther = d.daily.any((x) => x.otherC != 0);
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2(d.byMonth ? 'Profit by month' : 'Profit by day'),
        const SizedBox(height: 4),
        Wrap(spacing: 16, runSpacing: 4, children: [
          const _Key(color: C.wine900, text: 'Whole sacks'),
          const _Key(color: C.rose500, text: 'Retail'),
          if (hasOther) const _Key(color: C.rose400, text: 'Imported, not split'),
        ]),
        const SizedBox(height: 8),
        for (final x in d.daily.reversed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              SizedBox(width: 84, child: Text(d.byMonth ? monthLabel(x.day) : shortDate(x.day), style: monoStyle(size: 13, color: C.text2))),
              Expanded(
                child: LayoutBuilder(builder: (context, c) {
                  double w(int v) => maxT <= 0 || v <= 0 ? 0 : c.maxWidth * 0.99 * v / maxT;
                  return Row(children: [
                    Container(width: w(x.sackC), height: 14, color: C.wine900),
                    Container(width: w(x.retailC), height: 14, color: C.rose500),
                    Container(width: w(x.otherC), height: 14, color: C.rose400),
                  ]);
                }),
              ),
              SizedBox(width: 120, child: Text(peso(x.totalC), textAlign: TextAlign.right, style: monoStyle(size: 13))),
            ]),
          ),
      ]),
    );
  }

  List<Widget> _losses(_ReportData d) {
    Widget list(String title, List<LossRow> rows) => Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            H2(title),
            const SizedBox(height: 8),
            if (rows.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('No losses in this period.', style: TextStyle(color: C.text2))),
            for (final r in rows) _amountRow(r.label, [if (r.units != 0) '${r.units}', if (r.grams != 0) kg(r.grams)].join(' + '), peso(r.valueC), r.valueC > 0 ? C.bad : C.ok),
          ]),
        );
    return [
      _forecast(d.forecast),
      const SizedBox(height: 16),
      list('Losses by reason', d.lossReasons),
      const SizedBox(height: 16),
      list('Products that lost the most', d.lossProducts),
    ];
  }

  Widget _amountRow(String label, String amount, String value, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          Expanded(child: Text(label)),
          Text(amount, style: monoStyle(size: 13, color: C.text2)),
          SizedBox(width: 130, child: Text(value, textAlign: TextAlign.right, style: monoStyle(size: 14, color: color))),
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

  Widget _retail(_ReportData d) {
    final grams = d.retail.fold<int>(0, (sum, r) => sum + r.grams);
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('${kg(grams)} sold loose',
            trailing: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SacksScreen(tab: 1))),
              child: const Text('Open sacks'),
            )),
        if (d.retail.isEmpty) emptyState('Nothing was sold by the kilo in this period.', icon: Icons.scale_outlined),
        for (final r in d.retail) _amountRow(r.label, kg(r.grams), peso(r.valueC), C.ink),
      ]),
    );
  }

  Widget _stockPanel(List<BreakdownRow> rows) {
    final total = rows.fold<int>(0, (t, r) => t + r.costC);
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('${peso(total)} of stock at today\'s cost'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final g in const [GroupBy.category, GroupBy.brand])
            ChoiceChip(label: Text('By ${groupByLabel(g).toLowerCase()}'), selected: _stockBy == g, selectedColor: C.blush, onSelected: (_) => setState(() => _stockBy = g)),
        ]),
        const SizedBox(height: 8),
        for (final r in rows) _amountRow(r.label, '${r.lines} product${r.lines == 1 ? '' : 's'}', peso(r.costC), C.ink),
      ]),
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
