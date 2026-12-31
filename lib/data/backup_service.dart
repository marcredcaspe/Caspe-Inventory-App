import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/format.dart';
import 'db.dart';
import 'error_log.dart';
import 'settings_repo.dart';

/// One automatic copy of the database kept on this tablet.
class Snapshot {
  Snapshot(this.file, this.day, this.bytes, {this.beforeDelete});
  final File file;

  /// The day of a daily copy, or the exact time of one made before a delete.
  final DateTime day;
  final int bytes;

  /// What was deleted right after this copy was made, or null for a daily copy.
  final String? beforeDelete;
}

/// Automatic daily copies on the tablet, plus a reminder to save a backup
/// somewhere else (Google Drive, a USB stick, another phone).
///
/// The daily copies protect against a bad import, a mistaken restore or a
/// damaged database. They do not protect against losing the tablet, because
/// they live on it. That is what the saved backup file, and later online sync, are for.
class BackupService {
  /// How many daily copies to keep. Fewer once the data is big, so years of
  /// sales do not fill the tablet with copies of themselves.
  static int copiesFor(int dbBytes) {
    const mb = 1024 * 1024;
    if (dbBytes < 50 * mb) return 14;
    if (dbBytes < 200 * mb) return 7;
    return 3;
  }

  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final d = Directory(p.join(base.path, 'auto_backups'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Makes today's copy if there is none yet, and removes the oldest ones.
  /// Safe to call on every app start; any failure is logged so the app still opens.
  /// [force] makes a fresh copy even if today already has one.
  static Future<void> dailySnapshot(AppDb db, SettingsRepo settings, {bool force = false}) async {
    try {
      final today = dayKey(DateTime.now());
      final all = await settings.all();
      if (!force && all[K.lastAutoBackup] == today) return;
      await cleanUp(db);
      final dir = await _dir();
      final dest = p.join(dir.path, 'caspe-$today.db');
      // Copy to a side file first, so a copy cut short never replaces a good one.
      await db.copyTo('$dest.part');
      await File('$dest.part').rename(dest);
      await settings.set(K.lastAutoBackup, today);
      for (final s in (await snapshots()).skip(copiesFor(db.sizeBytes))) {
        try {
          s.file.deleteSync();
        } catch (_) {}
      }
    } catch (e, stack) {
      // A missed automatic copy must never stop the store from selling.
      ErrorLog.add(e, stack);
    }
  }

  /// How long the copies made before a delete or an update are kept.
  static const keepDays = 30;

  /// Copies all data just before [what] (the inventory, the sales or everything) is
  /// deleted, and keeps the last two of each kind for [keepDays] days. Unlike [dailySnapshot] it
  /// throws, so nothing is deleted without a copy.
  static Future<void> copyBeforeDelete(AppDb db, {required String what}) async {
    final dir = await _dir();
    final stamp = DateTime.now().toIso8601String().substring(0, 19).replaceAll(':', '-');
    final dest = p.join(dir.path, 'before-delete-$what-$stamp.db');
    await db.copyTo('$dest.part');
    await File('$dest.part').rename(dest);
    // Counted by kind, so clearing everything never removes the copy made before the products were deleted.
    for (final s in (await deleteCopies()).where((x) => x.beforeDelete == what).skip(2)) {
      try {
        s.file.deleteSync();
      } catch (_) {}
    }
  }

  /// Clears out what is no longer needed, so old copies never pile up: copies made
  /// before a delete or an update after [keepDays] days, and copies cut short.
  static Future<void> cleanUp(AppDb db) async {
    try {
      final old = DateTime.now().subtract(const Duration(days: keepDays));
      bool past(File f) => f.lastModifiedSync().isBefore(old);
      final dir = await _dir();
      final name = p.basename(db.path);
      for (final f in [...dir.listSync(), ...File(db.path).parent.listSync()].whereType<File>()) {
        final n = p.basename(f.path);
        final cutShort = n.startsWith('caspe-') || n.startsWith('before-delete-') ? n.endsWith('.db.part') : false;
        final spent = (n.startsWith('before-delete-') || n.startsWith('$name.before-v')) && past(f);
        if (cutShort || spent) f.deleteSync();
      }
    } catch (e, stack) {
      ErrorLog.add(e, stack);
    }
  }

  /// The copies made before something was deleted, newest first.
  static Future<List<Snapshot>> deleteCopies() async {
    final dir = await _dir();
    final out = <Snapshot>[];
    for (final f in dir.listSync().whereType<File>()) {
      final m = RegExp(r'before-delete-(?:([a-z]+)-)?(\d{4}-\d{2}-\d{2})T(\d{2})-(\d{2})-(\d{2})\.db$').firstMatch(p.basename(f.path));
      if (m == null) continue;
      out.add(Snapshot(f, DateTime.parse('${m[2]}T${m[3]}:${m[4]}:${m[5]}'), f.lengthSync(), beforeDelete: m[1] ?? 'inventory'));
    }
    out.sort((a, b) => b.day.compareTo(a.day));
    return out;
  }

  /// The automatic copies, newest first.
  static Future<List<Snapshot>> snapshots() async {
    final dir = await _dir();
    final out = <Snapshot>[];
    for (final f in dir.listSync().whereType<File>()) {
      final m = RegExp(r'caspe-(\d{4})-(\d{2})-(\d{2})\.db$').firstMatch(p.basename(f.path));
      if (m == null) continue;
      out.add(Snapshot(f, DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!)), f.lengthSync()));
    }
    out.sort((a, b) => b.day.compareTo(a.day));
    return out;
  }

  /// Days since a backup file was last saved off the tablet, or null if never.
  static int? daysSinceSaved(Map<String, String> settings) {
    final t = settings[K.lastBackupAt];
    if (t == null || t.isEmpty) return null;
    final at = DateTime.tryParse(t);
    return at == null ? null : DateTime.now().difference(at).inDays;
  }

  static Future<void> markSaved(SettingsRepo settings) => settings.set(K.lastBackupAt, nowIso());
}
