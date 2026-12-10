import AppKit
import StatsCore
import SwiftUI

/// UI layer: the Network Activity window (docs/kb/product-spec.md section 12).
/// While it is open, per-app network tracking runs.
@MainActor
final class NetworkWindowController: NSObject, NSWindowDelegate {
    static let title = "Network Activity"

    private let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func applyAppearance() { window?.appearance = model.nsAppearance }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: NetworkActivityView().environment(model))
            let w = NSWindow(contentViewController: host)
            w.title = NetworkWindowController.title
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.isReleasedWhenClosed = false
            w.setContentSize(NSSize(width: 860, height: 600))
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("NetworkActivity")
            window = w
        }
        window?.appearance = model.nsAppearance
        model.setNetworkWindowOpen(true)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Closing stops the window's reason to track. A window minimized to the Dock still counts as open.
    func windowWillClose(_ notification: Notification) {
        model.setNetworkWindowOpen(false)
    }
}
