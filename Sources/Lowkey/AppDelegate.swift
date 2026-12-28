import AppKit
import BobukCore
import BobukUI
import LowkeyCore

/// lowkey's unified log (subsystem: the bundle identifier).
enum Log {
    static let app = BobukLog.logger("app")
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var controller: AppController!
    private var controlPort: ControlPort?
    private var localEventMonitor: Any?
    private var beforeActivation: ToggleWindowOrder?

    func applicationWillFinishLaunching(_ notification: Notification) {
        controller = AppController()
        controlPort = ControlPort(controller: controller)
        if controlPort == nil { Log.app.error("local control port unavailable") }
        makeMainMenu().install()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        localEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            if event.type == .flagsChanged {
                self?.controller.setCommandHeld(event.modifierFlags.contains(.command))
            } else {
                self?.beforeActivation = nil
            }
            return event
        }
        #if DEBUG
        // Development builds: LOWKEY_DEBUG_OPEN=settings opens Settings for visual checks.
        if ProcessInfo.processInfo.environment["LOWKEY_DEBUG_OPEN"] == "settings" {
            controller.showSettings()
        }
        #endif
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let snapshot = ToggleWindowOrder.recentActivation(beforeActivation)
            beforeActivation = nil
            controller.handle(url: url, beforeActivation: snapshot)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        controller.allBrowsers.forEach { $0.savePlacement() }
    }

    func applicationWillBecomeActive(_ notification: Notification) {
        beforeActivation = ToggleWindowOrder()
    }

    func applicationDidResignActive(_ notification: Notification) {
        beforeActivation = nil
        controller.setCommandHeld(false)
    }

    /// A Dock click opens the address prompt even when a site window is visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        controller.showPromptFromDock()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Actions

    @objc func showSettings(_ sender: Any?) { controller.showSettings() }
    @objc func openLocation(_ sender: Any?) { controller.showPrompt(target: controller.currentBrowser, newWindow: false) }
    @objc func newWindow(_ sender: Any?) { controller.showPrompt(target: controller.currentBrowser, newWindow: true) }
    @objc func openInProfile(_ sender: Any?) {
        controller.showPrompt(target: controller.currentWebWindow, newWindow: false, inCurrentProfile: true)
    }

    /// Fallback for windows without their own handler (About panel and others).
    @objc func lowkeyCloseWindow(_ sender: Any?) { NSApp.keyWindow?.performClose(sender) }
    @objc func lowkeyCloseSite(_ sender: Any?) { NSApp.keyWindow?.performClose(sender) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openInProfile(_:)):
            return controller.currentWebWindow != nil
        case #selector(lowkeyCloseWindow(_:)):
            item.title = "Close Window"
            return NSApp.keyWindow != nil
        case #selector(lowkeyCloseSite(_:)):
            item.title = "Close Site"
            return false
        default:
            return true
        }
    }

    // MARK: Menu

    private func makeMainMenu() -> MainMenu {
        let menu = MainMenu(app: "lowkey", target: self, settings: #selector(showSettings(_:)))
        menu.file {
            $0.item("New Window…", #selector(newWindow(_:)), "n")
            $0.item("Open Location…", #selector(openLocation(_:)), "l")
            $0.item("Open Location in This Profile…", #selector(openInProfile(_:)), "l", [.command, .shift])
            $0.line()
            $0.pass("Hide Window", #selector(LowkeyActions.lowkeyCloseWindow(_:)), "w")
            $0.pass("Close Site", #selector(LowkeyActions.lowkeyCloseSite(_:)), "w", [.command, .shift])
        }
        menu.edit()
        menu.view {
            $0.pass("Reload Page", #selector(LowkeyActions.lowkeyReload(_:)), "r")
            $0.pass("Save as PDF…", #selector(LowkeyActions.lowkeySavePDF(_:)), "s", [.command, .shift])
            $0.line()
            $0.pass("Back", #selector(LowkeyActions.lowkeyBack(_:)), "[")
            $0.pass("Forward", #selector(LowkeyActions.lowkeyForward(_:)), "]")
            $0.pass("Start Page", #selector(LowkeyActions.lowkeyStart(_:)), "h", [.command, .shift])
            $0.line()
            $0.pass("Actual Size", #selector(LowkeyActions.lowkeyActualSize(_:)), "0")
            $0.pass("Zoom In", #selector(LowkeyActions.lowkeyZoomIn(_:)), "=")
            $0.pass("Zoom Out", #selector(LowkeyActions.lowkeyZoomOut(_:)), "-")
            $0.line()
            $0.pass("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        }
        let window = menu.window()
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return menu
    }
}
