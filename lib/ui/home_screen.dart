import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/backup_service.dart';
import '../data/models.dart';
import '../data/report_repo.dart';
import '../data/settings_repo.dart';
import '../state/app_state.dart';
import 'inventory/product_screen.dart';
import 'inventory/sacks_screen.dart';
import 'inventory/waiting_cost_screen.dart';
import 'sell/sale_tabs.dart';
import 'settings/settings_screen.dart';
import 'settings/update_settings.dart';
import 'widgets.dart';
import 'text_scale.dart';

class _HomeData {
  _HomeData(this.today, this.month, this.days, this.low, this.lowCount, this.openSacks, this.toCheck, this.differences, this.expensesC);
  final ProfitSummary today;
  final ProfitSummary month;
  final List<DayProfit> days;
  final List<Product> low;
  final int lowCount;
  final int openSacks;
  final int toCheck;
  final int differences;
  final int expensesC; // this month, when expenses are turned on
}

/// Profit today, split by sack and retail, updated right after every sale.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<_HomeData> _load(AppState s) async {
    final now = DateTime.now();
    final today = startOfDay(now);
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final monthStart = DateTime(now.year, now.month, 1);
    final (low, lowCount) = await s.catalog.lowStock();
    final sacks = await s.sacks.openSacks();
    final waiting = sacks.where((x) => x.checkedAt == null || x.checkedAt!.isBefore(today)).length;
    final left = s.checksPerDay - await s.sacks.checkedToday();
    return _HomeData(
      await s.reports.summary(today, tomorrow),
      await s.reports.summary(monthStart, tomorrow),
      await s.reports.daily(monthStart, tomorrow),
      low,
      lowCount,
      sacks.length,
      left <= 0 ? 0 : (waiting < left ? waiting : left),
      await s.sacks.openDifferences(),
      s.expensesOn ? await s.expenses.totalC(monthStart, tomorrow) : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    return DataView<_HomeData>(
      deps: [startOfDay(now)], // a new day starts at zero, even if the app stayed open
      load: () => _load(s),
      builder: (context, d) {
        final t = d.today;
        final share = t.profitC <= 0 ? 0.0 : (t.sackProfitC / t.profitC).clamp(0.0, 1.0);
        final greeting = now.hour < 12 ? 'Good morning' : (now.hour < 18 ? 'Good afternoon' : 'Good evening');
        return LayoutBuilder(builder: (context, c) {
          final wide = isWide(context, c.maxWidth);
          final figs = [
            Fig(
              label: 'Profit today',
              value: peso(t.profitC),
              sub: 'Sales ${peso(t.salesC)} · ${t.receipts} receipt${t.receipts == 1 ? '' : 's'}\n'
                  '${t.lossesC == 0 ? 'No losses today' : '${peso(t.afterLossesC)} after ${peso(t.lossesC)} in losses'}',
              highlight: true,
              size: c.maxWidth >= context.grow(1000) ? 56 : 40,
            ),
            Fig(label: 'From whole sacks', value: peso(t.sackProfitC)),
            Fig(label: 'From retail', value: peso(t.retailProfitC), sub: 'By the kilo or piece'),
          ];
          final summary = Panel(
            padding: EdgeInsets.zero,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              wide
                  ? IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Expanded(flex: 4, child: figs[0]),
                        const VerticalDivider(width: 1),
                        Expanded(flex: 3, child: figs[1]),
                        const VerticalDivider(width: 1),
                        Expanded(flex: 3, child: figs[2]),
                      ]),
                    )
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      figs[0],
                      const Divider(height: 1),
                      Row(children: [Expanded(child: figs[1]), Expanded(child: figs[2])]),
                    ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: Container(
                      height: 10,
                      color: t.profitC <= 0 ? C.borderSubtle : C.rose500,
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(widthFactor: share, heightFactor: 1, child: Container(color: C.wine900)),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(children: [
                    const Icon(Icons.square, size: 12, color: C.wine900),
                    const SizedBox(width: 4),
                    Text('By sack ${(share * 100).round()}%', style: const TextStyle(fontSize: 13)),
                    const Spacer(),
                    const Icon(Icons.square, size: 12, color: C.rose500),
                    const SizedBox(width: 4),
                    Text('Retail ${t.profitC <= 0 ? 0 : 100 - (share * 100).round()}%', style: const TextStyle(fontSize: 13)),
                  ]),
                ]),
              ),
            ]),
          );

          final month = Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              H2('Profit this month',
                  trailing: TextButton(onPressed: () => s.goTab('reports'), child: const Text('Open report'))),
              const SizedBox(height: 4),
              Text(peso(d.month.profitC), style: monoStyle(size: 30, weight: FontWeight.w600, color: C.wine900)),
              Text('Sacks ${peso(d.month.sackProfitC)}, retail ${peso(d.month.retailProfitC)}, losses ${peso(d.month.lossesC)}',
                  style: const TextStyle(fontSize: 13, color: C.text2)),
              if (s.expensesOn)
                Text('After ${peso(d.expensesC)} in expenses: ${peso(d.month.afterLossesC - d.expensesC)}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              SizedBox(height: 120, child: _DailyBars(days: d.days)),
            ]),
          );

          final reorder = Panel(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              H2('Reorder soon (${d.lowCount})',
                  trailing: TextButton(onPressed: () => s.showStock(low: true, out: true), child: const Text('See all'))),
              const SizedBox(height: 8),
              if (d.low.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('Nothing is running low.', style: TextStyle(color: C.text2))),
              for (final p in d.low)
                InkWell(
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ProductScreen(productId: p.id))),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text('Low at ${p.isSack ? packCount('sack', p.lowLevel) : p.packWords(p.lowLevel)}', style: const TextStyle(fontSize: 13, color: C.text2)),
                        ]),
                      ),
                      stockStatus(p),
                    ]),
                  ),
                ),
            ]),
          );

          final newSale = Material(
            color: C.rose600,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => s.goTab('sell'),
              child: const Padding(
                padding: EdgeInsets.all(20),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('New sale', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w600)),
                      Text('Sacks, kilos or items', style: TextStyle(color: Colors.white)),
                    ]),
                  ),
                  Icon(Icons.chevron_right, color: Colors.white, size: 32),
                ]),
              ),
            ),
          );

          final sackLine = [
            '${d.openSacks} open',
            if (d.toCheck > 0) '${d.toCheck} to look at today',
            if (d.differences > 0) '${d.differences} difference${d.differences == 1 ? '' : 's'} to trace',
          ].join(', ');
          final sacks = Panel(
            padding: EdgeInsets.zero,
            child: ListTile(
              minVerticalPadding: 14,
              title: const Text('Open sacks', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              subtitle: Text(sackLine),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SacksScreen(tab: d.toCheck == 0 && d.differences > 0 ? 2 : 0))),
            ),
          );

          final noCost = d.month.noCostC == 0
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Panel(
                    padding: EdgeInsets.zero,
                    child: ListTile(
                      minVerticalPadding: 14,
                      title: const Text('No cost yet', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      subtitle: Text('${peso(d.month.noCostC)} sold this month is not in profit'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WaitingCostScreen())),
                    ),
                  ),
                );

          final header = Row(children: [
            const PigSticker(size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                H1('$greeting${(s.settings[K.storeName] ?? '').isEmpty ? '' : ', ${s.settings[K.storeName]}'}'),
                Text(dateLabel(now), style: const TextStyle(color: C.text2)),
              ]),
            ),
          ]);

          // Remind about a backup off the tablet once there is data worth keeping.
          final backupDays = BackupService.daysSinceSaved(s.settings);
          final backupDue = (backupDays == null || backupDays >= 7) && d.month.salesC > 0;
          final backupReminder = backupDue
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Panel(
                    color: C.warnBg,
                    child: Row(children: [
                      const Icon(Icons.backup_outlined, color: C.warn),
                      const SizedBox(width: 12),
                      Expanded(
                          child: Text(
                              backupDays == null
                                  ? 'No backup saved off this tablet yet. Save one to Google Drive or a USB stick.'
                                  : 'Last backup was $backupDays days ago. Save a new one.',
                              style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600))),
                      FilledButton(
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BackupSettings())),
                        child: const Text('Back up'),
                      ),
                    ]),
                  ),
                )
              : const SizedBox.shrink();
          return ListView(
            padding: EdgeInsets.all(wide ? 32 : 16),
            children: [
              header,
              const SizedBox(height: 16),
              const ForgottenSales(),
              const UpdateCard(),
              backupReminder,
              summary,
              const SizedBox(height: 16),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(flex: 3, child: month),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [newSale, const SizedBox(height: 16), sacks, noCost, const SizedBox(height: 16), reorder])),
                ])
              else ...[
                newSale,
                const SizedBox(height: 16),
                sacks,
                noCost,
                const SizedBox(height: 16),
                month,
                const SizedBox(height: 16),
                reorder,
              ],
            ],
          );
        });
      },
    );
  }
}

/// Daily profit bars for the month, stacked sack (dark) and retail (rose).
class _DailyBars extends StatelessWidget {
  const _DailyBars({required this.days});
  final List<DayProfit> days;

  @override
  Widget build(BuildContext context) {
    final maxV = days.fold<int>(1, (m, d) => d.barC > m ? d.barC : m);
    return Semantics(
      label: 'Daily profit this month',
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (final d in days)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: Tooltip(
                message: '${d.day.day}: ${peso(d.totalC)}',
                child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                  if (d.otherC > 0) Container(height: 110 * d.otherC / maxV, color: C.rose400),
                  if (d.retailC > 0) Container(height: 110 * d.retailC / maxV, color: C.rose500),
                  if (d.sackC > 0) Container(height: 110 * d.sackC / maxV, color: C.wine900),
                  if (d.barC <= 0) Container(height: 2, color: C.borderSubtle),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
