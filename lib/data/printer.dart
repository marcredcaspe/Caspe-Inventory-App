import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'settings_repo.dart';

/// A printer paired with this tablet in Android's Bluetooth settings.
class PairedPrinter {
  PairedPrinter(this.name, this.address);
  final String name;
  final String address;
}

/// Sends receipt bytes (ESC/POS) to the store's printer.
///
/// Two ways, both with no third-party printer plugin:
/// - Bluetooth: our own Android code (android/.../BluetoothPrinter.kt) through the
///   "caspe/printer" channel.
/// - Wi-Fi or LAN: a plain network connection to the printer, usually port 9100.
///
/// Every method returns a problem in plain words, or null when it worked. A failed
/// print never affects the sale, which is already saved.
class Printer {
  static const _channel = MethodChannel('caspe/printer');
  static bool _busy = false;

  static bool isSetUp(Map<String, String> settings) {
    final kind = settings[K.printerKind] ?? 'bluetooth';
    return kind == 'network' ? (settings[K.printerHost] ?? '').trim().isNotEmpty : (settings[K.printerMac] ?? '').isNotEmpty;
  }

  static String describe(Map<String, String> settings) {
    if (!isSetUp(settings)) return 'No printer chosen';
    final kind = settings[K.printerKind] ?? 'bluetooth';
    final paper = '${settings[K.paperMm] ?? '58'} mm';
    if (kind == 'network') return 'Wi-Fi · ${settings[K.printerHost]} · $paper';
    return 'Bluetooth · ${settings[K.printerName] ?? settings[K.printerMac]} · $paper';
  }

  /// Android 12 and later ask for "Nearby devices" before talking to a printer.
  static Future<bool> askPermission() async {
    if (!Platform.isAndroid) return true; // only Android asks for "Nearby devices"
    final s = await Permission.bluetoothConnect.request();
    return s.isGranted || s.isLimited;
  }

  static Future<(List<PairedPrinter>, String?)> paired() async {
    if (!await askPermission()) return (<PairedPrinter>[], _words('NO_PERMISSION'));
    try {
      final raw = await _channel.invokeListMethod<Map<dynamic, dynamic>>('paired') ?? [];
      return ([for (final m in raw) PairedPrinter('${m['name']}', '${m['address']}')], null);
    } on PlatformException catch (e) {
      return (<PairedPrinter>[], _words(e.code));
    } on MissingPluginException {
      return (<PairedPrinter>[], 'Bluetooth printing works only on the Android tablet. On this laptop, use a Wi-Fi printer or the PDF receipt.');
    }
  }

  /// Prints [bytes] on the saved printer. Tries a second time after a short wait,
  /// because sleepy printers often miss the first connection.
  static Future<String?> send(List<int> bytes, Map<String, String> settings) async {
    if (!isSetUp(settings)) return 'No printer chosen yet. Set one up in Settings, Receipt printer.';
    if (_busy) return 'Still printing the last receipt. Wait a moment.';
    _busy = true;
    try {
      final kind = settings[K.printerKind] ?? 'bluetooth';
      String? problem;
      for (var attempt = 0; attempt < 2; attempt++) {
        problem = kind == 'network' ? await _network(bytes, settings) : await _bluetooth(bytes, settings);
        if (problem == null || !_worthRetry(problem)) break;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      }
      return problem;
    } finally {
      _busy = false;
    }
  }

  static const _retryable = {_connectWords, _stoppedWords, _networkWords};
  static bool _worthRetry(String problem) => _retryable.contains(problem);

  static Future<String?> _bluetooth(List<int> bytes, Map<String, String> settings) async {
    if (!await askPermission()) return _words('NO_PERMISSION');
    try {
      await _channel
          .invokeMethod<void>('print', {'address': settings[K.printerMac], 'bytes': Uint8List.fromList(bytes)})
          .timeout(const Duration(seconds: 30));
      return null;
    } on PlatformException catch (e) {
      return _words(e.code);
    } on TimeoutException {
      return _connectWords;
    } on MissingPluginException {
      return 'Bluetooth printing works only on the Android tablet. On this laptop, use a Wi-Fi printer or the PDF receipt.';
    }
  }

  static Future<String?> _network(List<int> bytes, Map<String, String> settings) async {
    final host = (settings[K.printerHost] ?? '').trim();
    final port = int.tryParse(settings[K.printerPort] ?? '') ?? 9100;
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
      socket.add(bytes);
      await socket.flush().timeout(const Duration(seconds: 10));
      return null;
    } on SocketException {
      return _networkWords;
    } on TimeoutException {
      return _networkWords;
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
      socket?.destroy();
    }
  }

  static const _connectWords = 'Could not reach the printer. Check that it is on, has paper, and is near the tablet.';
  static const _stoppedWords = 'The printer stopped while printing. Check the paper and battery, then print again.';
  static const _networkWords = 'Could not reach the Wi-Fi printer. Check that it is on and on the same Wi-Fi as this tablet.';

  static String _words(String code) {
    switch (code) {
      case 'NO_BLUETOOTH':
        return 'This device has no Bluetooth. Use a Wi-Fi printer instead.';
      case 'NO_PERMISSION':
        return 'Bluetooth permission is off. Allow "Nearby devices" for Caspe Inventory in Android settings.';
      case 'OFF':
        return 'Bluetooth is off. Turn it on and print again.';
      case 'NOT_PAIRED':
        return 'The printer is not paired with this tablet. Pair it in Android Bluetooth settings, then choose it again.';
      case 'WRITE_FAILED':
        return _stoppedWords;
      default:
        return _connectWords;
    }
  }
}
