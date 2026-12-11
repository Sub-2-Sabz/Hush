import 'package:flutter/material.dart';

import 'account.dart';
import 'auth.dart';
import 'core.dart';
import 'widgets.dart';

/// Wraps the whole app: hides the screen in the app switcher and shows the lock screen
/// when you come back after the chosen time. Connections keep running while locked.
class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.navKey, required this.child});
  final GlobalKey<NavigatorState> navKey;
  final Widget child;
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  DateTime? _left;
  bool _cover = false;
  Route<void>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Account.locked.addListener(_sync);
  }

  @override
  void dispose() {
    Account.locked.removeListener(_sync);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    final cover = s != AppLifecycleState.resumed && Account.session != null && Account.lockEnabled;
    if (cover != _cover) setState(() => _cover = cover);
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) {
      if (!Account.isAway) {
        _left ??= DateTime.now();
        // lock the moment you leave, so nothing is visible when you come back
        if (Account.lockAfter == 0) Account.lockNow();
      }
    }
    if (s == AppLifecycleState.resumed) {
      final l = _left;
      _left = null;
      if (l != null && !Account.isAway) Account.maybeLock(DateTime.now().difference(l));
    }
  }

  void _sync() {
    final nav = widget.navKey.currentState;
    if (nav == null) return;
    if (Account.locked.value && _route == null) {
      FocusManager.instance.primaryFocus?.unfocus();
      final r = PageRouteBuilder<void>(
        opaque: true,
        // when you come back to the app it is already locked: no fade, nothing shows through
        transitionDuration: WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ? const Duration(milliseconds: 220) : Duration.zero,
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => const PopScope(canPop: false, child: LockScreen()),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      );
      _route = r;
      nav.push(r);
    } else if (!Account.locked.value && _route != null) {
      final r = _route!;
      _route = null;
      if (r.isActive) nav.removeRoute(r);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        widget.child,
        if (_cover)
          Positioned.fill(
            child: ColoredBox(color: Theme.of(context).colorScheme.surface, child: const Center(child: GlowLogo(size: 88))),
          ),
      ]);
}

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pw = TextEditingController();
  bool _busy = false;
  String? _err;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_pw.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _err = null;
    });
    final r = await Native.lockCheck(Account.home, _pw.text);
    if (!mounted) return;
    if (r['ok'] == true) {
      Account.locked.value = false;
    } else if (r['wipe'] == true) {
      Account.signOut();
      navKey.currentState?.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
    } else {
      setState(() {
        _busy = false;
        _err = r['error']?.toString() ?? 'Wrong password';
        _pw.clear();
      });
    }
  }

  Future<void> _bio() async {
    if (await Account.bioAuth()) Account.locked.value = false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: Stack(children: [
        const HushBackdrop(),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Center(child: GlowLogo(size: 92)),
                  const SizedBox(height: 22),
                  Reveal(child: Text('Hush is locked', textAlign: TextAlign.center, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
                  const SizedBox(height: 6),
                  Reveal(delay: 80, child: Text('Still connected in the background.', textAlign: TextAlign.center, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
                  const SizedBox(height: 26),
                  Reveal(
                    delay: 160,
                    child: TextField(
                      controller: _pw,
                      obscureText: true,
                      autofocus: true,
                      textAlign: TextAlign.center,
                      decoration: const InputDecoration(hintText: 'Lock password', prefixIcon: Icon(Icons.lock_outline)),
                      onSubmitted: (_) => _go(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Reveal(delay: 220, child: FilledButton(onPressed: _busy ? null : _go, child: Text(_busy ? 'Checking…' : 'Unlock'))),
                  if (Account.hasBio && !Account.isDecoy) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(onPressed: _busy ? null : _bio, icon: const Icon(Icons.fingerprint), label: const Text('Use biometrics'), style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52))),
                  ],
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    child: _err == null ? const SizedBox(width: double.infinity) : Padding(padding: const EdgeInsets.only(top: 16), child: Text(_err!, textAlign: TextAlign.center, style: TextStyle(color: cs.error))),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
