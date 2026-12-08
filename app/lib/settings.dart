import 'dart:io';

import 'package:flutter/material.dart';

import 'account.dart';
import 'core.dart';
import 'home.dart';
import 'theme.dart';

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
    final r = await askFields(context, 'Set PIN', ['PIN (min 4)'], ok: 'Save', note: 'The PIN unlocks the vault quickly. After 10 wrong tries it is erased and you must use your password.');
    if (r == null || r[0].isEmpty || Account.master == null) return;
    final res = await Native.pinSet(Account.activeHome ?? Account.home, r[0], Account.master!);
    if (res['ok'] == true) {
      Account.meta['pin'] = true;
      await Account.saveMeta();
      setState(() {});
      _snack('PIN set');
    } else {
      _snack(res['error'].toString());
    }
  }

  Future<void> _setDuress() async {
    final r = await askFields(context, 'Duress code', ['Code (min 4, different from PIN)'], ok: 'Save', note: 'Entering this code at the PIN screen opens an empty decoy vault instead of your real one.');
    if (r == null || r[0].isEmpty) return;
    final res = await Native.duressSet(Account.activeHome ?? Account.home, r[0]);
    _snack(res['ok'] == true ? 'Duress code set' : res['error'].toString());
  }

  Future<void> _bio(bool on) async {
    if (on) {
      final ok = await Account.enableBio();
      _snack(ok ? 'Biometric unlock on' : 'Biometrics unavailable or cancelled');
    } else {
      await Account.disableBio();
    }
    setState(() {});
  }

  Future<void> _saveNet() async {
    final p = Account.prefs;
    await p.setInt('port', int.tryParse(_port.text) ?? 7440);
    await p.setInt('socks', int.tryParse(_socks.text) ?? 9050);
    await p.setString('addr', _addr.text.trim());
    setState(() => _note = 'Saved. Network changes apply the next time you sign in.');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 24, 4, 10), child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)));
    final cur = Account.theme.value;
    final tor = Account.torMode;
    return Scaffold(
      appBar: AppBar(title: Text(widget.welcome ? 'Secure your vault' : 'Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
            if (widget.welcome)
              Card(child: Padding(padding: const EdgeInsets.all(16), child: Text('Your account is ready. Add quick unlock below, or skip — you can change this anytime in Settings.', style: tt.bodyMedium))),
            head('Security'),
            Card(
              child: Column(children: [
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint),
                  title: const Text('Biometric / device unlock'),
                  subtitle: const Text('Fingerprint, Face ID or Windows Hello'),
                  value: Account.hasBio,
                  onChanged: _bio,
                ),
                ListTile(leading: const Icon(Icons.pin_outlined), title: const Text('PIN'), subtitle: Text(Account.hasPin ? 'On — tap to change' : 'Off'), onTap: _setPin),
                ListTile(leading: const Icon(Icons.shield_moon_outlined), title: const Text('Duress code'), subtitle: const Text('Opens an empty decoy vault'), onTap: _setDuress),
                ListTile(leading: const Icon(Icons.key), title: const Text('Key file'), subtitle: Text(Account.needsKeyfile ? 'Required at sign-in' : 'Not used')),
              ]),
            ),
            if (!widget.welcome) ...[
              head('Appearance'),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final t in themes)
                  ChoiceChip(
                    selected: t.id == cur.id,
                    onSelected: (_) async {
                      await Account.setTheme(t);
                      setState(() {});
                    },
                    avatar: CircleAvatar(backgroundColor: t.seed, radius: 8),
                    label: Text(t.name),
                  ),
              ]),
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
                      Platform.isIOS
                          ? 'Built-in Tor is not available on iOS. Use External (SOCKS proxy) or Off.'
                          : 'Built-in is Tor (Arti) bundled inside Hush — nothing to install. External uses a SOCKS proxy you run yourself.',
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
                    TextField(controller: _addr, decoration: const InputDecoration(labelText: 'Public address (host:port) — optional', helperText: 'Shown in your invite when not using a built-in onion address')),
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
                  ListTile(leading: const Icon(Icons.lock_outline), title: const Text('Lock now'), onTap: () => signOut(context)),
                  const ListTile(leading: Icon(Icons.info_outline), title: Text('Hush 0.2 — Stage 1'), subtitle: Text('Profiles, banners, effects and fonts arrive in Stage 2')),
                ]),
              ),
            ],
            if (widget.welcome) Padding(padding: const EdgeInsets.only(top: 24), child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Continue'))),
          ]),
        ),
      ),
    );
  }
}
