#!/usr/bin/env bash
# Builds the Tor program (Arti) for Android arm64 and stores it as libarti.so so Android extracts it as an executable.
set -e
cd "$(dirname "$0")/../.."
NDK="${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME}"
TC="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
export CC_aarch64_linux_android="$TC/aarch64-linux-android24-clang"
export AR_aarch64_linux_android="$TC/llvm-ar"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$CC_aarch64_linux_android"
FEATURES="${ARTI_FEATURES_ANDROID:-tokio,rustls,compression,static-sqlite,onion-service-client,onion-service-service}"
rustup target add aarch64-linux-android
cargo install arti --locked --target aarch64-linux-android --root target/arti-android --no-default-features --features "$FEATURES"
mkdir -p app/android/app/src/main/jniLibs/arm64-v8a
cp target/arti-android/bin/arti app/android/app/src/main/jniLibs/arm64-v8a/libarti.so
