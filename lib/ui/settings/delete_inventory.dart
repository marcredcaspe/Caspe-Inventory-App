import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../data/backup_service.dart';
import '../../data/catalog_repo.dart';
import '../../data/error_log.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// What has to be typed before the inventory is deleted.
const deletePhrase = 'delete-inventory';

/// The same for clearing the sales.
const clearSalesPhrase = 'delete-sales';

/// The same for clearing everything.
const clearAllPhrase = 'delete-everything';

/// Deletes every product and its stock, after two checks: hold the button for
/// three seconds, then type [deletePhrase].
Future<void> askDeleteInventory(BuildContext context) async {
  final s = context.read<AppState>();
  if (_salesOpen(context, s)) return;
  final n = (await s.catalog.products(const ProductFilter(includeHidden: true))).length;
  if (!context.mounted) return;
  if (n == 0) {
    showProblem(context, 'There are no products to delete.');
    return;
  }
  final go = await _twoChecks(
    context,
    title: 'Delete inventory?',
    body: 'This deletes ${n == 1 ? 'the 1 product' : 'all ${count(n)} products'}, with their stock, prices, stock history and open sack checks.\n\n'
        'Sales, receipts, profit and recorded losses stay. So do your categories and brands.',
    phrase: deletePhrase,
    button: 'Delete inventory',
  );
  if (go == null || !context.mounted) return;
  await _delete(context, s, what: 'inventory', done: 'Inventory deleted successfully', work: () => s.catalog.deleteInventory());
}

/// Clears every sale and receipt, after the same two checks.
Future<void> askClearSales(BuildContext context) async {
  final s = context.read<AppState>();
  if (_salesOpen(context, s)) return;
  final n = await s.sales.countAll();
  if (!context.mounted) return;
  if (n == 0) {
    showProblem(context, 'There are no sales to clear.');
    return;
  }
  final putBack = await _twoChecks(
    context,
    title: 'Clear all sales?',
    body: 'This deletes ${n == 1 ? 'the 1 sale' : 'all ${count(n)} sales'}, with their receipts and profit.\n\n'
        'Products, recorded losses and past profit imported from Excel stay.',
    option: 'Put the sold stock back',
    optionNote: 'Turn on only for test sales. Leave off if the items really left the store.',
    phrase: clearSalesPhrase,
    button: 'Clear all sales',
  );
  if (putBack == null || !context.mounted) return;
  final uid = storeUserId(context);
  if (uid == null) return;
  await _delete(context, s, what: 'sales', done: 'All sales cleared successfully', work: () => s.sales.deleteAll(putStockBack: putBack, userId: uid));
}

/// Deletes everything recorded in the app, after the same two checks.
Future<void> askClearAll(BuildContext context) async {
  final s = context.read<AppState>();
  if (_salesOpen(context, s)) return;
  final n = await s.db.countData();
  if (!context.mounted) return;
  if (n == 0) {
    showProblem(context, 'The app is already empty.');
    return;
  }
  final restart = await _twoChecks(
    context,
    title: 'Clear all data?',
    body: 'This deletes everything recorded in the app: products, brands, stock, sales, receipts, profit, losses, expenses, '
        'open sacks and past profit imported from Excel.\n\n'
        'Your categories and settings stay, such as the store name, GCash and printer.',
    option: 'Start receipt numbers at 1 again',
    optionNote: 'Turn on only if no customer has a printed receipt yet, so two receipts never share a number.',
    phrase: clearAllPhrase,
    button: 'Clear all data',
  );
  if (restart == null || !context.mounted) return;
  await _delete(context, s, what: 'everything', done: 'All data cleared successfully', work: () async {
    await s.db.clearAll(restartReceipts: restart);
    s.pagesTurn++;
  });
}

bool _salesOpen(BuildContext context, AppState s) {
  if (!s.hasOpenSales) return false;
  showProblem(context, 'A sale is still open. Finish or clear it in Sell first. Nothing was deleted.');
  return true;
}

/// Hold, then type. Null when it was cancelled, otherwise whether [option] was on.
Future<bool?> _twoChecks(BuildContext context,
    {required String title, required String body, String? option, String? optionNote, required String phrase, required String button}) async {
  final held = await showDialog<bool>(
      context: context, builder: (_) => _HoldDialog(title: title, body: body, option: option, optionNote: optionNote));
  if (held == null || !context.mounted) return null;
  final typed = await showDialog<bool>(
      context: context, barrierDismissible: false, builder: (_) => DeletePhraseDialog(phrase: phrase, button: button));
  return typed == true ? held : null;
}

