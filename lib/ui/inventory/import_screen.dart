import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/excel_service.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'waiting_cost_screen.dart';
import '../text_scale.dart';

/// Add or update products and prices from an Excel file.
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  ImportCheck? _all; // the whole file
  List<Category> _cats = [];
  String? _getCategory; // for the file to get
  String? _putCategory; // the part of the file to import

  /// Only the rows of the chosen category.
  ImportCheck? get _check => _all?.only(_putCategory);
  bool _busy = false;
  RowStatus? _show;
  bool _withStock = false;

  @override
  void initState() {
    super.initState();
    context.read<AppState>().catalog.categories(includeHidden: true).then((c) {
      if (mounted) setState(() => _cats = c);
    });
  }

  String _nameOf(String? id) {
    for (final c in _cats) {
      if (c.id == id) return c.name;
    }
    return '';
  }

  Widget _pickCategory(String label, String? value, List<Category> from, ValueChanged<String?> onPick) => SizedBox(
        width: context.grow(280),
        child: DropdownButtonFormField<String?>(
          key: ValueKey('$label-$value-${from.length}'),
          initialValue: from.any((c) => c.id == value) ? value : null,
          isExpanded: true,
          decoration: deco(label),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('All categories')),
            for (final c in from) DropdownMenuItem<String?>(value: c.id, child: Text(c.name)),
          ],
          onChanged: onPick,
        ),
      );

  Future<void> _template({required bool withStock}) async {
    final s = context.read<AppState>();
    final bytes = await s.excel.template(withStock: withStock, categoryId: _getCategory);
    if (!mounted) return;
    final part = _getCategory == null ? '' : ' ${_nameOf(_getCategory).replaceAll(RegExp(r'[^A-Za-z0-9 ]'), '')}';
    await saveFile(context, bytes, withStock ? 'Caspe stock count$part.xlsx' : 'Caspe products$part.xlsx');
  }

  Future<void> _pick() async {
    final s = context.read<AppState>();
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    final f = res?.files.single;
    if (f == null || f.bytes == null) return;
    setState(() {
      _busy = true;
      _all = null;
      _putCategory = null;
    });
    try {
      final check = await s.excel.check(f.bytes!, f.name);
      if (!mounted) return;
      setState(() {
        _all = check;
        _busy = false;
        _show = null;
        _withStock = check.hasStock;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, e is FormatException ? e.message : 'Could not read this file. Save it as .xlsx and try again. ($e)');
    }
  }

  Future<void> _apply() async {
    final s = context.read<AppState>();
    final check = _check!;
    if (check.warned > 0) {
      final yes = await confirm(context,
          title: 'Import these anyway?',
          body: '${check.warned} new product${check.warned == 1 ? ' looks' : 's look'} like a duplicate or a mistake. The reason is shown in orange on each row.',
          yes: 'Import anyway');
      if (!yes || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final saved = await s.excel.apply(check, withStock: _withStock, userId: s.user!.id);
      await s.changed();
      if (!mounted) return;
      await offerPastSales(context, check.costAdded);
      if (!mounted) return;
      toast(context, '$saved product${saved == 1 ? '' : 's'} imported successfully');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, 'Nothing was saved. ${plainError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final check = _check;
    final rows = check == null ? <ImportRow>[] : check.rows.where((r) => _show == null || r.shown(_withStock) == _show).toList();
    final toSave = check == null ? 0 : check.count(RowStatus.added, _withStock) + check.count(RowStatus.changed, _withStock);
    final errors = check?.count(RowStatus.error, _withStock) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Import products from Excel'), backgroundColor: C.surface),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const H2('Get the file'),
              const Text('It already lists your products. Change it or add rows, and keep the first row as it is.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 12),
              _pickCategory('Category to get', _getCategory, _cats, (v) => setState(() => _getCategory = v)),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 8, children: [
                OutlinedButton(onPressed: () => _template(withStock: false), child: const Text('Products and prices')),
                OutlinedButton(onPressed: () => _template(withStock: true), child: const Text('With current stock')),
              ]),
            ]),
          ),
          const SizedBox(height: 12),
          Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const H2('Bring it back in'),
              const Text('You see every change before anything is saved.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.upload_file), label: const Text('Choose .xlsx file')),
            ]),
          ),
          if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (check != null) ...[
            const SizedBox(height: 20),
            H2('Check ${check.fileName}'),
            const SizedBox(height: 8),
            _pickCategory('Category to import', _putCategory, _cats.where((c) => _all!.rows.any((r) => r.categoryId == c.id)).toList(),
                (v) => setState(() {
                      _putCategory = v;
                      _show = null;
                    })),
            if (check.hasStock)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Set stock to the counts in this file'),
                subtitle: const Text('Turn this off if anything was sold since the file was filled in.'),
                value: _withStock,
                onChanged: (v) => setState(() => _withStock = v),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              ChoiceChip(label: Text('All ${check.rows.length}'), selected: _show == null, onSelected: (_) => setState(() => _show = null)),
              ChoiceChip(label: Text('New ${check.count(RowStatus.added, _withStock)}'), selected: _show == RowStatus.added, onSelected: (_) => setState(() => _show = RowStatus.added)),
              ChoiceChip(label: Text('Changed ${check.count(RowStatus.changed, _withStock)}'), selected: _show == RowStatus.changed, onSelected: (_) => setState(() => _show = RowStatus.changed)),
              ChoiceChip(label: Text('Same ${check.count(RowStatus.same, _withStock)}'), selected: _show == RowStatus.same, onSelected: (_) => setState(() => _show = RowStatus.same)),
              ChoiceChip(label: Text('Errors ${check.count(RowStatus.error, _withStock)}'), selected: _show == RowStatus.error, onSelected: (_) => setState(() => _show = RowStatus.error)),
            ]),
            const SizedBox(height: 12),
            for (final r in rows.take(300)) _row(r),
            if (rows.length > 300) Text('…and ${rows.length - 300} more rows.', style: const TextStyle(color: C.text2)),
            const SizedBox(height: 12),
            if (errors > 0)
              Text('$errors row${errors == 1 ? '' : 's'} with errors will be skipped. Fix them in Excel and import again.',
                  style: const TextStyle(color: C.bad, fontWeight: FontWeight.w600)),
            if (check.noCost > 0)
              Text('${check.noCost} product${check.noCost == 1 ? ' has' : 's have'} no cost yet. You can sell ${check.noCost == 1 ? 'it' : 'them'}, and the sales stay out of profit until you add the cost.',
                  style: const TextStyle(color: C.info, fontWeight: FontWeight.w600)),
            if (check.warned > 0)
              Text('${check.warned} new product${check.warned == 1 ? '' : 's'} may be a duplicate or a mistake. Look for the orange notes.',
                  style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: toSave == 0 || _busy ? null : _apply,
              style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
              child: Text(toSave == 0 ? 'Nothing to import' : 'Import $toSave product${toSave == 1 ? '' : 's'}'),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _row(ImportRow r) {
    final (label, kind) = switch (r.shown(_withStock)) {
      RowStatus.added => ('New', ChipKind.ok),
      RowStatus.changed => ('Changed', ChipKind.info),
      RowStatus.same => ('Same', ChipKind.quiet),
      RowStatus.error => ('Error', ChipKind.bad),
    };
    final name = r.input?.name ?? r.existing?.name ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Panel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: context.grow(56), child: Text('Row ${r.rowNumber}', style: monoStyle(size: 12, color: C.text2))),
          StatusChip(label, kind: kind),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (name.isNotEmpty) Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
              for (final c in r.changes) Text(c, style: const TextStyle(fontSize: 13, color: C.text2)),
              if (_withStock && r.movesStock) Text(r.stockText, style: const TextStyle(fontSize: 13, color: C.text2)),
              for (final p in r.problems) Text(p, style: const TextStyle(fontSize: 13, color: C.bad)),
              for (final w in r.warnings) Text(w, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: C.warn)),
              for (final n in r.notes) Text(n, style: const TextStyle(fontSize: 13, color: C.info)),
              if (r.newBrand != null) Text('New brand: ${r.newBrand}', style: const TextStyle(fontSize: 13, color: C.info)),
            ]),
          ),
        ]),
      ),
    );
  }
}
