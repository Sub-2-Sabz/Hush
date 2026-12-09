import 'package:flutter/material.dart';

/// Soft coloured halo. Use as `boxShadow`.
List<BoxShadow> glow(Color c, {double blur = 28, double spread = 0, double a = .35}) =>
    [BoxShadow(color: c.withOpacity(a), blurRadius: blur, spreadRadius: spread)];

/// Fade + slide in once, optionally after a delay (ms). Stagger a column of these for a calm entrance.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.delay = 0, this.dy = 14});
  final Widget child;
  final int delay;
  final double dy;
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final int _total = 420 + widget.delay;
  late final AnimationController _c = AnimationController(vsync: this, duration: Duration(milliseconds: _total))..forward();
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Interval(widget.delay / _total, 1, curve: Curves.easeOutCubic));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _a,
        child: AnimatedBuilder(
          animation: _a,
          builder: (_, ch) => Transform.translate(offset: Offset(0, (1 - _a.value) * widget.dy), child: ch),
          child: widget.child,
        ),
      );
}

/// Small dot that breathes. For "online".
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.size = 12, this.ring});
  final Color color;
  final double size;
  final Color? ring;
  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            border: Border.all(color: widget.ring ?? Theme.of(context).colorScheme.surface, width: 2),
            boxShadow: glow(widget.color, blur: 4 + 8 * _c.value, a: .25 + .45 * _c.value),
          ),
        ),
      );
}

/// The Hush logo with a slow breathing glow.
class GlowLogo extends StatefulWidget {
  const GlowLogo({super.key, this.size = 96});
  final double size;
  @override
  State<GlowLogo> createState() => _GlowLogoState();
}

class _GlowLogoState extends State<GlowLogo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = BorderRadius.circular(widget.size * .29);
    return AnimatedBuilder(
      animation: CurvedAnimation(parent: _c, curve: Curves.easeInOut),
      builder: (_, child) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: r, boxShadow: glow(cs.primary, blur: 22 + 26 * _c.value, spread: 1 + 3 * _c.value, a: .16 + .22 * _c.value)),
        child: child,
      ),
      child: ClipRRect(borderRadius: r, child: Image.asset('assets/logo.png', width: widget.size, height: widget.size)),
    );
  }
}

/// Faint gold light from the top of the screen. Put first in a Stack.
class HushBackdrop extends StatelessWidget {
  const HushBackdrop({super.key});
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(0, -1.15), radius: 1.0, colors: [c.withOpacity(.11), c.withOpacity(0)])),
        ),
      ),
    );
  }
}

/// One navigator for the whole app (the lock screen needs to reach it).
final navKey = GlobalKey<NavigatorState>();
