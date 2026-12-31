import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/theme.dart';
import '../../core/version.dart';
import '../../data/update_service.dart';
import '../widgets.dart';
import '../text_scale.dart';

/// Installs the downloaded update, asking for Android's permission first if needed.
Future<void> installUpdate(BuildContext context) async {
  final u = UpdateService.instance;
  if (!await u.canInstall()) {
    if (!context.mounted) return;
    final go = await confirm(context,
        title: 'Let the app update itself?',
        body: 'Android asks for this once. On the next screen, turn on the switch for Caspe Inventory, come back, and tap Update now again.',
        yes: 'Open the setting');
    if (go) await u.openPermission();
    return;
  }
  if (context.mounted) toast(context, 'Updating. The app closes; open it again in a moment.');
  final problem = await u.install();
  if (problem != null && context.mounted) toast(context, problem, error: true);
}

/// Home's note that a new version is waiting. Takes no space when there is none.
class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: UpdateService.instance,
        builder: (context, _) {
          final u = UpdateService.instance;
          final info = u.found;
          if (u.step != UpdateStep.ready || info == null) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Panel(
              color: C.infoBg,
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Version ${info.name} is ready', style: const TextStyle(color: C.info, fontWeight: FontWeight.w600)),
                    if (info.notes.isNotEmpty) Text(info.notes, maxLines: 3, overflow: TextOverflow.ellipsis),
                  ]),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: () => installUpdate(context), child: const Text('Update now')),
              ]),
            ),
          );
        },
      );
}

/// Settings: the installed version, automatic updates, and checking by hand.
class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final u = UpdateService.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('App updates'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(720)),
            child: ListenableBuilder(
              listenable: u,
              builder: (context, _) {
                if (!UpdateService.supported) {
                  return emptyState('Version $appVersion, laptop test build. On the tablet, updates install by themselves.', icon: Icons.laptop);
                }
                final info = u.found;
                final status = switch (u.step) {
                  UpdateStep.checking => 'Looking for a new version…',
                  UpdateStep.downloading => 'Downloading version ${info?.name ?? ''} (${mb(info?.size ?? 0)})…',
                  UpdateStep.ready => 'Version ${info?.name ?? ''} is ready to install.',
                  UpdateStep.idle => u.checkedAt == null ? 'Not checked yet.' : 'Up to date. Checked ${dateTimeLabel(u.checkedAt!)}.',
                };
                final working = u.step == UpdateStep.checking || u.step == UpdateStep.downloading;
                return ListView(padding: const EdgeInsets.all(20), children: [
                  Text('Version ${u.installedName}', style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: C.wine900)),
                  const SizedBox(height: 4),
                  Text(status, style: const TextStyle(color: C.text2)),
                  if ((info?.notes ?? '').isNotEmpty) ...[const SizedBox(height: 8), Text(info!.notes)],
                  if (u.problem != null) ...[
                    const SizedBox(height: 12),
                    Text(u.problem!, style: const TextStyle(color: C.bad, fontWeight: FontWeight.w600)),
                  ],
                  const SizedBox(height: 16),
                  Wrap(spacing: 12, runSpacing: 8, children: [
                    if (u.step == UpdateStep.ready) FilledButton(onPressed: () => installUpdate(context), child: const Text('Update now')),
                    OutlinedButton(onPressed: working ? null : () async {
                            await u.check(byHand: true);
                            if (context.mounted && u.problem != null) showProblem(context, u.problem!);
                          }, child: const Text('Check now')),
                  ]),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Install updates by themselves'),
                    subtitle: const Text('While the tablet is unused, such as after closing. Needs Android 12 or newer; older tablets ask for a tap.'),
                    value: u.auto,
                    onChanged: u.setAuto,
                  ),
                  const SizedBox(height: 8),
                  const Text('Updating never deletes products, sales or stock. Uninstalling the app does, so never uninstall it.', style: TextStyle(color: C.text2)),
                ]);
              },
            ),
          ),
        ),
      ),
    );
  }
}
