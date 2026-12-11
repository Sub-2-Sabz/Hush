<p align="center">
  <img src="app/assets/logo.png" alt="Hush" width="132">
</p>

<h1 align="center">Hush</h1>

<p align="center">
  Private chat with no servers. End-to-end encrypted, routed through Tor, with profiles you can make your own.
</p>

<p align="center">
  <a href="https://github.com/Sub-2-Sabz/Hush/actions/workflows/build.yml"><img src="https://github.com/Sub-2-Sabz/Hush/actions/workflows/build.yml/badge.svg" alt="build"></a>
  <img src="https://img.shields.io/badge/status-beta%200.5.8-F2B345" alt="beta 0.5.8">
  <img src="https://img.shields.io/badge/platforms-Android%20%C2%B7%20Windows%20%C2%B7%20Linux-444" alt="platforms">
  <img src="https://img.shields.io/badge/license-GPLv3-444" alt="GPLv3">
</p>

> **Beta.** Hush has not had an independent security review. Use it for everyday privacy, and do not rely on it where a leak could put someone in danger. See [Security](#security) and [Known limits](#known-limits).

## What it is

Hush is a messenger for Android, Windows and Linux that needs no account, no phone number and no server. Your identity is a key pair made on your device. Friends find each other by swapping invites, and every message travels directly between devices over Tor, so nobody in the middle sees who talks to whom from a central place.

- **Direct messages, groups and channels.** Groups run peer to peer (mesh) or through one member as a hub (star). Channels use a relay you host yourself, if you want one.
- **Friends, not strangers.** Paste an invite, preview the person's profile, then send a friend request. Until they accept, nothing but the request itself can reach them or you.
- **Profiles that feel like yours.** Animated or still picture and banner, a looping video effect, a profile wallpaper, animated avatar decorations (nine built in, or upload your own), two-colour profile themes, three card styles, fonts and name effects. Shared only with friends.
- **Your data stays on your device.** Chat history is stored encrypted, with per-chat auto-delete (1 hour, 1 day, 7 days or 30 days).
- **App lock, backup and restore.** Lock Hush with its own password, and move to a new device from an encrypted backup file.
- **Looks good, runs light.** Material 3 with twelve themes, including frosted glass and liquid glass in dark and light, all in one Themes panel. Soft glows, and a layout that adapts from phone to desktop. Type `/` in a chat for quick actions.
- **Stays current.** Each time you open Hush it asks the repository for a newer version, through Tor, and shows a pop-up with the release notes. A changelog lives in Settings.

## Download

Prebuilt packages are produced by GitHub Actions for every push to `main`:

| Platform | File |
| --- | --- |
| Android (arm64) | `hush-android-arm64.apk` |
| Windows (x64) | `hush-windows-x64.zip` |
| Linux (x64) | `hush-linux-x64.tar.gz` |

Open **Actions**, pick the latest successful run and download from **Artifacts**. Tagged releases (`v*`) also appear under **Releases**.

Linux needs libmpv for video effects: `sudo apt install libmpv2`.

## Getting started

1. **Create an account.** Choose an email and a long password (10 characters or more). They are combined into the key that encrypts your vault. The email is never sent anywhere. A forgotten password **cannot be recovered**.
2. **Wait for your address.** The home screen shows when your private Tor address is ready. The first start can take up to a minute.
3. **Swap invites.** Tap **My invite** and share the code or QR through a channel you trust.
4. **Add a friend.** Tap **Add friend**, paste their invite, check their profile card, and press **Send friend request**. They accept from the **Friends** tab.
5. **Verify the fingerprint** on their profile card by voice or in person. This is what protects you against someone swapping an invite on the way.
6. **Back up.** Open **You → Back up my data** and keep the file somewhere safe.

Both of you need to be online at the same time for the first connection and for a request to arrive.

### Sign-in options

Email and password always work. You can add a key file, a PIN, a duress PIN that opens an empty decoy vault, and fingerprint or face unlock. "Passkey" here means biometrics or a PIN guarding a key in the device's secure storage. It is not WebAuthn, because there is no server to check against.

### Backup and restore

A backup is one file (`.hbk`) holding your encrypted vault, history and profile pictures. It is already encrypted with your vault key, so it is useless without your email and password (and key file, if you use one). On a new or reinstalled device, tap **Restore from a backup** on the first screen, pick the file, then sign in with the same credentials. Your PIN, fingerprint and app lock are set up again on the new device. On Windows and Linux Hush also keeps a copy in `Documents/Hush`. Friends learn your new address the next time you connect.

### Quick actions

Type `/` in a chat to open a list of actions: send a file, set disappearing messages, invite someone to a group, show your invite, change the theme and more. Tap one, or use the arrow keys and Enter on desktop. Nothing has to be typed by hand, and a message that starts with `/` is sent as normal text.

### Updates

Hush looks at this repository's latest release every time it opens (over Tor, unless you turned Tor off) and shows a pop-up if there is a newer version. **Update** opens the download for your platform; **Skip this version** silences that one. You can turn the check off or run it by hand in **Settings**. Updates are installed by you, from the file you download. Compare it with the release on GitHub before you install.

## Security

| Area | What Hush does |
| --- | --- |
| Network | All traffic goes through Tor. Your address is an onion service, so you need no port forwarding and your IP is not exposed. Tor (Arti) is bundled in the app. |
| Direct links | Noise_XX handshake (X25519, ChaCha20-Poly1305, BLAKE2s), a fresh key for every connection (forward secrecy), signed by your long-term Ed25519 identity. Both sides authenticate. |
| Strangers | Anyone with your address can open a link, but only a friend request or a text-only profile card gets through. Messages, files and group invites from non-friends are dropped. At most 8 strangers at a time. |
| Groups and channels | XChaCha20-Poly1305 with per-message Ed25519 signatures and replay protection. |
| Vault | Identity, contacts and keys are sealed with XChaCha20-Poly1305. The key comes from email, password and optional key file through Argon2id. |
| History and media | Stored encrypted with keys derived from the vault key. Auto-delete is enforced on your device. |
| Profile media | Peer to peer only, from friends only, hash-checked, size-capped (picture 2 MB, banner 4 MB, effect 6 MB). Location and camera data is stripped before sending, and files are validated before use. |
| Files | Chunked, BLAKE2s-verified, names sanitised. |
| Update check | One small request to the GitHub API, sent through Tor so GitHub does not see your address. It sends no identifiers and nothing from your vault. |
| PIN and duress PIN | Bound to a secret in the device's secure storage, so a copied vault folder cannot be brute-forced offline. |
| App lock | A separate password, escalating delay after wrong guesses, and sign-out after 10 failures. It locks the screen, and does not add a second layer of encryption. |
| Code | Memory-safe Rust core with `#![forbid(unsafe_code)]`, size and rate limits, handshake timeouts, and filtering of control characters in remote text. |

### Known limits

- **Not audited.** "Very hard to break" is a goal, not a proof.
- **Both of you must be online.** There is no server to hold messages, so a first connection needs both devices open with Tor ready (the home card says "You are reachable"). The first start can take a few minutes while your onion address is published. If Tor will not start, the card shows why and a Try again button; the details are in `tor/tor.log` in the app's data folder.
- **Tor onion hosting in Arti is experimental.** It lacks some denial-of-service and guard protections that classic Tor has.
- **Group and channel keys are shared and static.** There is no per-message forward secrecy, and removing a member needs a new group or passcode. Direct chats have forward secrecy per connection.
- **Metadata.** A star hub or a relay you use sees who talks, when and how much, but not the content.
- **Both sides must be online** for a first connection. There is no store-and-forward server by design.
- **A phone that kills background apps** will drop your connections. Hush keeps a notification running on Android and asks for a battery exemption to help.
- **iOS and macOS** builds are not provided, because a bundled Tor process cannot run on iOS.
- **Backups are as strong as your password.** Anyone who gets the file can try to guess it offline, so use a long one.

Found a vulnerability? Please report it privately through the repository's **Security** tab instead of a public issue.

## Build from source

You need Flutter (stable), Rust (stable) and the Arti Tor program.

```sh
git clone https://github.com/Sub-2-Sabz/Hush.git
cd Hush/app
bash scripts/setup.sh            # creates the platform folders, icons and permissions
bash scripts/build_linux.sh      # or scripts/build_android.sh, scripts/build_windows.ps1
```

The scripts build the Rust core (`hush-ffi`), build Arti with onion-service support, and bundle both into the app. The same steps run in `.github/workflows/build.yml`; if a build complains about an unknown Arti feature, adjust `ARTI_FEATURES` at the top of that file. Linux also needs `libgtk-3-dev libsecret-1-dev libmpv-dev` and friends (see the workflow for the full list).

Run the Rust tests with `cargo test`.

## Project layout

| Path | What is in it |
| --- | --- |
| `app/` | The Flutter app (Material 3 UI, themes, profiles, lock screen, backup) |
| `hush-ffi/` | C interface the app uses to talk to the Rust core |
| `src/` | The Rust core: crypto, vault, networking over Tor, the chat engine, media checks, backup |
| `src/bin/hush/` | The chat engine the app drives (no terminal client) |
| `src/bin/hush-relay.rs` | Optional blind relay for channels (sees only ciphertext) |
| `.github/workflows/` | Cloud builds for Android, Windows and Linux |

### Run your own relay (optional)

Channels need a relay, and a relay is yours to run. It only ever sees ciphertext.

```sh
hush-relay init
hush-relay allow <client-id> alice
hush-relay channel add general
hush-relay run --tor
```

In the app, send `/server add home <relayID@host:7447>` and then `/join home general`. The first person creates a passcode, and others join with it.

## Roadmap

- Install updates inside the app (today it opens the download)
- Message notifications
- QR scanning for invites
- Profile pictures and effects for non-friend group members
- Independent security review

## Contributing

Issues and pull requests are welcome. Please keep changes small and focused, run `cargo test`, and describe how you tested UI changes on each platform. Security reports go through the private channel above.

## License

Hush is free software, released under the [GNU General Public License v3](LICENSE). Copyright (C) 2026 Quartz Development.

You may use, study, share and change it. If you share a modified version, you must share its source under the same license.
