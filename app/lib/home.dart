import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'account.dart';
import 'auth.dart';
import 'core.dart';
import 'commands.dart';
import 'profile.dart';
import 'settings.dart';
import 'shell.dart';
import 'themes_page.dart';
import 'updater.dart';
import 'theme.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.firstRun = false});
  final bool firstRun;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Hush h = Account.session!;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    if (widget.firstRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage(welcome: true))));
    }
    // look for a new version a few seconds after start, once Tor has had time to come up
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (mounted) Updater.checkAndPrompt(context, h);
    });
  }

  Widget _page(bool wide) {
    final w = switch (_tab) {
      1 => FriendsTab(h: h, wide: wide),
      2 => MeTab(h: h),
      _ => ChatList(h: h, wide: wide),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, .03), end: Offset.zero).animate(a), child: child),
      ),
      child: KeyedSubtree(key: ValueKey(_tab), child: w),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 840;
        final huge = c.maxWidth >= 1200;
        if (!wide) {
          final unread = h.chats.fold<int>(0, (a, x) => a + x.unread);
          return Scaffold(
            body: Stack(children: [const HushBackdrop(), SafeArea(bottom: false, child: _page(false))]),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.primary.withOpacity(.14))), boxShadow: glow(cs.primary, blur: 22, a: .06)),
              child: GlassBox(radius: 0, child: NavigationBar(
                backgroundColor: cs.surfaceContainer.withOpacity(.96),
                indicatorColor: cs.primaryContainer,
                selectedIndex: _tab,
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [
                  NavigationDestination(icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.chat_bubble_outline)), selectedIcon: const Icon(Icons.chat_bubble), label: 'Chats'),
                  NavigationDestination(icon: Badge(isLabelVisible: h.requests.isNotEmpty, label: Text('${h.requests.length}'), child: const Icon(Icons.people_outline)), selectedIcon: const Icon(Icons.people), label: 'Friends'),
                  const NavigationDestination(icon: Icon(Icons.account_circle_outlined), selectedIcon: Icon(Icons.account_circle), label: 'You'),
                ],
              )),
            ),
          );
        }
        return Scaffold(
          body: Stack(children: [
            const HushBackdrop(),
            SafeArea(
              child: Row(children: [
                SideRail(h: h, index: _tab, onSelect: (i) => setState(() => _tab = i)),
                VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                SizedBox(width: 350, child: _page(true)),
                VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                Expanded(child: ChatView(h: h, wide: true)),
                if (huge) ...[
                  VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                  SizedBox(width: 320, child: ProfilePanel(h: h)),
                ],
              ]),
            ),
          ]),
        );
      }),
    );
  }
}

// ------------------------------------------------------------------ list

class ChatList extends StatefulWidget {
  const ChatList({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;
  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  String _q = '';
  Hush get h => widget.h;
  bool get wide => widget.wide;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _q.trim().toLowerCase();
    bool hit(Chat c) => q.isEmpty || c.name.toLowerCase().contains(q);
    Widget section(String label, String kind) {
      final items = h.chats.where((c) => c.kind == kind && hit(c)).toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 4), child: Text(label.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
        for (final c in items) _tile(context, c),
      ]);
    }

