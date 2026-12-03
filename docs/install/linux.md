# Linux: build & install

## Build requirements (one time)

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libsqlite3-dev

# Flutter SDK (skip if `flutter --version` already works)
sudo snap install flutter --classic
flutter doctor                        # first run downloads the SDK; check the Linux toolchain is ✓

flutter config --enable-linux-desktop
```

All commands below use relative paths, so open the terminal **inside the
project folder** (the one containing `pubspec.yaml`) and run them from there:

```bash
flutter pub get
```

## Build and run

**Quit the running app first.** Universal Print stays alive in the background
(it starts at login and closing the window only hides it) and allows a single
instance, so starting a new build only brings the **old running one** to the
front — your changes do not show up. Quit it with **Menu → Quit Universal
Print** in the app, or with the `pkill` line below.

```bash
pkill -f 'bundle/universal_print'     # quit the running app (debug or release)
flutter run -d linux                  # debug, hot reload

flutter build linux --release
# → build/linux/x64/release/bundle/universal_print   (run this file)

./build/linux/x64/release/bundle/universal_print
```

Check which build is running with
`ps -o lstart,cmd -C universal_print`: a start time older than the binary
(`ls -l build/linux/x64/release/bundle/universal_print`) means you are looking
at the old one.

To install it on another PC, copy the **whole `bundle/` folder**, not just the
binary, because the `lib/` and `data/` folders next to it are required.

```bash
tar -czf universal_print-linux-x64.tar.gz -C build/linux/x64/release bundle
```

The target PC needs `libgtk-3-0`, `libsqlite3-0`, and a Bangla font for Bangla
receipts (`sudo apt install fonts-noto-core` or `fonts-beng`).

## USB printer permission

USB printers appear as `/dev/usb/lp0`, `/dev/usb/lp1`, … and belong to the
`lp` group, so by default the app gets *"No permission for /dev/usb/lp0"*. Fix it
once with **one** of these:

```bash
# A) recommended: works immediately, no logout
sudo ./linux/setup-usb-permission.sh

# B) or join the lp group, then log out and back in
sudo usermod -aG lp $USER
```

Check with `ls -l /dev/usb/`. When you pick a USB printer, the app reads its
IEEE 1284 ID and **auto-detects** whether it is a receipt (ESC/POS) or label
(TSPL) printer, and its dpi.

## Bluetooth on Linux

Pair the printer in the system Bluetooth settings first. The app then lists
paired devices through BlueZ and prints over RFCOMM channel 1, which almost
every SPP printer uses. BlueZ must be running:

```bash
sudo systemctl enable --now bluetooth
```

## Notes

- Data is stored in `~/.local/share/universal_print/universal_print.db`.
- The app prefers X11/XWayland, because GTK 3 on some new GNOME versions
  crashes on Wayland. Force Wayland with `GDK_BACKEND=wayland` if you want it.

