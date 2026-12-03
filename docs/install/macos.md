# macOS: build & install

> **Status: runner ready, not yet tested on a real Mac.** The `macos/` folder is
> in the repo (bundle ID `com.dengrweb.universalPrinter`). The Dart code handles
> macOS for the database, the CUPS / A4 printer setup and the driver list.
> Bluetooth, USB and *start at login* are **not** built for macOS yet (see
> [What works](#what-works-on-macos)).

## Build requirements (one time)

macOS builds must be made **on a Mac** (Flutter cannot cross-compile from
Linux or Windows).

1. **Xcode** (latest, from the App Store), then:

   ```bash
   sudo xcodebuild -license accept
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   ```

2. **CocoaPods**: `brew install cocoapods` (or `sudo gem install cocoapods`).
3. **Flutter 3.47+**, then check it:

   ```bash
   flutter config --enable-macos-desktop
   flutter doctor            # "Xcode" must show a green tick
   ```

## What the `macos/` runner already sets

All commands from here on use relative paths, so open the terminal **inside
the project folder** (the one containing `pubspec.yaml`) and run them from
there. In VS Code the terminal (`` Ctrl+` ``) already opens there; check with
`pwd`. *"No pubspec.yaml file found"* or *"No such file"* means you are in the
wrong folder.

| File | Setting | Why |
|---|---|---|
| `macos/Runner/*.entitlements` | App Sandbox **off**, `network.server`, `network.client` | The app runs an HTTP server (8765) and an IPP printer (8631), talks to LAN printers, and calls `lpstat` / `lpadmin` / `lpoptions`. The sandbox blocks all of that. |
| `macos/Runner/Info.plist` | `NSLocalNetworkUsageDescription`, `NSBonjourServices` = `_ipp._tcp` | Local-network prompt, and the Bonjour type the shared IPP printer is announced under. |
| `macos/Runner/AppDelegate.swift`, `MainFlutterWindow.swift` | Closing the window only hides it; clicking the Dock icon shows it again | Like on Linux / Windows, the API and IPP printer keep running for POS apps. Quit with **Cmd+Q**. |
| `macos/Runner/Configs/AppInfo.xcconfig` | Bundle ID `com.dengrweb.universalPrinter` | Apple IDs allow no `_`, so it differs from Android's `com.dengrweb.universal_printer`. |

For signing, open `macos/Runner.xcworkspace` in Xcode → *Runner* →
*Signing & Capabilities* → pick your **Team**.

> Turning off the sandbox means the app **cannot go on the Mac App Store**.
> Ship it outside the store as a signed and notarized `.dmg` (below).

## Build and run

```bash
flutter pub get
pkill -f 'universal_print.app'        # quit the running app first (closing the window only hides it)
flutter run -d macos                  # debug, hot reload

flutter build macos --release
# → build/macos/Build/Products/Release/universal_print.app   (run this)

open build/macos/Build/Products/Release/universal_print.app
```

## Package (.dmg)

```bash
hdiutil create -volname "Universal Print" \
  -srcfolder build/macos/Build/Products/Release/universal_print.app \
  -ov -format UDZO build/universal_print-macos.dmg
```

### Signing and notarization (for other Macs)

Without it, Gatekeeper says *"universal_print can't be opened because Apple
cannot check it"*. For in-house use, the user can right-click the app →
**Open** → **Open** once. For public distribution you need an Apple Developer
account ($99/year) and a *Developer ID Application* certificate:

```bash
codesign --deep --force --options runtime --timestamp \
  --sign "Developer ID Application: YOUR NAME (TEAMID)" \
  build/macos/Build/Products/Release/universal_print.app

# build the .dmg (above), then:
xcrun notarytool submit build/universal_print-macos.dmg \
  --apple-id you@example.com --team-id TEAMID --password APP_SPECIFIC_PASSWORD --wait
xcrun stapler staple build/universal_print-macos.dmg
```

## What works on macOS

| Feature | macOS |
|---|---|
| Wi-Fi / LAN printers (TCP 9100) | ✅ |
| A4 / PDF printers (IPP, CUPS) | ✅ CUPS is built in |
| Local HTTP API (`127.0.0.1:8765`) | ✅ |
| Universal Print as a system printer (driverless IPP) | ✅ |
| USB printers | ❌ not built yet. Workaround: add the printer in *System Settings → Printers* and use it as an A4/IPP printer, or use a LAN printer |
| Bluetooth printers | ❌ not built yet (the Linux code uses BlueZ, Windows uses COM ports) |
| Start at login / keep running in background | ❌ not built yet. Add the app by hand in *System Settings → General → Login Items* |

Data is stored in `~/.local/share/universal_print/universal_print.db` (same
path logic as Linux, see `lib/data/database.dart`).
