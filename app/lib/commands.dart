import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'widgets.dart';

/// One quick action in the "/" popup. Nothing here is typed syntax: pick it and it runs.
class Cmd {
  const Cmd(this.id, this.name, this.desc, this.icon, {this.kinds});
  final String id, name, desc;
  final IconData icon;

  /// Chat kinds this action is for (dm, group, chan). Null = every chat.
  final Set<String>? kinds;
}

const commands = <Cmd>[
  Cmd('file', 'Send a file', 'Share a file with this chat', Icons.attach_file),
  Cmd('timer', 'Disappearing messages', 'Choose when messages delete themselves', Icons.timer_outlined),
  Cmd('connect', 'Connect', 'Reach them now', Icons.bolt_outlined, kinds: {'dm'}),
  Cmd('profile', 'Their profile', 'See their card', Icons.account_circle_outlined, kinds: {'dm'}),
  Cmd('invite_group', 'Invite a friend to this group', 'Pick someone from your friends', Icons.person_add_alt_1_outlined, kinds: {'group'}),
  Cmd('passcode', 'Show channel passcode', 'Share it so others can join', Icons.vpn_key_outlined, kinds: {'chan'}),
  Cmd('my_invite', 'My invite', 'Show your code and QR', Icons.qr_code_2),
  Cmd('add_friend', 'Add a friend', 'Paste an invite', Icons.person_add_alt),
  Cmd('edit_profile', 'Edit my profile', 'Picture, banner, decoration, theme', Icons.brush_outlined),
  Cmd('themes', 'Change app theme', 'Classic, frosted and liquid glass', Icons.palette_outlined),
];

/// Actions that fit what has been typed so far for this kind of chat (`null` when the popup should be hidden).
List<Cmd>? matchCommands(String text, String kind) {
  if (!text.startsWith('/') || text.contains('\n')) return null;
  final q = text.substring(1).trim().toLowerCase();
  final all = commands.where((c) => c.kinds == null || c.kinds!.contains(kind)).toList();
  if (q.isEmpty) return all;
  final hit = all.where((c) => c.name.toLowerCase().contains(q) || c.desc.toLowerCase().contains(q)).toList();
  return hit.isEmpty ? null : hit;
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
                      Text('QUICK ACTIONS', style: tt.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.4, fontWeight: FontWeight.w700)),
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
                        TextSpan(text: c.name, style: TextStyle(fontWeight: FontWeight.w700, color: sel ? cs.onPrimaryContainer : cs.onSurface)),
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
