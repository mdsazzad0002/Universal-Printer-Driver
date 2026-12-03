# iOS (iPhone / iPad): build & install

> **Status: runner ready, not yet tested on a real device, and limited by iOS
> itself.** The `ios/` folder is in the repo (bundle ID
> `com.dengrweb.universalPrinter`). Read [iOS limits](#ios-limits) first: on iOS only
> **Wi-Fi / LAN printers** can work, and the local API stops when the app is
> in the background.

## Build requirements (one time)

iOS builds need **a Mac with Xcode**. There is no way to build them on Linux
or Windows.

1. **Xcode** (latest, from the App Store), plus an iOS Simulator or a real
   iPhone/iPad connected by USB:

   ```bash
   sudo xcodebuild -license accept
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   xcodebuild -downloadPlatform iOS
   ```

2. **CocoaPods**: `brew install cocoapods`.
3. **Flutter 3.47+**, then `flutter doctor` must show a green tick for *Xcode*.
4. An **Apple ID** for testing on your own device (free, the app expires after
   7 days), or an **Apple Developer account** ($99/year) for TestFlight, the
   App Store or ad-hoc installs.

## What the `ios/` runner already sets

All commands from here on use relative paths, so open the terminal **inside
the project folder** (the one containing `pubspec.yaml`) and run them from
there. In VS Code the terminal (`` Ctrl+` ``) already opens there; check with
`pwd`. *"No pubspec.yaml file found"* or *"No such file"* means you are in the
wrong folder.

- `ios/Runner/Info.plist` has the local-network permission
  (`NSLocalNetworkUsageDescription`, `NSBonjourServices` = `_ipp._tcp`).
  Without it iOS silently blocks the app from reaching printers on Wi-Fi.
- Bundle ID `com.dengrweb.universalPrinter`, app name *Universal Printer*.
  Apple IDs allow no `_`, so it differs from Android's
  `com.dengrweb.universal_printer`.
- *Share as system printer* is **off** by default on iOS (it stops when the
  app is in the background). It can be turned on in the app.

For signing, open `ios/Runner.xcworkspace` in Xcode → *Runner* →
*Signing & Capabilities* → pick your **Team**.

## Build and run

```bash
flutter pub get
flutter devices                       # the iPhone / simulator must be listed
flutter run -d <device-id>            # debug, hot reload

flutter build ios --release           # → build/ios/iphoneos/Runner.app
flutter build ipa --release           # → build/ios/ipa/*.ipa  (needs signing)
```

On the phone, the first time: *Settings → General → VPN & Device Management*
→ trust your developer certificate.

## Distribute

| Way | How |
|---|---|
| Your own device | `flutter run --release`, or Xcode → *Product → Run* |
| Testers | `flutter build ipa`, upload with Xcode *Organizer* or the **Transporter** app, then invite testers in **TestFlight** |
| App Store | Same upload, then submit for review in App Store Connect |
| Company devices | Ad-hoc `.ipa` (device UDIDs registered in the developer account) or Apple Business Manager / MDM |

There is no "download the .ipa and install it" for normal users like an APK on
Android.

## iOS limits

| Feature | iOS |
|---|---|
| Wi-Fi / LAN printers (TCP 9100) | ✅ possible (needs the local-network permission above) |
| A4 / AirPrint | ⚠️ not via CUPS. It would need a native `UIPrintInteractionController` bridge, which is not built |
| Bluetooth printers | ❌ iOS has no Bluetooth Classic SPP for normal apps (only MFi-certified printers, or BLE printers through a native plugin, not built) |
| USB printers | ❌ not available to iOS apps |
| Local HTTP API (`127.0.0.1:8765`) | ⚠️ works **only while the app is open**: iOS suspends it seconds after it goes to the background, so a POS app on the same iPad cannot print in the background |
| Background service / start at boot | ❌ not allowed on iOS |
| Android-style print intents | ❌ an iOS *Share extension* could do this, not built |

For an iPad POS, the practical setup is: a **LAN receipt printer**, with
Universal Print running on Android, Linux or Windows on the same network and
the iPad POS calling that device's API over Wi-Fi (`http://<ip>:8765`, turn on
*Allow other devices on Wi-Fi* in the app).

Data is stored in the app's own sandbox (`sqflite` default database folder).
