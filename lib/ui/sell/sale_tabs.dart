import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../../state/open_sale.dart';
import '../widgets.dart';

/// After this long, an open sale is probably forgotten.
const forgottenAfter = Duration(minutes: 30);

bool isForgotten(OpenSale x) => x.startedAt != null && DateTime.now().difference(x.startedAt!) > forgottenAfter;

String itemsText(int n) => '$n item${n == 1 ? '' : 's'}';

/// Up to three sales side by side. Tap one to work on it; the others wait.
class SaleTabs extends StatelessWidget {
  const SaleTabs({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Row(children: [
      for (var i = 0; i < s.openSales.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(child: _tab(s, s.openSales[i])),
      ],
    ]);
  }

  Widget _tab(AppState s, OpenSale x) {
    final on = x == s.sale;
    final waitingLong = !on && isForgotten(x);
    return Semantics(
      button: true,
      selected: on,
      child: Material(
        color: on ? C.blush : (waitingLong ? C.warnBg : C.surface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: on ? C.wine900 : C.borderInput, width: on ? 2 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: on ? null : () => s.switchSale(x),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(s.nameOf(x),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w600, color: on ? C.wine900 : C.ink)),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(x.lines.isEmpty ? 'Empty' : peso(x.totalC), style: x.lines.isEmpty ? const TextStyle(fontSize: 13, color: C.text2) : monoStyle(size: 13)),
              ),
              Text(x.lines.isEmpty ? '' : itemsText(x.lines.length), style: const TextStyle(fontSize: 12, color: C.text2)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Names the sale on screen, so the right customer gets the right total.
Future<void> nameSale(BuildContext context) async {
  final s = context.read<AppState>();
  final sale = s.sale;
  final ctl = TextEditingController(text: sale.label);
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Who is this sale for?'),
      content: TextField(
        controller: ctl,
        autofocus: true,
        maxLength: 20,
        textCapitalization: TextCapitalization.sentences,
        decoration: deco('Name', helper: 'Anything that tells customers apart.'),
        onSubmitted: (t) => Navigator.pop(ctx, t),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Save')),
      ],
    ),
  );
  if (name != null && s.sale == sale) s.nameSale(name);
}

/// Home's note about sales that have been open for a while. An unfinished sale is
/// feed that may have left the store without being counted.
class ForgottenSales extends StatefulWidget {
  const ForgottenSales({super.key});

  @override
  State<ForgottenSales> createState() => _ForgottenSalesState();
}

class _ForgottenSalesState extends State<ForgottenSales> {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Column(children: [
      for (final x in s.openSales.where(isForgotten))
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Panel(
            color: C.warnBg,
            child: Row(children: [
              Expanded(
                child: Text(
                  '${s.nameOf(x)} has been open since ${_since(x.startedAt!)}: ${itemsText(x.lines.length)}, ${peso(x.totalC)}. It is not counted until it is paid.',
                  style: const TextStyle(color: C.warn, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () {
                  s.switchSale(x);
                  s.goTab('sell');
                },
                child: const Text('Finish it'),
              ),
            ]),
          ),
        ),
    ]);
  }

  String _since(DateTime t) => dayKey(t) == dayKey(DateTime.now()) ? timeLabel(t) : dateTimeLabel(t);
}
