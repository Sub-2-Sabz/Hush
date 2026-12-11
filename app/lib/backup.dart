import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

import 'account.dart';

/// Portable backup of everything Hush keeps: contacts, profile, groups, history, media.
/// Every file is already encrypted with your password, so the backup file is too.
/// PIN, duress code, app lock and biometrics are tied to the device and are not included.
class Backup {
  static final _magic = utf8.encode('HSHBK1\n');
  static const _maxTotal = 96 * 1024 * 1024;
  static const _maxFiles = 3000;
  static final _mediaRe = RegExp(r'^[0-9a-f]{64}\.enc$');

  /// Only these names are ever written back, so a hostile backup file cannot touch anything else.
  static bool _allowed(String name) {
    if (name == 'vault.bin' || name == 'history.bin' || name == 'account.json') return true;
    if (name.startsWith('media/')) return _mediaRe.hasMatch(name.substring(6));
    return false;
  }

  static Uint8List pack(Directory home) {
    final out = BytesBuilder()..add(_magic);
    var total = 0;
    void add(String name, File f) {
      final d = f.readAsBytesSync();
      total += d.length;
      if (total > _maxTotal) throw 'Your data is too large for one backup file.';
      final n = utf8.encode(name);
      out.add((ByteData(2)..setUint16(0, n.length)).buffer.asUint8List());
      out.add(n);
      out.add((ByteData(4)..setUint32(0, d.length)).buffer.asUint8List());
      out.add(d);
    }

    for (final n in ['vault.bin', 'history.bin', 'account.json']) {
      final f = File(p.join(home.path, n));
      if (f.existsSync()) add(n, f);
    }
    final md = Directory(p.join(home.path, 'media'));
    if (md.existsSync()) {
      for (final e in md.listSync().whereType<File>()) {
        final b = p.basename(e.path);
        if (_mediaRe.hasMatch(b)) add('media/$b', e);
      }
    }
    return out.toBytes();
  }

  /// Returns an error message, or null on success. Never overwrites an existing account.
  static String? unpack(Uint8List b, Directory home) {
    if (File(p.join(home.path, 'vault.bin')).existsSync()) return 'This device already has an account. Sign out and clear the app data first.';
    if (b.length < _magic.length || !_eq(b.sublist(0, _magic.length), _magic)) return 'That is not a Hush backup file.';
    final bd = ByteData.sublistView(b);
    var i = _magic.length;
    final files = <String, Uint8List>{};
    while (i < b.length) {
      if (files.length >= _maxFiles || i + 2 > b.length) return 'The backup file is damaged.';
      final nl = bd.getUint16(i);
      i += 2;
      if (i + nl + 4 > b.length) return 'The backup file is damaged.';
      final name = utf8.decode(b.sublist(i, i + nl), allowMalformed: true);
      i += nl;
      final sz = bd.getUint32(i);
      i += 4;
      if (i + sz > b.length) return 'The backup file is damaged.';
      if (_allowed(name)) files[name] = Uint8List.sublistView(b, i, i + sz);
      i += sz;
    }
    if (!files.containsKey('vault.bin')) return 'The backup has no account in it.';
    for (final e in files.entries) {
      final f = File(p.join(home.path, e.key));
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(e.value, flush: true);
    }
    return null;
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Asks where to save, then writes the backup. Returns a message for the user.
  static Future<String> export() async {
    try {
      final data = pack(Account.dir);
      final stamp = DateTime.now().toIso8601String().substring(0, 10);
      final path = await Account.away(() => FilePicker.saveFile(dialogTitle: 'Save Hush backup', fileName: 'Hush-backup-$stamp.hushbak', bytes: data));
      return path == null ? 'Backup cancelled' : 'Backup saved. Keep it safe: you also need your password to use it.';
    } catch (e) {
      return 'Backup failed: $e';
    }
  }

  /// Picks a backup file and restores it. Returns an error message, or null on success.
  static Future<String?> restore() async {
    try {
      final r = await Account.away(() => FilePicker.pickFiles());
      if (r.isEmpty) return 'cancelled';
      final path = r.single.path;
      if (path == null) return 'Could not read that file.';
      final f = File(path);
      if (f.lengthSync() > _maxTotal + 1024 * 1024) return 'That file is too large to be a Hush backup.';
      return unpack(f.readAsBytesSync(), Account.dir);
    } catch (e) {
      return 'Restore failed: $e';
    }
  }
}
