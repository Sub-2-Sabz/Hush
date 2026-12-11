import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'core.dart';
import 'home.dart';
import 'profile.dart';
import 'settings.dart';
import 'themes_page.dart';
import 'version.dart';
import 'widgets.dart';

/// Open a direct chat with a friend (and connect to them).
Future<void> openDm(BuildContext context, Hush h, Contact c, {required bool wide}) async {
  h.submit('/dm ${c.name}');
  await Future<void>.delayed(const Duration(milliseconds: 220));
  if (!context.mounted) return;
  if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
}

bool _isOnline(Hush h, String pk) => h.chats.any((c) => c.kind == 'dm' && c.pk == pk && c.online);

TextStyle? _label(BuildContext context, {Color? color}) =>
    Theme.of(context).textTheme.labelSmall?.copyWith(color: color ?? Theme.of(context).colorScheme.onSurfaceVariant, letterSpacing: 1.2, fontWeight: FontWeight.w700);

// ------------------------------------------------------------------ status card

/// Top-of-list card: is Tor up, can friends reach me, quick actions.
class StatusCard extends StatelessWidget {
  const StatusCard({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final ready = h.addr.isNotEmpty && !h.torFailed;
    final title = h.torFailed
        ? 'Tor could not start'
        : (ready ? 'You are reachable' : (h.tor ? 'Setting up your Tor address' : 'Tor is off'));
    final sub = h.torFailed
        ? (h.torWhy.isEmpty ? 'Tap Try again.' : h.torWhy)
        : (ready ? 'Friends can connect to you privately, no server involved.' : (h.tor ? 'Takes up to a minute the first time. Keep the app open.' : 'Turn Tor on in Settings to reach friends.'));
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), boxShadow: glow(cs.primary, blur: 30, a: .12)),
        child: GlassBox(
          radius: 26,
          child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [cs.primary.withOpacity(.20), cs.surfaceContainer, cs.surfaceContainer]),
          border: Border.all(color: cs.primary.withOpacity(.22)),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const GlowLogo(size: 46),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  PulseDot(color: ready ? cs.primary : cs.outline, size: 9),
                  const SizedBox(width: 8),
                  Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700))),
                ]),
                const SizedBox(height: 2),
                Text(sub, maxLines: h.torFailed ? 5 : 3, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: h.torFailed ? cs.error : cs.onSurfaceVariant)),
              ]),
            ),
            if (h.torFailed) Padding(padding: const EdgeInsets.only(left: 8), child: FilledButton.tonal(onPressed: h.retryTor, child: const Text('Try again'))),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 6, children: [
            _chip(context, Icons.lock_outline, 'End-to-end'),
            _chip(context, Icons.public_off_outlined, 'Over Tor'),
            _chip(context, Icons.fingerprint, h.fp.isEmpty ? '…' : (h.fp.length > 17 ? h.fp.substring(0, 17) : h.fp)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: () => showActions(context, h, wide: wide), icon: const Icon(Icons.person_add_alt_1), label: const Text('Add friend'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 46)), onPressed: () => showInvite(context, h), icon: const Icon(Icons.qr_code_2), label: const Text('My invite'))),
          ]),
        ]),
          ),
        ),
      ),
    );
  }

  Widget _chip(BuildContext context, IconData i, String t) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: cs.surface.withOpacity(.5), borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.outlineVariant.withOpacity(.6))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 13, color: cs.primary),
        const SizedBox(width: 5),
        Text(t, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
      ]),
    );
  }
}

// ------------------------------------------------------------------ online strip