    final none = h.chats.where((c) => !c.isHome).isEmpty;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
        child: Row(children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => showProfile(context, h),
            child: ProfAvatar(name: h.me.name.isEmpty ? 'Me' : h.me.name, prof: h.me, size: 40),
          ),
          const SizedBox(width: 12),
          Text('Hush', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: cs.primary.withOpacity(.14), borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.primary.withOpacity(.4)), boxShadow: glow(cs.primary, blur: 10, a: .2)),
            child: Text('BETA 0.5.8', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700, letterSpacing: .8, fontSize: 9)),
          ),
          const Spacer(),
          IconButton(
            tooltip: Account.lockEnabled ? 'Lock' : 'Set up app lock',
            icon: Icon(Account.lockEnabled ? Icons.lock_outline : Icons.lock_open_outlined),
            onPressed: () => Account.lockEnabled ? Account.lockNow() : Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          ),
          IconButton.filledTonal(tooltip: 'New', icon: const Icon(Icons.add), onPressed: () => showActions(context, h, wide: wide)),
        ]),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (q.isEmpty) Reveal(child: StatusCard(h: h, wide: wide)),
          if (q.isEmpty) OnlineStrip(h: h, wide: wide),
          if (h.requests.isNotEmpty && q.isEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text('FRIEND REQUESTS', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
            for (final r in h.requests)
              ListTile(
                leading: ProfAvatar(name: r.prof.name.isEmpty ? '?' : r.prof.name, prof: r.prof, size: 44),
                title: Text(r.prof.name.isEmpty ? 'New friend' : r.prof.name),
                subtitle: const Text('Tap to see their profile'),
                trailing: Icon(Icons.chevron_right, color: cs.primary),
                onTap: () => showRequest(context, h, r),
              ),
          ],
          if (!none)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: InputDecoration(hintText: 'Search chats', prefixIcon: const Icon(Icons.search), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
              ),
            ),
          for (final c in h.chats.where((c) => c.isHome && q.isEmpty)) _tile(context, c),
          section('Direct messages', 'dm'),
          section('Groups', 'group'),
          section('Channels', 'chan'),
          if (none) EmptyChats(h: h, wide: wide),
        ]),
      ),
    ]);
  }

  Widget _tile(BuildContext context, Chat c) {
    final cs = Theme.of(context).colorScheme;
    final sel = wide && h.cur == c.i;
    final contact = c.kind == 'dm' ? h.contactByPk(c.pk) : null;
    final prof = contact?.prof;
    final col = c.isHome ? cs.primary : (prof?.accent ?? nickColor(c.name, cs));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: sel ? glow(cs.primary, blur: 18, a: .16) : null),
        child: ListTile(
          selected: sel,
          selectedTileColor: cs.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          onTap: () => openChat(context, h, c.i, wide: wide),
          leading: ProfAvatar(
            name: c.name,
            prof: prof,
            size: 44,
            online: c.kind == 'dm' ? c.online : null,
            icon: c.isHome ? Icons.wb_sunny_outlined : (c.kind == 'chan' ? Icons.tag : (c.kind == 'group' ? Icons.groups_2_outlined : null)),
          ),
          title: c.kind == 'dm' && prof != null && (prof.fx != 0 || prof.font != 0 || prof.color != 0)
              ? FxText(c.name, prof: prof, fallbackColor: col, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w500, fontSize: 16))
              : Text(c.isHome ? 'Hush' : c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w500)),
          subtitle: c.last.isEmpty ? null : Text(c.last, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: c.unread > 0 ? Badge(label: Text('${c.unread > 99 ? '99+' : c.unread}')) : null,
        ),
      ),
    );
  }
}

/// Select a chat and, on a phone, slide it open.
void openChat(BuildContext context, Hush h, int i, {required bool wide}) {
  h.select(i);
  if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
}

// ------------------------------------------------------------------ chat

