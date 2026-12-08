import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core.dart';
import 'theme.dart';

/// Local account state. There is no server: the "account" is an encrypted
/// vault on this device, unlocked by email + password (+ key file / PIN / biometrics).
class Account {
  static late Directory dir;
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
    prefs = await SharedPreferences.getInstance();
    theme.value = themeById(prefs.getString('theme'));
    try {
      meta = jsonDecode(await File(p.join(dir.path, 'account.json')).readAsString()) as Map<String, dynamic>;
    } catch (_) {}
  }

  static String get home => dir.path;
  static bool get exists => File(p.join(home, 'vault.bin')).existsSync();
  static bool get hasPin => meta['pin'] == true && File(p.join(home, 'pin.json')).existsSync();
  static bool get hasBio => meta['bio'] == true;
  static bool get needsKeyfile => meta['keyfile'] == true;

  static Future<void> saveMeta() => File(p.join(home, 'account.json')).writeAsString(jsonEncode(meta));

  static Future<void> setTheme(HushTheme t) async {
    theme.value = t;
    await prefs.setString('theme', t.id);
  }

  // ---- network settings (applied at next sign-in)
  static int get torMode => prefs.getInt('tor') ?? (Platform.isIOS ? 0 : 1); // 0 off, 1 built-in (bundled Arti), 2 external SOCKS
  static bool get host => prefs.getBool('host') ?? false; // publish an onion address (experimental)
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
    return null;
  }

  static void signOut() {
    session?.shutdown();
    session = null;
    master = null;
    activeHome = null;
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
    if (master == null || !await bioAvailable()) return false;
    try {
      if (!await _la.authenticate(localizedReason: 'Enable biometric unlock for Hush')) return false;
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
      if (!await _la.authenticate(localizedReason: 'Unlock Hush')) return null;
      return await _ss.read(key: 'hush.master');
    } catch (_) {
      return null;
    }
  }
}