/// Row of friends with a glowing ring around those who are online.
class OnlineStrip extends StatelessWidget {
  const OnlineStrip({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final friends = h.contacts.where((c) => c.friend).toList()..sort((a, b) => (_isOnline(h, b.pk) ? 1 : 0) - (_isOnline(h, a.pk) ? 1 : 0));
    if (friends.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 6), child: Text('FRIENDS', style: _label(context))),
      SizedBox(
        height: 92,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          itemCount: friends.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) {
            final c = friends[i];
            final on = _isOnline(h, c.pk);
            final accent = c.prof.accent ?? cs.primary;
            return InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => openDm(context, h, c, wide: wide),
              child: SizedBox(
                width: 64,
                child: Column(children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? accent : Colors.transparent, width: 2), boxShadow: on ? glow(accent, blur: 14, a: .4) : null),
                    child: Opacity(opacity: on ? 1 : .6, child: ProfAvatar(name: c.name, prof: c.prof, size: 52)),
                  ),
                  const SizedBox(height: 6),
                  Text(c.prof.name.isNotEmpty ? c.prof.name : c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: on ? cs.onSurface : cs.onSurfaceVariant)),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ empty state

class EmptyChats extends StatelessWidget {
  const EmptyChats({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Reveal(
      delay: 120,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 12),
        child: Column(children: [
          Icon(Icons.forum_outlined, size: 44, color: cs.primary.withOpacity(.8)),
          const SizedBox(height: 14),
          Text('No conversations yet', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text('Share your invite, or paste a friend\'s. You will see their profile before you send a request.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------------ friends tab

class FriendsTab extends StatelessWidget {
  const FriendsTab({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final friends = h.contacts.where((c) => c.friend).toList();
    final pending = h.contacts.where((c) => !c.friend).toList();
    return ListView(padding: const EdgeInsets.only(bottom: 28), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
        child: Row(children: [
          Expanded(child: Text('Friends', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
          FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showActions(context, h, wide: wide), icon: const Icon(Icons.person_add_alt_1), label: const Text('Add')),
        ]),
      ),
      if (h.requests.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 6), child: Text('REQUESTS', style: _label(context, color: cs.primary))),
        for (final r in h.requests) Reveal(key: ValueKey('rq${r.pk}'), child: _request(context, r, cs)),
      ],
      if (friends.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 6), child: Text('ALL FRIENDS · ${friends.length}', style: _label(context))),
        for (var i = 0; i < friends.length; i++) Reveal(key: ValueKey('fr${friends[i].pk}'), delay: i.clamp(0, 6) * 40, child: _friend(context, friends[i], cs)),
      ],
      if (pending.isNotEmpty) ...[
        Padding(padding: const EdgeInsets.fromLTRB(20, 14, 20, 6), child: Text('NOT FRIENDS YET', style: _label(context))),
        for (final c in pending) _pending(context, c, cs),
      ],
      if (friends.isEmpty && pending.isEmpty && h.requests.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 48, 28, 0),
          child: Column(children: [
            const GlowLogo(size: 84),
            const SizedBox(height: 22),
            Text('Bring your people in', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text('Paste a friend\'s invite to preview their profile and send a request. Nothing goes through a server.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 20),
            FilledButton.icon(onPressed: () => showActions(context, h, wide: wide), icon: const Icon(Icons.person_add_alt_1), label: const Text('Add a friend')),
          ]),
        ),
    ]);
  }

  Widget _card(BuildContext context, ColorScheme cs, Color accent, Widget child, {VoidCallback? onTap}) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
        child: GlassBox(
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [accent.withOpacity(.14), cs.surfaceContainer]),
              border: Border.all(color: accent.withOpacity(.16)),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(borderRadius: BorderRadius.circular(22), onTap: onTap, child: Padding(padding: const EdgeInsets.all(12), child: child)),
            ),
          ),
        ),
      );

  Widget _friend(BuildContext context, Contact c, ColorScheme cs) {
    final on = _isOnline(h, c.pk);
    final accent = c.prof.accent ?? cs.primary;
    return _card(
      context,
      cs,
      accent,
      Row(children: [
        ProfAvatar(name: c.name, prof: c.prof, size: 52, online: on),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            FxText(c.prof.name.isNotEmpty ? c.prof.name : c.name, prof: c.prof, fallbackColor: cs.onSurface, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(c.prof.bio.isNotEmpty ? c.prof.bio : (on ? 'Online now' : 'Offline'), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        IconButton.filledTonal(tooltip: 'Message', onPressed: () => openDm(context, h, c, wide: wide), icon: const Icon(Icons.chat_bubble_outline)),
      ]),
      onTap: () => showProfile(context, h, contact: c, online: on, onMessage: () => openDm(context, h, c, wide: wide)),
    );
  }

  Widget _pending(BuildContext context, Contact c, ColorScheme cs) {
    final sent = c.state == 2;
    return _card(
      context,
      cs,
      cs.outline,
      Row(children: [
        ProfAvatar(name: c.name, prof: c.prof, size: 46),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.prof.name.isNotEmpty ? c.prof.name : c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            Text(sent ? 'Request sent. Waiting for them' : 'Saved. Send a request to chat', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        if (!sent) FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 40)), onPressed: () => h.submit('/request ${c.name}'), child: const Text('Request')),
      ]),
      onTap: () => showProfile(context, h, contact: c),
    );
  }

  Widget _request(BuildContext context, Req r, ColorScheme cs) {
    final accent = r.prof.accent ?? cs.primary;
    return _card(
      context,
      cs,
      accent,
      Row(children: [
        ProfAvatar(name: r.prof.name.isEmpty ? '?' : r.prof.name, prof: r.prof, size: 52),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(r.prof.name.isEmpty ? 'New friend' : r.prof.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            Text('Wants to be friends', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          ]),
        ),
        IconButton.filled(tooltip: 'Accept', onPressed: () => h.submit('/accept ${r.n}'), icon: const Icon(Icons.check)),
        const SizedBox(width: 4),
        IconButton.filledTonal(tooltip: 'Decline', onPressed: () => h.submit('/decline ${r.n}'), icon: const Icon(Icons.close)),
      ]),
      onTap: () => showRequest(context, h, r),
    );
  }
}

// ------------------------------------------------------------------ me tab

