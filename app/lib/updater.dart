import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:socks5_proxy/socks_client.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account.dart';
import 'core.dart';
import 'version.dart';
import 'widgets.dart';

/// A newer version found on the repository.
class UpdateInfo {
  const UpdateInfo(this.version, this.notes, this.page, this.download);
  final String version, notes, page;
  final String? download;
}

/// Looks at the GitHub repository each time the app opens and offers a newer version.
/// The request goes through Tor when Tor is on, so GitHub never learns your address.
class Updater {
  static bool _asked = false;

  static List<int> _parts(String v) {
    final core = v.replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
    return core.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  /// True when [a] is newer than [b].
  static bool newer(String a, String b) {
    final x = _parts(a), y = _parts(b);
    for (var i = 0; i < 3; i++) {
      final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
      if (p != q) return p > q;
    }
    return false;
  }

  static Future<String?> _get(Uri u, int? socks) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 45);
    if (socks != null) SocksTCPClient.assignToHttpClient(c, [ProxySettings(InternetAddress.loopbackIPv4, socks)]);
    try {
      final req = await c.getUrl(u);
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'Hush/$kVersion');
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final bytes = <int>[];
      await for (final chunk in res) {
        bytes.addAll(chunk);
        if (bytes.length > 512 * 1024) return null; // far bigger than any release note
      }
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static String _plain(String md) => md
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'^#+\s*', multiLine: true), '')
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .trim();

  /// The newest version, or null when you are up to date, offline, or Tor is not ready yet.
  /// [socks] is the Tor port, or null to go direct (only when you turned Tor off).
  static Future<UpdateInfo?> check(int? socks) async {
    final rel = await _get(Uri.parse('https://api.github.com/repos/$kRepo/releases/latest'), socks);
    if (rel != null) {
      try {
        final j = jsonDecode(rel) as Map<String, dynamic>;
        final tag = (j['tag_name'] as String?) ?? '';
        if (newer(tag, kVersion)) {
          final want = Platform.isAndroid ? 'android' : (Platform.isWindows ? 'windows' : 'linux');
          String? dl;
          for (final a in (j['assets'] as List? ?? [])) {
            final name = ((a as Map)['name'] as String? ?? '').toLowerCase();
            if (name.contains(want)) dl = a['browser_download_url'] as String?;
          }
          return UpdateInfo(tag.replaceFirst(RegExp(r'^[vV]'), ''), _plain((j['body'] as String?) ?? ''), (j['html_url'] as String?) ?? 'https://github.com/$kRepo/releases', dl);
        }
        return null;
      } catch (_) {}
    }
    // No tagged release yet: compare with the version on the main branch.
    final raw = await _get(Uri.parse('https://raw.githubusercontent.com/$kRepo/main/app/pubspec.yaml'), socks);
    final v = raw == null ? null : RegExp(r'^version:\s*([0-9][0-9.]*)', multiLine: true).firstMatch(raw)?.group(1);
    if (v != null && newer(v, kVersion)) return UpdateInfo(v, 'A newer build is on the repository. Open the repository to download it.', 'https://github.com/$kRepo', null);
    return null;
  }

  /// Run once per app start from the home screen. Waits for Tor, then shows the pop-up if there is news.
  static Future<void> checkAndPrompt(BuildContext context, Hush h, {bool manual = false}) async {
    if (!manual && (_asked || !Account.updateCheck)) return;
    _asked = true;
    int? socks;
    for (var i = 0; i < 40; i++) {
      if (Account.torMode == 0) {
        socks = null;
        break;
      }
      final s = Account.torMode == 2 ? Account.socks : h.socks;
      if (s > 0) {
        socks = s;
        break;
      }
      await Future<void>.delayed(const Duration(seconds: 8)); // Tor is still starting
      if (!context.mounted) return;
    }
    if (socks == null && Account.torMode != 0) {
      if (manual && context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tor is not ready yet. Try again in a minute.')));
      return;
    }
    final info = await check(socks);
    if (!context.mounted) return;
    if (info == null) {
      if (manual) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You have the latest version.')));
      return;
    }
    if (!manual && Account.prefs.getString('skipUpdate') == info.version) return;
    await showUpdate(context, info);
  }

  static Future<void> showUpdate(BuildContext context, UpdateInfo u) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Update',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 420),
      transitionBuilder: (_, a, __, child) {
        final v = Curves.easeOutBack.transform(a.value);
        return Opacity(opacity: a.value.clamp(0.0, 1.0), child: Transform.scale(scale: .9 + .1 * v, child: child));
      },
      pageBuilder: (ctx, _, __) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Material(
              color: Colors.transparent,
              child: DecoratedBox(
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(28), boxShadow: glow(cs.primary, blur: 40, a: .22)),
                child: GlassBox(
                  radius: 28,
                  child: Container(
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(28), border: Border.all(color: cs.primary.withOpacity(.3))),
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        const GlowLogo(size: 52),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Update available', style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                            Text('Hush ${u.version}  ·  you have $kVersion', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                          ]),
                        ),
                      ]),
                      const SizedBox(height: 16),
                      Text('WHAT\'S NEW', style: tt.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 220),
                          child: SingleChildScrollView(child: Text(u.notes.isEmpty ? 'No release notes were published.' : u.notes, style: tt.bodyMedium)),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(children: [
                        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Later')),
                        TextButton(
                          onPressed: () async {
                            await Account.prefs.setString('skipUpdate', u.version);
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          child: const Text('Skip this version'),
                        ),
                        const Spacer(),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
                          onPressed: () async {
                            await Account.away(() => launchUrl(Uri.parse(u.download ?? u.page), mode: LaunchMode.externalApplication));
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          icon: const Icon(Icons.system_update_alt),
                          label: const Text('Update'),
                        ),
                      ]),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
