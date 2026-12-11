import 'dart:collection';
import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import 'account.dart';
import 'core.dart';
import 'decor.dart';
import 'theme.dart';
import 'widgets.dart';

// ------------------------------------------------------------------ choices

class PFont {
  const PFont(this.name, this.family);
  final String name;
  final String? family;
}

/// Index = what is sent to contacts. Never reorder, only append.
const pFonts = [
  PFont('Classic', null),
  PFont('Poppins', 'Poppins'),
  PFont('Lora', 'Lora'),
  PFont('Anton', 'Anton'),
  PFont('Mono', 'AnonymousPro'),
  PFont('Comic', 'ComicRelief'),
];
const pEffects = ['None', 'Glow', 'Shimmer', 'Gradient', 'Neon'];
const pColors = [0xFFFFB02E, 0xFFFF7A59, 0xFFE5486E, 0xFFB388FF, 0xFF8B5CF6, 0xFF4FC3F7, 0xFF0EA5C6, 0xFF3FA564, 0xFFA5D6A7, 0xFFF1F1F1];

String? fontFamily(int i) => (i >= 0 && i < pFonts.length) ? pFonts[i].family : null;

// ------------------------------------------------------------------ media

/// Decrypted profile media, kept in memory (small LRU).
class MediaCache {
  static final _m = LinkedHashMap<String, Future<Uint8List?>>();

  static Future<Uint8List?> get(String hash) {
    final hit = _m.remove(hash);
    final f = hit ?? Native.media(hash).then((v) {
      if (v == null) _m.remove(hash);
      return v;
    });
    _m[hash] = f;
    if (_m.length > 48) _m.remove(_m.keys.first);
    return f;
  }

  static void clear() => _m.clear();

  /// Video players need a real file. It is wiped when you sign out.
  static Future<String?> tempFile(String hash, String ext) async {
    final b = await get(hash);
    if (b == null) return null;
    final d = Account.fxDir;
    await d.create(recursive: true);
    final f = File(p.join(d.path, '$hash.$ext'));
    if (!await f.exists()) await f.writeAsBytes(b, flush: true);
    return f.path;
  }
}

class MemImage extends StatelessWidget {
  const MemImage(this.hash, {super.key, this.fit = BoxFit.cover, this.cacheWidth, this.fallback});
  final String hash;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
        future: MediaCache.get(hash),
        builder: (_, s) {
          final b = s.data;
          if (b == null) return fallback ?? const SizedBox.shrink();
          return Image.memory(b, fit: fit, gaplessPlayback: true, cacheWidth: cacheWidth, errorBuilder: (_, __, ___) => fallback ?? const SizedBox.shrink());
        },
      );
}

// ------------------------------------------------------------------ avatar

class ProfAvatar extends StatelessWidget {
  const ProfAvatar({super.key, required this.name, this.prof, this.size = 44, this.online, this.icon});
  final String name;
  final Prof? prof;
  final double size;
  final bool? online; // null = no status dot
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final col = prof?.accent ?? nickColor(name, cs);
    final letter = Container(
      color: col.withOpacity(.18),
      alignment: Alignment.center,
      child: icon != null
          ? Icon(icon, color: col, size: size * .5)
          : Text(name.isEmpty ? '?' : String.fromCharCode(name.runes.first).toUpperCase(), style: TextStyle(color: col, fontWeight: FontWeight.w700, fontSize: size * .42)),
    );
    final av = prof?.av;
    final pic = av == null ? letter : MemImage(av, cacheWidth: (size * 2.5).round(), fallback: letter);
    final core = SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: ClipOval(child: pic)),
        if (online != null)
          Positioned(right: -1, bottom: -1, child: online! ? PulseDot(color: Colors.greenAccent.shade400, size: max(10, size * .27)) : Container(width: max(10, size * .27), height: max(10, size * .27), decoration: BoxDecoration(color: cs.outline, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)))),
      ]),
    );
    final pr = prof;
    if (pr == null || (pr.deco == 0 && pr.dc == null)) return core;
    return AvatarDeco(size: size, deco: pr.deco, custom: pr.dc, a: pr.mainColor(cs), b: pr.sideColor(cs), child: core);
  }
}

// ------------------------------------------------------------------ styled name

class _Slide extends GradientTransform {
  const _Slide(this.p);
  final double p;
  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(bounds.width * p, 0, 0);
}

