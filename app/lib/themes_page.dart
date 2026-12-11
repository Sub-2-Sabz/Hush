import 'package:flutter/material.dart';

import 'account.dart';
import 'theme.dart';
import 'widgets.dart';

/// All app themes in one place, grouped, with a live miniature of each.
class ThemesPage extends StatefulWidget {
  const ThemesPage({super.key});
  @override
  State<ThemesPage> createState() => _ThemesPageState();
}

class _ThemesPageState extends State<ThemesPage> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final cur = Account.theme.value;
    return Scaffold(
      appBar: AppBar(title: const Text('Themes')),
      body: LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 1000 ? 5 : (c.maxWidth >= 720 ? 4 : (c.maxWidth >= 480 ? 3 : 2));
        const gap = 12.0, pad = 16.0;
        final w = (c.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
        return ListView(padding: const EdgeInsets.fromLTRB(pad, 4, pad, 32), children: [
          Reveal(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text('Pick a look. It changes instantly and is remembered on this device.', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            ),
          ),
          for (final g in themeGroups) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
              child: Row(children: [
                Text(g.toUpperCase(), style: tt.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700, letterSpacing: 1.3)),
                if (g != 'Classic') ...[
                  const SizedBox(width: 10),
                  Text(g == 'Liquid glass' ? 'clear, glossy, moving light' : 'soft and matte', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                ],
              ]),
            ),
            Wrap(spacing: gap, runSpacing: gap, children: [
              for (var i = 0; i < themes.where((t) => t.group == g).length; i++)
                Reveal(
                  delay: i * 50,
                  child: _ThemeCard(
                    theme: themes.where((t) => t.group == g).toList()[i],
                    width: w,
                    selected: themes.where((t) => t.group == g).toList()[i].id == cur.id,
                    onTap: () async {
                      await Account.setTheme(themes.where((t) => t.group == g).toList()[i]);
                      if (mounted) setState(() {});
                    },
                  ),
                ),
            ]),
          ],
        ]);
      }),
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({required this.theme, required this.width, required this.selected, required this.onTap});
  final HushTheme theme;
  final double width;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = Theme.of(context).colorScheme;
    final t = theme;
    final cs = ColorScheme.fromSeed(seedColor: t.seed, brightness: t.brightness);
    final glass = t.glass != GlassKind.none;
    final (base, blobs) = glass ? glassPalette(t) : (<Color>[], <Color>[]);
    final bg = glass ? base.first : (t.amoled ? Colors.black : cs.surface);
    final panel = glass ? t.tint.withOpacity(t.glass == GlassKind.liquid ? .30 : .42) : (t.amoled ? const Color(0xFF151515) : cs.surfaceContainerHigh);
    final line = glass ? Colors.white.withOpacity(t.dark ? .18 : .7) : Colors.transparent;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        width: width,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: selected ? app.primary : app.outlineVariant.withOpacity(.4), width: selected ? 2 : 1),
          boxShadow: selected ? glow(app.primary, blur: 22, a: .35) : null,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(
              aspectRatio: .86,
              child: Stack(fit: StackFit.expand, children: [
                DecoratedBox(decoration: BoxDecoration(color: bg, gradient: glass ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: base) : null)),
                if (glass) ...[
                  Align(alignment: const Alignment(-.9, -.8), child: _blob(blobs[0], 110)),
                  Align(alignment: const Alignment(.95, .1), child: _blob(blobs[1], 100)),
                  Align(alignment: const Alignment(-.1, 1), child: _blob(blobs[2], 90)),
                ],
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    // mini header
                    Container(height: 22, decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(8), border: Border.all(color: line)), child: Row(children: [
                      const SizedBox(width: 6),
                      Container(width: 10, height: 10, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle, boxShadow: glow(cs.primary, blur: 6, a: .6))),
                      const SizedBox(width: 6),
                      Container(width: 28, height: 5, decoration: BoxDecoration(color: cs.onSurface.withOpacity(.5), borderRadius: BorderRadius.circular(3))),
                    ])),
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerLeft, child: _bubble(panel, line, 56, cs.onSurface)),
                    const SizedBox(height: 5),
                    Align(alignment: Alignment.centerRight, child: _bubble(cs.primaryContainer, Colors.transparent, 46, cs.onPrimaryContainer)),
                    const SizedBox(height: 5),
                    Align(alignment: Alignment.centerLeft, child: _bubble(panel, line, 38, cs.onSurface)),
                    const Spacer(),
                    Container(height: 24, decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(12), border: Border.all(color: line)), child: Align(alignment: Alignment.centerRight, child: Container(margin: const EdgeInsets.all(3), width: 18, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle, boxShadow: glow(cs.primary, blur: 8, a: .5))))),
                  ]),
                ),
                if (selected) Positioned(top: 8, right: 8, child: CircleAvatar(radius: 11, backgroundColor: app.primary, child: Icon(Icons.check, size: 15, color: app.onPrimary))),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Row(children: [
              Expanded(child: Text(t.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700))),
              Icon(t.dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined, size: 15, color: app.onSurfaceVariant),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _blob(Color c, double s) => Container(width: s, height: s, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c.withOpacity(.6), c.withOpacity(0)])));

  Widget _bubble(Color fill, Color line, double w, Color ink) => Container(
        width: w,
        height: 16,
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(8), border: Border.all(color: line)),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Container(height: 4, width: w - 18, decoration: BoxDecoration(color: ink.withOpacity(.45), borderRadius: BorderRadius.circular(2))),
      );
}
