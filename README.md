# Universal Printer

Android, Linux and Windows app that receives print jobs from other software (POS, ERP, web apps)
and prints directly — no preview — to thermal/POS printers over Bluetooth,
Wi-Fi/LAN or USB. See `txt` for the full roadmap.

## Download

Latest release: **[Releases → latest](https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest)**

| File | For |
|---|---|
| [universal-printer.apk](https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest/download/universal-printer.apk) | Android, any phone (recommended) |
| [universal-printer-arm64.apk](https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest/download/universal-printer-arm64.apk) | Android, modern 64-bit phones (smaller) |
| [universal-printer-armv7.apk](https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest/download/universal-printer-armv7.apk) | Android, old 32-bit phones |
| [universal-printer-windows-x64.zip](https://github.com/mdsazzad0002/Universal-Printer-Driver/releases/latest/download/universal-printer-windows-x64.zip) | Windows 10/11, portable |

These links always point to the newest version. On Android, allow *Install
unknown apps* for your browser the first time.

## MVP status (v1.0)

| Feature | Status |
|---|---|
| Bluetooth Classic (SPP) printers | ✅ Android: native Kotlin bridge, socket cached + auto reconnect · Linux: BlueZ + RFCOMM |
| USB printers | ✅ Android: USB OTG (Kotlin USB Host API) · Linux: `/dev/usb/lp*` |
| Linux desktop app | ✅ Wi-Fi/LAN, USB, Bluetooth (BlueZ), same API |
| Windows desktop app | ✅ Wi-Fi/LAN, installed printers (USB, RAW spooler), Bluetooth (COM port), same API |
| API token optional for same-device software | ✅ |
| Wi-Fi / LAN printers (raw TCP 9100) | ✅ |
| ESC/POS: text, bold, size, align, rows, separator, cut, cash drawer | ✅ |
| Cash drawer per printer: open on cash payments / every receipt, `open_drawer`, `POST /api/drawer` | ✅ |
| Label printers (TSPL: TSC, Xprinter label, HPRT, TD-series), 203/300 dpi, label width × height | ✅ |
| Live print feedback in the app (Printing… → printed / error + Retry) | ✅ |
| Barcode (CODE128), QR (native) | ✅ |
| Images (PNG/JPEG, dithered) | ✅ |
| Bangla / any Unicode text (rendered as raster) | ✅ |
| 58 mm / 80 mm paper | ✅ |
| Default printer, print queue, history, retry, duplicate prevention | ✅ |
| Local HTTP API with token auth | ✅ |
| Pairing (per-software tokens, approve in app) | ✅ |
| Routes: print type → printer, synced from software | ✅ |
| Paper width per printer / route / job, geometry exposed to software | ✅ |
| Batch printing (invoice + kitchen + bar in one call) | ✅ |
| Background service (API alive when app is closed, starts at boot) | ✅ Android: foreground service, Menu → *Run in background* |
| Android Intent integration (`action.PRINT`, Share → Universal Print) | ✅ see [docs/API.md](docs/API.md#android-intent-no-http) |
| Zebra / ZPL label printers | ✅ same elements as TSPL, 203/300 dpi |
| A4 / PDF (IPP, CUPS queues) | ✅ `document_type: "pdf"` to printers of type *A4 / PDF (IPP)* |
| Software picks the printer per print type over the API (`GET /api/printers`, `PUT /api/routes` + `printer_id`) | ✅ nothing to set in the app |

## Project layout

```
lib/
  core/escpos/        ESC/POS builder, document renderer, rasterizer (Bangla, images)
  core/connection/    Bluetooth, USB, TCP, IPP (A4 PDF), Windows spooler
  core/tspl/, zpl/    label printer renderers
  core/pdf/           test page for A4 printers
  data/               SQLite (sqflite) models and repositories
  core/ipp/, raster/  IPP server codec + HTTP, PWG / Apple raster decoder
  services/           printer store, clients & routes, print queue, local API server,
                      system_printer.dart (driverless IPP printer), os_printer_setup.dart
  ui/                 screens
android/app/src/main/kotlin/.../BluetoothBridge.kt   Bluetooth SPP
android/app/src/main/kotlin/.../UsbBridge.kt         USB OTG
android/app/src/main/kotlin/.../PrintEngine.kt       shared Flutter engine (UI, service, intents)
android/app/src/main/kotlin/.../PrintForegroundService.kt  background API
android/app/src/main/kotlin/.../PrintIntentActivity.kt     print from other apps
android/app/src/main/kotlin/.../UniversalPrintService.kt   Android system printer (print dialog)
linux/                                                Linux desktop runner
windows/                                              Windows desktop runner
```

## Run

```bash
flutter pub get
flutter test
flutter run            # on a real Android phone (Bluetooth needs real hardware)
```

1. Pair the printer in Android Bluetooth settings (or note its IP for Wi-Fi).
2. Printers → Add printer → choose device / enter IP → Test print.
3. Connect software: it pairs itself with `POST /api/pair` (approve it in the
   app), or copy the master token from the **Connect** tab.

## Build & install

Requirements on every platform: Flutter 3.47+ (Dart 3.13+). Each platform has
its own guide:

| Platform | Build on | Output | Status | Guide |
|---|---|---|---|---|
| Android | Linux / Windows / Mac | `.apk`, `.aab` | ✅ full | [docs/install/android.md](docs/install/android.md) |
| Linux | Linux | `bundle/` folder, `.tar.gz` | ✅ full | [docs/install/linux.md](docs/install/linux.md) |
| Windows | Windows | `setup.exe`, portable `.zip` | ✅ full | [docs/install/windows.md](docs/install/windows.md) |
| macOS | Mac + Xcode | `.app`, `.dmg` | ⚠️ runner not created yet; LAN + A4 only | [docs/install/macos.md](docs/install/macos.md) |
| iOS | Mac + Xcode | `.ipa` (TestFlight / App Store) | ⚠️ runner not created yet; LAN only, foreground only | [docs/install/ios.md](docs/install/ios.md) |

## Integration API

Full reference for software developers: **[docs/API.md](docs/API.md)**

In short: pair once (`POST /api/pair`, user taps *Allow*), declare your print
types (`PUT /api/routes`), let the user pick a printer per route in the app,
then print with `POST /api/print {"route": "kitchen", ...}`.
