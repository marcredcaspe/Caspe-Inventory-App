import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../data/printer.dart';
import '../../data/receipt_service.dart';
import '../../data/settings_repo.dart';
import '../../state/app_state.dart';
import '../widgets.dart';
import '../text_scale.dart';

const _helpSteps = [
  'Check the printer is on and the light is steady, not blinking.',
  'Open the cover. Check there is paper and the shiny side faces the print head.',
  'Charge the printer. A low battery connects but stops halfway.',
  'Turn the printer off and on, wait 5 seconds, then print again.',
  'Keep the tablet within a few metres of a Bluetooth printer.',
  'Still nothing: remove the printer in Android Bluetooth settings, pair it again, and choose it here again.',
  'The sale is always saved first. Reprint any receipt later from Sales.',
];

/// Choose the receipt printer (Bluetooth or Wi-Fi), test it, and fix common problems.
class PrinterSettings extends StatefulWidget {
  const PrinterSettings({super.key});

  @override
  State<PrinterSettings> createState() => _PrinterSettingsState();
}

class _PrinterSettingsState extends State<PrinterSettings> {
  late String _kind = context.read<AppState>().settings[K.printerKind] ?? 'bluetooth';
  late final _host = TextEditingController(text: context.read<AppState>().settings[K.printerHost] ?? '');
  late final _port = TextEditingController(text: context.read<AppState>().settings[K.printerPort] ?? '9100');
  List<PairedPrinter>? _paired;
  String? _listProblem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (_kind == 'bluetooth') _scan();
  }

  Future<void> _scan() async {
    setState(() {
      _paired = null;
      _listProblem = null;
    });
    final (list, problem) = await Printer.paired();
    if (!mounted) return;
    setState(() {
      _paired = list;
      _listProblem = problem;
    });
  }

  Future<void> _save(Map<String, String> values) async {
    final s = context.read<AppState>();
    await s.settingsRepo.setMany(values);
    await s.changed();
  }

  Future<void> _setKind(String kind) async {
    setState(() {
      _kind = kind;
    });
    await _save({K.printerKind: kind});
    if (kind == 'bluetooth' && _paired == null) _scan();
  }

  Future<void> _choose(PairedPrinter p) async {
    await _save({K.printerMac: p.address, K.printerName: p.name, K.printerKind: 'bluetooth'});
    if (mounted) toast(context, '${p.name} chosen successfully');
  }

  Future<void> _saveNetwork() async {
    final host = _host.text.trim();
    final port = int.tryParse(_port.text.trim());
    if (host.isEmpty || port == null || port <= 0 || port > 65535) {
      toast(context, 'Type the printer\'s IP address, such as 192.168.1.50, and the port (usually 9100).', error: true);
      return;
    }
    await _save({K.printerHost: host, K.printerPort: '$port', K.printerKind: 'network'});
    if (mounted) toast(context, 'Wi-Fi printer saved successfully');
  }

  Future<void> _test() async {
    final s = context.read<AppState>();
    setState(() {
      _busy = true;
    });
    final problem = await ReceiptService.printBytes(ReceiptService.testPage(s.settings), s.settings);
    if (!mounted) return;
    setState(() {
      _busy = false;
    });
    if (problem == null) {
      toast(context, 'Test page sent successfully');
    } else {
      showProblem(context, problem);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final st = s.settings;
    final mac = st[K.printerMac] ?? '';
    final paper = st[K.paperMm] ?? '58';
    final auto = (st[K.autoPrint] ?? '1') == '1';
    final paired = _paired;

    return Scaffold(
      appBar: AppBar(title: const Text('Receipt printer'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(720)),
            child: ListView(padding: const EdgeInsets.all(20), children: [
              Panel(
                color: Printer.isSetUp(st) ? C.okBg : C.warnBg,
                child: Row(children: [
                  Icon(Printer.isSetUp(st) ? Icons.check_circle : Icons.info_outline, color: Printer.isSetUp(st) ? C.ok : C.warn),
                  const SizedBox(width: 10),
                  Expanded(child: Text(Printer.describe(st), style: const TextStyle(fontWeight: FontWeight.w600))),
                ]),
              ),
              const SizedBox(height: 16),
              const Text('How the printer connects', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'bluetooth', label: Text('Bluetooth'), icon: Icon(Icons.bluetooth)),
                  ButtonSegment(value: 'network', label: Text('Wi-Fi or LAN'), icon: Icon(Icons.wifi)),
                ],
                selected: {_kind},
                onSelectionChanged: (v) => _setKind(v.first),
              ),
              const SizedBox(height: 16),
              if (_kind == 'bluetooth') ...[
                const Text(
                  'First pair the printer in Android Settings, Bluetooth (the PIN is usually 0000 or 1234). Then choose it below.',
                  style: TextStyle(color: C.text2),
                ),
                const SizedBox(height: 8),
                H2('Paired devices', trailing: TextButton.icon(onPressed: _scan, icon: const Icon(Icons.refresh), label: const Text('Refresh'))),
                if (paired == null) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
                if (_listProblem != null) StatusChip(_listProblem!, kind: ChipKind.bad, icon: Icons.error_outline),
                if (paired != null && paired.isEmpty && _listProblem == null)
                  const Padding(padding: EdgeInsets.all(12), child: Text('No paired devices yet. Pair the printer in Android Bluetooth settings, then tap Refresh.')),
                for (final b in paired ?? <PairedPrinter>[])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Panel(
                      padding: EdgeInsets.zero,
                      color: b.address == mac ? C.blush : C.surface,
                      child: ListTile(
                        leading: const Icon(Icons.print_outlined, color: C.wine900),
                        title: Text(b.name),
                        subtitle: Text(b.address, style: monoStyle(size: 12, color: C.text2)),
                        trailing: b.address == mac
                            ? const StatusChip('Chosen', kind: ChipKind.ok, icon: Icons.check)
                            : TextButton(onPressed: () => _choose(b), child: const Text('Use this')),
                      ),
                    ),
                  ),
              ] else ...[
                const Text(
                  'For a printer with a network port or Wi-Fi. It and this tablet must be on the same router; internet is not needed. '
                  'Print the printer\'s self-test page (hold the feed button while turning it on) to see its IP address.',
                  style: TextStyle(color: C.text2),
                ),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _host,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: mono,
                      decoration: deco('Printer IP address'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(controller: _port, keyboardType: TextInputType.number, style: mono, decoration: deco('Port')),
                  ),
                ]),
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _saveNetwork, child: const Text('Save Wi-Fi printer'))),
                const SizedBox(height: 4),
                const Text('Tip: set the printer to a fixed IP in the router so it does not change.', style: TextStyle(fontSize: 13, color: C.text2)),
              ],
              const SizedBox(height: 20),
              const Text('Paper width', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                segments: const [ButtonSegment(value: '58', label: Text('58 mm')), ButtonSegment(value: '80', label: Text('80 mm'))],
                selected: {paper},
                onSelectionChanged: (v) => _save({K.paperMm: v.first}),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Print automatically after each sale'),
                subtitle: const Text('The receipt prints as soon as the sale is saved. You can still reprint from Sales.'),
                value: auto,
                onChanged: (v) => _save({K.autoPrint: v ? '1' : '0'}),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: !Printer.isSetUp(st) || _busy ? null : _test,
                style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                icon: _busy
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.receipt_long),
                label: Text(_busy ? 'Printing…' : 'Print a test page'),
              ),
              const SizedBox(height: 24),
              const H2('If a receipt does not print'),
              const SizedBox(height: 8),
              for (var i = 0; i < _helpSteps.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(width: context.grow(24), child: Text('${i + 1}.', style: monoStyle(size: 14, color: C.wine900))),
                    Expanded(child: Text(_helpSteps[i])),
                  ]),
                ),
              const SizedBox(height: 8),
              const Text('Works with 58 mm and 80 mm thermal printers that support ESC/POS.', style: TextStyle(fontSize: 13, color: C.text2)),
            ]),
          ),
        ),
      ),
    );
  }
}
