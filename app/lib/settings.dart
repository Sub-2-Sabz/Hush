import 'dart:io';

import 'package:flutter/material.dart';

import 'account.dart';
import 'core.dart';
import 'home.dart';
import 'profile.dart';
import 'theme.dart';
import 'changelog.dart';
import 'themes_page.dart';
import 'updater.dart';
import 'version.dart';
import 'widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.welcome = false});
  final bool welcome;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _port = TextEditingController(text: '${Account.port}');
  final _socks = TextEditingController(text: '${Account.socks}');
  final _addr = TextEditingController(text: Account.addr);
  String? _note;

  @override
  void dispose() {
    _port.dispose();
    _socks.dispose();
    _addr.dispose();
    super.dispose();
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _setPin() async {
    final r = await askFields(context, 'Set PIN', ['PIN (min 6)'], ok: 'Save', obscure: true, note: 'The PIN unlocks the vault quickly. It is tied to this device. After 10 wrong tries it is erased and you must use your password.');
    if (r == null || r[0].isEmpty) return;
    final e = await Account.setPin(r[0]);
    if (!mounted) return;
    setState(() {});
    _snack(e ?? 'PIN set');
  }

  Future<void> _setDuress() async {
    final r = await askFields(context, 'Duress code', ['Code (min 6, different from PIN)'], ok: 'Save', obscure: true, note: 'Entering this code at the PIN screen opens an empty decoy vault instead of your real one.');
    if (r == null || r[0].isEmpty) return;
    final e = await Account.setDuress(r[0]);
    if (!mounted) return;
    _snack(e ?? 'Duress code set');
  }

  Future<void> _bio(bool on) async {
    if (on) {
      final ok = await Account.enableBio();
      _snack(ok ? 'Biometric unlock on' : 'Biometrics unavailable or cancelled');
    } else {
      await Account.disableBio();
    }
    if (mounted) setState(() {});
  }

  /// Ask for the current lock password (true = verified or none is set).
  Future<bool> _verifyLock() async {
    if (!Account.lockEnabled) return true;
    final r = await askFields(context, 'Current lock password', ['Lock password'], ok: 'Continue', obscure: true);
    if (r == null || r[0].isEmpty) return false;
    final res = await Native.lockCheck(Account.home, r[0]);
    if (res['ok'] == true) return true;
    if (mounted) _snack(res['error']?.toString() ?? 'Wrong password');
    return false;
  }

  Future<void> _setLock() async {
    if (!await _verifyLock() || !mounted) return;
    final r = await askFields(context, Account.lockEnabled ? 'New lock password' : 'App lock password', ['Password (min 6)', 'Repeat password'], ok: 'Save', obscure: true, note: 'Locks the app when you leave it. Hush stays connected in the background. This is separate from your sign-in password, so pick one you can type quickly.');
    if (r == null || r[0].isEmpty) return;
    if (r[0] != r[1]) return _snack('Passwords do not match');
    final e = await Account.setLock(r[0]);
    if (!mounted) return;
    setState(() {});
    _snack(e ?? 'App lock is on');
  }

  Future<void> _lockOff() async {
    if (!await _verifyLock()) return;
    await Account.clearLock();
    if (mounted) setState(() {});
  }

  Future<void> _saveNet() async {
    final p = Account.prefs;
    await p.setInt('port', int.tryParse(_port.text) ?? 7440);
    await p.setInt('socks', int.tryParse(_socks.text) ?? 9050);
    await p.setString('addr', _addr.text.trim());
    setState(() => _note = 'Saved. Network changes apply the next time you sign in.');
  }

  static const _afters = [(0, 'Immediately'), (30, '30 seconds'), (60, '1 minute'), (300, '5 minutes'), (900, '15 minutes')];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 24, 4, 10), child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)));
    final cur = Account.theme.value;
    final tor = Account.torMode;
    final decoy = Account.isDecoy;
    final h = Account.session;
    return Scaffold(
      appBar: AppBar(title: Text(widget.welcome ? 'Secure your vault' : 'Settings')),
      body: Stack(children: [
        const HushBackdrop(),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
              if (widget.welcome)
                Reveal(child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Text('Your account is ready. Add quick unlock below, or skip. You can change this anytime in Settings.', style: tt.bodyMedium)))),
              if (!widget.welcome && h != null) ...[
                head('Profile'),
                Reveal(
                  child: Card(
                    child: ListTile(
                      leading: ProfAvatar(name: h.me.name.isEmpty ? 'Me' : h.me.name, prof: h.me, size: 46),
                      title: FxText(h.me.name.isEmpty ? 'Set up your profile' : h.me.name, prof: h.me, fallbackColor: cs.onSurface, style: tt.titleMedium),
                      subtitle: const Text('Picture, banner, video effect, colour, font'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h))),
                    ),
                  ),
                ),
              ],
              if (!decoy) ...[
                head('Security'),
                Reveal(
                  delay: 60,
                  child: Card(
                    child: Column(children: [
                      ListTile(
                        leading: const Icon(Icons.lock_outline),
                        title: const Text('App lock'),
                        subtitle: Text(Account.lockEnabled ? 'On. Tap to change the password' : 'Off. Lock Hush with a password when you leave it'),
                        onTap: _setLock,
                        trailing: Switch(value: Account.lockEnabled, onChanged: (v) => v ? _setLock() : _lockOff()),
                      ),
                      if (Account.lockEnabled)
                        ListTile(
                          leading: const Icon(Icons.timer_outlined),
                          title: const Text('Lock after leaving'),
                          trailing: DropdownButton<int>(
                            value: _afters.any((a) => a.$1 == Account.lockAfter) ? Account.lockAfter : 60,
                            underline: const SizedBox.shrink(),
                            items: [for (final a in _afters) DropdownMenuItem(value: a.$1, child: Text(a.$2))],
                            onChanged: (v) async {
                              await Account.prefs.setInt('lockAfter', v ?? 60);
                              setState(() {});
                            },
                          ),
                        ),
                      SwitchListTile(
                        secondary: const Icon(Icons.fingerprint),
                        title: const Text('Biometric / device unlock'),
                        subtitle: const Text('Fingerprint, Face ID or Windows Hello'),
                        value: Account.hasBio,
                        onChanged: _bio,
                      ),
                      ListTile(leading: const Icon(Icons.pin_outlined), title: const Text('PIN'), subtitle: Text(Account.hasPin ? 'On. Tap to change' : 'Off'), onTap: _setPin),
                      ListTile(leading: const Icon(Icons.shield_moon_outlined), title: const Text('Duress code'), subtitle: const Text('Opens an empty decoy vault'), onTap: _setDuress),
                      ListTile(leading: const Icon(Icons.key), title: const Text('Key file'), subtitle: Text(Account.needsKeyfile ? 'Required at sign-in' : 'Not used')),
                    ]),
                  ),
                ),
              ],
              if (!widget.welcome) ...[
                head('Appearance'),
                Card(
                  child: ListTile(
                    leading: CircleAvatar(backgroundColor: cur.seed, radius: 14),
                    title: const Text('Themes'),
                    subtitle: Text('${cur.name}. Classic, frosted glass and liquid glass'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThemesPage()));
                      if (mounted) setState(() {});
                    },
                  ),
                ),
                head('Convenience'),
                Card(
                  child: Column(children: [
                    if (Platform.isAndroid) ...[
                      SwitchListTile(
                        secondary: const Icon(Icons.cell_tower),
                        title: const Text('Stay connected in the background'),
                        subtitle: const Text('Shows a small notification so Android does not close Hush'),
                        value: Account.bg,
                        onChanged: (v) async {
                          await Account.prefs.setBool('bg', v);
                          Account.keepAlive(v);
                          setState(() {});
                        },
                      ),
                      ListTile(leading: const Icon(Icons.battery_saver_outlined), title: const Text('Allow unrestricted battery use'), subtitle: const Text('Helps Tor stay connected on some phones'), onTap: Account.batteryExemption),
                    ],
                    SwitchListTile(
                      secondary: const Icon(Icons.movie_filter_outlined),
                      title: const Text('Play video effects'),
                      subtitle: const Text('Profile effects from your contacts. Turn off to save battery'),
                      value: Account.fxOn,
                      onChanged: (v) async {
                        await Account.prefs.setBool('fx', v);
                        setState(() {});
                      },
                    ),
                  ]),
                ),
                head('Network'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Tor', style: tt.titleSmall),
                      const SizedBox(height: 8),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 0, label: Text('Off')),
                          ButtonSegment(value: 1, label: Text('Built-in')),
                          ButtonSegment(value: 2, label: Text('External')),
                        ],
                        selected: {tor},
                        onSelectionChanged: (s) async {
                          await Account.prefs.setInt('tor', s.first);
                          setState(() => _note = 'Saved. Applies next sign-in.');
                        },
                      ),
                      const SizedBox(height: 6),
                      Text(
                        Platform.isIOS ? 'Built-in Tor is not available on iOS. Use External (SOCKS proxy) or Off.' : 'Built-in is Tor (Arti) bundled inside Hush: nothing to install. External uses a SOCKS proxy you run yourself.',
                        style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Receive connections via my onion address'),
                        subtitle: const Text('Experimental in Arti: no DoS protection or guard hardening yet. Off = outbound only.'),
                        value: Account.host,
                        onChanged: tor == 1
                            ? (v) async {
                                await Account.prefs.setBool('host', v);
                                setState(() => _note = 'Saved. Applies next sign-in.');
                              }
                            : null,
                      ),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(child: TextField(controller: _port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Listen port'))),
                        const SizedBox(width: 12),
                        Expanded(child: TextField(controller: _socks, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Tor SOCKS port'))),
                      ]),
                      const SizedBox(height: 12),
                      TextField(controller: _addr, decoration: const InputDecoration(labelText: 'Public address (host:port), optional', helperText: 'Shown in your invite when not using a built-in onion address')),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Find contacts on my Wi-Fi'),
                        subtitle: const Text('Broadcasts an anonymous tag only your contacts recognise'),
                        value: Account.lan,
                        onChanged: (v) async {
                          await Account.prefs.setBool('lan', v);
                          setState(() => _note = 'Saved. Applies next sign-in.');
                        },
                      ),
                      Align(alignment: Alignment.centerRight, child: FilledButton.tonal(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: _saveNet, child: const Text('Save'))),
                      if (_note != null) Text(_note!, style: tt.bodySmall?.copyWith(color: cs.primary)),
                    ]),
                  ),
                ),
                head('Account'),
                Card(
                  child: Column(children: [
                    if (Account.lockEnabled) ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock now'), onTap: () {
                      Navigator.of(context).pop();
                      Account.lockNow();
                    }),
                    ListTile(
                      leading: const Icon(Icons.cloud_download_outlined),
                      title: const Text('Back up my data'),
                      subtitle: Text(Account.desktop ? 'Also saved automatically to Documents/Hush. Restore it from the sign-in screen' : 'Save a file somewhere safe. After a reinstall use "Restore from a backup" on the sign-in screen'),
                      onTap: () async {
                        final e = await Account.saveBackup();
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e ?? 'Backup saved. Your vault password is still needed to open it.')));
                      },
                    ),
                    ListTile(leading: const Icon(Icons.logout), title: const Text('Sign out'), subtitle: const Text('Disconnects. You will need your password again'), onTap: () => signOut(context)),
                    SwitchListTile(
                      secondary: const Icon(Icons.system_update_alt),
                      title: const Text('Check for updates when Hush opens'),
                      subtitle: const Text('Asks GitHub for the newest version, through Tor'),
                      value: Account.updateCheck,
                      onChanged: (v) async {
                        await Account.prefs.setBool('updateCheck', v);
                        setState(() {});
                      },
                    ),
                    if (Account.session != null) ListTile(leading: const Icon(Icons.refresh), title: const Text('Check for updates now'), onTap: () => Updater.checkAndPrompt(context, Account.session!, manual: true)),
                    ListTile(leading: const Icon(Icons.history), title: const Text('Changelog'), subtitle: const Text('What changed in each version'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ChangelogPage()))),
                    const ListTile(leading: Icon(Icons.info_outline), title: Text('Hush Beta $kVersion'), subtitle: Text('Serverless, private, over Tor')),
                  ]),
                ),
              ],
              if (widget.welcome) Padding(padding: const EdgeInsets.only(top: 24), child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Continue'))),
            ]),
          ),
        ),
      ]),
    );
  }
}
