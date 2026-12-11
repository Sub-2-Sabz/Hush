import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'account.dart';
import 'auth.dart';
import 'home.dart';
import 'lock.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Account.init();
  runApp(const HushApp());
}

class HushApp extends StatelessWidget {
  const HushApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<HushTheme>(
      valueListenable: Account.theme,
      builder: (_, t, __) => MaterialApp(
        title: 'Hush',
        debugShowCheckedModeBanner: false,
        navigatorKey: navKey,
        theme: t.build(),
        builder: (_, child) {
          final shell = AppShell(navKey: navKey, child: child ?? const SizedBox());
          if (t.glass == GlassKind.none) return shell;
          return GlassScope(kind: t.glass, child: Stack(children: [Positioned.fill(child: GlassBackground(theme: t)), shell]));
        },
        home: const Splash(),
      ),
    );
  }
}

class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..forward();

  @override
  void initState() {
    super.initState();
    Timer(const Duration(milliseconds: 1100), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 350),
        pageBuilder: (_, __, ___) => Account.session != null ? const HomePage() : const AuthPage(),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ));
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Stack(children: [
        const HushBackdrop(),
        Center(
          child: FadeTransition(
            opacity: CurvedAnimation(parent: _c, curve: Curves.easeOut),
            child: ScaleTransition(
              scale: Tween(begin: 0.85, end: 1.0).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutBack)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const GlowLogo(size: 112),
                const SizedBox(height: 22),
                Text('Hush', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, color: cs.primary, letterSpacing: 3)),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
