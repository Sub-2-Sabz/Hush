#!/usr/bin/env bash
# needs: rustup, cargo-ndk (cargo install cargo-ndk), Android SDK+NDK (ANDROID_NDK_HOME), Flutter
set -e
cd "$(dirname "$0")/../.."
rustup target add aarch64-linux-android
cargo ndk -t arm64-v8a -o app/android/app/src/main/jniLibs build --release -p hush_ffi
bash app/scripts/build_arti_android.sh
cd app && flutter build apk --release --target-platform android-arm64
echo "APK: app/build/app/outputs/flutter-apk/app-release.apk"
