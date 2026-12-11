import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core.dart';
import 'profile.dart';
import 'theme.dart';

/// Local account state. There is no server: the "account" is an encrypted
/// vault on this device, unlocked by email + password (+ key file / PIN / biometrics).
class Account {
  static late Directory dir, tmp;
  static final locked = ValueNotifier<bool>(false);
  static late SharedPreferences prefs;
  static Map<String, dynamic> meta = {};
  static Hush? session;
  static String? master; // vault passphrase, in memory only while signed in
  static String? activeHome;
  static final _ss = const FlutterSecureStorage();
  static final _la = LocalAuthentication();
  static final theme = ValueNotifier<HushTheme>(themes.first);

  static bool get desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static Future<void> init() async {
    dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    tmp = await getTemporaryDirectory();
    wipeFx();
    prefs = await SharedPreferences.getInstance();
    theme.value = themeById(prefs.getString('theme'));
    try {
      meta = jsonDecode(await File(p.join(dir.path, 'account.json')).readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    // PINs made before the device-bound format cannot be trusted: drop them, the password still works
    if (meta['pin'] == true && meta['pinv'] != 2) {
      meta['pin'] = false;
      for (final f in ['pin.json', 'duress.json']) {
        try {
          File(p.join(dir.path, f)).deleteSync();
        } catch (_) {}
      }
      await saveMeta();
    }
  }

  static String get home => dir.path;
  static bool get exists => File(p.join(home, 'vault.bin')).existsSync();
  static bool get hasPin => meta['pin'] == true && meta['pinv'] == 2 && File(p.join(home, 'pin.json')).existsSync();
  static bool get hasBio => meta['bio'] == true;
  static bool get lockEnabled => meta['lock'] == true && File(p.join(home, 'lock.json')).existsSync();
  static bool get isDecoy => activeHome != null && activeHome != home;
  static int get lockAfter => prefs.getInt('lockAfter') ?? 0; // seconds away before the app locks (0 = as soon as you leave)
  static bool get updateCheck => prefs.getBool('updateCheck') ?? true; // look for a new version on each start
  static bool get bg => prefs.getBool('bg') ?? true; // stay connected in the background (Android)
  static bool get fxOn => prefs.getBool('fx') ?? true; // play contacts' video effects
  static Directory get fxDir => Directory(p.join(tmp.path, 'hush_fx'));
  static bool get needsKeyfile => meta['keyfile'] == true;

  static Future<void> saveMeta() => File(p.join(home, 'account.json')).writeAsString(jsonEncode(meta));

  static Future<void> setTheme(HushTheme t) async {
    theme.value = t;
    await prefs.setString('theme', t.id);
  }

  // ---- network settings (applied at next sign-in)
  static int get torMode => prefs.getInt('tor') ?? (Platform.isIOS ? 0 : 1); // 0 off, 1 built-in (bundled Arti), 2 external SOCKS
  static bool get host => prefs.getBool('host') ?? true; // publish an onion address so friends can reach you
  static int get socks => prefs.getInt('socks') ?? 9050;
  static int get port => prefs.getInt('port') ?? 7440;
  static bool get lan => prefs.getBool('lan') ?? false;
  static String get addr => prefs.getString('addr') ?? '';

  /// Open the vault and start the engine. Returns an error message or null.
  static Future<String?> start(String path, String pass) async {
    final tor = torMode == 0 ? 0 : (torMode == 1 ? (host ? 2 : 1) : socks);
    final r = await Native.open(home: path, pass: pass, port: port, tor: tor, lan: lan, addr: addr);
    if (r['ok'] != true) return (r['error'] ?? 'could not open vault').toString();
    session?.dispose();
    session = Hush(path, r['id'] as String);
    master = pass;
    activeHome = path;
    autoBackup();
    locked.value = false;
    if (bg) keepAlive(true);
    return null;
  }

  // ---- backup: everything in the file is already encrypted with your vault key

  /// Lets the person choose where to save a backup file. Returns an error text, or null when saved.
  static Future<String?> saveBackup() async {
    if (isDecoy) return 'Backups are not available here.';
    final tmpFile = File(p.join(tmp.path, 'Hush-backup.hbk'));
    try {
      final r = await Native.backup(activeHome ?? home, tmpFile.path);
      if (r['ok'] != true) return (r['error'] ?? 'backup failed').toString();
      final bytes = await tmpFile.readAsBytes();
      final uri = await Account.away(() => FilePicker.saveFile(dialogTitle: 'Save your Hush backup', fileName: 'Hush-backup.hbk', bytes: bytes));
      if (uri == null) return 'Backup was not saved.';
      try {
        final f = File(uri.toFilePath());
        if (!f.existsSync() || f.lengthSync() != bytes.length) await f.writeAsBytes(bytes);
      } catch (_) {}
      await prefs.setInt('lastBackup', DateTime.now().millisecondsSinceEpoch);
      return null;
    } catch (e) {
      return 'Backup failed: $e';
    } finally {
      try {
        tmpFile.deleteSync();
      } catch (_) {}
    }
  }

  /// Desktop: keep a copy in Documents/Hush so a reinstall never loses your data.
  static Future<void> autoBackup() async {
    if (!desktop || isDecoy) return;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final d = Directory(p.join(docs.path, 'Hush'));
      await d.create(recursive: true);
      await Native.backup(activeHome ?? home, p.join(d.path, 'Hush-backup.hbk'));
    } catch (_) {}
  }

  /// Put a backup file back on this (empty) device. Sign in with the same email and password afterwards.
  static Future<String?> restoreBackup(String file) async {
    final r = await Native.restore(file, home);
    if (r['ok'] != true) return (r['error'] ?? 'restore failed').toString();
    try {
      meta = jsonDecode(await File(p.join(home, 'account.json')).readAsString()) as Map<String, dynamic>;
    } catch (_) {
      meta = {};
    }
    meta['pin'] = false; // the PIN and fingerprint belong to the old device; set them up again
    meta['bio'] = false;
    meta['lock'] = false;
    await saveMeta();
    return null;
  }

  static void signOut() {
    autoBackup();
    keepAlive(false);
    locked.value = false;
    wipeFx();
    session?.shutdown();
    session = null;
    master = null;
    activeHome = null;
  }

  /// Decrypted video effects live here only while signed in.
  static void wipeFx() {
    try {
      fxDir.deleteSync(recursive: true);
    } catch (_) {}
    MediaCache.clear();
  }

  // Picking a file or using the fingerprint sensor sends Hush to the background for a moment.
  // That must not lock the app, so those calls are wrapped in [away].
  static int _ext = 0;
  static DateTime _extUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static bool get isAway => _ext > 0 || DateTime.now().isBefore(_extUntil);

  static Future<T> away<T>(Future<T> Function() f) async {
    _ext++;
    try {
      return await f();
    } finally {
      _ext--;
      _extUntil = DateTime.now().add(const Duration(seconds: 2));
    }
  }

  static void lockNow() {
    if (session != null && lockEnabled) locked.value = true;
  }

  static void maybeLock(Duration away) {
    if (session != null && lockEnabled && away.inSeconds >= lockAfter) locked.value = true;
  }

  // ---- stay connected when you leave the app (Android foreground service)
  static Future<void> keepAlive(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      if (!on) {
        await FlutterForegroundTask.stopService();
        return;
      }
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'hush_conn',
          channelName: 'Hush connection',
          channelDescription: 'Keeps Hush connected while you use other apps.',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
        foregroundTaskOptions: ForegroundTaskOptions(eventAction: ForegroundTaskEventAction.nothing(), allowWakeLock: true, allowWifiLock: true),
      );
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(serviceId: 411, notificationTitle: 'Hush is connected', notificationText: 'Tap to open');
    } catch (_) {}
  }

  static Future<void> batteryExemption() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {}
  }

  // ---- PIN / duress code: mixed with a random secret kept in the device's secure storage,
  // so a copied vault folder alone cannot be brute-forced offline.
  static Future<String?> _bind(String code) async {
    try {
      var s = await _ss.read(key: 'hush.dev');
      if (s == null) {
        final r = Random.secure();
        s = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
        await _ss.write(key: 'hush.dev', value: s);
      }
      return '$code\u0000$s';
    } catch (_) {
      return null;
    }
  }

  static const _noStore = 'Secure storage is unavailable on this device, so a PIN cannot be used safely.';

  /// Returns an error message or null.
  static Future<String?> setPin(String pin) async {
    if (master == null || isDecoy) return 'Not available here.';
    final m = await _bind(pin);
    if (m == null) return _noStore;
    final r = await Native.pinSet(activeHome ?? home, m, master!);
    if (r['ok'] != true) return r['error'].toString();
    meta['pin'] = true;
    meta['pinv'] = 2;
    await saveMeta();
    return null;
  }

  static Future<String?> setDuress(String code) async {
    if (isDecoy) return 'Not available here.';
    final m = await _bind(code);
    if (m == null) return _noStore;
    final r = await Native.duressSet(activeHome ?? home, m);
    return r['ok'] == true ? null : r['error'].toString();
  }

  static Future<Map<String, dynamic>> pinUnlock(String code) async {
    final m = await _bind(code);
    if (m == null) return {'ok': false, 'error': _noStore};
    return Native.pinUnlock(home, m);
  }

  // ---- app lock password
  static Future<String?> setLock(String pw) async {
    if (isDecoy) return 'Not available here.';
    final r = await Native.lockSet(home, pw);
    if (r['ok'] != true) return r['error'].toString();
    meta['lock'] = true;
    await saveMeta();
    return null;
  }

  static Future<void> clearLock() async {
    try {
      File(p.join(home, 'lock.json')).deleteSync();
    } catch (_) {}
    meta['lock'] = false;
    await saveMeta();
  }

  /// Biometric prompt only (nothing is read back).
  static Future<bool> bioAuth() async {
    try {
      return await Account.away(() => _la.authenticate(localizedReason: 'Unlock Hush'));
    } catch (_) {
      return false;
    }
  }

  // ---- biometrics / device passkey
  static Future<bool> bioAvailable() async {
    try {
      return await _la.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enableBio() async {
    if (master == null || isDecoy || !await bioAvailable()) return false;
    try {
      if (!await Account.away(() => _la.authenticate(localizedReason: 'Enable biometric unlock for Hush'))) return false;
      await _ss.write(key: 'hush.master', value: master);
      meta['bio'] = true;
      await saveMeta();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> disableBio() async {
    try {
      await _ss.delete(key: 'hush.master');
    } catch (_) {}
    meta['bio'] = false;
    await saveMeta();
  }

  static Future<String?> bioUnlock() async {
    try {
      if (!await Account.away(() => _la.authenticate(localizedReason: 'Unlock Hush'))) return null;
      return await _ss.read(key: 'hush.master');
    } catch (_) {
      return null;
    }
  }
}
