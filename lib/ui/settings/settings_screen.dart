import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/version.dart';
import '../../data/backup_service.dart';
import '../../data/error_log.dart';
import '../../data/printer.dart';
import '../../data/settings_repo.dart';
import '../../state/app_state.dart';
import '../expenses_screen.dart';
import '../widgets.dart';
import 'catalog_settings.dart';
import 'delete_inventory.dart';
import 'printer_settings.dart';
import 'text_size.dart';
import 'update_settings.dart';
import '../text_scale.dart';

/// Settings: store, categories and brands, GCash, printer, backup.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  void _open(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final st = s.settings;
    Widget tile(IconData icon, String title, String sub, Widget page) => ListTile(
          leading: Icon(icon, color: C.wine900),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(sub),
          trailing: const Icon(Icons.chevron_right),
          minVerticalPadding: 14,
          onTap: () => _open(context, page),
        );
    final tiles = [
      tile(Icons.format_size, 'Text size', textSizes[s.textSize] ?? '${s.textSize}%', const TextSizeSettings()),
      tile(Icons.storefront_outlined, 'Store and receipt', '${st[K.storeName] ?? ''}, device ${st[K.deviceCode] ?? 'T1'}', const _StoreSettings()),
      tile(Icons.payments_outlined, 'Expenses', s.expensesOn ? 'Taken out of profit' : 'Not taken out of profit', const ExpensesScreen()),
      tile(Icons.scale_outlined, 'Open sack checks', '${s.checksPerDay} a day, ${kg(s.allowanceG)} waste allowed', const _SackSettings()),
      tile(Icons.category_outlined, 'Categories', 'Add, rename, reorder or hide', const CategorySettings()),
      tile(Icons.sell_outlined, 'Brands', 'Add, rename or hide', const BrandSettings()),
      tile(Icons.qr_code_2, 'GCash', (st[K.gcashQrPath] ?? '').isEmpty ? 'No QR uploaded yet' : 'QR uploaded', const _GcashSettings()),
      tile(Icons.print_outlined, 'Receipt printer', Printer.describe(st), const PrinterSettings()),
      tile(Icons.backup_outlined, 'Backup and restore', 'Save a copy of all data to a file', const BackupSettings()),
      tile(Icons.system_update_outlined, 'App updates', 'This is version $appVersion', const UpdateSettings()),
      tile(Icons.bug_report_outlined, 'Problem log', 'Errors the app ran into, to pass on for fixing', const _ProblemLog()),
    ];
    return LayoutBuilder(builder: (context, c) {
      return ListView(padding: EdgeInsets.all(isWide(context, c.maxWidth) ? 32 : 16), children: [
        const H1('Settings'),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(760)),
            child: Panel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (var i = 0; i < tiles.length; i++) ...[if (i > 0) const Divider(height: 1), tiles[i]],
              ]),
            ),
          ),
        ),
        const SizedBox(height: 32),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(760)),
            child: Panel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                ListTile(
                  leading: const Icon(Icons.receipt_long_outlined, color: C.bad),
                  title: const Text('Clear all sales', style: TextStyle(fontWeight: FontWeight.w600, color: C.bad)),
                  subtitle: const Text('Removes every sale, receipt and its profit. Products stay.'),
                  minVerticalPadding: 14,
                  onTap: () => askClearSales(context),
                ),
                const Divider(height: 1),
                ListTile(
                leading: const Icon(Icons.delete_forever_outlined, color: C.bad),
                title: const Text('Delete inventory', style: TextStyle(fontWeight: FontWeight.w600, color: C.bad)),
                subtitle: const Text('Removes every product and its stock. Sales, profit and recorded losses stay.'),
                minVerticalPadding: 14,
                onTap: () => askDeleteInventory(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.dangerous_outlined, color: C.bad),
                  title: const Text('Clear all data', style: TextStyle(fontWeight: FontWeight.w600, color: C.bad)),
                  subtitle: const Text('Removes everything: products, sales, profit, losses and expenses. Settings and categories stay.'),
                  minVerticalPadding: 14,
                  onTap: () => askClearAll(context),
                ),
              ]),
            ),
          ),
        ),
      ]);
    });
  }
}

Scaffold _page(String title, Widget body) => Scaffold(
      appBar: AppBar(title: Text(title), backgroundColor: C.surface),
      body: SafeArea(
        child: Builder(
          builder: (context) => Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: context.grow(720)), child: body)),
        ),
      ),
    );

