import AppKit
import LowkeyCore
import WebKit

/// Configuration and input history on disk.
/// `LOWKEY_CONFIG=/tmp/x.json` moves both files for manual checks (history: `/tmp/x.json.history.json`).
@MainActor final class Store: ObservableObject {
    @Published private(set) var config: Config
    @Published private(set) var history: InputHistory
    /// The last load or save problem, shown in Settings.
    @Published var problem: String?

    /// After a saved change of the configuration.
    var onUpdate: (@MainActor () -> Void)?

    let configURL: URL
    let historyURL: URL

    init(configURL customConfigURL: URL? = nil) {
        let environment = ProcessInfo.processInfo.environment
        if let customConfigURL {
            configURL = customConfigURL
            historyURL = URL(fileURLWithPath: customConfigURL.path + ".history.json")
        } else if let path = environment["LOWKEY_CONFIG"], !path.isEmpty {
            configURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            historyURL = URL(fileURLWithPath: configURL.path + ".history.json")
        } else {
            let home = FileManager.default.homeDirectoryForCurrentUser
            configURL = home.appending(path: ".config/lowkey/config.json")
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            historyURL = support.appending(path: "Lowkey/history.json")
        }
        do {
            config = try Config.load(from: configURL)
        } catch {
            config = Config()
            problem = "Can’t read \(configURL.path): \(error.localizedDescription). lowkey will not overwrite it until you change a setting."
        }
        history = InputHistory.load(from: historyURL)
    }

    /// Saves a valid configuration. Returns the problems that block saving.
    @discardableResult func update(_ new: Config) -> [String] {
        let problems = new.problems()
        guard problems.isEmpty else { return problems }
        guard new != config else { return [] }
        do {
            try new.save(to: configURL)
            config = new
            problem = nil
            onUpdate?()
        } catch {
            problem = "Can’t save settings: \(error.localizedDescription)"
            return [problem!]
        }
        return []
    }

    func record(_ text: String) {
        history.record(text)
        saveHistory()
    }

    func removeHistory(_ text: String) {
        history.remove(text)
        saveHistory()
    }

    func clearHistory() {
        history.clear()
        saveHistory()
    }

    private func saveHistory() {
        do { try history.save(to: historyURL) } catch { Log.app.error("can’t save history: \(error.localizedDescription, privacy: .public)") }
    }
}

/// Owns the windows and runs commands from deep links, menus and the address prompt.
@MainActor final class AppController {
    let store: Store
    private(set) var siteWindows: [UUID: BrowserWindowController] = [:]
    private(set) var ordinaryWindows: [BrowserWindowController] = []
    private lazy var prompt = AddressPanel(app: self)
    private var settings: SettingsWindowController?
    private(set) var commandHeld = false

    /// The address prompt, once there is one; it shows its result again after each change of a window or a site.
    weak var addressPanel: AddressPanel?

