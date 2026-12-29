import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';

/// Problems the app ran into, kept in a small text file on the device.
/// Nothing is sent anywhere; Settings can save it to a file to pass on.
class ErrorLog {
  static File? _file;
  static const _maxBytes = 200 * 1024;

  static Future<void> start() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File(p.join(dir.path, 'error_log.txt'));
      // Keep the newest half once the file gets long.
      if (f.existsSync() && f.lengthSync() > _maxBytes) {
        final text = f.readAsStringSync();
        f.writeAsStringSync(text.substring(text.length ~/ 2));
      }
      _file = f;
    } catch (_) {
      // Logging must never stop the app from opening.
    }
  }

  static void add(Object error, [StackTrace? stack]) {
    try {
      final top = (stack?.toString() ?? '').split('\n').take(12).join('\n');
      _file?.writeAsStringSync('${nowIso()}\n$error\n$top\n\n', mode: FileMode.append);
    } catch (_) {}
  }

  static String read() {
    try {
      final f = _file;
      return f != null && f.existsSync() ? f.readAsStringSync() : '';
    } catch (_) {
      return '';
    }
  }

  static void clear() {
    try {
      if (_file?.existsSync() ?? false) _file!.deleteSync();
    } catch (_) {}
  }
}
