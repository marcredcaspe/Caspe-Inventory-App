import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'core/theme.dart';
import 'data/backup_service.dart';
import 'data/db.dart';
import 'data/error_log.dart';
import 'data/update_service.dart';
import 'state/app_state.dart';
import 'ui/setup_screen.dart';
import 'ui/shell.dart';
import 'ui/text_scale.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await ErrorLog.start();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    ErrorLog.add(details.exception, details.stack);
  };
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    ErrorLog.add(error, stack);
    return true;
  };
  // On Windows (the laptop test build) SQLite runs through FFI. Android uses sqflite as usual.
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  try {
    final db = await AppDb.open();
    final state = AppState(db);
    await state.load();
    runApp(ChangeNotifierProvider<AppState>.value(value: state, child: const CaspeApp()));
    // One automatic copy of the data per day, made after the app is already on screen.
    if (state.hasUsers) await BackupService.dailySnapshot(db, state.settingsRepo);
    // Then look for a new version. Quiet when there is no internet.
    unawaited(UpdateService.instance.start(state));
  } catch (e, stack) {
    ErrorLog.add(e, stack);
    runApp(_CouldNotOpen('$e'));
  }
}

class CaspeApp extends StatelessWidget {
  const CaspeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Caspe Inventory',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      builder: (context, page) => BiggerText(percent: context.select<AppState, int>((s) => s.textSize), child: page!),
      home: const _Gate(),
    );
  }
}

/// First launch goes to setup; after that, straight into the app. There is no sign-in.
class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    if (!s.hasUsers) return const SetupScreen();
    return const Shell();
  }
}

/// Shown instead of a blank screen when the data cannot be opened.
class _CouldNotOpen extends StatelessWidget {
  const _CouldNotOpen(this.problem);
  final String problem;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('The store data could not be opened', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: C.wine900)),
                    const SizedBox(height: 12),
                    const Text('Nothing was deleted. Close the app and open it again. If this keeps showing, do not uninstall the app: '
                        'uninstalling removes the data. Send this message to whoever looks after the app:'),
                    const SizedBox(height: 12),
                    SelectableText(problem, style: monoStyle(size: 13, color: C.bad)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
