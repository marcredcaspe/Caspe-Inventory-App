import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../state/app_state.dart';
import '../text_scale.dart';

const textSizes = {100: 'Normal', 110: 'Large', 120: 'Extra large', 150: 'Largest'};

/// Makes the words in the app bigger, on this device only.
class TextSizeSettings extends StatelessWidget {
  const TextSizeSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Text size'), backgroundColor: C.surface),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: context.grow(720)),
            child: ListView(padding: const EdgeInsets.all(20), children: [
              const Text('Words, numbers and icons get bigger, and the boxes adjust to fit them. The change shows right away.', style: TextStyle(color: C.text2)),
              const SizedBox(height: 16),
              for (final e in textSizes.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: s.textSize == e.key ? C.blush : C.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: s.textSize == e.key ? C.wine900 : C.borderInput, width: s.textSize == e.key ? 2 : 1),
                    ),
                    child: ListTile(
                      onTap: () => s.setTextSize(e.key),
                      selected: s.textSize == e.key,
                      selectedColor: C.ink,
                      leading: Icon(s.textSize == e.key ? Icons.check_circle : Icons.circle_outlined, color: C.wine900),
                      title: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(e.key == 100 ? 'The usual size' : '${e.key - 100}% bigger'),
                      trailing: Text('Aa', style: TextStyle(fontSize: 22 * e.key / s.textSize, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
