# Hush app (Stage 1)

Flutter (Material 3) UI on top of the Rust core (`../hush-ffi`). Windows, Linux, Android, iOS/macOS.
Sign-in: email + password (always), optional key file, PIN, duress PIN (decoy vault), biometric / device unlock.
Chats: direct, group (mesh or star), your own blind-relay servers with channels, EFSSS file sharing.
Themes: Sun, Midnight, Daylight, Ocean, Forest, Rose, Violet, Graphite.

## Build on GitHub (recommended)
Push this folder to a repo. `.github/workflows/build.yml` builds Linux, Windows and Android (arm64) in the cloud.
- Every push to `main`: builds appear under Actions -> the run -> Artifacts.
- Tag `git tag v0.2.0 && git push --tags`: also publishes a GitHub Release with all downloads.
First run may need a small tweak (Arti feature names are set in the `env:` block of the workflow). Paste any error back.

## Build locally
`cd app && bash scripts/setup.sh`, then `scripts/build_linux.sh`, `scripts/build_windows.ps1` or `scripts/build_android.sh` (iOS/macOS: Mac only).

## Tor (nothing to install)
Tor (Arti) is bundled inside the app package. Default: outbound-only, so you can reach people who are reachable.
To be reachable yourself, switch on Settings -> Network -> "Receive connections via my onion address" and sign in again. Arti's onion hosting is experimental (no DoS protection or guard hardening yet).
iOS cannot run a bundled Tor process, so iOS has no built-in Tor.

## Honest notes
- Not compiled or run by the author (no Flutter/network in the build sandbox). Expect small fixes on first build; send errors back.
- "Passkey" here means device biometrics/PIN gating a hardware-backed key store, not WebAuthn (no server to verify against).
- Email is only mixed into your key. No account exists anywhere; a forgotten password cannot be recovered.
- Stage 2 (profiles, banners, video effects, fonts) and app lock are in 0.3. Not yet compiled by the author: expect to fix small things on first build and send the errors back.
