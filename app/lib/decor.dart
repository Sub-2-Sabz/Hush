import 'dart:math';

import 'package:flutter/material.dart';

import 'core.dart';
import 'profile.dart';

// ------------------------------------------------------------------ profile themes

/// A ready-made pair of profile colours. Index = what is sent to friends. Never reorder, only append.
class PTheme {
  const PTheme(this.name, this.a, this.b);
  final String name;
  final int a, b;
}

const pThemes = <PTheme>[
  PTheme('Custom', 0, 0),
  PTheme('Sunrise', 0xFFFFB02E, 0xFFFF5E62),
  PTheme('Ocean', 0xFF0EA5C6, 0xFF3B5BDB),
  PTheme('Aurora', 0xFF3FA564, 0xFF4FC3F7),
  PTheme('Rose', 0xFFE5486E, 0xFFB388FF),
  PTheme('Violet night', 0xFF8B5CF6, 0xFF312E81),
  PTheme('Ember', 0xFFFF7A59, 0xFFB71C1C),
  PTheme('Mint', 0xFFA5D6A7, 0xFF0EA5C6),
  PTheme('Graphite', 0xFFF1F1F1, 0xFF6B7280),
  PTheme('Candy', 0xFFFF77C8, 0xFF77E4FF),
  PTheme('Gold', 0xFFFFD54F, 0xFF8D6E00),
];

/// Card styles: how a profile card is drawn.
const pCards = ['Solid', 'Glass', 'Outline'];

extension ProfStyle on Prof {
  /// Main colour of this profile: preset, custom, or the app's own.
  Color mainColor(ColorScheme cs) {
    if (ptheme > 0 && ptheme < pThemes.length) return Color(pThemes[ptheme].a);
    return color == 0 ? cs.primary : Color(color);
  }

  /// Second colour, used for gradients and glows.
  Color sideColor(ColorScheme cs) {
    if (ptheme > 0 && ptheme < pThemes.length) return Color(pThemes[ptheme].b);
    if (c2 != 0) return Color(c2);
    final h = HSLColor.fromColor(mainColor(cs));
    return h.withHue((h.hue + 42) % 360).toColor();
  }

  bool get themed => ptheme > 0 || color != 0 || c2 != 0;
}

// ------------------------------------------------------------------ avatar decorations

/// Names of the built-in decorations. Index = what is sent to friends. Never reorder, only append.
const pDecos = ['None', 'Gold ring', 'Neon pulse', 'Rainbow', 'Halo', 'Crown', 'Cat ears', 'Sparkles', 'Orbit', 'Aurora'];

