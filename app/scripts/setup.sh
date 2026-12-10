#!/usr/bin/env bash
# Run once from hush/app after installing Flutter. Creates platform folders and wires in the Rust core + bundled Tor.
set -e
cd "$(dirname "$0")/.."
flutter create --project-name hush --org app.hush --platforms=android,ios,linux,windows,macos .
flutter pub get
dart run flutter_launcher_icons

# Windows: local_auth_windows still uses the deprecated /await coroutine flag, which is a hard
# error on newer MSVC (VS 2026+) — silence it since the plugin's own CMakeLists.txt isn't ours to edit
PUBCACHE="${PUB_CACHE:-$HOME/.pub-cache}"
if command -v cygpath >/dev/null 2>&1; then
  PUBCACHE="$(cygpath -u "$PUBCACHE")"
fi
find "$PUBCACHE" -path "*local_auth_windows*/windows/CMakeLists.txt" 2>/dev/null | while read -r f; do
  grep -q SILENCE_EXPERIMENTAL "$f" || sed -i \
    's#target_compile_options(${PLUGIN_NAME} PRIVATE /await)#target_compile_options(${PLUGIN_NAME} PRIVATE /await)\ntarget_compile_definitions(${PLUGIN_NAME} PRIVATE _SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)#' "$f"
done

# Android: internet + biometrics, FragmentActivity for local_auth, and extract native libs (libarti.so must be executable on disk)
M=android/app/src/main/AndroidManifest.xml
grep -q 'android.permission.INTERNET' $M || sed -i 's|<application|<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.USE_BIOMETRIC"/>\n    <application android:extractNativeLibs="true"|' $M
mkdir -p android/app/src/main/res/xml
RULES='<include domain="file" path="."/>
        <include domain="sharedpref" path="FlutterSharedPreferences.xml"/>
        <exclude domain="file" path="tor"/>
        <exclude domain="file" path="downloads"/>
        <exclude domain="file" path="decoy"/>
        <exclude domain="file" path="pin.json"/>
        <exclude domain="file" path="duress.json"/>
        <exclude domain="file" path="lock.json"/>'
printf '<?xml version="1.0" encoding="utf-8"?>\n<full-backup-content>\n        %s\n</full-backup-content>\n' "$RULES" > android/app/src/main/res/xml/hush_backup.xml
printf '<?xml version="1.0" encoding="utf-8"?>\n<data-extraction-rules>\n    <cloud-backup>\n        %s\n    </cloud-backup>\n    <device-transfer>\n        %s\n    </device-transfer>\n</data-extraction-rules>\n' "$RULES" "$RULES" > android/app/src/main/res/xml/hush_extract.xml
grep -q hush_backup $M || sed -i 's|<application|<application android:allowBackup="true" android:fullBackupContent="@xml/hush_backup" android:dataExtractionRules="@xml/hush_extract"|' $M
grep -q FOREGROUND_SERVICE_REMOTE_MESSAGING $M || sed -i 's|<application|<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\n    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_REMOTE_MESSAGING"/>\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>\n    <application|' $M
grep -q ForegroundService $M || sed -i 's|</application>|    <service android:name="com.pravera.flutter_foreground_task.service.ForegroundService" android:foregroundServiceType="remoteMessaging" android:exported="false"/>\n    </application>|' $M
for f in $(find android/app/src/main -name MainActivity.kt); do sed -i 's/FlutterActivity/FlutterFragmentActivity/g' $f; done
G=$(ls android/app/build.gradle.kts android/app/build.gradle 2>/dev/null | head -1)
if [ "${G##*.}" = "kts" ]; then
  grep -q useLegacyPackaging $G || printf '\nandroid { packaging { jniLibs { useLegacyPackaging = true } } }\n' >> $G
  sed -i 's/compileSdk = flutter.compileSdkVersion/compileSdk = 36/' $G
else
  grep -q useLegacyPackaging $G || printf '\nandroid { packagingOptions { jniLibs { useLegacyPackaging = true } } }\n' >> $G
  sed -i 's/compileSdkVersion flutter.compileSdkVersion/compileSdkVersion 36/' $G
fi

# Linux / Windows: ship the Rust library and the Tor program next to the app
mkdir -p native
if [ -f linux/CMakeLists.txt ] && ! grep -q hush_core linux/CMakeLists.txt; then
  {
    echo 'install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../native/libhush_core.so" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)'
    echo 'install(PROGRAMS "${CMAKE_CURRENT_SOURCE_DIR}/../native/arti" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)'
  } >> linux/CMakeLists.txt
fi
if [ -f windows/CMakeLists.txt ] && ! grep -q hush_core windows/CMakeLists.txt; then
  {
    echo 'install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../native/hush_core.dll" DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)'
    echo 'install(PROGRAMS "${CMAKE_CURRENT_SOURCE_DIR}/../native/arti.exe" DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)'
  } >> windows/CMakeLists.txt
fi
echo "Setup done."