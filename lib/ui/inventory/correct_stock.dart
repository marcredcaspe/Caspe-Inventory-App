import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import 'restock_dialog.dart' show packLabel;

/// Types what is really there. Not a loss and not profit, but it stays in the history.
Future<void> showCorrectStock(BuildContext context, Product p) async {
  final s = context.read<AppState>();
  final r = await showDialog<(int, String)>(context: context, builder: (_) => _CorrectStock(product: p));
  if (r == null || !context.mounted) return;
  final uid = storeUserId(context);
  if (uid == null) return;
  final diff = await s.stock.correct(p, r.$1, note: r.$2.isEmpty ? null : r.$2, userId: uid);
  await s.changed();
  if (context.mounted) toast(context, diff == 0 ? 'The stock was already right' : 'Stock corrected successfully');
}

class _CorrectStock extends StatefulWidget {
  const _CorrectStock({required this.product});
  final Product product;

  @override
  State<_CorrectStock> createState() => _CorrectStockState();
}

class _CorrectStockState extends State<_CorrectStock> {
  Product get p => widget.product;
  int get _now => p.stockUnits < 0 ? 0 : p.stockUnits;
  late final _big = TextEditingController(text: '${_now ~/ p.bigSize}');
  late final _loose = TextEditingController(text: '${p.hasPacks ? _now % p.bigSize : _now}');
  final _note = TextEditingController();

  /// The full count typed, in sacks, pieces or ml. Null when a box is not a number.
  int? get _count {
    int? read(TextEditingController c) => c.text.trim().isEmpty ? 0 : parseInt(c.text);
    final big = p.hasPacks ? read(_big) : 0, loose = read(_loose);
    if (big == null || loose == null || big < 0 || loose < 0) return null;
    return big * p.bigSize + loose;
  }

  @override
  void dispose() {
    _big.dispose();
    _loose.dispose();
    _note.dispose();
    super.dispose();
  }

  String _words(int n) => p.isSack ? packCount('sack', n) : p.packWords(n);

  @override
  Widget build(BuildContext context) {
    final n = _count;
    final diff = n == null ? 0 : n - p.stockUnits;
    Widget field(TextEditingController c, String label, {bool focus = false}) => TextField(
          controller: c,
          autofocus: focus,
          keyboardType: TextInputType.number,
          style: mono,
          decoration: deco(label),
          onChanged: (_) => setState(() {}),
        );
    return AlertDialog(
      scrollable: true,
      title: Text('Correct the stock of ${p.name}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('The app says ${_words(p.stockUnits)}. Type what is really there.'),
        const SizedBox(height: 16),
        if (p.hasPacks) ...[
          field(_big, 'Full ${packLabel(p.bigPack).toLowerCase()}', focus: true),
          const SizedBox(height: 12),
          field(_loose, p.isMl ? 'Ml left in the opened bottle' : 'Loose pieces'),
          if ((parseInt(_loose.text) ?? 0) > 0) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(onPressed: () => setState(() => _loose.text = '0'), child: Text('Opened ${p.bigPack} is finished')),
            ),
          ],
        ] else
          field(_loose, p.isSack ? 'Full sacks' : packLabel(p.smallUnit), focus: true),
        if (p.isSack) ...[
          const SizedBox(height: 8),
          const Text('For kilos in an opened sack, use Open sack trail and weigh it.', style: TextStyle(fontSize: 13, color: C.text2)),
        ],
        const SizedBox(height: 12),
        TextField(controller: _note, decoration: deco('Note (optional)')),
        const SizedBox(height: 12),
        Text(
          n == null
              ? 'Type whole numbers.'
              : diff == 0
                  ? 'Nothing changes.'
                  : '${diff > 0 ? 'Adds' : 'Takes away'} ${_words(diff.abs())}. This is not a loss and does not change profit. It is kept in the stock history.',
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: n == null || diff == 0 ? null : () => Navigator.pop(context, (n, _note.text.trim())), child: const Text('Save the count')),
      ],
    );
  }
}
