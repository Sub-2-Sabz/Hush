#!/usr/bin/env bash
set -e
cd "$(dirname "$0")/../.."
cargo build --release -p hush_ffi
mkdir -p app/native && cp target/release/libhush_core.so app/native/
[ -f app/native/arti ] || { cargo install arti --locked --root target/arti --features "${ARTI_FEATURES:-onion-service-client,onion-service-service}" && cp target/arti/bin/arti app/native/; }
cd app && flutter build linux --release
echo "Run: app/build/linux/x64/release/bundle/hush"
