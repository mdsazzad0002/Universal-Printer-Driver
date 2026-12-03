# Android: build & install

Requirements: Flutter 3.47+ (Dart 3.13+). Android: Android SDK, Java 17.
Other platforms: see [docs/install](./).

All commands on this page use relative paths, so open the terminal **inside
the project folder** (the one containing `pubspec.yaml`) and run them from
there. In VS Code the terminal (`` Ctrl+` ``) already opens there; check with
`pwd`. *"No pubspec.yaml file found"* or *"No such file"* means you are in the
wrong folder.

```bash
flutter clean && flutter pub get    # fresh build

flutter devices                     # the phone must be listed (USB debugging on)
flutter run                         # debug on the phone, hot reload

flutter analyze                     # static checks
flutter test                        # unit + API flow tests

# Debug APK (for testing)
flutter build apk --debug
# → build/app/outputs/flutter-apk/app-debug.apk

# Release APK, one per CPU architecture (smaller files)
flutter build apk --release --split-per-abi
# → build/app/outputs/flutter-apk/app-arm64-v8a-release.apk   (most phones)
#   build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk (old 32-bit phones)

# Release APK, single universal file (all architectures)
flutter build apk --release

# Play Store bundle
flutter build appbundle --release
# → build/app/outputs/bundle/release/app-release.aab
```

Install on a connected phone (USB debugging on):

```bash
adb devices                                                        # phone must be listed
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

## Release signing

Release APKs are signed with `android/upload-keystore.jks`; its passwords are in
`android/key.properties`. Both files are **gitignored and must never be
committed**. Without them `flutter build apk --release` falls back to the debug
key, and phones then refuse to update an installed release build.

> **Back up both files** (password manager or an offline drive). If the keystore
> is lost, existing users cannot update: they must uninstall, which deletes the
> app's printers and settings.

`android/key.properties`:

```properties
storePassword=...
keyPassword=...
keyAlias=upload
storeFile=../upload-keystore.jks
```

Check which key an APK is signed with (needs Android build-tools):

```bash
apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
```

## Publishing a release

[.github/workflows/android.yml](../../.github/workflows/android.yml) builds the
signed APKs and attaches them to a GitHub Release. One-time setup, the two repo
secrets:

```bash
base64 -w0 android/upload-keystore.jks | gh secret set ANDROID_KEYSTORE_BASE64
gh secret set ANDROID_KEY_PROPERTIES < android/key.properties
```

Then for each release, bump `version:` in `pubspec.yaml` and push a tag:

```bash
git tag v1.0.1 && git push origin v1.0.1
```

Users always get the newest file from
`https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest/download/universal-printer.apk`.
