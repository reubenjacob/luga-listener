import Cocoa
import FlutterMacOS

#if canImport(Sparkle)
import Sparkle
#endif

class MainFlutterWindow: NSWindow {
  #if canImport(Sparkle)
  private var updater: SPUStandardUpdaterController?

  private func startUpdater() {
    guard let menu = NSApp.mainMenu?.items.first?.submenu else { return }
    let controller = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    updater = controller
    let item = NSMenuItem(title: "Check for Updates…",
                          action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
                          keyEquivalent: "")
    item.target = controller
    menu.insertItem(item, at: 1)
  }
  #endif
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.contentMinSize = NSSize(width: 800, height: 550)
    self.title = "Luga Listener"

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
    #if canImport(Sparkle)
    DispatchQueue.main.async { self.startUpdater() }
    #endif
  }
}
