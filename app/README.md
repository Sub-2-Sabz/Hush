# Hush app

The Flutter (Material 3) front end for [Hush](../README.md), on top of the Rust core in `../hush-ffi`. Targets Android, Windows and Linux.

## Layout of `lib/`

| File | Purpose |
| --- | --- |
| `main.dart`, `auth.dart`, `lock.dart` | Start-up, sign-in and restore, app lock |
| `updater.dart`, `changelog.dart`, `version.dart` | Update check over Tor and the in-app changelog |
| `account.dart`, `backup.dart` | Local account state, backup and restore, background keep-alive |
| `core.dart` | Bridge to the Rust engine and the live session model |
| `home.dart`, `shell.dart`, `commands.dart` | Layout, chat screen, friends, `/` quick actions |
| `profile.dart`, `decor.dart` | Profiles, avatar decorations, wallpapers, profile themes, editor |
| `settings.dart`, `themes_page.dart`, `theme.dart`, `widgets.dart` | Settings, the Themes panel, twelve themes (classic, frosted and liquid glass), shared glow and glass widgets |

## Build

`cd app && bash scripts/setup.sh`, then `scripts/build_linux.sh`, `scripts/build_windows.ps1` or `scripts/build_android.sh`. GitHub Actions does the same on every push (`.github/workflows/build.yml`).

`setup.sh` also regenerates launcher icons from `assets/logo.png`. To change the app icon, replace that file (1024 x 1024 PNG).

## Tor

Tor (Arti) is bundled in the app package, so users install nothing. Onion hosting is on by default so friends can reach you. It can be turned off in Settings → Network.

## Releasing

Bump `version:` in `pubspec.yaml` and `kVersion` in `lib/version.dart`, then tag (`git tag v0.5.1 && git push --tags`). The workflow publishes a release; the update pop-up reads its notes. Keep the asset names containing `android`, `windows` and `linux`, because the app picks the download by those words.
