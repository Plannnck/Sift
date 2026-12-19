import AppKit
import SwiftUI

@main
@MainActor
struct SiftApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = MenuController()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class MenuController: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let model = Model()
    private let popover = NSPopover()
    private var status: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if CommandLine.arguments.contains("--preview") {
            Preview.render(model)
            NSApp.terminate(nil)
            return
        }
        #endif
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = status.button else { return }
        let icon = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Sift")
        icon?.isTemplate = true
        button.image = icon
        button.toolTip = "Sift • Mac cleanup and health"
        button.target = self
        button.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        popover.animates = false
        let panel = NSHostingController(rootView: Panel(model: model))
        popover.contentViewController = panel
        popover.contentSize = NSSize(width: Panel.width, height: Panel.height)
        // Stay quiet when registered as a login item.
        if model.login != .enabled {
            DispatchQueue.main.async { self.show() }
        }
    }

    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) } else { show() }
    }

    private func show() {
        guard let button = status?.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { show() }
        return true
    }
    func popoverDidShow(_ notification: Notification) { model.visible(true) }
    func popoverDidClose(_ notification: Notification) { model.visible(false) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.busy ? .terminateCancel : .terminateNow
    }
}
