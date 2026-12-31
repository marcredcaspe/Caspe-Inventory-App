import 'package:sqflite/sqflite.dart';

import '../core/format.dart';
import 'db.dart';
import 'models.dart';

/// Keys for the settings table.
class K {
  static const storeName = 'store_name';
  static const storeAddress = 'store_address';
  static const storePhone = 'store_phone';
  static const receiptFooter = 'receipt_footer';
  static const deviceCode = 'device_code';
  static const nextReceipt = 'next_receipt_no';
  static const nextManual = 'next_manual_no';
  static const gcashQrPath = 'gcash_qr_path';
  static const gcashName = 'gcash_account_name';
  static const gcashNumber = 'gcash_number';
  static const showQr = 'gcash_show_qr';
  static const printerMac = 'printer_mac';
  static const printerName = 'printer_name';
  static const paperMm = 'paper_mm';
  static const lossAllowanceG = 'loss_allowance_g';
  static const heldSales = 'held_sales'; // the open sales, as JSON
  static const autoUpdate = 'auto_update';
  static const checksPerDay = 'checks_per_day';
  static const printerKind = 'printer_kind'; // bluetooth | network
  static const printerHost = 'printer_host';
  static const printerPort = 'printer_port';
  static const autoPrint = 'auto_print';
  static const textSize = 'text_scale'; // percent: how big the words are
  static const expensesOn = 'expenses_on'; // 1 takes expenses off profit on screen
  static const lastBackupAt = 'last_backup_at';
  static const lastAutoBackup = 'last_auto_backup';
}

class SettingsRepo {
  SettingsRepo(this.app);

  final AppDb app;
  Database get db => app.db;

  Future<Map<String, String>> all() async {
    final rows = await db.query('settings');
    return {for (final r in rows) r['key'] as String: (r['value'] as String?) ?? ''};
  }

  Future<void> set(String key, String value) async {
    await db.insert('settings', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> setMany(Map<String, String> values) async {
    final batch = db.batch();
    values.forEach((k, v) {
      batch.insert('settings', {'key': k, 'value': v}, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await batch.commit(noResult: true);
  }

  // ---------------- Users ----------------

  Future<List<AppUser>> users({bool includeInactive = false}) async {
    final rows = await db.query('users',
        where: includeInactive ? null : 'active = 1', orderBy: "CASE role WHEN 'owner' THEN 0 ELSE 1 END, name COLLATE NOCASE");
    return rows.map(AppUser.fromRow).toList();
  }

  Future<bool> hasUsers() async {
    return (Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM users')) ?? 0) > 0;
  }

  Future<String> addUser({required String name, required String role, required String pin}) async {
    final now = nowIso();
    final salt = newSalt();
    final id = newId();
    await db.insert('users', {
      'id': id,
      'name': name.trim(),
      'role': role,
      'pin_hash': hashPin(pin, salt),
      'pin_salt': salt,
      'active': 1,
      'created_at': now,
      'updated_at': now,
    });
    return id;
  }

  Future<void> setPin(String userId, String pin) async {
    final salt = newSalt();
    await db.update('users', {'pin_hash': hashPin(pin, salt), 'pin_salt': salt, 'updated_at': nowIso()},
        where: 'id = ?', whereArgs: [userId]);
  }

  Future<void> setUserActive(String userId, bool active) async {
    await db.update('users', {'active': active ? 1 : 0, 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [userId]);
  }

  Future<void> renameUser(String userId, String name) async {
    await db.update('users', {'name': name.trim(), 'updated_at': nowIso()}, where: 'id = ?', whereArgs: [userId]);
  }

  /// First launch: the store and this device's code. The app has no sign-in,
  /// so one built-in user named after the store is made to own every record.
  Future<void> firstSetup({required String storeName, required String deviceCode}) async {
    await setMany({
      K.storeName: storeName.trim(),
      K.deviceCode: deviceCode.trim().toUpperCase(),
      K.nextReceipt: '1',
      K.nextManual: '1',
      K.paperMm: '58',
      K.lossAllowanceG: '500',
      K.checksPerDay: '3',
      K.showQr: '1',
      K.printerKind: 'bluetooth',
      K.printerPort: '9100',
      K.autoPrint: '1',
      K.receiptFooter: 'Thank you! Please come again.',
    });
    await addUser(name: storeName.trim(), role: 'owner', pin: newSalt());
    await app.seedCategories();
  }
}
