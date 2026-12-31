import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../state/app_state.dart';
import 'widgets.dart';
import 'text_scale.dart';

/// First launch: the store name and this device's code. No sign-in after this.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _store = TextEditingController();
  final _device = TextEditingController(text: 'T1');
  bool _busy = false;

  Future<void> _save() async {
    String? e;
    if (_store.text.trim().isEmpty) {
      e = 'Add the store name.';
    } else if (_device.text.trim().isEmpty) {
      e = 'Add a short device code, such as T1.';
    } else if (!RegExp(r'^[A-Za-z0-9]{1,4}$').hasMatch(_device.text.trim())) {
      e = 'Use 1 to 4 letters or numbers for the device code.';
    }
    if (e != null) {
      showProblem(context, e);
      return;
    }
    setState(() => _busy = true);
    final s = context.read<AppState>();
    await s.settingsRepo.firstSetup(storeName: _store.text, deviceCode: _device.text);
    await s.changed();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: context.grow(480)),
              child: Panel(
                accentTop: true,
                padding: const EdgeInsets.all(24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Row(children: [PigSticker(size: 56), SizedBox(width: 12), Expanded(child: H1('Set up the store'))]),
                  const SizedBox(height: 8),
                  const Text('This is done once. You can change everything later in Settings.', style: TextStyle(color: C.text2)),
                  const SizedBox(height: 20),
                  TextField(controller: _store, decoration: deco('Store name')),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _device,
                    decoration: deco('Device code', helper: 'Starts every receipt number from this device, such as T1-000001.'),
                    textCapitalization: TextCapitalization.characters,
                    maxLength: 4,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    style: FilledButton.styleFrom(minimumSize: Size.fromHeight(context.grow(52))),
                    child: const Text('Start using the app'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
