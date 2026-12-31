import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../data/settings_repo.dart';
import '../state/app_state.dart';
import 'expenses_screen.dart';
import 'home_screen.dart';
import 'inventory/inventory_screen.dart';
import 'reports/reports_screen.dart';
import 'sales/sales_screen.dart';
import 'sell/sell_screen.dart';
import 'settings/settings_screen.dart';
import 'widgets.dart';
import 'text_scale.dart';

class _Tab {
  const _Tab(this.key, this.label, this.icon);
  final String key;
  final String label;
  final IconData icon;
}

const _tabs = [
  _Tab('home', 'Home', Icons.home_outlined),
  _Tab('sell', 'Sell', Icons.point_of_sale_outlined),
  _Tab('sales', 'Sales', Icons.receipt_long_outlined),
  _Tab('inventory', 'Inventory', Icons.inventory_2_outlined),
  _Tab('reports', 'Reports', Icons.bar_chart_outlined),
  _Tab('settings', 'Settings', Icons.settings_outlined),
];

/// The pages opened so far stay alive behind the one on screen, so each keeps its
/// filters, search and place in the list until the app closes. The key keeps them
/// when the tablet is turned and the layout changes.
final _pagesKey = GlobalKey();

class _Pages extends StatefulWidget {
  const _Pages({super.key, required this.tab, required this.turn});
  final String tab;
  final int turn; // a new number opens every page fresh, except Settings

  @override
  State<_Pages> createState() => _PagesState();
}

class _PagesState extends State<_Pages> {
  final _opened = <String>[];

  Widget _body(String tab) {
    switch (tab) {
      case 'sell':
        return const SellScreen();
      case 'sales':
        return const SalesScreen();
      case 'inventory':
        return const InventoryScreen();
      case 'reports':
        return const ReportsScreen();
      case 'settings':
        return const SettingsScreen();
      case 'more':
        return const _MoreScreen();
      default:
        return const HomeScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_opened.contains(widget.tab)) _opened.add(widget.tab);
    return Stack(fit: StackFit.expand, children: [
      for (final k in _opened)
        Offstage(
          key: ValueKey(k == 'settings' ? k : '$k-${widget.turn}'),
          offstage: k != widget.tab,
          child: TickerMode(
            enabled: k == widget.tab,
            child: ExcludeFocus(excluding: k != widget.tab, child: PrimaryScrollController.none(child: _body(k))),
          ),
        ),
    ]);
  }
}

/// Top tab bar on tablets, bottom bar on phones. No sign-in and no lock.
class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return LayoutBuilder(builder: (context, c) {
        final wide = isWide(context, c.maxWidth);
        if (wide) {
          return Scaffold(
            body: SafeArea(
              child: Column(children: [
                const _TopBar(tabs: _tabs),
                Expanded(child: _Pages(key: _pagesKey, tab: s.tab == 'more' ? 'home' : s.tab, turn: s.pagesTurn)),
              ]),
            ),
          );
        }
        // Phone: Home, Sell, Stock, Sales, More.
        const phoneKeys = ['home', 'sell', 'inventory', 'sales', 'more'];
        final current = phoneKeys.contains(s.tab) ? s.tab : 'more';
        return Scaffold(
          body: SafeArea(child: _Pages(key: _pagesKey, tab: s.tab, turn: s.pagesTurn)),
          bottomNavigationBar: NavigationBar(
            selectedIndex: phoneKeys.indexOf(current),
            indicatorColor: C.blush,
            onDestinationSelected: (i) => s.goTab(phoneKeys[i]),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), label: 'Sell'),
              NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Stock'),
              NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Sales'),
              NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
            ],
          ),
        );
      });
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.tabs});
  final List<_Tab> tabs;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final roomy = MediaQuery.sizeOf(context).width >= context.grow(1000);
    return Container(
      height: context.grow(64),
      decoration: const BoxDecoration(color: C.surface, border: Border(bottom: BorderSide(color: C.borderSubtle))),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(children: [
        Container(width: 28, height: 28, decoration: BoxDecoration(color: C.wine900, borderRadius: BorderRadius.circular(6)),
            child: Center(child: Container(width: 10, height: 10, color: C.rose400))),
        const SizedBox(width: 10),
        Flexible(
          child: Text(s.settings[K.storeName] ?? 'Caspe Inventory',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: C.wine900)),
        ),
        const SizedBox(width: 24),
        for (final t in tabs)
          InkWell(
            onTap: () => s.goTab(t.key),
            child: Container(
              height: context.grow(64),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: s.tab == t.key ? C.wine900 : Colors.transparent, width: 3)),
              ),
              child: Text(t.label,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: s.tab == t.key ? FontWeight.w600 : FontWeight.w500,
                      color: s.tab == t.key ? C.wine900 : C.text2)),
            ),
          ),
        const Spacer(),
        if (roomy && s.manualMode) const Padding(padding: EdgeInsets.only(right: 12), child: StatusChip('Adding a missed sale', kind: ChipKind.info)),
        if (roomy) StatusChip('Device ${s.settings[K.deviceCode] ?? 'T1'}', kind: ChipKind.quiet, icon: Icons.tablet_android),
      ]),
    );
  }
}

/// Phone "More": the areas that do not fit the bottom bar.
class _MoreScreen extends StatelessWidget {
  const _MoreScreen();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    Widget tile(IconData icon, String title, String sub, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            padding: EdgeInsets.zero,
            child: ListTile(leading: Icon(icon, color: C.wine900), title: Text(title), subtitle: Text(sub), onTap: onTap, minVerticalPadding: 14),
          ),
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      const H1('More'),
      const SizedBox(height: 16),
      tile(Icons.bar_chart_outlined, 'Reports', 'Profit, losses and stock value', () => s.goTab('reports')),
      tile(Icons.payments_outlined, 'Expenses', 'Salaries, daily needs, parcels and more',
          () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExpensesScreen()))),
      tile(Icons.settings_outlined, 'Settings', 'Store, printer, backup and more', () => s.goTab('settings')),
    ]);
  }
}
