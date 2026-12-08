# hush

Serverless end-to-end encrypted TUI chat in Rust. Direct chats, group chats (mesh or star), EFSSS file sharing, and an optional blind relay for Discord-style channels. Runs on Linux, Windows and Android (Termux).

## Build

Termux: `pkg install rust tor` then `cargo build --release`
Linux: `apt install tor` (optional, only for `--tor`), `cargo build --release`
Windows: install Rust; put the Tor Expert Bundle's `tor.exe` on PATH for `--tor`.

Binaries: `target/release/hush` (client), `target/release/hush-relay` (server).
The first build was NOT compiled in the authoring sandbox; fix any compiler errors you hit and report them.

## Run

    hush --lan                          # same Wi-Fi, auto-discovery
    hush --addr myip:7440               # direct internet (forward the port)
    hush --tor                          # internet via onion service, no port forwarding, hides IPs

First run asks for a vault passphrase (Argon2id, 64 MiB). Everything (identity, contacts, keys) is stored encrypted in `~/.hush/vault.bin`.

## Trust

1. Each user shows `/me` -> invite `ID@address`.
2. Exchange invites over a channel you trust, then `/add alice <invite>`.
3. Compare the fingerprint out-of-band (voice call, in person).
Only added contacts can connect to you; everyone else is dropped during the handshake.

## Commands

See `/help`. Highlights: `/dm`, `/group new <name> [star]`, `/group invite`, `/gjoin`, `/send <path>`, `/get <n>`, `/server add`, `/join <server> <chan> [passcode]`.

## Blind relay (own server)

    hush-relay init
    hush-relay allow <client-id> alice
    hush-relay channel add general
    hush-relay run [--tor]

Clients: `/server add home <relayID@host:7447>` then `/join home general` (creates a passcode; others join with it). The relay only sees ciphertext, an allowlist gates access, and files work through channels too.

## Security design

- Noise_XX (X25519, ChaChaPoly, BLAKE2s), fresh key per connection, signed by long-term Ed25519 identity; mutual auth; allowlist before any app data; forward secrecy per link.
- Padded frames, keepalives, size and rate limits, handshake timeouts and caps.
- Groups/channels: XChaCha20-Poly1305, per-message Ed25519 signatures, replay de-dup.
- Files: chunked, BLAKE2s verified, sanitized names, saved to `~/.hush/downloads`.
- Terminal-injection filtering on all remote text; `#![forbid(unsafe_code)]`.

## Honest limits

- Group/channel keys are shared and static: no per-message forward secrecy, and removing a member needs a new group/passcode. Direct chats have forward secrecy per connection.
- Star host and relay see metadata (who talks, when, sizes).
- "Almost impossible to penetrate" is a goal, not a proof. This is unaudited; do not rely on it for life-critical secrecy without independent review.