class ChatPage extends StatelessWidget {
  const ChatPage({super.key, required this.h});
  final Hush h;
  @override
  Widget build(BuildContext context) => Scaffold(body: Stack(children: [const HushBackdrop(), SafeArea(child: ChatView(h: h, wide: false))]));
}

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  int _sel = 0;
  bool _hidePal = false;
  String _lastText = '';

  Hush get h => widget.h;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() {
      if (_ctl.text == _lastText) return;
      _lastText = _ctl.text;
      _sel = 0;
      _hidePal = false;
    });
  }

  /// Commands to offer right now, or null when the popup is closed.
  List<Cmd>? get _cmds {
    if (_hidePal || h.chats.isEmpty) return null;
    final chat = h.chats[h.cur.clamp(0, h.chats.length - 1)];
    return matchCommands(_ctl.text, chat.kind);
  }

  void _pickCmd(Cmd c) {
    _ctl.clear();
    _focus.requestFocus();
    final chat = h.chats[h.cur.clamp(0, h.chats.length - 1)];
    final contact = chat.kind == 'dm' ? h.contactByPk(chat.pk) : null;
    switch (c.id) {
      case 'file':
        _attach();
      case 'timer':
        _timerSheet(chat);
      case 'connect':
        h.submit('/dm ${chat.name}');
      case 'profile':
        if (contact != null) showProfile(context, h, contact: contact, online: chat.online);
      case 'invite_group':
        _invite(context);
      case 'passcode':
        h.submit('/passcode');
      case 'my_invite':
        showInvite(context, h);
      case 'add_friend':
        showActions(context, h, wide: widget.wide);
      case 'edit_profile':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h)));
      case 'themes':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThemesPage()));
    }
  }

  void _timerSheet(Chat chat) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Disappearing messages', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
          for (final t in _ttls)
            ListTile(
              leading: Icon(chat.ttl == t.$1 ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(t.$2),
              onTap: () {
                Navigator.pop(ctx);
                h.setTtl(chat.i, t.$1);
              },
            ),
        ]),
      ),
    );
  }

  void _send() {
    final t = _ctl.text.trim();
    if (t.isEmpty) return;
    h.submit(t.startsWith('/') ? '/$t' : t); // a leading / is plain text, never a command
    _ctl.clear();
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    final r = await Account.away(() => FilePicker.pickFiles());
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path != null) h.submit('/send $path');
  }

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final chat = h.chats.isEmpty ? null : h.chats[h.cur.clamp(0, h.chats.length - 1)];
        if (chat == null) return const SizedBox();
        return Column(children: [
          _bar(context, chat, cs),
          Expanded(child: _messages(context, chat)),
          if (!chat.isHome)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _ctl,
              builder: (_, __, ___) {
                final list = _cmds;
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  reverseDuration: const Duration(milliseconds: 140),
                  transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
                  child: list == null
                      ? const SizedBox.shrink(key: ValueKey('nopal'))
                      : CommandPalette(key: const ValueKey('pal'), items: list, selected: _sel.clamp(0, list.length - 1), onPick: _pickCmd, hint: Account.desktop),
                );
              },
            ),
          if (!chat.isHome) _composer(context, chat, cs),
        ]);
      },
    );
  }

  static const _ttls = [(0, 'Keep forever'), (3600, '1 hour'), (86400, '1 day'), (604800, '7 days'), (2592000, '30 days')];

  Widget _bar(BuildContext context, Chat chat, ColorScheme cs) {
    final contact = chat.kind == 'dm' ? h.contactByPk(chat.pk) : null;
    final sub = chat.kind == 'dm' ? (chat.online ? 'online · end-to-end encrypted' : 'offline') : (chat.isHome ? 'status & invites' : 'end-to-end encrypted');
    final subtitle = chat.ttl > 0 ? '$sub · disappearing' : sub;
    final accent = contact?.prof.accent ?? cs.primary;
    return GlassBox(radius: 0, child: Stack(children: [
      Positioned.fill(
        child: ClipRect(
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(color: cs.surfaceContainer),
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [accent.withOpacity(.16), accent.withOpacity(0)]))),
            if (contact?.prof.bn != null) Opacity(opacity: .28, child: MemImage(contact!.prof.bn!, cacheWidth: 900)),
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [cs.surfaceContainer.withOpacity(.85), cs.surfaceContainer.withOpacity(.35)]))),
          ]),
        ),
      ),
      Positioned(left: 0, right: 0, bottom: 0, child: Container(height: 1, decoration: BoxDecoration(gradient: LinearGradient(colors: [accent.withOpacity(.0), accent.withOpacity(.45), accent.withOpacity(.0)]), boxShadow: glow(accent, blur: 8, a: .25)))),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 7),
        child: Row(children: [
          if (!widget.wide) IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
          if (widget.wide) const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: contact == null ? null : () => showProfile(context, h, contact: contact, online: chat.online),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                child: Row(children: [
                  ProfAvatar(name: chat.name, prof: contact?.prof, size: 38, online: chat.kind == 'dm' ? chat.online : null, icon: chat.isHome ? Icons.wb_sunny_outlined : (chat.kind == 'chan' ? Icons.tag : (chat.kind == 'group' ? Icons.groups_2_outlined : null))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      FxText(chat.isHome ? 'Hush' : chat.name, prof: contact?.prof, animate: true, fallbackColor: cs.onSurface, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
          if (chat.kind == 'dm' && !chat.online) TextButton(onPressed: () => h.submit('/dm ${chat.name}'), child: const Text('Connect')),
          if (chat.kind == 'group') IconButton(tooltip: 'Invite', icon: const Icon(Icons.person_add_alt_1_outlined), onPressed: () => _invite(context)),
          if (chat.kind == 'chan') IconButton(tooltip: 'Show passcode', icon: const Icon(Icons.vpn_key_outlined), onPressed: () => h.submit('/passcode')),
          if (!chat.isHome)
            PopupMenuButton<int>(
              tooltip: 'Disappearing messages',
              icon: Icon(chat.ttl > 0 ? Icons.timer : Icons.timer_outlined, color: chat.ttl > 0 ? cs.primary : null),
              onSelected: (s) => h.setTtl(chat.i, s),
              itemBuilder: (_) => [for (final t in _ttls) CheckedPopupMenuItem(value: t.$1, checked: chat.ttl == t.$1, child: Text(t.$2))],
            ),
          IconButton(tooltip: 'My invite', icon: const Icon(Icons.qr_code_2), onPressed: () => showInvite(context, h)),
        ]),
      ),
    ]));
  }

  Future<void> _invite(BuildContext context) async {
    final name = await pickContact(context, h);
    if (name != null) h.submit('/group invite $name');
  }

  Widget _messages(BuildContext context, Chat chat) {
    final cs = Theme.of(context).colorScheme;
    final ls = h.lines;
    if (ls.isEmpty && !chat.isHome) return _empty(context, chat, cs);
    return Column(children: [
      if (chat.isHome) _welcome(context, cs),
      Expanded(
        child: ListView.builder(
          reverse: true,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          itemCount: ls.length,
          itemBuilder: (_, i) {
            final idx = ls.length - 1 - i;
            final m = ls[idx];
            final prev = idx > 0 ? ls[idx - 1] : null;
            final grouped = prev != null && !prev.sys && !m.sys && prev.who == m.who && m.ts - prev.ts < 120;
            var w = m.sys ? _sys(context, m, cs) : _bubble(context, m, grouped, cs, chat);
            if (prev == null || _day(prev.ts) != _day(m.ts)) {
              w = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_dayChip(context, m.ts, cs), w]);
            }
            // only the newest message animates in; older ones are drawn plainly while scrolling
            return i == 0 ? Reveal(key: ValueKey('${m.ts}${m.who}${m.text.length}$idx'), dy: 10, child: w) : w;
          },
        ),
      ),
    ]);
  }

  int _day(int ts) => (ts + h.tz * 60) ~/ 86400;

  Widget _dayChip(BuildContext context, int ts, ColorScheme cs) {
    final today = _day(DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final d = _day(ts);
    const mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dt = DateTime.fromMillisecondsSinceEpoch((ts + h.tz * 60) * 1000, isUtc: true);
    final label = d == today ? 'Today' : (d == today - 1 ? 'Yesterday' : '${dt.day} ${mon[dt.month - 1]}${dt.year == DateTime.now().year ? '' : ' ${dt.year}'}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(child: Divider(color: cs.outlineVariant.withOpacity(.5), indent: 12, endIndent: 10)),
        Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1)),
        Expanded(child: Divider(color: cs.outlineVariant.withOpacity(.5), indent: 10, endIndent: 12)),
      ]),
    );
  }

  Widget _empty(BuildContext context, Chat chat, ColorScheme cs) {
    final dm = chat.kind == 'dm';
    final contact = dm ? h.contactByPk(chat.pk) : null;
    return Center(
      child: Reveal(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ProfAvatar(name: chat.name, prof: contact?.prof, size: 84, icon: dm ? null : (chat.kind == 'chan' ? Icons.tag : Icons.groups_2_outlined)),
            const SizedBox(height: 18),
            Text(dm ? 'Say hi to ${chat.name}' : 'Nothing here yet', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              dm && !chat.online ? 'They are offline. Tap Connect, and messages go through once you are both online.' : 'Messages are end-to-end encrypted and travel over Tor. Type / to see every command.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _welcome(BuildContext context, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Reveal(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Start talking', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('Exchange invites with a friend, add each other, then open a chat. Nothing passes through a server.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showInvite(context, h), icon: const Icon(Icons.qr_code_2), label: const Text('My invite')),
                FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showActions(context, h, wide: widget.wide), icon: const Icon(Icons.add), label: const Text('New chat')),
                FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h))), icon: const Icon(Icons.brush_outlined), label: const Text('Make it yours')),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  String _time(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch((ts + h.tz * 60) * 1000, isUtc: true);
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Widget _sys(BuildContext context, Line m, ColorScheme cs) {
    final get = RegExp(r'/get (\d+)').firstMatch(m.text);
    final text = get == null ? m.text : m.text.replaceAll(RegExp(r'\s*—?\s*/get \d+'), '');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SelectableText(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            if (get != null) Padding(padding: const EdgeInsets.only(top: 6), child: FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => h.submit('/get ${get.group(1)}'), icon: const Icon(Icons.download), label: const Text('Download'))),
          ]),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, Line m, bool grouped, ColorScheme cs, Chat chat) {
    final me = m.who == 'you';
    final contact = me ? null : h.contactByName(m.who);
    final prof = me ? h.me : contact?.prof;
    final nick = me ? cs.primary : (prof?.accent ?? nickColor(m.who, cs));
    final r = const Radius.circular(18), s = const Radius.circular(5);
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        color: me ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.only(topLeft: r, topRight: r, bottomLeft: me ? r : (grouped ? r : s), bottomRight: me ? (grouped ? r : s) : r),
        boxShadow: me ? glow(cs.primary, blur: 14, a: .10) : null,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!me && !grouped) FxText(m.who, prof: prof, fallbackColor: nick, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
        SelectableText(m.text, style: TextStyle(color: me ? cs.onPrimaryContainer : cs.onSurface, height: 1.3)),
        Align(alignment: Alignment.centerRight, child: Text(_time(m.ts), style: TextStyle(fontSize: 10, color: (me ? cs.onPrimaryContainer : cs.onSurfaceVariant).withOpacity(0.7)))),
      ]),
    );
    final showAv = !me && chat.kind != 'dm';
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(top: grouped ? 2 : 10, left: me ? 48 : 0, right: me ? 0 : 48),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (showAv) Padding(padding: const EdgeInsets.only(right: 8), child: grouped ? const SizedBox(width: 28) : ProfAvatar(name: m.who, prof: prof, size: 28)),
          Flexible(child: bubble),
        ]),
      ),
    );
  }

  Widget _composer(BuildContext context, Chat chat, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        IconButton.filledTonal(tooltip: 'Send file (EFSSS)', onPressed: _attach, icon: const Icon(Icons.attach_file)),
        const SizedBox(width: 8),
        Expanded(
          child: Focus(
            onKeyEvent: (_, e) {
              final list = _cmds;
              if (list != null && e is KeyDownEvent) {
                final k = e.logicalKey;
                if (k == LogicalKeyboardKey.arrowDown) {
                  setState(() => _sel = (_sel + 1) % list.length);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.arrowUp) {
                  setState(() => _sel = (_sel - 1 + list.length) % list.length);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.tab || (k == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed)) {
                  _pickCmd(list[_sel.clamp(0, list.length - 1)]);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.escape) {
                  setState(() => _hidePal = true);
                  return KeyEventResult.handled;
                }
              }
              if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed && Account.desktop) {
                _send();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _ctl,
              focusNode: _focus,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: 'Message ${chat.name}  ·  type / for actions', border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _ctl,
          builder: (_, v, __) {
            final on = v.text.trim().isNotEmpty;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: on ? glow(cs.primary, blur: 18, a: .45) : null),
              child: AnimatedScale(scale: on ? 1 : .92, duration: const Duration(milliseconds: 180), child: IconButton.filled(tooltip: 'Send', onPressed: on ? _send : null, icon: const Icon(Icons.send_rounded))),
            );
          },
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ dialogs

/// [paste]: index of a field that gets a paste button.
Future<List<String>?> askFields(BuildContext context, String title, List<String> labels, {String ok = 'OK', String? note, int? paste, bool obscure = false}) {
  final ctls = [for (final _ in labels) TextEditingController()];
  return showDialog<List<String>>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (note != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(note, style: Theme.of(ctx).textTheme.bodySmall)),
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: ctls[i],
                  autofocus: i == 0,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: labels[i],
                    suffixIcon: paste == i
                        ? IconButton(
                            tooltip: 'Paste',
                            icon: const Icon(Icons.content_paste),
                            onPressed: () async {
                              final d = await Clipboard.getData(Clipboard.kTextPlain);
                              if (d?.text != null) ctls[i].text = d!.text!.trim();
                            },
                          )
                        : null,
                  ),
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx, [for (final c in ctls) c.text.trim()]), child: Text(ok)),
      ],
    ),
  );
}