/// Copies all data, deletes, then gives the space back. Nothing is deleted if the copy fails.
Future<void> _delete(BuildContext context, AppState s, {required String what, required String done, required Future<void> Function() work}) async {
  final nav = Navigator.of(context, rootNavigator: true);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(),
          SizedBox(width: 20),
          Flexible(child: Text('Saving a copy, then deleting. Keep the app open.')),
        ]),
      ),
    ),
  );
  String? problem;
  try {
    await BackupService.copyBeforeDelete(s.db, what: what);
    await work();
    try {
      await s.db.compact();
    } catch (e, stack) {
      ErrorLog.add(e, stack); // the records are gone; only the file stays bigger for now
    }
    await s.changed();
  } catch (e, stack) {
    ErrorLog.add(e, stack);
    problem = plainError(e);
  }
  nav.pop();
  if (!context.mounted) return;
  if (problem == null) {
    toast(context, done);
  } else {
    showProblem(context, 'Nothing was deleted. $problem');
  }
}

/// The first check.
class _HoldDialog extends StatefulWidget {
  const _HoldDialog({required this.title, required this.body, this.option, this.optionNote});
  final String title, body;
  final String? option, optionNote;

  @override
  State<_HoldDialog> createState() => _HoldDialogState();
}

class _HoldDialogState extends State<_HoldDialog> {
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.body),
        if (widget.option != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(widget.option!),
            subtitle: Text(widget.optionNote ?? ''),
            value: _on,
            onChanged: (v) => setState(() => _on = v),
          ),
        const SizedBox(height: 16),
        const Text('A copy is kept for ${BackupService.keepDays} days in Backup and restore. To go on, hold the red button for 3 seconds.'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        HoldButton(label: 'Hold to delete', onHeld: () => Navigator.pop(context, _on)),
      ],
    );
  }
}

/// The second check.
class DeletePhraseDialog extends StatefulWidget {
  const DeletePhraseDialog({super.key, this.phrase = deletePhrase, this.button = 'Delete inventory'});
  final String phrase, button;

  @override
  State<DeletePhraseDialog> createState() => _DeletePhraseDialogState();
}

class _DeletePhraseDialogState extends State<DeletePhraseDialog> {
  final _text = TextEditingController();

  bool get _matches => _text.text.trim() == widget.phrase;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: const Text('Type to confirm'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Type ${widget.phrase} in the box below.'),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          style: mono,
          decoration: deco('Type it here'),
          onChanged: (_) => setState(() {}),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: C.bad),
          onPressed: _matches ? () => Navigator.pop(context, true) : null,
          child: Text(widget.button),
        ),
      ],
    );
  }
}

/// A red button that acts only after being held for three seconds. Letting go,
/// or sliding off it, starts over.
class HoldButton extends StatefulWidget {
  const HoldButton({super.key, required this.label, required this.onHeld});
  final String label;
  final VoidCallback onHeld;

  static const seconds = 3;

  @override
  State<HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<HoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _down = false;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(seconds: HoldButton.seconds),
      reverseDuration: const Duration(milliseconds: 200),
      // Without this, a device with animations turned off would finish the hold almost at once.
      animationBehavior: AnimationBehavior.preserve,
    )..addStatusListener((status) {
        if (status != AnimationStatus.completed || _done) return;
        _done = true;
        widget.onHeld();
      });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _press() {
    if (_done) return;
    setState(() => _down = true);
    _c.forward(from: 0);
  }

  void _release() {
    if (_done || !_down) return;
    setState(() => _down = false);
    _c.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${widget.label}. Hold for ${HoldButton.seconds} seconds.',
      excludeSemantics: true,
      child: Listener(
        onPointerDown: (_) => _press(),
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        onPointerMove: (e) {
          if (!(context.size ?? Size.zero).contains(e.localPosition)) _release();
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: context.grow(200),
            height: context.grow(52),
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final left = (HoldButton.seconds * (1 - _c.value)).ceil();
                return Stack(fit: StackFit.expand, children: [
                  const ColoredBox(color: C.bad),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: _c.value,
                    child: const ColoredBox(color: Color(0x59000000)),
                  ),
                  Center(
                    child: Text(_down ? 'Keep holding: $left' : widget.label,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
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