/// Text in a person's chosen font, colour and effect. Set [animate] only for a few big names
/// (profile cards, chat header); in lists the effects are drawn still.
class FxText extends StatefulWidget {
  const FxText(this.text, {super.key, this.prof, this.style, this.animate = false, this.fallbackColor, this.maxLines = 1});
  final String text;
  final Prof? prof;
  final TextStyle? style;
  final bool animate;
  final Color? fallbackColor;
  final int maxLines;
  @override
  State<FxText> createState() => _FxTextState();
}

class _FxTextState extends State<FxText> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  bool get _moving => widget.animate && (widget.prof?.fx == 2 || widget.prof?.fx == 4);

  @override
  void initState() {
    super.initState();
    if (_moving) _c.repeat();
  }

  @override
  void didUpdateWidget(FxText o) {
    super.didUpdateWidget(o);
    if (_moving && !_c.isAnimating) _c.repeat();
    if (!_moving && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pr = widget.prof;
    final col = pr?.accent ?? widget.fallbackColor ?? cs.onSurface;
    final base = (widget.style ?? DefaultTextStyle.of(context).style).copyWith(fontFamily: fontFamily(pr?.font ?? 0));
    Text t(TextStyle s) => Text(widget.text, style: s, maxLines: widget.maxLines, overflow: TextOverflow.ellipsis);
    switch (pr?.fx ?? 0) {
      case 1:
        return t(base.copyWith(color: col, shadows: [Shadow(color: col.withOpacity(.85), blurRadius: 10), Shadow(color: col.withOpacity(.5), blurRadius: 24)]));
      case 2:
        Widget shimmer(double v) => ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (r) => LinearGradient(colors: [col, Color.lerp(col, Colors.white, .9)!, col], stops: const [.35, .5, .65], transform: _Slide(-1 + 2 * v)).createShader(r),
              child: t(base.copyWith(color: Colors.white)),
            );
        return _moving ? AnimatedBuilder(animation: _c, builder: (_, __) => shimmer(_c.value)) : shimmer(.5);
      case 3:
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (r) => LinearGradient(colors: [col, Color.lerp(col, cs.tertiary, .75)!]).createShader(r),
          child: t(base.copyWith(color: Colors.white)),
        );
      case 4:
        TextStyle neon(double a) => base.copyWith(color: Color.lerp(col, Colors.white, .55), shadows: [Shadow(color: col.withOpacity(.9 * a), blurRadius: 6), Shadow(color: col.withOpacity(.7 * a), blurRadius: 18), Shadow(color: col.withOpacity(.5 * a), blurRadius: 34)]);
        return _moving ? AnimatedBuilder(animation: _c, builder: (_, __) => t(neon(.7 + .3 * sin(_c.value * 2 * pi)))) : t(neon(1));
      default:
        return t(base.copyWith(color: col));
    }
  }
}

// ------------------------------------------------------------------ video effect

/// Looping, silent video laid over a banner. Needs a real file, so the decrypted copy is
/// written to a temp folder that is wiped on sign-out. Fails quietly if the platform cannot play it.
class FxVideo extends StatefulWidget {
  const FxVideo(this.hash, {super.key});
  final String hash;
  @override
  State<FxVideo> createState() => _FxVideoState();
}

class _FxVideoState extends State<FxVideo> with WidgetsBindingObserver {
  Player? _p;
  VideoController? _c;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    try {
      final f = await MediaCache.tempFile(widget.hash, 'mp4');
      if (f == null || !mounted) return;
      final pl = Player();
      _p = pl;
      _c = VideoController(pl);
      await pl.setVolume(0);
      await pl.setPlaylistMode(PlaylistMode.loop);
      await pl.open(Media(Uri.file(f).toString()));
      if (mounted) setState(() {});
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _p?.play();
    } else {
      _p?.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _p?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return const SizedBox.shrink();
    return IgnorePointer(child: Opacity(opacity: .85, child: Video(controller: c, fit: BoxFit.cover, controls: NoVideoControls)));
  }
}

// ------------------------------------------------------------------ profile card