Future<String?> pickContact(BuildContext context, Hush h) {
  if (h.contacts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add a contact first')));
    return Future.value();
  }
  return showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        for (final c in h.contacts) ListTile(leading: ProfAvatar(name: c.name, prof: c.prof, size: 40), title: Text(c.name), subtitle: Text(c.fp), onTap: () => Navigator.pop(ctx, c.name)),
      ]),
    ),
  );
}


void showActions(BuildContext context, Hush h, {required bool wide}) {
  void snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  void open() {
    if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
  }

  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      Widget item(IconData i, String t, String s, Future<void> Function() f) => ListTile(
            leading: CircleAvatar(backgroundColor: Theme.of(ctx).colorScheme.primaryContainer, child: Icon(i, color: Theme.of(ctx).colorScheme.onPrimaryContainer)),
            title: Text(t),
            subtitle: Text(s),
            onTap: () async {
              Navigator.pop(ctx);
              await f();
            },
          );
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          item(Icons.person_add_alt, 'Add friend', 'Paste an invite, preview their profile', () async {
            final r = await askFields(context, 'Add friend', ['Invite'], ok: 'Add', paste: 0, note: 'Paste the invite your friend shared. You will see their profile before sending a request.');
            if (r == null || r[0].trim().isEmpty) return;
            final inv = parseInvite(r[0]);
            if (inv == null) return snack('That is not a Hush invite. It should look like a long code, optionally followed by @address:port.');
            final id = inv.substring(0, 64);
            if (id == h.myId) return snack('That is your own invite.');
            final have = h.contactByPk(id);
            if (have == null) {
              h.submit('/add f${id.substring(0, 6)} $inv');
            }
            await Future<void>.delayed(const Duration(milliseconds: 250));
            if (!context.mounted) return;
            showProfile(context, h, pk: id, onMessage: () {
              final c = h.contactByPk(id);
              if (c != null) h.submit('/dm ${c.name}');
              open();
            });
          }),
          item(Icons.chat_bubble_outline, 'Direct message', 'Open a chat with a contact', () async {
            final n = await pickContact(context, h);
            if (n != null) {
              h.submit('/dm $n');
              open();
            }
          }),
          item(Icons.groups_2_outlined, 'New group', 'Mesh (no middleman) or star (one hub)', () async {
            final r = await askFields(context, 'New group', ['Group name', 'Type "star" for hub mode (blank = mesh)'], ok: 'Create');
            if (r != null && r[0].isNotEmpty) {
              h.submit('/group new ${r[0].replaceAll(' ', '_')}${r[1].toLowerCase() == 'star' ? ' star' : ''}');
              open();
            }
          }),
          item(Icons.dns_outlined, 'Add server', 'Connect to your own blind relay', () async {
            final r = await askFields(context, 'Add server', ['Name', 'Invite (relayID@host:7447)'], ok: 'Add', paste: 1);
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) h.submit('/server add ${r[0]} ${r[1]}');
          }),
          item(Icons.tag, 'Join channel', 'Leave passcode blank to create one', () async {
            final r = await askFields(context, 'Join channel', ['Server name', 'Channel', 'Passcode (optional)'], ok: 'Join');
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) {
              h.submit('/join ${r[0]} ${r[1]} ${r[2]}'.trim());
              open();
            }
          }),
        ]),
      );
    },
  );
}