// ---------------- Store ----------------

class _StoreSettings extends StatefulWidget {
  const _StoreSettings();

  @override
  State<_StoreSettings> createState() => _StoreSettingsState();
}

class _StoreSettingsState extends State<_StoreSettings> {
  late final Map<String, String> st = context.read<AppState>().settings;
  late final _name = TextEditingController(text: st[K.storeName] ?? '');
  late final _address = TextEditingController(text: st[K.storeAddress] ?? '');
  late final _phone = TextEditingController(text: st[K.storePhone] ?? '');
  late final _footer = TextEditingController(text: st[K.receiptFooter] ?? 'Thank you! Come again.');
  late final _device = TextEditingController(text: st[K.deviceCode] ?? 'T1');

  Future<void> _save() async {
    final s = context.read<AppState>();
    final device = _device.text.trim().toUpperCase();
    if (_name.text.trim().isEmpty || !RegExp(r'^[A-Z0-9]{1,4}$').hasMatch(device)) {
      toast(context, 'Add the store name, and a device code of 1 to 4 letters or numbers.', error: true);
      return;
    }
    await s.settingsRepo.setMany({
      K.storeName: _name.text.trim(),
      K.storeAddress: _address.text.trim(),
      K.storePhone: _phone.text.trim(),
      K.receiptFooter: _footer.text.trim(),
      K.deviceCode: device,
    });
    await s.changed();
    if (!mounted) return;
    toast(context, 'Store details saved successfully');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return _page(
      'Store and receipt',
      ListView(padding: const EdgeInsets.all(20), children: [
        TextField(controller: _name, decoration: deco('Store name', helper: 'Printed at the top of every receipt.')),
        const SizedBox(height: 12),
        TextField(controller: _address, decoration: deco('Address')),
        const SizedBox(height: 12),
        TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: deco('Phone')),
        const SizedBox(height: 12),
        TextField(controller: _footer, decoration: deco('Receipt footer')),
        const SizedBox(height: 12),
        TextField(
          controller: _device,
          style: mono,
          decoration: deco('Device code', helper: 'Starts each receipt number, like T1-000123. Give each tablet or phone its own code.'),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _save, style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))), child: const Text('Save')),
      ]),
    );
  }
}

// ---------------- Open sacks ----------------

class _SackSettings extends StatefulWidget {
  const _SackSettings();

  @override
  State<_SackSettings> createState() => _SackSettingsState();
}

class _SackSettingsState extends State<_SackSettings> {
  late int _perDay = context.read<AppState>().checksPerDay;
  late final _allow = TextEditingController(text: '${context.read<AppState>().allowanceG}');

  @override
  void dispose() {
    _allow.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    final grams = parseInt(_allow.text);
    if (grams == null || grams < 0) {
      toast(context, 'Type the grams as a whole number.', error: true);
      return;
    }
    await s.settingsRepo.setMany({K.checksPerDay: '$_perDay', K.lossAllowanceG: '$grams'});
    await s.changed();
    if (!mounted) return;
    toast(context, 'Open sack checks saved successfully');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return _page(
      'Open sack checks',
      ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Sacks to look at each day', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (final n in const [0, 1, 3, 5, 10])
            ChoiceChip(label: Text(n == 0 ? 'None' : '$n'), selected: _perDay == n, selectedColor: C.blush, onSelected: (_) => setState(() => _perDay = n)),
        ]),
        const SizedBox(height: 8),
        const Text('A look is enough. Only a sack that looks wrong needs the scale. Every sack is also checked for free when it runs out.',
            style: TextStyle(color: C.text2)),
        const SizedBox(height: 24),
        TextField(
          controller: _allow,
          keyboardType: TextInputType.number,
          style: mono,
          decoration: deco('Normal waste per sack, in grams', helper: 'A smaller gap is suggested as serving waste. A bigger one goes to Differences to be traced.'),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: _save, style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))), child: const Text('Save')),
      ]),
    );
  }
}

// ---------------- Problem log ----------------

class _ProblemLog extends StatefulWidget {
  const _ProblemLog();

  @override
  State<_ProblemLog> createState() => _ProblemLogState();
}

class _ProblemLogState extends State<_ProblemLog> {
  late String _text = ErrorLog.read();