class ProfileCard extends StatelessWidget {
  const ProfileCard({super.key, required this.name, required this.prof, this.sub, this.online, this.actions = const [], this.preview});
  final String name;
  final Prof prof;
  final String? sub;
  final bool? online;
  final List<Widget> actions;
  final String? preview; // text to show instead of the saved name (editor)

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = prof.mainColor(cs);
    final side = prof.sideColor(cs);
    final shown = (preview ?? (prof.name.isEmpty ? name : prof.name));
    final glass = prof.card == 1, outline = prof.card == 2;
    final themeData = prof.themed ? Theme.of(context).copyWith(colorScheme: ColorScheme.fromSeed(seedColor: accent, brightness: cs.brightness)) : Theme.of(context);
    Widget body = DecoratedBox(
        decoration: BoxDecoration(
          color: outline ? Colors.transparent : (glass ? cs.surfaceContainer.withOpacity(.5) : cs.surfaceContainer),
          borderRadius: BorderRadius.circular(28),
          border: outline ? Border.all(color: accent.withOpacity(.75), width: 1.6) : (glass ? Border.all(color: Colors.white.withOpacity(.16)) : null),
          boxShadow: glow(accent, blur: 36, a: .18),
        ),
        child: Stack(children: [
          if (prof.wp != null) Positioned.fill(child: MemImage(prof.wp!, cacheWidth: 1080)),
          if (prof.wp != null) Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [cs.surface.withOpacity(.05), cs.surface.withOpacity(.78)], stops: const [.15, .85])))),
          Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 150,
            child: Stack(fit: StackFit.expand, children: [
              DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [accent.withOpacity(.6), side.withOpacity(.25)]))),
              if (prof.bn != null) MemImage(prof.bn!, cacheWidth: 1080),
              if (prof.ef != null && Account.fxOn) FxVideo(prof.ef!, key: ValueKey(prof.ef)),
              DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, cs.surfaceContainer.withOpacity(.9)], stops: const [.55, 1]))),
            ]),
          ),
          Transform.translate(
            offset: const Offset(0, -34),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: cs.surfaceContainer, boxShadow: glow(accent, blur: 22, a: .4)),
                  child: Padding(padding: const EdgeInsets.all(4), child: ProfAvatar(name: name, prof: prof, size: 80, online: online)),
                ),
                const SizedBox(height: 10),
                FxText(shown, prof: prof, animate: true, fallbackColor: cs.onSurface, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub!, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                if (prof.bio.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(prof.bio, style: tt.bodyMedium)),
                if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 16), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
              ]),
            ),
          ),
          const SizedBox(height: 0),
          ]),
        ]),
    );
    if (glass) body = ClipRRect(borderRadius: BorderRadius.circular(28), child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14), child: body));
    return Theme(data: themeData, child: ClipRRect(borderRadius: BorderRadius.circular(28), child: body));
  }
}

/// Bottom sheet with someone's profile (a contact, or you when [contact] is null).
void showProfile(BuildContext context, Hush h, {Contact? contact, String? pk, bool online = false, VoidCallback? onMessage}) {
  final me = contact == null && pk == null;
  final key = pk ?? contact?.pk ?? '';
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: h,
            builder: (_, __) {
              final c = me ? null : h.contactByPk(key) ?? contact;
              if (!me && c == null) return const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()));
              return ProfileCard(
                name: me ? 'You' : (c!.prof.name.isNotEmpty ? c.prof.name : c.name),
                prof: me ? h.me : c!.prof,
                sub: me ? 'Fingerprint ${h.fp}' : (c!.friend ? c.fp : '${c.fp}\nNot friends yet. Verify this fingerprint with them.'),
                online: me ? null : online,
                actions: me
                    ? [
                        FilledButton.icon(onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h)));
                        }, icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile')),
                        FilledButton.tonalIcon(onPressed: h.addr.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: h.invite)), icon: const Icon(Icons.copy), label: Text(h.addr.isEmpty ? 'Getting address…' : 'Copy invite')),
                      ]
                    : [
                        if (c!.friend && onMessage != null) FilledButton.icon(onPressed: () { Navigator.pop(ctx); onMessage(); }, icon: const Icon(Icons.chat_bubble_outline), label: const Text('Message')),
                        if (c.state == 1) FilledButton.icon(onPressed: () => h.submit('/request ${c.name}'), icon: const Icon(Icons.person_add_alt_1), label: const Text('Send friend request')),
                        if (c.state == 2) const FilledButton.tonal(onPressed: null, child: Text('Request sent. Waiting for them to accept')),
                      ],
              );
            },
          ),
        ),
      ),
    ),
  );
}

