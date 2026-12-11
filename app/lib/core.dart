import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;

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
  static final media = l.lookupFunction<_P Function(_P), _P Function(_P)>('hush_media');
  static final lockSet = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_lock_set');
  static final lockCheck = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_lock_check');
  static final backup = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_backup');
  static final restore = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_restore');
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

Uint8List? _media(String hash) {
  final a = hash.toNativeUtf8();
  try {
    final r = _N.media(a);
    final s = r.toDartString();
    _N.free(r);
    final m = jsonDecode(s) as Map<String, dynamic>;
    return m['ok'] == true ? base64Decode(m['b64'] as String) : null;
  } finally {
    malloc.free(a);
  }
}

class Native {
  /// Decrypted profile picture / banner / effect by hash (off the UI isolate).
  static Future<Uint8List?> media(String hash) => Isolate.run(() => _media(hash));
  static Future<Map<String, dynamic>> lockSet(String home, String pw) =>
      Isolate.run(() => _json((p) => _N.lockSet(p[0], p[1]), [home, pw]));
  static Future<Map<String, dynamic>> backup(String home, String out) =>
      Isolate.run(() => _json((p) => _N.backup(p[0], p[1]), [home, out]));
  static Future<Map<String, dynamic>> restore(String file, String home) =>
      Isolate.run(() => _json((p) => _N.restore(p[0], p[1]), [file, home]));
  static Future<Map<String, dynamic>> lockCheck(String home, String pw) =>
      Isolate.run(() => _json((p) => _N.lockCheck(p[0], p[1]), [home, pw]));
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

/// A person's profile card as the engine reports it (media are hashes).
class Prof {
  const Prof({this.name = '', this.bio = '', this.color = 0, this.font = 0, this.fx = 0, this.av, this.bn, this.ef, this.wp, this.dc, this.deco = 0, this.c2 = 0, this.ptheme = 0, this.card = 0});
  final String name, bio;
  final int color, font, fx, deco, c2, ptheme, card;
  final String? av, bn, ef, wp, dc;
  Color? get accent => color == 0 ? null : Color(color);
  factory Prof.fromJson(dynamic j) {
    if (j is! Map) return const Prof();
    return Prof(
      name: j['name'] as String? ?? '',
      bio: j['bio'] as String? ?? '',
      color: (j['color'] as num?)?.toInt() ?? 0,
      font: (j['font'] as num?)?.toInt() ?? 0,
      fx: (j['fx'] as num?)?.toInt() ?? 0,
      av: j['av'] as String?,
      bn: j['bn'] as String?,
      ef: j['ef'] as String?,
      wp: j['wp'] as String?,
      dc: j['dc'] as String?,
      deco: (j['deco'] as num?)?.toInt() ?? 0,
      c2: (j['c2'] as num?)?.toInt() ?? 0,
      ptheme: (j['ptheme'] as num?)?.toInt() ?? 0,
      card: (j['card'] as num?)?.toInt() ?? 0,
    );
  }
}

class Chat {
  Chat(this.i, this.title, this.kind, this.unread, this.online, this.last, this.pk, this.ttl);
  final int i;
  final String title, kind, last, pk;
  final int unread, ttl;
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
  Contact(this.name, this.fp, this.pk, this.prof, [this.state = 0]);
  final String name, fp, pk;
  final Prof prof;

  /// 0 friend, 1 saved (previewing), 2 friend request sent.
  final int state;
  bool get friend => state == 0;
}

/// A friend request somebody sent us.
class Req {
  Req(this.n, this.pk, this.fp, this.prof);
  final int n;
  final String pk, fp;
  final Prof prof;
}

/// Cleans up whatever a person pastes as an invite. Returns `id` or `id@host:port`, or null.
String? parseInvite(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'\s+'), '');
  s = s.replaceFirst(RegExp(r'^(hush:(//)?)', caseSensitive: false), '');
  if (s.endsWith('@')) s = s.substring(0, s.length - 1);
  if (!RegExp(r'^[0-9a-fA-F]{64}(@[^@\s]+:\d{1,5})?$').hasMatch(s)) return null;
  final at = s.indexOf('@');
  return at < 0 ? s.toLowerCase() : s.substring(0, 64).toLowerCase() + s.substring(at);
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

  /// Port of the built-in Tor, 0 until it is running.
  int socks = 0;
  bool tor = false;

  /// off | starting | ready | failed: <why>
  String torState = 'off';
  /// Why the last picture/video upload was refused ('' = fine).
  String mediaErr = '';
  bool get torFailed => torState.startsWith('failed');
  String get torWhy => torFailed ? torState.substring(6).trim() : '';

  /// Try the built-in Tor again after it failed to start.
  void retryTor() => submit('/torretry');
  int tz = 0;
  List<Chat> chats = [];
  List<Line> lines = [];
  List<Contact> contacts = [];
  List<Req> requests = [];

  /// My own public key (the part of the invite before the @).
  String get myId => invite.length >= 64 ? invite.substring(0, 64) : '';
  Prof me = const Prof();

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
    socks = (m['socks'] as num?)?.toInt() ?? 0;
    tor = m['tor'] as bool;
    torState = (m['torState'] as String?) ?? 'off';
    mediaErr = (m['merr'] as String?) ?? '';
    tz = m['tz'] as int;
    chats = [
      for (final c in m['convos'] as List)
        Chat(c['i'], c['title'], c['kind'], c['unread'], c['online'], c['last'], c['pk'] ?? '', c['ttl'] ?? 0)
    ];
    lines = [
      for (final l in m['lines'] as List) Line(l['ts'], l['who'], l['col'], l['text'], l['sys'])
    ];
    contacts = [for (final c in m['contacts'] as List) Contact(c['name'], c['fp'], c['pk'] ?? '', Prof.fromJson(c['profile']), c['state'] ?? 0)];
    requests = [for (final r in (m['requests'] as List? ?? [])) Req(r['n'], r['pk'], r['fp'], Prof.fromJson(r['profile']))];
    me = Prof.fromJson(m['me']);
    notifyListeners();
  }

  void submit(String line) {
    final p = line.toNativeUtf8();
    _N.submit(p);
    malloc.free(p);
    _tick();
  }

  Contact? contactByName(String n) {
    for (final c in contacts) {
      if (c.name == n) return c;
    }
    return null;
  }

  Contact? contactByPk(String pk) {
    for (final c in contacts) {
      if (c.pk == pk) return c;
    }
    return null;
  }

  /// Profile text. Pass only what changed.
  void saveProfile({String? name, String? bio, int? color, int? font, int? fx, int? deco, int? c2, int? ptheme, int? card}) {
    final m = <String, Object>{
      if (name != null) 'name': name,
      if (bio != null) 'bio': bio,
      if (color != null) 'color': color,
      if (font != null) 'font': font,
      if (fx != null) 'fx': fx,
      if (deco != null) 'deco': deco,
      if (c2 != null) 'c2': c2,
      if (ptheme != null) 'ptheme': ptheme,
      if (card != null) 'card': card,
    };
    submit('/pset ${jsonEncode(m)}');
  }

  /// slot: av (picture), bn (banner), ef (video effect), wp (wallpaper), dc (custom decoration). null path clears it.
  void setMedia(String slot, String? path) => submit('/pmedia $slot ${path ?? '-'}');

  /// Auto-delete timer for a chat (0 = keep forever).
  void setTtl(int chatIndex, int secs) {
    select(chatIndex);
    submit('/ttl $secs');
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