class MeTab extends StatelessWidget {
  const MeTab({super.key, required this.h});
  final Hush h;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget tile(IconData i, String t, String s, VoidCallback f) => ListTile(
          leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(i, color: cs.onPrimaryContainer, size: 20)),
          title: Text(t),
          subtitle: Text(s),
          trailing: Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          onTap: f,
        );
    return ListView(padding: const EdgeInsets.fromLTRB(14, 12, 14, 28), children: [
      Reveal(
        child: ProfileCard(
          name: 'You',
          prof: h.me,
          sub: 'Fingerprint ${h.fp}',
          actions: [
            FilledButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h))), icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile')),
            FilledButton.tonalIcon(onPressed: () => showInvite(context, h), icon: const Icon(Icons.qr_code_2), label: const Text('My invite')),
            FilledButton.tonalIcon(onPressed: h.addr.isEmpty ? null : () => Clipboard.setData(ClipboardData(text: h.invite)), icon: const Icon(Icons.copy), label: Text(h.addr.isEmpty ? 'Getting address…' : 'Copy invite')),
          ],
        ),
      ),
      const SizedBox(height: 14),
      Reveal(
        delay: 80,
        child: Card(
          child: Column(children: [
            tile(Icons.palette_outlined, 'Themes', 'Classic, frosted glass and liquid glass', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThemesPage()))),
            tile(Icons.tune, 'Settings', 'Network, security, updates', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
            tile(Account.lockEnabled ? Icons.lock_outline : Icons.lock_open_outlined, Account.lockEnabled ? 'Lock now' : 'Set up app lock', 'Protect the app with a password', () => Account.lockEnabled ? Account.lockNow() : Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
            tile(Icons.cloud_download_outlined, 'Back up my data', 'Keep a copy so a reinstall loses nothing', () async {
              final e = await Account.saveBackup();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e ?? 'Backup saved.')));
            }),
            tile(Icons.logout, 'Sign out', 'Disconnects. You will need your password again', () => signOut(context)),
          ]),
        ),
      ),
      Padding(padding: const EdgeInsets.only(top: 18), child: Center(child: Text('Hush Beta $kVersion', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.2)))),
    ]);
  }
}

// ------------------------------------------------------------------ desktop pieces

/// Slim navigation rail for wide screens.
class SideRail extends StatelessWidget {
  const SideRail({super.key, required this.h, required this.index, required this.onSelect});
  final Hush h;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final unread = h.chats.fold<int>(0, (a, c) => a + c.unread);
    return GlassBox(radius: 0, child: NavigationRail(
      backgroundColor: cs.surfaceContainerLow.withOpacity(.6),
      selectedIndex: index,
      onDestinationSelected: onSelect,
      labelType: NavigationRailLabelType.all,
      indicatorColor: cs.primaryContainer,
      leading: const Padding(padding: EdgeInsets.only(top: 14, bottom: 14), child: GlowLogo(size: 42)),
      destinations: [
        NavigationRailDestination(icon: Badge(isLabelVisible: unread > 0, label: Text('$unread'), child: const Icon(Icons.chat_bubble_outline)), selectedIcon: const Icon(Icons.chat_bubble), label: const Text('Chats')),
        NavigationRailDestination(icon: Badge(isLabelVisible: h.requests.isNotEmpty, label: Text('${h.requests.length}'), child: const Icon(Icons.people_outline)), selectedIcon: const Icon(Icons.people), label: const Text('Friends')),
        const NavigationRailDestination(icon: Icon(Icons.account_circle_outlined), selectedIcon: Icon(Icons.account_circle), label: Text('You')),
      ],
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: Account.lockEnabled ? 'Lock' : 'Set up app lock', icon: Icon(Account.lockEnabled ? Icons.lock_outline : Icons.lock_open_outlined), onPressed: () => Account.lockEnabled ? Account.lockNow() : Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
              IconButton(tooltip: 'Settings', icon: const Icon(Icons.tune), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()))),
            ]),
          ),
        ),
      ),
    ));
  }
}

/// Right-hand panel on very wide screens: who you are talking to.
class ProfilePanel extends StatelessWidget {
  const ProfilePanel({super.key, required this.h});
  final Hush h;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chat = h.chats.isEmpty ? null : h.chats[h.cur.clamp(0, h.chats.length - 1)];
    final contact = chat != null && chat.kind == 'dm' ? h.contactByPk(chat.pk) : null;
    return ListView(padding: const EdgeInsets.all(14), children: [
      if (contact != null)
        ProfileCard(
          key: ValueKey(contact.pk),
          name: contact.name,
          prof: contact.prof,
          sub: contact.fp,
          online: chat!.online,
          actions: [if (contact.state == 1) FilledButton.icon(onPressed: () => h.submit('/request ${contact.name}'), icon: const Icon(Icons.person_add_alt_1), label: const Text('Send friend request'))],
        )
      else
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: cs.surfaceContainer, borderRadius: BorderRadius.circular(24), boxShadow: glow(cs.primary, blur: 26, a: .1)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(chat == null || chat.isHome ? 'Hush' : chat.name, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text('Everything here is end-to-end encrypted and travels over Tor.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
            if (chat != null && chat.ttl > 0) Padding(padding: const EdgeInsets.only(top: 10), child: Row(children: [Icon(Icons.timer, size: 16, color: cs.primary), const SizedBox(width: 6), const Text('Disappearing messages on')])),
          ]),
        ),
    ]);
  }
}
