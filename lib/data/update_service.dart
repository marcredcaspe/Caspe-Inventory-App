import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/update_info.dart';
import '../state/app_state.dart';
import 'backup_service.dart';
import 'error_log.dart';
import 'settings_repo.dart';

enum UpdateStep { idle, checking, downloading, ready }

/// Keeps the tablet's app up to date. Android only; the Windows test build skips it.
///
/// Looks for a new version when the app opens and every few hours. A new one is
/// downloaded and checked, then installed while the tablet is idle, or when someone
/// taps Update now. With no internet, nothing happens and selling goes on as usual.
/// An update replaces only the app. The store's data stays where it is.
class UpdateService extends ChangeNotifier {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const _native = MethodChannel('caspe/update');
  static bool get supported => Platform.isAndroid;

  UpdateStep step = UpdateStep.idle;
  UpdateInfo? found;
  String installedName = '';
  int _installedCode = 0;
  String? problem;
  DateTime? checkedAt;
  File? _file;
  bool _working = false;
  bool? _busySent;
  AppState? _app;

  bool get auto => (_app?.settings[K.autoUpdate] ?? '1') == '1';

  Future<void> start(AppState app) async {
    if (!supported || _app != null) return;
    _app = app;
    app.addListener(_tellBusy);
    try {
      final v = await _native.invokeMapMethod<String, Object?>('version');
      installedName = v?['name'] as String? ?? '';
      _installedCode = (v?['code'] as num?)?.toInt() ?? 0;
      problem = await _native.invokeMethod<String>('takeProblem');
      notifyListeners();
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      return;
    }
    await check();
    Timer.periodic(const Duration(hours: 3), (_) => check());
  }

  /// Android will not install while any sale is open.
  void _tellBusy() {
    final busy = _app!.hasOpenSales;
    if (busy == _busySent) return;
    _busySent = busy;
    unawaited(_native.invokeMethod<void>('busy', {'busy': busy}).catchError((Object e) => ErrorLog.add(e)));
  }

  void _set(UpdateStep s) {
    step = s;
    notifyListeners();
  }

  /// [byHand] shows a message when there is no internet; the automatic check stays quiet.
  Future<void> check({bool byHand = false}) async {
    if (!supported || _working || _installedCode == 0) return;
    _working = true;
    if (step != UpdateStep.ready) _set(UpdateStep.checking);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final info = UpdateInfo.parse(await _getText(client, updateFeed));
      checkedAt = DateTime.now();
      if (byHand) problem = null;
      if (info == null || info.code <= _installedCode) {
        found = null;
        _file = null;
        await _native.invokeMethod<void>('ready', {'path': null, 'auto': false});
        await _clean(keep: null);
        _set(UpdateStep.idle);
        return;
      }
      found = info;
      final dir = await _dir();
      final file = File(p.join(dir.path, 'caspe-${info.code}.apk'));
      if (!await _matches(file, info)) {
        _set(UpdateStep.downloading);
        final part = File('${file.path}.part');
        await _download(client, info.apkUrl, part, info.size);
        if (!await _matches(part, info)) {
          part.deleteSync();
          throw const FormatException('The download did not arrive whole. It will be tried again.');
        }
        await part.rename(file.path);
        // A fresh copy of the data for this version, in case it has a fault.
        await BackupService.dailySnapshot(_app!.db, _app!.settingsRepo, force: true);
      }
      await _clean(keep: file);
      _file = file;
      await _offer();
      _set(UpdateStep.ready);
    } on SocketException {
      _offline(byHand);
    } on TimeoutException {
      _offline(byHand);
    } on HttpException catch (e) {
      if (byHand) problem = e.message;
      _set(_file == null ? UpdateStep.idle : UpdateStep.ready);
    } catch (e, stack) {
      ErrorLog.add(e, stack);
      problem = e is FormatException ? e.message : 'The update could not be fetched: $e';
      _set(_file == null ? UpdateStep.idle : UpdateStep.ready);
    } finally {
      client.close(force: true);
      _working = false;
    }
  }

  void _offline(bool byHand) {
    if (byHand) problem = 'No internet right now. The app works without it and will look again later.';
    _set(_file == null ? UpdateStep.idle : UpdateStep.ready);
  }

  /// Tells Android about the file, so it can go in while the tablet is idle.
  Future<void> _offer() => _native.invokeMethod<void>('ready', {'path': _file?.path, 'auto': auto});

  /// Turns quiet installs on or off.
  Future<void> setAuto(bool on) async {
    await _app!.settingsRepo.set(K.autoUpdate, on ? '1' : '0');
    await _app!.changed();
    if (_file != null) await _offer();
    notifyListeners();
  }

  Future<bool> canInstall() async => await _native.invokeMethod<bool>('canInstall') ?? false;

  /// Opens the Android setting that lets this app install its own updates.
  Future<void> openPermission() => _native.invokeMethod<bool>('allowInstall');

  /// "Update now". The app closes for a moment while Android swaps it.
  Future<String?> install() async {
    final file = _file, info = found;
    if (file == null || info == null) return 'There is no update to install.';
    try {
      if (!await _matches(file, info)) {
        _file = null;
        _set(UpdateStep.idle);
        return 'The downloaded file changed, so it was not used. Tap Check now to get it again.';
      }
      await BackupService.dailySnapshot(_app!.db, _app!.settingsRepo, force: true);
      await _native.invokeMethod<void>('install', {'path': file.path});
      return null;
    } on PlatformException catch (e, stack) {
      ErrorLog.add(e, stack);
      return e.message ?? 'The update could not be installed.';
    }
  }

  // ---------------- Files and network ----------------

  Future<Directory> _dir() async {
    final d = Directory(p.join((await getApplicationSupportDirectory()).path, 'updates'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<void> _clean({required File? keep}) async {
    for (final f in (await _dir()).listSync().whereType<File>()) {
      if (f.path != keep?.path) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<bool> _matches(File f, UpdateInfo info) async {
    if (!f.existsSync() || f.lengthSync() != info.size) return false;
    return (await sha256.bind(f.openRead()).first).toString() == info.sha256;
  }

  Future<HttpClientResponse> _open(HttpClient client, String url) async {
    final req = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 20));
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) throw const HttpException('No version has been published yet.');
    if (res.statusCode != 200) throw HttpException('The update site answered ${res.statusCode}. It will be tried again later.');
    return res;
  }

  Future<String> _getText(HttpClient client, String url) async =>
      (await _open(client, url)).transform(utf8.decoder).join().timeout(const Duration(seconds: 30));

  Future<void> _download(HttpClient client, String url, File to, int size) async {
    final res = await _open(client, url);
    final out = to.openWrite();
    var got = 0;
    try {
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        got += chunk.length;
        if (got > size) throw const FormatException('The download was bigger than expected.');
        out.add(chunk);
      }
      await out.flush();
    } finally {
      await out.close();
    }
  }
}
