import 'package:flutter/material.dart';

import 'version.dart';
import 'widgets.dart';

class Release {
  const Release(this.version, this.date, this.title, this.items);
  final String version, date, title;
  final List<String> items;
}

/// Newest first.
const releases = <Release>[
  Release('0.5.8', 'Dec 2026', 'Decorations fixed', [
    'Your own decoration must have a transparent background; solid ones are refused with a clear message instead of covering your picture',
    'Built-in decorations no longer use blur filters, so they draw the same on every phone',
    'Upload errors for pictures and videos now show in the profile editor',
  ]),
  Release('0.5.7', 'Dec 2026', 'Tor start fix', [
    'Fixes "Tor could not start: unable to determine HOME directory" on Android',
    'Welcome and error messages no longer mention the removed /help command',
  ]),
  Release('0.5.6', 'Dec 2026', 'Fixes', [
    'Tor now starts on Android: it was quitting at once because of a folder permission check',
    'Fixes friends not being able to connect: invites now wait for your Tor address, and cannot be copied before it exists',
    'Tor status is shown on the home card, with the reason and a Try again button if it fails',
    'App lock now locks the moment you leave the app (it used to wait a minute) and stays locked when you come back',
    'Picking a file or using your fingerprint no longer locks the app',
    'Chat notices no longer repeat over and over',
    'Hush is now released under the GNU General Public License v3',
  ]),
  Release('0.5.0', 'Dec 2026', 'Make it yours', [
    'Avatar decorations: nine animated built-in ones, or upload your own transparent image',
    'Profile wallpapers, full profile themes with two colours, and three card styles',
    'Frosted glass and liquid glass app themes, each in dark and light',
    'A dedicated Themes panel with live previews',
    'Update check on every start, with a pop-up and release notes, sent over Tor',
    'This changelog',
    'The "/" popup now lists plain quick actions. Typed commands are gone from the app',
    'Removed the terminal client; Hush is now a graphical app only',
  ]),
  Release('0.4.0', 'Dec 2026', 'A new look', [
    'Bottom tabs on phones, side rail and profile panel on desktop',
    'Home card with Tor and address status, friends strip, chat search',
    'Friends tab, banner-tinted chat header, day dividers',
    'Command popup that springs up as you type "/"',
    'New logo',
  ]),
  Release('0.3.0', 'Dec 2026', 'Friends and backups', [
    'Friend requests with a profile preview before you send one',
    'Onion address created at once, so invites work right away',
    'Encrypted backup file and restore on a new device',
    'Friends learn your new address after a reinstall',
    'Strangers can only send a friend request, nothing else',
  ]),
  Release('0.2.0', 'Dec 2026', 'Profiles and privacy', [
    'Profiles with picture, banner, video effect, colour, font and name effect',
    'Encrypted chat history with auto-delete timers',
    'App lock with its own password',
    'Stays connected in the background on Android',
    'PIN and duress code bound to the device',
  ]),
  Release('0.1.0', 'Nov 2026', 'First release', [
    'Direct, group and relay chats over Tor',
    'End-to-end encryption with an encrypted vault',
    'Email and password sign-in, key file, PIN and biometrics',
    'Eight themes',
  ]),
];

class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Changelog')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            for (var i = 0; i < releases.length; i++)
              Reveal(
                delay: i * 60,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                            decoration: BoxDecoration(color: cs.primary.withOpacity(.14), borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.primary.withOpacity(.4))),
                            child: Text('v${releases[i].version}', style: tt.labelMedium?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
                          ),
                          if (releases[i].version == kVersion) ...[
                            const SizedBox(width: 8),
                            Text('you are here', style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                          ],
                          const Spacer(),
                          Text(releases[i].date, style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                        ]),
                        const SizedBox(height: 10),
                        Text(releases[i].title, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        for (final it in releases[i].items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Padding(padding: const EdgeInsets.only(top: 7, right: 10), child: Container(width: 5, height: 5, decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle))),
                              Expanded(child: Text(it, style: tt.bodyMedium)),
                            ]),
                          ),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}
