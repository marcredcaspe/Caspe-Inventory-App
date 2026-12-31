import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../data/excel_service.dart';
import '../data/models.dart';
import '../state/app_state.dart';
import 'widgets.dart';
import 'text_scale.dart';

/// Turns expenses on in Reports and Home. What is typed here is kept either way.
class ExpenseSwitch extends StatelessWidget {
  const ExpenseSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Take expenses out of profit'),
      subtitle: const Text('Reports and Home then also show profit after expenses. Turning this off keeps your entries.'),
      value: s.expensesOn,
      onChanged: s.setExpensesOn,
    );
  }
}

/// Money spent running the store, one month at a time.
class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime get _next => DateTime(_month.year, _month.month + 1);

  Future<void> _edit([Expense? e]) async {
    final s = context.read<AppState>();
    final kinds = await s.expenses.kinds();
    if (!mounted) return;
    final r = await showDialog<_Typed>(context: context, builder: (_) => _ExpenseDialog(expense: e, kinds: kinds, month: _month));
    if (r == null || !mounted) return;
    final uid = storeUserId(context);
    if (uid == null) return;
    if (r.delete) {
      await s.expenses.delete(e!.id);
      await s.changed();
      if (!mounted) return;
      toast(context, 'Expense deleted', undo: () async {
        await s.expenses.restore(e.id);
        await s.changed();
      });
      return;
    }
    await s.expenses.save(id: e?.id, day: r.day, category: r.category, amountC: r.amountC, note: r.note, userId: uid);
    await s.changed();
    if (!mounted) return;
    setState(() => _month = DateTime(r.day.year, r.day.month));
    toast(context, 'Expense saved successfully');
  }

  Future<void> _export(List<Expense> rows) async {
    try {
      final bytes = await writeBook([
        ('Expenses', const ['Date', 'Expense', 'Amount', 'Note'], [for (final e in rows) [dayKey(e.day), e.category, e.amountC / 100, e.note ?? '']])
      ]);
      if (mounted) await saveFile(context, bytes, 'Caspe expenses ${dayKey(_month).substring(0, 7)}.xlsx');
    } catch (e) {
      if (mounted) toast(context, 'The export did not work: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final now = DateTime.now();
    final thisMonth = _month.year == now.year && _month.month == now.month;
    return Scaffold(
      appBar: AppBar(title: const Text('Expenses'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(820)),
            child: DataView<List<Expense>>(
              deps: [_month],
              load: () => s.expenses.between(_month, _next),
              builder: (context, rows) {
                final total = rows.fold<int>(0, (t, e) => t + e.amountC);
                return ListView(padding: const EdgeInsets.all(20), children: [
                  Row(children: [
                    IconButton(
                        onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)), icon: const Icon(Icons.chevron_left), tooltip: 'Month before'),
                    Text(monthLabel(_month), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    IconButton(
                        onPressed: thisMonth ? null : () => setState(() => _month = _next), icon: const Icon(Icons.chevron_right), tooltip: 'Month after'),
                    const Spacer(),
                    IconButton(onPressed: rows.isEmpty ? null : () => _export(rows), icon: const Icon(Icons.download), tooltip: 'Save this month to Excel'),
                    FilledButton(onPressed: _edit, child: const Text('Add expense')),
                  ]),
                  const SizedBox(height: 8),
                  Text(peso(total), style: monoStyle(size: 36, weight: FontWeight.w600, color: C.wine900)),
                  const SizedBox(height: 8),
                  const ExpenseSwitch(),
                  const SizedBox(height: 8),
                  const Panel(
                    color: C.infoBg,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.info_outline, color: C.info),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text('Do not add feeds or medicine you buy to sell. Their cost is already taken out of profit when they are sold.',
                            style: TextStyle(color: C.info)),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  if (rows.isEmpty) emptyState('No expenses in ${monthLabel(_month)}.', icon: Icons.payments_outlined),
                  if (rows.isNotEmpty)
                    Panel(
                      padding: EdgeInsets.zero,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        for (final e in rows)
                          ListTile(
                            onTap: () => _edit(e),
                            title: Text(e.category, style: const TextStyle(fontWeight: FontWeight.w600)),
                            subtitle: Text([dateLabel(e.day), if ((e.note ?? '').isNotEmpty) e.note!].join(' · ')),
                            trailing: Text(peso(e.amountC), style: monoStyle(size: 15, weight: FontWeight.w600)),
                          ),
                      ]),
                    ),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Typed {
  _Typed({required this.day, required this.category, required this.amountC, this.note = '', this.delete = false});
  final DateTime day;
  final String category;
  final int amountC;
  final String note;
  final bool delete;
}

class _ExpenseDialog extends StatefulWidget {
  const _ExpenseDialog({this.expense, required this.kinds, required this.month});
  final Expense? expense;
  final List<String> kinds;
  final DateTime month;

  @override
  State<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<_ExpenseDialog> {
  Expense? get e => widget.expense;
  late DateTime _day = e?.day ?? _start();
  late String? _kind = e?.category;
  bool _other = false;
  final _otherKind = TextEditingController();
  late final _amount = TextEditingController(text: e == null ? '' : money(e!.amountC).replaceAll(',', ''));
  late final _note = TextEditingController(text: e?.note ?? '');

  /// Today, or the first day of the older month being looked at.
  DateTime _start() {
    final now = DateTime.now();
    return widget.month.year == now.year && widget.month.month == now.month ? startOfDay(now) : widget.month;
  }

  @override
  void dispose() {
    _otherKind.dispose();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDay() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2000), lastDate: DateTime.now());
    if (d != null) setState(() => _day = startOfDay(d));
  }

  void _save() {
    final kind = (_other ? _otherKind.text : _kind ?? '').trim();
    final amount = parseMoney(_amount.text);
    if (kind.isEmpty) {
      showProblem(context, 'Pick what the money was for.');
      return;
    }
    if (amount == null || amount <= 0) {
      showProblem(context, 'Type the amount as a number above zero.');
      return;
    }
    Navigator.pop(context, _Typed(day: _day, category: kind, amountC: amount, note: _note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(e == null ? 'Add an expense' : 'Change this expense'),
      content: SizedBox(
        width: context.grow(480),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('What was it for?', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final k in widget.kinds)
              ChoiceChip(
                  label: Text(k),
                  selected: !_other && _kind == k,
                  selectedColor: C.blush,
                  onSelected: (_) => setState(() {
                        _kind = k;
                        _other = false;
                      })),
            ChoiceChip(label: const Text('Something else'), selected: _other, selectedColor: C.blush, onSelected: (_) => setState(() => _other = true)),
          ]),
          if (_other) ...[const SizedBox(height: 12), TextField(controller: _otherKind, autofocus: true, decoration: deco('Name it'))],
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: monoStyle(size: 22),
            decoration: deco('Amount'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: _pickDay, icon: const Icon(Icons.calendar_today_outlined), label: Text(dateLabel(_day))),
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: deco('Note (optional)')),
        ]),
      ),
      actions: [
        if (e != null)
          TextButton(
            onPressed: () => Navigator.pop(context, _Typed(day: _day, category: e!.category, amountC: e!.amountC, delete: true)),
            child: const Text('Delete', style: TextStyle(color: C.bad)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
