import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'account.dart';
import 'auth.dart';
import 'core.dart';
import 'settings.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.firstRun = false});
  final bool firstRun;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Hush h = Account.session!;

  @override
  void initState() {
    super.initState();
    if (widget.firstRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage(welcome: true))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h,
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        final wide = c.maxWidth >= 840;
        final list = ChatList(h: h, wide: wide);
        if (!wide) return Scaffold(body: SafeArea(child: list));
        return Scaffold(
          body: SafeArea(
            child: Row(children: [
              SizedBox(width: 340, child: list),
              VerticalDivider(width: 1, color: Theme.of(context).colorScheme.outlineVariant),
              Expanded(child: ChatView(h: h, wide: true)),
            ]),
          ),
        );
      }),
    );
  }
}

// ------------------------------------------------------------------ list

class ChatList extends StatelessWidget {
  const ChatList({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;

  void _open(BuildContext context, Chat c) {
    h.select(c.i);
    if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget section(String label, String kind) {
      final items = h.chats.where((c) => c.kind == kind).toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 4), child: Text(label.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.2))),
        for (final c in items) _tile(context, c),
      ]);
    }

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Row(children: [
          ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.asset('assets/logo.png', width: 36, height: 36)),
          const SizedBox(width: 12),
          Expanded(child: Text('Hush', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1))),
          IconButton.filledTonal(tooltip: 'New', icon: const Icon(Icons.add), onPressed: () => showActions(context, h)),
          IconButton(tooltip: 'Settings', icon: const Icon(Icons.tune), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
        child: Align(alignment: Alignment.centerLeft, child: Text(h.header, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis)),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 16), children: [
          for (final c in h.chats.where((c) => c.isHome)) _tile(context, c),
          section('Direct messages', 'dm'),
          section('Groups', 'group'),
          section('Channels', 'chan'),
        ]),
      ),
    ]);
  }

  Widget _tile(BuildContext context, Chat c) {
    final cs = Theme.of(context).colorScheme;
    final sel = wide && h.cur == c.i;
    final col = c.isHome ? cs.primary : nickColor(c.name, cs);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: ListTile(
        selected: sel,
        selectedTileColor: cs.secondaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: () => _open(context, c),
        leading: Stack(clipBehavior: Clip.none, children: [
          CircleAvatar(
            backgroundColor: col.withOpacity(0.18),
            foregroundColor: col,
            child: c.isHome ? const Icon(Icons.wb_sunny_outlined) : (c.kind == 'chan' ? const Icon(Icons.tag) : (c.kind == 'group' ? const Icon(Icons.groups_2_outlined) : Text(c.name.isEmpty ? '?' : c.name[0].toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w700)))),
          ),
          if (c.kind == 'dm') Positioned(right: -1, bottom: -1, child: Container(width: 12, height: 12, decoration: BoxDecoration(color: c.online ? Colors.greenAccent.shade400 : cs.outline, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)))),
        ]),
        title: Text(c.isHome ? 'Hush' : c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w500)),
        subtitle: c.last.isEmpty ? null : Text(c.last, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: c.unread > 0 ? Badge(label: Text('${c.unread > 99 ? '99+' : c.unread}')) : null,
      ),
    );
  }
}

// ------------------------------------------------------------------ chat

