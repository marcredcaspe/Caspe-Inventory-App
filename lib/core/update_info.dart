import 'dart:convert';

/// Where updates are published: a public GitHub repo that holds only the app file.
/// It never holds store data or the signing key. release.ps1 uses the same name.
const updateRepo = 'marcredcaspe/caspe-inventory-updates';
const updateFeed = 'https://github.com/$updateRepo/releases/latest/download/latest.json';

/// The newest version on offer, as written by release.ps1.
class UpdateInfo {
  const UpdateInfo({required this.code, required this.name, required this.notes, required this.sha256, required this.size});

  final int code; // the number after + in pubspec.yaml; it only goes up
  final String name;
  final String notes;
  final String sha256;
  final int size;

  String get apkUrl => 'https://github.com/$updateRepo/releases/download/v$name/caspe-inventory.apk';

  /// Reads latest.json. Returns null when anything in it looks wrong, so a broken
  /// or tampered file is ignored instead of installed.
  static UpdateInfo? parse(String text) {
    try {
      final j = jsonDecode(text);
      if (j is! Map) return null;
      final code = j['code'], name = j['name'], hash = j['sha256'], size = j['size'];
      if (code is! int || code < 1 || size is! int || size < 1) return null;
      if (name is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(name)) return null;
      if (hash is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) return null;
      final notes = j['notes'];
      return UpdateInfo(code: code, name: name, notes: notes is String ? notes.trim() : '', sha256: hash, size: size);
    } catch (_) {
      return null;
    }
  }
}