/// Preview of a friend request with Accept / Decline.
void showRequest(BuildContext context, Hush h, Req r) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: SingleChildScrollView(
          child: ProfileCard(
            name: r.prof.name.isNotEmpty ? r.prof.name : 'New friend',
            prof: r.prof,
            sub: '${r.fp}\nWants to be your friend. Check this fingerprint with them before accepting.',
            actions: [
              FilledButton.icon(
                onPressed: () {
                  h.submit('/accept ${r.n}');
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.check),
                label: const Text('Accept'),
              ),
              FilledButton.tonalIcon(
                onPressed: () {
                  h.submit('/decline ${r.n}');
                  Navigator.pop(ctx);
                },
                icon: const Icon(Icons.close),
                label: const Text('Decline'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

// ------------------------------------------------------------------ editor

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({super.key, required this.h});
  final Hush h;
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  late final _name = TextEditingController(text: widget.h.me.name);
  late final _bio = TextEditingController(text: widget.h.me.bio);
  late int _color = widget.h.me.color, _font = widget.h.me.font, _fx = widget.h.me.fx;
  late int _deco = widget.h.me.deco, _c2 = widget.h.me.c2, _ptheme = widget.h.me.ptheme, _card = widget.h.me.card;
  bool _saved = false;

  Hush get h => widget.h;

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _pick(String slot, {required bool video, required int cap}) async {
    final exts = video ? ['mp4'] : (slot == 'dc' ? ['png', 'gif', 'webp'] : ['png', 'jpg', 'jpeg', 'gif', 'webp']);
    final r = await Account.away(() => FilePicker.pickFiles(type: FileType.custom, allowedExtensions: exts));
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path == null) return;
    if (File(path).lengthSync() > cap) {
      _snack('That file is too big (max ${cap ~/ (1024 * 1024)} MB).');
      return;
    }
    h.setMedia(slot, path);
    await Future.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    _snack(h.mediaErr.isNotEmpty ? h.mediaErr : 'Updated. Your friends get it in a moment.');
  }

  void _save() {
    h.saveProfile(name: _name.text.trim(), bio: _bio.text.trim(), color: _color, font: _font, fx: _fx, deco: _deco, c2: _c2, ptheme: _ptheme, card: _card);
    setState(() => _saved = true);
    _snack('Profile saved and sent to your contacts');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 22, 4, 8), child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)));
    return ListenableBuilder(
      listenable: h,
      builder: (_, __) {
        final live = Prof(name: _name.text, bio: _bio.text, color: _color, font: _font, fx: _fx, av: h.me.av, bn: h.me.bn, ef: h.me.ef, wp: h.me.wp, dc: h.me.dc, deco: _deco, c2: _c2, ptheme: _ptheme, card: _card);
        Widget mediaRow(IconData i, String label, String? have, String slot, bool video, int cap) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(i, color: cs.onPrimaryContainer)),
              title: Text(label),
              subtitle: Text(have == null ? 'Not set' : 'Set'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (have != null) IconButton(tooltip: 'Remove', icon: const Icon(Icons.close), onPressed: () => h.setMedia(slot, null)),
                FilledButton.tonal(style: FilledButton.styleFrom(minimumSize: const Size(72, 40)), onPressed: () => _pick(slot, video: video, cap: cap), child: const Text('Choose')),
              ]),
            );
        return Scaffold(
          appBar: AppBar(title: const Text('Edit profile'), actions: [
            Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(72, 40)), onPressed: _save, child: Text(_saved ? 'Saved' : 'Save'))),
          ]),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 40), children: [
                ProfileCard(name: 'You', prof: live, sub: 'This is how your contacts see you', preview: _name.text.trim().isEmpty ? 'Your name' : _name.text.trim()),
                head('About'),
                TextField(controller: _name, maxLength: 32, onChanged: (_) => setState(() => _saved = false), decoration: const InputDecoration(labelText: 'Display name', counterText: '')),
                const SizedBox(height: 12),
                TextField(controller: _bio, maxLength: 200, maxLines: 3, minLines: 2, onChanged: (_) => setState(() => _saved = false), decoration: const InputDecoration(labelText: 'Bio')),
                head('Pictures and effects'),
                mediaRow(Icons.account_circle_outlined, 'Profile picture (animated OK)', h.me.av, 'av', false, 2 * 1024 * 1024),
                mediaRow(Icons.panorama_outlined, 'Banner (animated OK)', h.me.bn, 'bn', false, 4 * 1024 * 1024),
                mediaRow(Icons.movie_filter_outlined, 'Video effect (MP4, up to 6 MB)', h.me.ef, 'ef', true, 6 * 1024 * 1024),
                mediaRow(Icons.wallpaper_outlined, 'Profile wallpaper (animated OK, up to 6 MB)', h.me.wp, 'wp', false, 6 * 1024 * 1024),
                Text('Location and camera details are removed from pictures before they are sent. Only your contacts receive them.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                head('Avatar decoration'),
                SizedBox(
                  height: 96,
                  child: ListView(scrollDirection: Axis.horizontal, children: [
                    for (var i = 0; i < pDecos.length; i++) _decoTile(i, live, cs),
                  ]),
                ),
                mediaRow(Icons.auto_awesome_outlined, 'Your own decoration (transparent PNG, GIF or WebP, up to 1 MB)', h.me.dc, 'dc', false, 1024 * 1024),
                if (h.mediaErr.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(h.mediaErr, style: tt.bodySmall?.copyWith(color: cs.error))),
                if (h.me.dc != null) Text('If your picture is hidden behind a square, your decoration has a solid background. Tap the X to remove it.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                head('Profile theme'),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (var i = 1; i < pThemes.length; i++) _themeChip(i, cs),
                ]),
                const SizedBox(height: 14),
                Text('Or pick your own two colours', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                const SizedBox(height: 8),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  _swatch(null, cs),
                  for (final c in pColors) _swatch(c, cs),
                ]),
                const SizedBox(height: 10),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final c in [0, ...pColors]) _swatch2(c, cs),
                ]),
                head('Card style'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i < pCards.length; i++)
                    ChoiceChip(
                      selected: _card == i,
                      onSelected: (_) => setState(() {
                        _card = i;
                        _saved = false;
                      }),
                      label: Text(pCards[i]),
                    ),
                ]),
                head('Name colour'),
                Text('Used for your name and as the main colour when no theme is picked.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                head('Font'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i < pFonts.length; i++)
                    ChoiceChip(
                      selected: _font == i,
                      onSelected: (_) => setState(() {
                        _font = i;
                        _saved = false;
                      }),
                      label: Text(pFonts[i].name, style: TextStyle(fontFamily: pFonts[i].family)),
                    ),
                ]),
                head('Name effect'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i < pEffects.length; i++)
                    ChoiceChip(
                      selected: _fx == i,
                      onSelected: (_) => setState(() {
                        _fx = i;
                        _saved = false;
                      }),
                      label: Text(pEffects[i]),
                    ),
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }

  Widget _decoTile(int i, Prof live, ColorScheme cs) {
    final sel = _deco == i;
    final a = live.mainColor(cs), b = live.sideColor(cs);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: GestureDetector(
        onTap: () => setState(() {
          _deco = i;
          _saved = false;
        }),
        child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 72,
            height: 72,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(20), border: Border.all(color: sel ? cs.primary : Colors.transparent, width: 2), boxShadow: sel ? glow(cs.primary, blur: 14, a: .35) : null),
            child: AvatarDeco(
              size: 40,
              deco: i,
              custom: null,
              a: a,
              b: b,
              child: ProfAvatar(name: live.name.isEmpty ? 'You' : live.name, prof: Prof(av: live.av, color: live.color), size: 40),
            ),
          ),
          const SizedBox(height: 4),
          Text(pDecos[i], style: Theme.of(context).textTheme.labelSmall),
        ]),
      ),
    );
  }

  Widget _themeChip(int i, ColorScheme cs) {
    final t = pThemes[i];
    final sel = _ptheme == i;
    return GestureDetector(
      onTap: () => setState(() {
        _ptheme = sel ? 0 : i;
        _saved = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(30), color: cs.surfaceContainerHigh, border: Border.all(color: sel ? Color(t.a) : Colors.transparent, width: 2), boxShadow: sel ? glow(Color(t.a), blur: 14, a: .4) : null),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 28, height: 28, decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Color(t.a), Color(t.b)]))),
          const SizedBox(width: 8),
          Text(t.name),
        ]),
      ),
    );
  }

  /// Second colour (only used when no preset theme is picked).
  Widget _swatch2(int c, ColorScheme cs) {
    final sel = c == _c2;
    final col = c == 0 ? cs.outline : Color(c);
    return GestureDetector(
      onTap: () => setState(() {
        _c2 = c;
        _ptheme = 0;
        _saved = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 32,
        height: 32,
        decoration: BoxDecoration(color: col.withOpacity(c == 0 ? .35 : 1), shape: BoxShape.circle, border: Border.all(color: sel ? cs.onSurface : Colors.transparent, width: 2.5)),
        child: c == 0 ? Icon(Icons.autorenew, size: 16, color: cs.onSurface) : null,
      ),
    );
  }

  Widget _swatch(int? c, ColorScheme cs) {
    final sel = (c ?? 0) == _color;
    final col = c == null ? cs.primary : Color(c);
    return GestureDetector(
      onTap: () => setState(() {
        _color = c ?? 0;
        _ptheme = 0;
        _saved = false;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: col,
          shape: BoxShape.circle,
          border: Border.all(color: sel ? cs.onSurface : Colors.transparent, width: 2.5),
          boxShadow: sel ? glow(col, blur: 14, a: .6) : null,
        ),
        child: c == null ? Icon(Icons.auto_awesome, size: 18, color: cs.onPrimary) : null,
      ),
    );
  }
}