class _DecoPainter extends CustomPainter {
  _DecoPainter(this.id, this.t, this.a, this.b);
  final int id;
  final double t;
  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 3; // the avatar fills the middle third
    final ring = Paint()..style = PaintingStyle.stroke;
    Shader sweep(List<Color> cols, double rot) => SweepGradient(colors: cols, transform: GradientRotation(rot)).createShader(Rect.fromCircle(center: c, radius: r * 1.1));
    switch (id) {
      case 1: // gold ring
        ring
          ..strokeWidth = r * .14
          ..shader = sweep([a, b, a], 0);
        canvas.drawCircle(c, r * 1.08, ring);
      case 2: // neon pulse
        final k = .5 + .5 * sin(2 * pi * t);
        _glowCircle(canvas, c, r * 1.1, r * .1, a, .55 + .45 * k, r * (.12 + .18 * k));
        ring
          ..strokeWidth = r * .06
          ..color = Color.lerp(a, Colors.white, .6)!;
        canvas.drawCircle(c, r * 1.1, ring);
      case 3: // rainbow
        ring
          ..strokeWidth = r * .14
          ..shader = sweep(const [Color(0xFFFF5252), Color(0xFFFFEB3B), Color(0xFF69F0AE), Color(0xFF40C4FF), Color(0xFFB388FF), Color(0xFFFF5252)], 2 * pi * t);
        canvas.drawCircle(c, r * 1.08, ring);
      case 4: // halo
        final bob = sin(2 * pi * t) * r * .05;
        final rect = Rect.fromCenter(center: c + Offset(0, -r * 1.22 + bob), width: r * 1.25, height: r * .36);
        for (var i = 3; i >= 1; i--) {
          canvas.drawOval(rect, Paint()..style = PaintingStyle.stroke..strokeWidth = r * (.08 + .06 * i)..color = const Color(0xFFFFE082).withOpacity(.16));
        }
        canvas.drawOval(rect, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .08..color = const Color(0xFFFFE082));
      case 5: // crown
        final y = c.dy - r * .95;
        final w = r * .9;
        final path = Path()
          ..moveTo(c.dx - w / 2, y)
          ..lineTo(c.dx - w / 2, y - r * .38)
          ..lineTo(c.dx - w / 4, y - r * .2)
          ..lineTo(c.dx, y - r * .46)
          ..lineTo(c.dx + w / 4, y - r * .2)
          ..lineTo(c.dx + w / 2, y - r * .38)
          ..lineTo(c.dx + w / 2, y)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFFFC107));
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .05..color = const Color(0xFFB8860B));
        canvas.drawCircle(Offset(c.dx, y - r * .12), r * .06, Paint()..color = const Color(0xFFE53935));
      case 6: // cat ears
        for (final s in [-1.0, 1.0]) {
          final base = c + Offset(s * r * .62, -r * .78);
          final ear = Path()
            ..moveTo(base.dx - s * r * .42, base.dy + r * .1)
            ..lineTo(base.dx + s * r * .02, base.dy - r * .55)
            ..lineTo(base.dx + s * r * .3, base.dy + r * .25)
            ..close();
          canvas.drawPath(ear, Paint()..color = a);
          canvas.drawPath(ear, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .05..color = b);
          final inner = Path()
            ..moveTo(base.dx - s * r * .2, base.dy + r * .12)
            ..lineTo(base.dx + s * r * .02, base.dy - r * .3)
            ..lineTo(base.dx + s * r * .18, base.dy + r * .2)
            ..close();
          canvas.drawPath(inner, Paint()..color = b.withOpacity(.7));
        }
      case 7: // sparkles
        for (var i = 0; i < 6; i++) {
          final ang = 2 * pi * i / 6 + .4;
          final k = .5 + .5 * sin(2 * pi * (t + i / 6));
          final p = c + Offset(cos(ang), sin(ang)) * r * 1.3;
          _star(canvas, p, r * (.08 + .16 * k), (i.isEven ? a : b).withOpacity(.4 + .6 * k));
        }
      case 8: // orbit
        ring
          ..strokeWidth = r * .03
          ..color = a.withOpacity(.35);
        canvas.drawCircle(c, r * 1.2, ring);
        for (var i = 0; i < 3; i++) {
          final ang = 2 * pi * (t + i / 3);
          final p = c + Offset(cos(ang), sin(ang)) * r * 1.2;
          canvas.drawCircle(p, r * .16, Paint()..color = (i == 0 ? b : a).withOpacity(.25));
          canvas.drawCircle(p, r * .11, Paint()..color = (i == 0 ? b : a));
          canvas.drawCircle(p, r * .07, Paint()..color = Colors.white);
        }
      case 9: // aurora
        final sh = sweep([a, b, a.withOpacity(.2), b, a], -2 * pi * t * .5);
        for (final w in [.3, .2, .1]) {
          ring
            ..strokeWidth = r * w
            ..shader = sh;
          canvas.saveLayer(Offset.zero & size, Paint()..color = Colors.white.withOpacity(w < .15 ? .9 : .35));
          canvas.drawCircle(c, r * 1.1, ring);
          canvas.restore();
        }
    }
  }

  /// A soft glow made of a few wider, fainter rings (no blur filter, so it draws the same everywhere).
  void _glowCircle(Canvas canvas, Offset c, double rad, double w, Color col, double op, double spread) {
    for (var i = 4; i >= 1; i--) {
      canvas.drawCircle(c, rad, Paint()..style = PaintingStyle.stroke..strokeWidth = w + spread * i / 2..color = col.withOpacity(op * .14));
    }
    canvas.drawCircle(c, rad, Paint()..style = PaintingStyle.stroke..strokeWidth = w..color = col.withOpacity(op));
  }

  void _star(Canvas canvas, Offset p, double s, Color col) {
    final path = Path()
      ..moveTo(p.dx, p.dy - s)
      ..quadraticBezierTo(p.dx, p.dy, p.dx + s, p.dy)
      ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy + s)
      ..quadraticBezierTo(p.dx, p.dy, p.dx - s, p.dy)
      ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy - s)
      ..close();
    canvas.drawPath(path, Paint()..color = col);
  }

  @override
  bool shouldRepaint(_DecoPainter old) => old.t != t || old.id != id || old.a != a || old.b != b;
}

/// Draws a decoration around [child] (an avatar of [size]): a built-in one, a custom image, or both.
class AvatarDeco extends StatefulWidget {
  const AvatarDeco({super.key, required this.size, required this.deco, required this.custom, required this.a, required this.b, required this.child});
  final double size;
  final int deco;
  final String? custom;
  final Color a, b;
  final Widget child;
  @override
  State<AvatarDeco> createState() => _AvatarDecoState();
}

class _AvatarDecoState extends State<AvatarDeco> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  @override
  void initState() {
    super.initState();
    if (widget.deco > 0) _c.repeat();
  }

  @override
  void didUpdateWidget(AvatarDeco old) {
    super.didUpdateWidget(old);
    if (widget.deco > 0 && !_c.isAnimating) _c.repeat();
    if (widget.deco == 0 && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.deco <= 0 && widget.custom == null) return widget.child;
    final s = widget.size, pad = s * .25, big = s * 1.5;
    return SizedBox.square(
      dimension: s,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: widget.child),
        if (widget.deco > 0)
          Positioned(
            left: -pad,
            top: -pad,
            width: big,
            height: big,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(animation: _c, builder: (_, __) => CustomPaint(painter: _DecoPainter(widget.deco, _c.value, widget.a, widget.b))),
              ),
            ),
          ),
        if (widget.custom != null) Positioned(left: -pad, top: -pad, width: big, height: big, child: IgnorePointer(child: MemImage(widget.custom!, fit: BoxFit.contain, cacheWidth: 400))),
      ]),
    );
  }
}
