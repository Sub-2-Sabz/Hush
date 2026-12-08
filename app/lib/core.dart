import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

DynamicLibrary _lib() {
  if (Platform.isAndroid || Platform.isLinux) return DynamicLibrary.open('libhush_core.so');
  if (Platform.isWindows) return DynamicLibrary.open('hush_core.dll');
  return DynamicLibrary.process(); // iOS / macOS: statically linked
}

typedef _P = Pointer<Utf8>;

class _N {
  static final l = _lib();
  static final free = l.lookupFunction<Void Function(_P), void Function(_P)>('hush_free');
  static final derive = l.lookupFunction<_P Function(_P, _P, _P), _P Function(_P, _P, _P)>('hush_derive');
  static final open = l.lookupFunction<_P Function(_P, _P, Uint16, Int32, Int32, _P), _P Function(_P, _P, int, int, int, _P)>('hush_open');
  static final close = l.lookupFunction<Void Function(), void Function()>('hush_close');
  static final version = l.lookupFunction<Uint64 Function(), int Function()>('hush_version');
  static final snapshot = l.lookupFunction<_P Function(), _P Function()>('hush_snapshot');
  static final submit = l.lookupFunction<Void Function(_P), void Function(_P)>('hush_submit');
  static final select = l.lookupFunction<Void Function(Uint32), void Function(int)>('hush_select');
  static final pinSet = l.lookupFunction<_P Function(_P, _P, _P), _P Function(_P, _P, _P)>('hush_pin_set');
  static final duressSet = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_duress_set');
  static final pinUnlock = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_pin_unlock');
}

/// Call a C function that takes strings, return its decoded JSON, free memory.
Map<String, dynamic> _json(_P Function(List<_P>) f, List<String> args) {
  final a = args.map((s) => s.toNativeUtf8()).toList();
  try {
    final r = f(a);
    final s = r.toDartString();
    _N.free(r);
    return jsonDecode(s) as Map<String, dynamic>;
  } finally {
    for (final p in a) {
      malloc.free(p);
    }
  }
}

Map<String, dynamic> _derive(List<String> a) => _json((p) => _N.derive(p[0], p[1], p[2]), a);

Map<String, dynamic> _open(List<Object> a) {
  final home = (a[0] as String).toNativeUtf8();
  final pass = (a[1] as String).toNativeUtf8();
  final addr = (a[5] as String).toNativeUtf8();
  try {
    final r = _N.open(home, pass, a[2] as int, a[3] as int, a[4] as int, addr);
    final s = r.toDartString();
    _N.free(r);
    return jsonDecode(s) as Map<String, dynamic>;
  } finally {
    malloc.free(home);
    malloc.free(pass);
    malloc.free(addr);
  }
}

class Native {
  /// Heavy (Argon2id) calls run off the UI isolate.
  static Future<Map<String, dynamic>> derive(String email, String pw, String keyfile) =>
      Isolate.run(() => _derive([email, pw, keyfile]));

  static Future<Map<String, dynamic>> open({
    required String home,
    required String pass,
    int port = 7440,
    int tor = 0,
    bool lan = false,
    String addr = '',
  }) =>
      Isolate.run(() => _open([home, pass, port, tor, lan ? 1 : 0, addr]));

  static Future<Map<String, dynamic>> pinSet(String home, String pin, String pass) =>
      Isolate.run(() => _json((p) => _N.pinSet(p[0], p[1], p[2]), [home, pin, pass]));
  static Future<Map<String, dynamic>> duressSet(String home, String code) =>
      Isolate.run(() => _json((p) => _N.duressSet(p[0], p[1]), [home, code]));
  static Future<Map<String, dynamic>> pinUnlock(String home, String code) =>
      Isolate.run(() => _json((p) => _N.pinUnlock(p[0], p[1]), [home, code]));

  static void close() => _N.close();
}

// ------------------------------------------------------------------ models

class Chat {
  Chat(this.i, this.title, this.kind, this.unread, this.online, this.last);
  final int i;
  final String title, kind, last;
  final int unread;
  final bool online;
  bool get isHome => kind == 'home';
  String get name => title.replaceFirst(RegExp(r'^[@◆#]\s*'), '').split(' · ').first;
}

class Line {
  Line(this.ts, this.who, this.col, this.text, this.sys);
  final int ts, col;
  final String who, text;
  final bool sys;
}

class Contact {
  Contact(this.name, this.fp);
  final String name, fp;
}

/// Live view of the Rust engine. Polls a cheap counter; decodes only on change.
class Hush extends ChangeNotifier {
  Hush(this.home, this.id) {
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) => _tick());
    _tick();
    final tz = DateTime.now().timeZoneOffset.inMinutes;
    submit('/tz $tz');
  }

  final String home, id;
  Timer? _timer;
  int _ver = -1;
  int cur = 0;
  String header = '', fp = '', invite = '', addr = '', status = '';
  bool tor = false;
  int tz = 0;
  List<Chat> chats = [];
  List<Line> lines = [];
  List<Contact> contacts = [];

  void _tick() {
    final v = _N.version();
    if (v == _ver) return;
    _ver = v;
    final p = _N.snapshot();
    final s = p.toDartString();
    _N.free(p);
    final m = jsonDecode(s) as Map<String, dynamic>;
    if (m.isEmpty) return;
    cur = m['cur'] as int;
    header = m['header'] as String;
    fp = m['fp'] as String;
    invite = m['invite'] as String;
    addr = m['addr'] as String;
    status = m['status'] as String;
    tor = m['tor'] as bool;
    tz = m['tz'] as int;
    chats = [
      for (final c in m['convos'] as List)
        Chat(c['i'], c['title'], c['kind'], c['unread'], c['online'], c['last'])
    ];
    lines = [
      for (final l in m['lines'] as List) Line(l['ts'], l['who'], l['col'], l['text'], l['sys'])
    ];
    contacts = [for (final c in m['contacts'] as List) Contact(c['name'], c['fp'])];
    notifyListeners();
  }

  void submit(String line) {
    final p = line.toNativeUtf8();
    _N.submit(p);
    malloc.free(p);
    _tick();
  }

  void select(int i) {
    _N.select(i);
    _tick();
  }

  void shutdown() {
    _timer?.cancel();
    _N.close();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