class ChatPage extends StatelessWidget {
  const ChatPage({super.key, required this.h});
  final Hush h;
  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: ChatView(h: h, wide: false)));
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

  Hush get h => widget.h;

  void _send() {
    final t = _ctl.text.trim();
    if (t.isEmpty) return;
    h.submit(t);
    _ctl.clear();
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    final r = await FilePicker.pickFiles();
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
          if (!chat.isHome) _composer(context, chat, cs),
        ]);
      },
    );
  }

  Widget _bar(BuildContext context, Chat chat, ColorScheme cs) {
    final sub = chat.kind == 'dm' ? (chat.online ? 'online · end-to-end encrypted' : 'offline') : (chat.isHome ? 'status & invites' : 'end-to-end encrypted');
    return Material(
      color: cs.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Row(children: [
          if (!widget.wide) IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
          if (widget.wide) const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(chat.isHome ? 'Hush' : chat.name, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(sub, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          if (chat.kind == 'dm' && !chat.online) TextButton(onPressed: () => h.submit('/dm ${chat.name}'), child: const Text('Connect')),
          if (chat.kind == 'group') IconButton(tooltip: 'Invite', icon: const Icon(Icons.person_add_alt_1_outlined), onPressed: () => _invite(context)),
          if (chat.kind == 'chan') IconButton(tooltip: 'Show passcode', icon: const Icon(Icons.vpn_key_outlined), onPressed: () => h.submit('/passcode')),
          IconButton(tooltip: 'My invite', icon: const Icon(Icons.qr_code_2), onPressed: () => showInvite(context, h)),
        ]),
      ),
    );
  }

  Future<void> _invite(BuildContext context) async {
    final name = await pickContact(context, h);
    if (name != null) h.submit('/group invite $name');
  }

  Widget _messages(BuildContext context, Chat chat) {
    final cs = Theme.of(context).colorScheme;
    final ls = h.lines;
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
            return m.sys ? _sys(context, m, cs) : _bubble(context, m, grouped, cs);
          },
        ),
      ),
    ]);
  }

  Widget _welcome(BuildContext context, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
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
              FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showActions(context, h), icon: const Icon(Icons.add), label: const Text('New chat')),
            ]),
          ]),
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

  Widget _bubble(BuildContext context, Line m, bool grouped, ColorScheme cs) {
    final me = m.who == 'you';
    final nick = me ? cs.primary : nickColor(m.who, cs);
    final r = const Radius.circular(18), s = const Radius.circular(5);
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(top: grouped ? 2 : 10, left: me ? 48 : 0, right: me ? 0 : 48),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        constraints: const BoxConstraints(maxWidth: 560),
        decoration: BoxDecoration(
          color: me ? cs.primaryContainer : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.only(topLeft: r, topRight: r, bottomLeft: me ? r : (grouped ? r : s), bottomRight: me ? (grouped ? r : s) : r),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (!me && !grouped) Text(m.who, style: TextStyle(color: nick, fontWeight: FontWeight.w700, fontSize: 13)),
          SelectableText(m.text, style: TextStyle(color: me ? cs.onPrimaryContainer : cs.onSurface, height: 1.3)),
          Align(alignment: Alignment.centerRight, child: Text(_time(m.ts), style: TextStyle(fontSize: 10, color: (me ? cs.onPrimaryContainer : cs.onSurfaceVariant).withOpacity(0.7)))),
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
              decoration: InputDecoration(hintText: 'Message ${chat.name}', border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(tooltip: 'Send', onPressed: _send, icon: const Icon(Icons.send_rounded)),
      ]),
    );
  }
}

// ------------------------------------------------------------------ dialogs

Future<List<String>?> askFields(BuildContext context, String title, List<String> labels, {String ok = 'OK', String? note}) {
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
              Padding(padding: const EdgeInsets.only(top: 8), child: TextField(controller: ctls[i], autofocus: i == 0, decoration: InputDecoration(labelText: labels[i]))),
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
        for (final c in h.contacts) ListTile(leading: const Icon(Icons.person_outline), title: Text(c.name), subtitle: Text(c.fp), onTap: () => Navigator.pop(ctx, c.name)),
      ]),
    ),
  );
}

void showActions(BuildContext context, Hush h) {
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
          item(Icons.person_add_alt, 'Add contact', 'Paste a friend\'s invite', () async {
            final r = await askFields(context, 'Add contact', ['Name', 'Invite (id@address)'], ok: 'Add', note: 'Verify their fingerprint by voice or in person after adding.');
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) {
              h.submit('/add ${r[0]} ${r[1]}');
              h.submit('/dm ${r[0]}');
            }
          }),
          item(Icons.chat_bubble_outline, 'Direct message', 'Open a chat with a contact', () async {
            final n = await pickContact(context, h);
            if (n != null) h.submit('/dm $n');
          }),
          item(Icons.groups_2_outlined, 'New group', 'Mesh (no middleman) or star (one hub)', () async {
            final r = await askFields(context, 'New group', ['Group name', 'Type "star" for hub mode (blank = mesh)'], ok: 'Create');
            if (r != null && r[0].isNotEmpty) h.submit('/group new ${r[0].replaceAll(' ', '_')}${r[1].toLowerCase() == 'star' ? ' star' : ''}');
          }),
          item(Icons.dns_outlined, 'Add server', 'Connect to your own blind relay', () async {
            final r = await askFields(context, 'Add server', ['Name', 'Invite (relayID@host:7447)'], ok: 'Add');
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) h.submit('/server add ${r[0]} ${r[1]}');
          }),
          item(Icons.tag, 'Join channel', 'Leave passcode blank to create one', () async {
            final r = await askFields(context, 'Join channel', ['Server name', 'Channel', 'Passcode (optional)'], ok: 'Join');
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) h.submit('/join ${r[0]} ${r[1]} ${r[2]}'.trim());
          }),
        ]),
      );
    },
  );
}

void showInvite(BuildContext context, Hush h) {
  final cs = Theme.of(context).colorScheme;
  final ready = h.addr.isNotEmpty;
  showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('My invite'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (ready) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)), child: QrImageView(data: h.invite, size: 200)),
            const SizedBox(height: 12),
            SelectableText(h.invite, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            const SizedBox(height: 10),
            Text('Fingerprint: ${h.fp}', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
            if (!ready) Padding(padding: const EdgeInsets.only(top: 10), child: Text('No address yet. To receive connections, turn on "Receive connections via my onion address" in Settings → Network (experimental), or set a public address there. Then sign in again.', style: TextStyle(color: cs.error, fontSize: 12))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: h.invite)).then((_) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Invite copied')))), child: const Text('Copy')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
      ],
    ),
  );
}

void signOut(BuildContext context) {
  Account.signOut();
  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
}