  @override
  Widget build(BuildContext context) {
    final shown = _text.length > 20000 ? _text.substring(_text.length - 20000) : _text;
    return _page(
      'Problem log',
      _text.isEmpty
          ? emptyState('No problems so far.', icon: Icons.check_circle_outline)
          : ListView(padding: const EdgeInsets.all(20), children: [
              const Text('This stays on the device. Save it to a file to send it to whoever fixes the app.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 12),
              Wrap(spacing: 12, children: [
                FilledButton(
                    onPressed: () => saveFile(context, Uint8List.fromList(utf8.encode(_text)), 'Caspe problem log.txt'), child: const Text('Save to a file')),
                TextButton(
                    onPressed: () {
                      ErrorLog.clear();
                      setState(() => _text = '');
                    },
                    child: const Text('Clear')),
              ]),
              const SizedBox(height: 12),
              SelectableText(shown, style: monoStyle(size: 12)),
            ]),
    );
  }
}

// ---------------- GCash ----------------

class _GcashSettings extends StatefulWidget {
  const _GcashSettings();

  @override
  State<_GcashSettings> createState() => _GcashSettingsState();
}

class _GcashSettingsState extends State<_GcashSettings> {
  late final Map<String, String> st = context.read<AppState>().settings;
  late final _name = TextEditingController(text: st[K.gcashName] ?? '');
  late final _number = TextEditingController(text: st[K.gcashNumber] ?? '');
  late String _qr = st[K.gcashQrPath] ?? '';
  late bool _show = (st[K.showQr] ?? '1') == '1';

  Future<void> _pickQr() async {
    final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200);
    if (img == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final ext = p.extension(img.path).isEmpty ? '.png' : p.extension(img.path);
    // A new name each time so the old picture is never shown from cache.
    final dest = p.join(dir.path, 'gcash_qr_${DateTime.now().millisecondsSinceEpoch}$ext');
    await File(img.path).copy(dest);
    if (_qr.isNotEmpty && File(_qr).existsSync()) {
      try {
        File(_qr).deleteSync();
      } catch (_) {}
    }
    setState(() => _qr = dest);
  }

  Future<void> _save() async {
    final s = context.read<AppState>();
    await s.settingsRepo.setMany({K.gcashQrPath: _qr, K.gcashName: _name.text.trim(), K.gcashNumber: _number.text.trim(), K.showQr: _show ? '1' : '0'});
    await s.changed();
    if (!mounted) return;
    toast(context, 'GCash details saved successfully');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final hasQr = _qr.isNotEmpty && File(_qr).existsSync();
    return _page(
      'GCash',
      ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Upload the store\'s GCash QR. It shows at checkout so the customer can scan it.', style: TextStyle(color: C.text2)),
        const SizedBox(height: 16),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(color: C.surface, border: Border.all(color: C.borderSubtle), borderRadius: BorderRadius.circular(8)),
            child: hasQr
                ? Image.file(File(_qr), fit: BoxFit.contain, semanticLabel: 'GCash QR code')
                : const Center(child: Icon(Icons.qr_code_2, size: 72, color: C.text3)),
          ),
        ),
        const SizedBox(height: 12),
        Center(child: OutlinedButton.icon(onPressed: _pickQr, icon: const Icon(Icons.upload), label: Text(hasQr ? 'Replace QR' : 'Upload QR'))),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: deco('Account name')),
        const SizedBox(height: 12),
        TextField(controller: _number, keyboardType: TextInputType.phone, style: mono, decoration: deco('GCash number')),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show the QR at checkout'), value: _show, onChanged: (v) => setState(() => _show = v)),
        const SizedBox(height: 12),
        FilledButton(onPressed: _save, style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))), child: const Text('Save')),
      ]),
    );
  }
}

// ---------------- Backup ----------------

String _deleted(Snapshot x) => switch (x.beforeDelete) {
      'sales' => 'all sales were cleared',
      'everything' => 'all data was cleared',
      _ => 'the inventory was deleted',
    };

/// Save a backup off the tablet, see the automatic daily copies, and restore.
class BackupSettings extends StatelessWidget {
  const BackupSettings({super.key});

  Future<void> _backup(BuildContext context, AppState s) async {
    final saved = await saveBackup(context, s.db, 'Caspe backup ${dayKey(DateTime.now())}.db');
    if (saved) {
      await BackupService.markSaved(s.settingsRepo);
      await s.changed();
    }
  }

