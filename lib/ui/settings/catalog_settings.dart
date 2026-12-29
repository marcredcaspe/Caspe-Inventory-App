import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';

const _soldByLabels = {'sack': 'Sacks and kilos', 'piece': 'Pieces'};

/// Says so when a brand or category name is already in use.
Future<bool> _isFree(BuildContext context, AppState s, String table, String name, {String? exceptId}) async {
  final taken = await s.catalog.nameTaken(table, name, exceptId: exceptId);
  if (taken == null) return true;
  if (context.mounted) {
    toast(context, '"$name" already exists.${taken ? '' : ' It is hidden. Tap Show beside it to use it again.'}', error: true);
  }
  return false;
}

Future<(String, String)?> _askCategory(BuildContext context, {Category? c}) async {
  final name = TextEditingController(text: c?.name ?? '');
  var soldBy = c?.soldBy ?? 'sack';
  return showDialog<(String, String)>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(c == null ? 'New category' : 'Edit category'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: name, autofocus: true, decoration: deco('Name')),
          const SizedBox(height: 12),
          const Text('New products are sold as', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final e in _soldByLabels.entries)
              ChoiceChip(label: Text(e.value), selected: soldBy == e.key, selectedColor: C.blush, onSelected: (_) => set(() => soldBy = e.key)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (name.text.trim().isEmpty) return;
              Navigator.pop(ctx, (name.text.trim(), soldBy));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}

/// Categories: add, rename, reorder, hide.
class CategorySettings extends StatelessWidget {
  const CategorySettings({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Categories'), backgroundColor: C.surface),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final r = await _askCategory(context);
          if (r == null || !context.mounted || !await _isFree(context, s, 'categories', r.$1)) return;
          await s.catalog.saveCategory(name: r.$1, soldBy: r.$2);
          await s.changed();
          if (context.mounted) toast(context, 'Category added successfully');
        },
        icon: const Icon(Icons.add),
        label: const Text('New category'),
      ),
      body: SafeArea(
        child: DataView<List<Category>>(
          load: () => s.catalog.categories(includeHidden: true),
          builder: (context, cats) => ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 96), children: [
            const Text('This is also the order in Sell. Use the arrows to change it.', style: TextStyle(color: C.text2)),
            const SizedBox(height: 16),
            for (var i = 0; i < cats.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  color: cats[i].active ? C.surface : C.canvas,
                  child: Row(children: [
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Move up',
                        onPressed: i == 0 ? null : () async {
                          await s.catalog.moveCategory(cats[i].id, -1);
                          await s.changed();
                        },
                        icon: const Icon(Icons.keyboard_arrow_up),
                      ),
                      IconButton(
                        tooltip: 'Move down',
                        onPressed: i == cats.length - 1 ? null : () async {
                          await s.catalog.moveCategory(cats[i].id, 1);
                          await s.changed();
                        },
                        icon: const Icon(Icons.keyboard_arrow_down),
                      ),
                    ]),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(cats[i].name, style: TextStyle(fontWeight: FontWeight.w600, color: cats[i].active ? C.ink : C.text3)),
                        Text('${_soldByLabels[cats[i].soldBy] ?? cats[i].soldBy} · ${cats[i].productCount} product${cats[i].productCount == 1 ? '' : 's'}${cats[i].active ? '' : ' · hidden'}',
                            style: const TextStyle(fontSize: 13, color: C.text2)),
                      ]),
                    ),
                    TextButton(
                      onPressed: () async {
                        final r = await _askCategory(context, c: cats[i]);
                        if (r == null || !context.mounted || !await _isFree(context, s, 'categories', r.$1, exceptId: cats[i].id)) return;
                        await s.catalog.saveCategory(id: cats[i].id, name: r.$1, soldBy: r.$2);
                        await s.changed();
                      },
                      child: const Text('Edit'),
                    ),
                    TextButton(
                      onPressed: () async {
                        await s.catalog.setCategoryActive(cats[i].id, !cats[i].active);
                        await s.changed();
                      },
                      child: Text(cats[i].active ? 'Hide' : 'Show'),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Brands, used to filter products and to group profit.
class BrandSettings extends StatefulWidget {
  const BrandSettings({super.key});

  @override
  State<BrandSettings> createState() => _BrandSettingsState();
}

class _BrandSettingsState extends State<BrandSettings> {
  String _search = '';

  Future<String?> _askName(BuildContext context, {String? current}) async {
    final c = TextEditingController(text: current ?? '');
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(current == null ? 'New brand' : 'Rename brand'),
        content: TextField(controller: c, autofocus: true, decoration: deco('Brand name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Brands'), backgroundColor: C.surface),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final name = await _askName(context);
          if (name == null || !context.mounted || !await _isFree(context, s, 'brands', name)) return;
          await s.catalog.saveBrand(name: name);
          await s.changed();
          if (context.mounted) toast(context, 'Brand added successfully');
        },
        icon: const Icon(Icons.add),
        label: const Text('New brand'),
      ),
      body: SafeArea(
        child: DataView<(List<Brand>, int)>(
          load: () async => (await s.catalog.brands(includeHidden: true), await s.catalog.countNoBrand()),
          builder: (context, data) {
            final (all, noBrand) = data;
            final q = nameKey(_search);
            final brands = q.isEmpty ? all : all.where((b) => nameKey(b.name).contains(q)).toList();
            return ListView(padding: const EdgeInsets.fromLTRB(20, 20, 20, 96), children: [
              const Text('Brands let you filter products in Sell and Inventory, and see profit by brand in Reports. A brand is optional.',
                  style: TextStyle(color: C.text2)),
              const SizedBox(height: 16),
              if (all.isNotEmpty) ...[
                TextField(
                  decoration: deco('Search brands', prefix: const Icon(Icons.search)),
                  onChanged: (v) => setState(() => _search = v),
                ),
                const SizedBox(height: 12),
              ],
              if (all.isEmpty) emptyState('No brands yet.', icon: Icons.sell_outlined),
              if (all.isNotEmpty && brands.isEmpty) emptyState('No brand matches that.', icon: Icons.search_off),
              for (final b in brands)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    color: b.active ? C.surface : C.canvas,
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(b.name, style: TextStyle(fontWeight: FontWeight.w600, color: b.active ? C.ink : C.text3)),
                          Text('${b.productCount} product${b.productCount == 1 ? '' : 's'}${b.active ? '' : ' · hidden from filters'}',
                              style: const TextStyle(fontSize: 13, color: C.text2)),
                        ]),
                      ),
                      TextButton(
                        onPressed: () async {
                          final name = await _askName(context, current: b.name);
                          if (name == null || !context.mounted || !await _isFree(context, s, 'brands', name, exceptId: b.id)) return;
                          await s.catalog.saveBrand(id: b.id, name: name);
                          await s.changed();
                        },
                        child: const Text('Rename'),
                      ),
                      TextButton(
                        onPressed: () async {
                          await s.catalog.setBrandActive(b.id, !b.active);
                          await s.changed();
                        },
                        child: Text(b.active ? 'Hide' : 'Show'),
                      ),
                    ]),
                  ),
                ),
              const SizedBox(height: 8),
              Text('$noBrand product${noBrand == 1 ? ' has' : 's have'} no brand. Set one from the product\'s Edit screen or in the Excel file.',
                  style: const TextStyle(fontSize: 13, color: C.text2)),
            ]);
          },
        ),
      ),
    );
  }
}