    /// Website data of new windows. Tests use nonpersistent stores.
    var ordinaryDataStore: @MainActor () -> WKWebsiteDataStore = { .default() }
    var savedDataStore: @MainActor (UUID) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: $0) }
    /// Puts a window on the screen. Tests keep their windows hidden.
    var bringForward: @MainActor (NSWindow, _ activating: Bool) -> Void = { window, activating in
        window.makeKeyAndOrderFront(nil)
        if activating { NSApp.activate() }
    }

    init(store: Store? = nil) {
        self.store = store ?? Store()
        ThemeCenter.shared.appearance = self.store.config.appearance
        self.store.onUpdate = { [weak self] in self?.addressContextChanged() }
    }

    var allBrowsers: [BrowserWindowController] { Array(siteWindows.values) + ordinaryWindows }

    /// The site window the user works in, if any.
    var currentBrowser: BrowserWindowController? {
        if let controller = NSApp.keyWindow?.windowController as? BrowserWindowController { return controller }
        if let controller = NSApp.mainWindow?.windowController as? BrowserWindowController { return controller }
        return nil
    }

    /// Includes sign-in/popup windows: the shortcut must use the profile in front.
    var currentWebWindow: WebWindowController? {
        (NSApp.keyWindow?.windowController as? WebWindowController)
            ?? (NSApp.mainWindow?.windowController as? WebWindowController)
    }

    // MARK: Deep links

    func handle(url: URL, beforeActivation: ToggleWindowOrder? = nil) {
        switch DeepLink.parse(url) {
        case .success(.prompt):
            showPrompt(target: currentBrowser, newWindow: false)
        case .success(.site(let alias, let command)):
            if alias == "*", command == .toggle {
                toggleSavedWindows()
                return
            }
            guard let site = store.config.site(alias: alias) else {
                showPrompt(target: currentBrowser, newWindow: false, prefill: alias,
                           message: "No site named “\(alias)”. Add it in Settings (⌘,).")
                return
            }
            run(command, on: site, beforeActivation: beforeActivation)
        case .failure(.unknownCommand(let name)):
            let known = SiteCommand.allCases.map(\.rawValue).joined(separator: ", ")
            showPrompt(target: currentBrowser, newWindow: false, message: "Unknown command “\(name)”. Use: \(known).")
        case .failure(.notLowkey):
            break
        }
    }

    /// The sites that have a script that runs: the id is there from the start of `PageJS.run` until it returns,
    /// also after `timed out`, while the script continues. The flag is for one site: a script of another site
    /// can run in the same time.
    private var scriptRunningSites: Set<UUID> = []

    /// Unlike a URL open, the CLI request hasn't activated lowkey. Reply only after
    /// ordering the window so the caller may request activation without raising a stale key window.
    func handle(_ request: ControlRequest) async -> String {
        guard let site = store.config.site(alias: request.alias) else { return "unknown site" }
        // `js` calls run one at a time for one site, and the script of a `busy` call never runs: another script
        // of that site runs. The check needs the site, thus it comes after `unknown site`. A request whose time
        // is over never comes here: the port answers `timed out` before (`ControlRequest.appDeadline`).
        if request.usesScriptPort, scriptRunningSites.contains(site.id) { return "busy" }
        switch request.command {
        case .page(.status, let args):
            let browser = siteWindows[site.id], window = browser?.window
            let status = WindowStatus(alias: site.alias, open: window != nil, visible: window?.isVisible == true,
                                      minimized: window?.isMiniaturized == true, focused: NSApp.isActive && window?.isKeyWindow == true,
                                      loading: browser?.webView.isLoading == true)
            return "output:" + status.output(json: args == ["--json"])
        case .page(.navigate, let args):
            guard args.count == 1 else { return "invalid" }
            let url: URL
            switch PageNavigation.target(args[0], site: site) {
            case .success(let target): url = target
            case .failure(let refusal): return refusal.rawValue
            }
            // Like `click`: an open window, hidden or not, and never shown or activated.
            guard let browser = siteWindows[site.id] else { return "window not open" }
            browser.navigate(to: url)
            return "ok"
        case .page(.read, let args):
            guard let browser = siteWindows[site.id] else { return "window not open" }
            // Never read the previous page.
            if browser.pendingDocument { return "pending" }
            if let failure = browser.navigationFailure { return failure.rawValue }
            return await PageRead.run(view: browser.webView, site: site, json: args == ["--json"],
                                      status: browser.documentStatus)
        case .page(.js, _), .page(.listFrames, _):
            guard site.ctlJsExecutionEnabled else { return "js disabled" }
            guard let browser = siteWindows[site.id] else { return "window not open" }
            // After a failed `navigate`, no page command acts on the page it left behind.
            if let failure = browser.navigationFailure { return failure.rawValue }
            // Nothing to do when the window already registers its frames; it makes sure the registry exists.
            browser.setFrameRegistration(true)
            if case .page(.listFrames, _) = request.command {
                return await PageJS.listFrames(json: request.jsonOutput, in: browser, site: site)
            }
            scriptRunningSites.insert(site.id)
            defer { scriptRunningSites.remove(site.id) }
            return await PageJS.run(code: request.scriptCode ?? "", frame: request.frameNumber, json: request.jsonOutput,
                                    in: browser, site: site)
        case .page(let command, let args):
            guard let browser = siteWindows[site.id], let url = site.url else { return "window not open" }
            if command == .wait && browser.pendingDocument { return "pending" }
            // After a failed `navigate`, no page command acts on the page it left behind.
            if let failure = browser.navigationFailure { return failure.rawValue }
            return await PageControls.run(command, args: args, view: browser.webView, site: url)
        case .click(let label):
            guard let browser = siteWindows[site.id], let url = site.url else { return "window not open" }
            guard !browser.webView.isLoading else { return "page loading" }
            if let failure = browser.navigationFailure { return failure.rawValue }
            return await PageClick.perform(in: browser.webView, startURL: url, label: label)
        case .upload(let name, let bytes, let field):
            guard let browser = siteWindows[site.id], let url = site.url else { return "window not open" }
            guard !browser.webView.isLoading else { return "page loading" }
            if let failure = browser.navigationFailure { return failure.rawValue }
            return await PageUpload.attach(in: browser.webView, startURL: url, name: name, bytes: bytes, field: field)
        case .window(let command):
            run(command, on: site, beforeActivation: nil)
            if command == .hide { return "ok" }
        }
        guard let window = siteWindows[site.id]?.window else { return "cannot open site" }
        return window.isVisible && !window.isMiniaturized ? "focus" : "ok"
    }

    private func run(_ command: SiteCommand, on site: Site, beforeActivation: ToggleWindowOrder?) {
        if let controller = siteWindows[site.id] {
            controller.perform(command, beforeActivation: beforeActivation)
            return
        }
        // hide/close on a site that is not open: nothing to do.
        guard command != .hide && command != .close else { return }
        let order = command == .toggle ? beforeActivation ?? ToggleWindowOrder() : nil
        if let window = openSite(site)?.window {
            order?.restoreBackgroundWindows(except: window)
        }
    }

    /// All existing saved-site windows move in one direction, rather than exchanging visibility.
    /// Unopened aliases and ordinary/default-profile windows are intentionally untouched.
    private func toggleSavedWindows() {
        let controllers = Array(siteWindows.values)
        let action = WindowToggle.groupAction(frontmostWindows: controllers.map {
            guard let window = $0.window else { return false }
            return NSApp.isActive && window.isKeyWindow && window.isVisible && !window.isMiniaturized
        })
        for controller in controllers {
            switch action {
            case .hide: controller.hide()
            case .show:
                if controller.window?.isMiniaturized == true { controller.window?.deminiaturize(nil) }
                controller.show()
            }
        }
    }

    // MARK: Windows

    @discardableResult func openSite(_ site: Site) -> BrowserWindowController? {
        if let controller = siteWindows[site.id] {
            controller.show()
            return controller
        }
        guard let url = site.url else { return nil }
        let controller = BrowserWindowController(kind: .saved(site.id), startURL: url,
                                                 dataStore: savedDataStore(site.id), app: self)
        register(controller)
        controller.load(url)
        controller.show()
        return controller
    }

    /// Makes `controller` the window of its saved site. A site window that is already open is replaced.
    func register(_ controller: BrowserWindowController) {
        guard case .saved(let id) = controller.kind else { return }
        siteWindows[id] = controller
        controller.updateCloseGlyph(commandHeld: commandHeld)
        addressContextChanged()
    }

    private func addressContextChanged() { addressPanel?.contextDidChange() }

    /// A setting of a site changed: each open site window gets or loses the registration of its frames.
    func siteSettingsDidChange() {
        for window in siteWindows.values {
            window.setFrameRegistration(window.site?.ctlJsExecutionEnabled == true)
        }
    }

    func openOrdinary(_ url: URL, near window: NSWindow? = nil) {
        let controller = BrowserWindowController(kind: .ordinary, startURL: url, dataStore: ordinaryDataStore(), app: self)
        ordinaryWindows.append(controller)
        addressContextChanged()
        controller.load(url)
        controller.show()
    }

    func windowDidClose(_ controller: WebWindowController) {
        defer { addressContextChanged() }
        guard let browser = controller as? BrowserWindowController else { return }
        if case .saved(let id) = browser.kind, siteWindows[id] === browser { siteWindows[id] = nil }
        ordinaryWindows.removeAll { $0 === browser }
    }

    func windowDidHide(_ controller: BrowserWindowController) {}

    func setCommandHeld(_ held: Bool) {
        guard held != commandHeld else { return }
        commandHeld = held
        for controller in siteWindows.values { controller.updateCloseGlyph(commandHeld: held) }
    }

    // MARK: Address prompt

    func showPromptFromDock() {
        if prompt.isVisible {
            prompt.makeKeyAndOrderFront(nil) // Preserve text and the original navigation target.
        } else {
            showPrompt(target: currentBrowser, newWindow: false)
        }
    }

    func showPrompt(target: WebWindowController?, newWindow: Bool, prefill: String? = nil,
                    message: String? = nil, inCurrentProfile: Bool = false) {
        prompt.show(target: target, newWindow: newWindow, prefill: prefill, message: message,
                    inCurrentProfile: inCurrentProfile)
    }

    /// What the prompt works on now, for `AddressOutcome`.
    func addressContext(target: WebWindowController?, inCurrentProfile: Bool) -> AddressContext {
        let target = target.flatMap { $0.isClosed || $0.window == nil ? nil : $0 }
        return AddressContext(mode: inCurrentProfile
                                ? .currentProfile(target?.profile)
                                : .location(ordinaryTarget: (target as? BrowserWindowController)?.kind == .ordinary),
                              openSites: Set(siteWindows.keys))
    }

    /// The result of `submit` with the same arguments.
    func addressOutcome(_ text: String, target: WebWindowController?, newWindow: Bool,
                        inCurrentProfile: Bool = false) -> AddressOutcome {
        AddressOutcome(text, newWindow: newWindow,
                       context: addressContext(target: target, inCurrentProfile: inCurrentProfile),
                       sites: store.config.sites)
    }

    /// Opens what the user typed. Returns an error message to show in the prompt.
    func submit(_ text: String, target: WebWindowController?, newWindow: Bool,
                inCurrentProfile: Bool = false) -> String? {
        switch addressOutcome(text, target: target, newWindow: newWindow, inCurrentProfile: inCurrentProfile) {
        case .showSite(let site), .openSite(let site):
            store.record(site.alias)
            openSite(site)
        case .replacePage(let url):
            store.record(url.absoluteString)
            target?.load(url)
            (target as? BrowserWindowController)?.show()
        case .newWindow(let url):
            // A typed address never replaces a saved site; it gets an ordinary window.
            store.record(url.absoluteString)
            openOrdinary(url, near: target?.window)
        case .loadHere(let url, _):
            store.record(url.absoluteString)
            target?.loadInCurrentProfile(url)
            if let window = target?.window { bringForward(window, false) }
        case .failure(let failure):
            return failure.message
        }
        return nil
    }

    // MARK: Settings

    func showSettings() {
        if settings == nil { settings = SettingsWindowController(app: self) }
        settings?.show()
    }

    func applyAppearance(_ appearance: AppearanceConfig) {
        ThemeCenter.shared.appearance = appearance
    }

    /// Closes the window of a removed site and deletes its profile (cookies, storage, logins).
    func removeSiteData(_ id: UUID) {
        siteWindows[id]?.window?.close()
        siteWindows[id] = nil
        // Give WebKit a moment to release the store of the closed window.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
            } catch {
                Log.app.error("can’t remove the profile of a deleted site: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