void showInvite(BuildContext context, Hush h) {
  final cs = Theme.of(context).colorScheme;
  showDialog<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(listenable: h, builder: (_, __) {
      final ready = h.addr.isNotEmpty && !h.torFailed;
      return AlertDialog(
      title: const Text('My invite'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (ready) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: glow(cs.primary, blur: 26, a: .25)), child: QrImageView(data: h.invite, size: 200)),
            if (ready) const SizedBox(height: 12),
            if (ready) SelectableText(h.invite, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            if (!ready) Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: h.torFailed ? Icon(Icons.error_outline, size: 44, color: cs.error) : const SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3))),
            const SizedBox(height: 10),
            Text('Fingerprint: ${h.fp}', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
            if (!ready) Padding(padding: const EdgeInsets.only(top: 10), child: Text(h.torFailed ? 'Tor could not start: ${h.torWhy}' : Account.host ? 'Getting your private address through Tor. This takes up to a minute the first time. Your invite appears here by itself. Do not share it before then: without the address nobody can reach you.' : 'Your address is off, so friends cannot reach you. Turn on "Receive connections via my onion address" in Settings → Network, then sign in again.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
          ]),
        ),
      ),
      actions: [
        if (h.torFailed) TextButton(onPressed: h.retryTor, child: const Text('Try again')),
        TextButton(onPressed: ready ? () => Clipboard.setData(ClipboardData(text: h.invite)).then((_) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Invite copied')))) : null, child: const Text('Copy')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
      ],
    );
    }),
  );
}

void signOut(BuildContext context) {
  Account.signOut();
  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
}
