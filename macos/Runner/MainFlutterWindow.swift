import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController
    self.title = "Universal Printer"
    self.minSize = NSSize(width: 420, height: 560)
    self.setContentSize(NSSize(width: 1200, height: 800))
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)

    self.delegate = self
    super.awakeFromNib()
  }

  // The close button only hides the window, so the Flutter engine (and the
  // print servers in it) keeps running. See AppDelegate.
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    self.orderOut(nil)
    return false
  }
}
