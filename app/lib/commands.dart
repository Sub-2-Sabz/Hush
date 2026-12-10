import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'widgets.dart';

/// One slash command, as shown in the "/" popup.
class Cmd {
  const Cmd(this.name, this.args, this.desc, this.icon);
  final String name, args, desc;
  final IconData icon;

  /// Text put in the message box when picked. Commands without arguments run at once.
  String get insert => args.isEmpty ? '/$name' : '/$name ';
}

/// Keep in step with the engine's /help list.
const commands = <Cmd>[
  Cmd('help', '', 'Show every command', Icons.help_outline),
  Cmd('me', '', 'Your ID, fingerprint and invite', Icons.badge_outlined),
  Cmd('add', '<name> <invite>', 'Save a contact from their invite', Icons.person_add_alt),
  Cmd('request', '<name>', 'Send a friend request', Icons.person_add_alt_1_outlined),
  Cmd('accept', '<n> [name]', 'Accept friend request n', Icons.check_circle_outline),
  Cmd('decline', '<n>', 'Decline friend request n', Icons.cancel_outlined),
  Cmd('contacts', '', 'List your contacts', Icons.people_outline),
  Cmd('dm', '<name>', 'Open or connect a direct chat', Icons.chat_bubble_outline),
  Cmd('group', 'new <name> [star] · invite <contact>', 'Create a group or invite someone', Icons.groups_2_outlined),
  Cmd('gjoin', '<n>', 'Accept a pending group invite', Icons.login),
  Cmd('server', 'add <name> <id@host:port>', 'Register your own relay server', Icons.dns_outlined),
  Cmd('join', '<server> <channel> [passcode]', 'Join or create a channel', Icons.tag),
  Cmd('passcode', '', 'Show this channel\'s passcode', Icons.vpn_key_outlined),
  Cmd('send', '<path>', 'Offer a file to this chat', Icons.attach_file),
  Cmd('get', '<n>', 'Accept incoming file n', Icons.download_outlined),
  Cmd('files', '', 'List file transfers', Icons.folder_open_outlined),
  Cmd('ttl', '<seconds>', 'Auto-delete messages after N seconds (0 keeps)', Icons.timer_outlined),
  Cmd('pset', '<json>', 'Set profile name, bio, colour, font, effect', Icons.brush_outlined),
  Cmd('pmedia', 'av|bn|ef <path|->', 'Set picture, banner or video effect', Icons.image_outlined),
  Cmd('tz', '<minutes>', 'Set your UTC offset, e.g. 360', Icons.schedule),
];

/// Commands that fit what has been typed so far (`null` when the popup should be hidden).
List<Cmd>? matchCommands(String text) {
  if (!text.startsWith('/') || text.contains(RegExp(r'\s'))) return null;
  final q = text.substring(1).toLowerCase();
  if (q.isEmpty) return commands;
  final starts = commands.where((c) => c.name.startsWith(q)).toList();
  if (starts.isNotEmpty) return starts;
  final has = commands.where((c) => c.name.contains(q)).toList();
  return has.isEmpty ? null : has;
}

/// Frosted-glass list that springs up above the message box.
class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.items, required this.selected, required this.onPick, this.hint = false});
  final List<Cmd> items;
  final int selected;
  final ValueChanged<Cmd> onPick;
  final bool hint;
  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 620))..forward();
  final _scroll = ScrollController();
  static const _row = 56.0;

  @override
  void didUpdateWidget(CommandPalette old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && _scroll.hasClients) {
      // keep the highlighted row in view
      final top = widget.selected * _row, bottom = top + _row;
      final pos = _scroll.position;
      if (top < pos.pixels) {
        _scroll.animateTo(top, duration: const Duration(milliseconds: 140), curve: Curves.easeOut);
      } else if (bottom > pos.pixels + pos.viewportDimension) {
        _scroll.animateTo(bottom - pos.viewportDimension, duration: const Duration(milliseconds: 140), curve: Curves.easeOut);
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final maxH = (MediaQuery.of(context).size.height * .38).clamp(180.0, 340.0);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final pop = Curves.easeOutBack.transform(_c.value); // overshoots a little: the "spring"
        final calm = const Interval(0, .5, curve: Curves.easeOut).transform(_c.value);
        return Opacity(
          opacity: calm.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - pop) * 34),
            child: Transform.scale(scale: .9 + .1 * pop, alignment: Alignment.bottomCenter, child: child),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(24), boxShadow: glow(cs.primary, blur: 30, a: .22)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                constraints: BoxConstraints(maxHeight: maxH),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh.withOpacity(.78),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: cs.primary.withOpacity(.28)),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
                    child: Row(children: [
                      Icon(Icons.terminal, size: 16, color: cs.primary),
                      const SizedBox(width: 8),
                      Text('COMMANDS', style: tt.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      Text(widget.hint ? '↑ ↓ move · Enter pick · Esc close' : '${widget.items.length}', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
                  ),
                  Flexible(
                    child: ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                      itemExtent: _row,
                      itemCount: widget.items.length,
                      itemBuilder: (_, i) => _item(context, i, cs, tt),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _item(BuildContext context, int i, ColorScheme cs, TextTheme tt) {
    final c = widget.items[i];
    final sel = i == widget.selected;
    // rows slide in one after another (only the first few, so a long list stays cheap)
    final start = (i.clamp(0, 7)) * .06;
    final curve = Interval(start.clamp(0.0, .6), (start + .4).clamp(.4, 1.0), curve: Curves.easeOutCubic);
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final v = curve.transform(_c.value);
        return Opacity(opacity: v.clamp(0.0, 1.0), child: Transform.translate(offset: Offset((1 - v) * 18, 0), child: child));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          decoration: BoxDecoration(
            color: sel ? cs.primaryContainer.withOpacity(.85) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            boxShadow: sel ? glow(cs.primary, blur: 14, a: .22) : null,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => widget.onPick(c),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(color: cs.primary.withOpacity(sel ? .22 : .1), borderRadius: BorderRadius.circular(11)),
                  child: Icon(c.icon, size: 18, color: cs.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: '/${c.name}', style: TextStyle(fontWeight: FontWeight.w700, color: sel ? cs.onPrimaryContainer : cs.onSurface)),
                        if (c.args.isNotEmpty) TextSpan(text: '  ${c.args}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(c.desc, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: sel ? cs.onPrimaryContainer.withOpacity(.8) : cs.onSurfaceVariant)),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
