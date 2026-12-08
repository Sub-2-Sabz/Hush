#!/usr/bin/env bash
# macOS + Xcode only.  rustup target add aarch64-apple-ios aarch64-apple-ios-sim
set -e
cd "$(dirname "$0")/../.."
cargo build --release -p hush_ffi --target aarch64-apple-ios
mkdir -p app/ios/native && cp target/aarch64-apple-ios/release/libhush_core.a app/ios/native/
echo "In Xcode: Runner > Build Settings > Other Linker Flags, add:  -force_load \$(PROJECT_DIR)/native/libhush_core.a"
echo "Then: cd app && flutter build ios --release"
