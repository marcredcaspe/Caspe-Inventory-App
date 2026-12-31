import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/error_log.dart';
import '../../data/profit_import.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// Bring in profit from before the app, so reports and the forecast include it.
class PastProfitScreen extends StatefulWidget {
  const PastProfitScreen({super.key});

  @override
  State<PastProfitScreen> createState() => _PastProfitScreenState();
}

class _PastProfitScreenState extends State<PastProfitScreen> {
  PastCheck? _check;
  bool _busy = false;
  bool _onlyErrors = false;

  Future<void> _template() async {
    final bytes = await context.read<AppState>().pastProfit.template();
    if (!mounted) return;
    await saveFile(context, bytes, 'Caspe past profit.xlsx');
  }

  Future<void> _pick() async {
    final s = context.read<AppState>();
    final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx'], withData: true);
    final f = res?.files.single;
    if (f == null || f.bytes == null || !mounted) return;
    setState(() {
      _busy = true;
      _check = null;
    });
    try {
      final check = await s.pastProfit.check(f.bytes!, f.name);
      if (!mounted) return;
      setState(() {
        _check = check;
        _busy = false;
        _onlyErrors = check.ready.isEmpty;
      });
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, e is FormatException ? e.message : 'This file could not be read. Save it as .xlsx and try again. ($e)');
    }
  }

  Future<void> _apply() async {
    final s = context.read<AppState>();
    setState(() => _busy = true);
    try {
      final n = await s.pastProfit.apply(_check!, userId: s.user!.id);
      await s.changed();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _check = null;
      });
      toast(context, '${count(n)} row${n == 1 ? '' : 's'} imported successfully');
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      if (!mounted) return;
      setState(() => _busy = false);
      showProblem(context, 'Nothing was saved. ${plainError(e)}');
    }
  }

  Future<void> _remove(AppState s, ImportBatch b) async {
    final yes = await confirm(context,
        title: 'Remove this import?',
        body: '${count(b.rowCount)} rows from ${b.fileName} leave every report. The app\'s own sales are not touched.',
        yes: 'Remove',
        danger: true);
    if (!yes) return;
    await s.pastProfit.remove(b.id);
    await s.changed();
    if (mounted) toast(context, 'Import removed successfully');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final check = _check;
    final errors = check?.count(PastStatus.error) ?? 0;
    final already = check?.count(PastStatus.already) ?? 0;
    final rows = check == null ? const <PastRow>[] : (_onlyErrors ? check.rows.where((r) => r.status == PastStatus.error).toList() : check.rows);
    return Scaffold(
      appBar: AppBar(title: const Text('Import past profit'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(860)),
            child: ListView(padding: const EdgeInsets.all(20), children: [
              const Text('Bring in profit from before you used the app. One row can be a whole day, or one product on one day.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 16),
              Wrap(spacing: 12, runSpacing: 8, children: [
                FilledButton(onPressed: _busy ? null : _pick, child: const Text('Choose an Excel file')),
                OutlinedButton(onPressed: _busy ? null : _template, child: const Text('Get a blank file')),
              ]),
              if (_busy) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (check != null && !_busy) ...[
                const SizedBox(height: 24),
                H2('Check ${check.fileName}'),
                const SizedBox(height: 8),
                Text('${count(check.ready.length)} rows ready: sales ${peso(check.salesC)}, profit ${peso(check.profitC)}, losses ${peso(check.lossC)}.',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                if (already > 0) Text('${count(already)} rows were imported before and will be skipped.', style: const TextStyle(color: C.text2)),
                if (errors > 0)
                  Row(children: [
                    Expanded(
                        child: Text('${count(errors)} row${errors == 1 ? ' has a problem' : 's have problems'} and will be skipped.',
                            style: const TextStyle(color: C.bad, fontWeight: FontWeight.w600))),
                    TextButton(onPressed: () => setState(() => _onlyErrors = !_onlyErrors), child: Text(_onlyErrors ? 'Show all rows' : 'Show only these')),
                  ]),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: check.ready.isEmpty ? null : _apply,
                  style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                  child: Text(check.ready.isEmpty ? 'Nothing to import' : 'Import ${count(check.ready.length)} rows'),
                ),
                const SizedBox(height: 12),
                for (final r in rows.take(200)) _row(r),
                if (rows.length > 200) Text('And ${count(rows.length - 200)} more rows.', style: const TextStyle(color: C.text2)),
              ],
              const SizedBox(height: 32),
              const H2('Imported before'),
              const SizedBox(height: 4),
              DataView<List<ImportBatch>>(
                load: s.pastProfit.batches,
                builder: (context, list) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (list.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Nothing yet.', style: TextStyle(color: C.text2))),
                  for (final b in list)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(b.fileName),
                      subtitle: Text('${dateLabel(b.first)} to ${dateLabel(b.last)}. ${count(b.rowCount)} rows, profit ${peso(b.profitC)}.'),
                      trailing: TextButton(onPressed: () => _remove(s, b), child: const Text('Remove')),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _row(PastRow r) {
    final bad = r.status == PastStatus.error;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.borderSubtle))),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: context.grow(72), child: Text('Row ${r.rowNumber}', style: monoStyle(size: 13, color: C.text2))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text([if (r.day != null) dateLabel(r.day!), r.label.isEmpty ? 'Whole day' : r.label].join(', '), style: const TextStyle(fontWeight: FontWeight.w600)),
            for (final p in r.problems) Text(p, style: const TextStyle(fontSize: 13, color: C.bad)),
            if (r.status == PastStatus.already) const Text('Already imported', style: TextStyle(fontSize: 13, color: C.text2)),
          ]),
        ),
        if (!bad)
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(peso(r.profitC), style: monoStyle(size: 14, weight: FontWeight.w600)),
            if (r.lossC != 0) Text('lost ${peso(r.lossC)}', style: monoStyle(size: 12, color: C.bad)),
          ]),
      ]),
    );
  }
}