  Future<void> _restorePath(BuildContext context, AppState s, String path, {bool copyFirst = true}) async {
    try {
      // Keep a copy of the data as it is now, in case this restore was a mistake.
      if (copyFirst) await BackupService.dailySnapshot(s.db, s.settingsRepo, force: true);
      await s.db.restoreFrom(path);
      await s.load(); // the backup has its own open sales
      s.pagesTurn++;
      await s.changed();
      if (!context.mounted) return;
      toast(context, 'Backup restored successfully');
      Navigator.pop(context);
      s.goTab('home');
    } catch (e) {
      if (context.mounted) toast(context, e is FormatException ? e.message : 'Could not restore: ${plainError(e)}', error: true);
    }
  }

  Future<void> _restoreFile(BuildContext context, AppState s) async {
    final yes = await confirm(context,
        title: 'Restore a backup file?',
        body: 'Everything on this tablet is replaced by the backup: products, sales and stock. Save a backup of the current data first if you might need it.',
        yes: 'Choose backup file',
        danger: true);
    if (!yes) return;
    final res = await FilePicker.platform.pickFiles();
    final path = res?.files.single.path;
    if (path == null || !context.mounted) return;
    await _restorePath(context, s, path);
  }

  Future<void> _restoreSnapshot(BuildContext context, AppState s, Snapshot snap) async {
    final yes = await confirm(context,
        title: 'Go back to ${snap.beforeDelete != null ? dateTimeLabel(snap.day) : dateLabel(snap.day)}?',
        body: snap.beforeDelete != null
            ? 'Everything on this tablet is replaced by the copy made just before ${_deleted(snap)}. Sales made after it will be gone.'
            : 'Everything on this tablet is replaced by the automatic copy from that morning. Sales made after it will be gone.',
        yes: 'Restore this copy',
        danger: true);
    if (!yes) return;
    if (!context.mounted) return;
    // Today's own copy is the one being restored, so it must not be overwritten first.
    await _restorePath(context, s, snap.file.path, copyFirst: snap.beforeDelete != null || snap.day != startOfDay(DateTime.now()));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final days = BackupService.daysSinceSaved(s.settings);
    final overdue = days == null || days >= 7;
    return _page(
      'Backup and restore',
      ListView(padding: const EdgeInsets.all(20), children: [
        Panel(
          color: overdue ? C.warnBg : C.okBg,
          child: Row(children: [
            Icon(overdue ? Icons.warning_amber : Icons.check_circle, color: overdue ? C.warn : C.ok),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                days == null
                    ? 'No backup has been saved off this tablet yet.'
                    : days == 0
                        ? 'Backup saved today.'
                        : 'Last backup saved $days day${days == 1 ? '' : 's'} ago.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        const Text(
          'All data lives on this tablet. If it breaks or gets lost, only a saved backup brings it back. '
          'Save one every week to Google Drive or a USB stick.',
          style: TextStyle(color: C.text2),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => _backup(context, s),
          style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
          icon: const Icon(Icons.save_alt),
          label: const Text('Save a backup file'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => _restoreFile(context, s),
          style: OutlinedButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52)), foregroundColor: C.bad),
          icon: const Icon(Icons.restore),
          label: const Text('Restore from a backup file'),
        ),
        const SizedBox(height: 24),
        const H2('Automatic daily copies'),
        Text(
          'Use one to undo a bad import or a mistake. They stay on this tablet, so they do not replace a saved backup. '
          'The data takes ${mb(s.db.sizeBytes)} now, and the last ${BackupService.copiesFor(s.db.sizeBytes)} copies are kept.',
          style: const TextStyle(color: C.text2),
        ),
        const SizedBox(height: 8),
        DataView<List<Snapshot>>(
          load: () async => [...await BackupService.deleteCopies(), ...await BackupService.snapshots()],
          builder: (context, snaps) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (snaps.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('The first copy is made the next time the app opens.')),
            for (final snap in snaps)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.history, color: C.wine900),
                    title: Text(snap.beforeDelete != null ? 'Before ${_deleted(snap)}' : dateLabel(snap.day)),
                    subtitle: Text(snap.beforeDelete != null ? '${dateTimeLabel(snap.day)}, ${mb(snap.bytes)}' : mb(snap.bytes)),
                    trailing: TextButton(onPressed: () => _restoreSnapshot(context, s, snap), child: const Text('Restore')),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
