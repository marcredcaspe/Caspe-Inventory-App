import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'difference_screen.dart';
import 'sack_sheets.dart';
import 'sack_trail_screen.dart';
import '../text_scale.dart';

class _SacksData {
  _SacksData(this.sacks, this.checkedToday, this.open, this.solved);
  final List<OpenSack> sacks;
  final int checkedToday;
  final List<Difference> open;
  final List<Difference> solved;
}

/// Open sacks without the nightly weigh-in: glance at a few a day, weigh only the
/// ones that look wrong, and trace every difference.
class SacksScreen extends StatefulWidget {
  const SacksScreen({super.key, this.tab = 0});
  final int tab;

  @override
  State<SacksScreen> createState() => _SacksScreenState();
}

class _SacksScreenState extends State<SacksScreen> {
  late int _tab = widget.tab;
  String _search = '';
  bool _showSolved = false;

  Future<_SacksData> _load(AppState s) async => _SacksData(
        await s.sacks.openSacks(),
        await s.sacks.checkedToday(),
        await s.sacks.differences(solved: false),
        _showSolved ? await s.sacks.differences(solved: true) : const [],
      );

  void _open(Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  Future<void> _looksRight(AppState s, Product p) async {
    await s.sacks.looksRight(p, userId: s.user!.id);
    await s.changed();
    if (mounted) toast(context, '${p.name} checked successfully');
  }

  /// Today's short list: below-zero sacks always, then the riskiest not yet checked today.
  List<OpenSack> _todo(_SacksData d, int perDay) {
    final today = startOfDay(DateTime.now());
    final waiting = d.sacks.where((x) => x.checkedAt == null || x.checkedAt!.isBefore(today)).toList();
    final below = waiting.where((x) => x.product.stockGrams < 0).toList();
    final left = perDay - d.checkedToday;
    final rest = waiting.where((x) => x.product.stockGrams > 0).take(left < 0 ? 0 : left);
    return [...below, ...rest];
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Open sacks'), backgroundColor: C.surface),
      body: SafeArea(
        child: DataView<_SacksData>(
          deps: [_showSolved],
          load: () => _load(s),
          builder: (context, d) {
            final todo = _todo(d, s.checksPerDay);
            final q = _search.toLowerCase();
            final all = q.isEmpty
                ? d.sacks
                : d.sacks.where((x) => x.product.name.toLowerCase().contains(q) || (x.product.brandName ?? '').toLowerCase().contains(q)).toList();
            final diffs = [...d.open, ...d.solved];
            final (List<Widget> top, int n, Widget Function(int) item) = switch (_tab) {
              0 => (
                  [
                    Text(
                      todo.isEmpty
                          ? 'Nothing left to check today.'
                          : 'Look inside ${todo.length == 1 ? 'this sack' : 'these ${todo.length} sacks'}. No scale needed unless one looks wrong.',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      d.sacks.isEmpty
                          ? 'There are no open sacks.'
                          : 'The app picks the sacks that sold the most since anyone last looked, so all ${d.sacks.length} take turns.',
                      style: const TextStyle(color: C.text2),
                    ),
                    const SizedBox(height: 16),
                  ],
                  todo.length,
                  (int i) => _todoCard(s, todo[i]),
                ),
              1 => (
                  [
                    TextField(
                      decoration: deco('Search open sacks', prefix: const Icon(Icons.search)),
                      onChanged: (v) => setState(() => _search = v.trim()),
                    ),
                    const SizedBox(height: 16),
                    if (all.isEmpty) emptyState(q.isEmpty ? 'No open sacks. Open one from a product, or while selling by the kilo.' : 'No open sack matches that.', icon: Icons.scale_outlined),
                  ],
                  all.length,
                  (int i) => _row(all[i]),
                ),
              _ => (
                  [
                    if (d.open.isEmpty)
                      emptyState('Every difference is explained.', icon: Icons.check_circle_outline)
                    else ...[
                      Text('${peso(d.open.where((x) => x.isShort).fold(0, (sum, x) => sum + x.valueC))} of feed is missing and not explained yet.',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      const Text('Tap one to see the sales behind it and find the cause.', style: TextStyle(color: C.text2)),
                      const SizedBox(height: 16),
                    ],
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => setState(() => _showSolved = !_showSolved),
                        child: Text(_showSolved ? 'Hide explained ones' : 'Show explained ones'),
                      ),
                    ),
                  ],
                  diffs.length,
                  (int i) => _diffRow(diffs[i]),
                ),
            };
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.grow(860)),
                child: ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: n + 1,
                  itemBuilder: (context, i) => i > 0
                      ? item(i - 1)
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: SegmentedButton<int>(
                              segments: [
                                const ButtonSegment(value: 0, label: Text('Today')),
                                ButtonSegment(value: 1, label: Text('All open (${d.sacks.length})')),
                                ButtonSegment(value: 2, label: Text('Differences (${d.open.length})')),
                              ],
                              selected: {_tab},
                              onSelectionChanged: (v) => setState(() => _tab = v.first),
                            ),
                          ),
                          const SizedBox(height: 20),
                          ...top,
                        ]),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _todoCard(AppState s, OpenSack x) {
    final p = x.product;
    final below = p.stockGrams < 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          SackLevel(product: p, width: 180),
          const SizedBox(height: 6),
          Text(
            below
                ? 'More kilos were sold than were open. A sack was probably opened without recording it.'
                : '${kg(x.soldG)} sold loose since ${x.checkedAt == null ? 'it was first tracked' : shortDate(x.checkedAt!)}.',
            style: TextStyle(fontSize: 14, color: below ? C.bad : C.text2),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 12, runSpacing: 8, children: [
            if (below)
              FilledButton(onPressed: () => openSackSheet(context, p), child: const Text('Record the opened sack'))
            else
              FilledButton(onPressed: () => _looksRight(s, p), child: const Text('Looks right')),
            OutlinedButton(onPressed: () => weighSheet(context, p), child: Text(below ? 'Weigh it' : 'Looks wrong, weigh it')),
            TextButton(onPressed: () => _open(SackTrailScreen(productId: p.id)), child: const Text('See what sold')),
          ]),
        ]),
      ),
    );
  }

  Widget _row(OpenSack x) {
    final p = x.product;
    return Column(children: [
      InkWell(
        onTap: () => _open(SackTrailScreen(productId: p.id)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SackLevel(product: p),
              ]),
            ),
            const SizedBox(width: 12),
            Text(x.checkedAt == null ? 'Not checked yet' : 'Checked ${shortDate(x.checkedAt!)}', style: const TextStyle(fontSize: 13, color: C.text2)),
            const Icon(Icons.chevron_right, color: C.text2),
          ]),
        ),
      ),
      const Divider(height: 1),
    ]);
  }

  Widget _diffRow(Difference d) {
    return Column(children: [
      InkWell(
        onTap: () => _open(DifferenceScreen(id: d.id)),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.productName, style: const TextStyle(fontWeight: FontWeight.w600)),
                Text('Found ${dateTimeLabel(d.createdAt)}. System ${kg(d.expectedG)}, scale ${kg(d.foundG)}.', style: const TextStyle(fontSize: 13, color: C.text2)),
              ]),
            ),
            const SizedBox(width: 12),
            if (d.solved)
              const StatusChip('Explained', kind: ChipKind.ok)
            else
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${kg(d.leftG.abs())} ${d.isShort ? 'missing' : 'extra'}',
                    style: TextStyle(fontWeight: FontWeight.w600, color: d.isShort ? C.bad : C.info)),
                Text(peso(d.valueC), style: monoStyle(size: 13, color: C.text2)),
              ]),
            const Icon(Icons.chevron_right, color: C.text2),
          ]),
        ),
      ),
      const Divider(height: 1),
    ]);
  }
}
