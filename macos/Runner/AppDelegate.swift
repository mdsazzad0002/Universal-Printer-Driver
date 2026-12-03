import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // Like on Linux / Windows, the app keeps running when its window is closed:
  // the local API (:8765) and the IPP system printer must stay reachable for
  // POS apps. Quit with Cmd+Q or the app menu.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  // Clicking the Dock icon brings the hidden window back.
  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      for window in sender.windows where window is MainFlutterWindow {
        window.makeKeyAndOrderFront(self)
      }
      sender.activate(ignoringOtherApps: true)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
