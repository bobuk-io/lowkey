import AppKit
import Network
import SwiftUI
import Testing
import WebKit
import LowkeyCore
@testable import Lowkey

/// No windows are shown, no real profiles/config are used, and no key presses are sent.
@MainActor @Suite(.serialized) struct ProfileLocationTests {
    private func fixture() throws -> (AppController, BrowserWindowController, URL) {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lowkey-profile-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppController(store: Store(configURL: folder.appendingPathComponent("config.json")))
        let browser = BrowserWindowController(kind: .ordinary,
                                              startURL: URL(string: "http://127.0.0.1:1/")!,
                                              dataStore: .nonPersistent(), app: app)
        return (app, browser, folder)
    }

    @Test func forcedLocationKeepsTheExactWebViewAndProfileAndIsOneShot() throws {
        let (app, browser, folder) = try fixture()
        defer { browser.close(); try? FileManager.default.removeItem(at: folder); withExtendedLifetime(app) {} }
        let webView = browser.webView
        let dataStore = webView.configuration.websiteDataStore
        let address = URL(string: "http://127.0.0.1:1/sign-in")!
        browser.loadInCurrentProfile(address)
        #expect(browser.webView === webView)
        #expect(browser.webView.configuration.websiteDataStore === dataStore)
        #expect(!browser.consumeProfileLocation(URL(string: "http://127.0.0.1:1/other")!))
        #expect(browser.consumeProfileLocation(address))
        #expect(!browser.consumeProfileLocation(address))
        #expect(app.ordinaryWindows.isEmpty)
        #expect(app.siteWindows.isEmpty)
        #expect(browser.popups.isEmpty)
    }

    @Test func savedSiteKeepsItsProfileAndRulesForAnExternalLocation() throws {
        let (app, unused, folder) = try fixture()
        defer { unused.close(); try? FileManager.default.removeItem(at: folder) }
        let site = Site(alias: "demo", startURL: "http://localhost:1/")
        var config = app.store.config
        config.sites = [site]
        #expect(app.store.update(config).isEmpty)
        let browser = BrowserWindowController(kind: .saved(site.id), startURL: site.url!,
                                              dataStore: .nonPersistent(), app: app)
        defer { browser.close(); NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name) }
        let dataStore = browser.webView.configuration.websiteDataStore
        let address = URL(string: "http://127.0.0.1:1/sign-in")!
        #expect(LinkPolicy.decide(linkTo: address, site: browser.site) == .openExternally)
        browser.loadInCurrentProfile(address)
        #expect(browser.consumeProfileLocation(address))
        #expect(browser.webView.configuration.websiteDataStore === dataStore)
        #expect(app.store.config.sites == [site])
        #expect(LinkPolicy.decide(linkTo: address, site: browser.site) == .openExternally)
        #expect(browser.popups.isEmpty)
        #expect(app.ordinaryWindows.isEmpty)
    }

    @Test func regularLoadClearsTheOverride() throws {
        let (app, browser, folder) = try fixture()
        defer { browser.close(); try? FileManager.default.removeItem(at: folder); withExtendedLifetime(app) {} }
        let address = URL(string: "http://127.0.0.1:1/sign-in")!
        browser.loadInCurrentProfile(address)
        browser.load(URL(string: "http://127.0.0.1:1/home")!)
        #expect(!browser.consumeProfileLocation(address))
    }

    @Test func missingTargetNeverFallsBackToAnotherProfile() throws {
        let (app, browser, folder) = try fixture()
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        #expect(app.submit("http://127.0.0.1:1/sign-in", target: nil, newWindow: true,
                           inCurrentProfile: true) != nil)
        #expect(app.ordinaryWindows.isEmpty)
        #expect(app.store.history.entries.isEmpty)
    }

    @Test func invalidLocationDoesNotLoadOrRecordAnything() throws {
        let (app, browser, folder) = try fixture()
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        #expect(app.submit("not a web address", target: browser, newWindow: false,
                           inCurrentProfile: true) != nil)
        #expect(browser.webView.url == nil)
        #expect(app.store.history.entries.isEmpty)
    }

    // MARK: The displayed result and the submission

    /// Two profiles on one domain with one title, one more site, nonpersistent stores and hidden windows.
    @MainActor private final class Bench {
        let folder: URL
        let app: AppController
        let work: Site
        let home: Site
        let notes: Site
        let ordinaryStore = WKWebsiteDataStore.nonPersistent()
        private(set) var savedStores: [UUID: WKWebsiteDataStore] = [:]
        private(set) var forwarded: [NSWindow] = []
        let panel: AddressPanel
        var popups: [PopupWindowController] = []

        init(base: String = "http://127.0.0.1:1") throws {
            _ = NSApplication.shared
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("lowkey-outcome-\(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            work = Site(alias: "work", title: "Mail", startURL: base + "/start")
            home = Site(alias: "home", title: "Mail", startURL: base + "/home")
            notes = Site(alias: "notes", title: "Notes", startURL: base + "/notes")
            let store = Store(configURL: folder.appendingPathComponent("config.json"))
            #expect(store.update(Config(sites: [work, home, notes])).isEmpty)
            app = AppController(store: store)
            panel = AddressPanel(app: app)
            panel.commandHeld = { false }
            panel.onAnnounce = { _ in }
            app.ordinaryDataStore = { [ordinaryStore] in ordinaryStore }
            app.savedDataStore = { [unowned self] id in
                let store = savedStores[id] ?? .nonPersistent()
                savedStores[id] = store
                return store
            }
            app.bringForward = { [unowned self] window, _ in forwarded.append(window) }
        }

        func close() {
            popups.forEach { $0.close() }
            app.allBrowsers.forEach { $0.close() }
            panel.close()
            for site in [work, home, notes] { NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name) }
            try? FileManager.default.removeItem(at: folder)
        }

        func popup(of owner: WebWindowController) -> PopupWindowController {
            let popup = PopupWindowController(configuration: owner.webView.configuration, owner: owner, features: nil,
                                              returnsToSite: false, app: app)
            owner.popups.append(popup)
            popups.append(popup)
            return popup
        }

        func ordinary() -> BrowserWindowController {
            app.openOrdinary(URL(string: "http://127.0.0.1:1/first")!)
            return app.ordinaryWindows.last!
        }

        var field: NSTextField {
            func find(_ view: NSView) -> NSTextField? {
                if let field = view as? NSTextField, field.isEditable { return field }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            return find(panel.contentView!)!
        }

        /// The results in the footer, with the keys.
        var shown: [String] {
            func find(_ view: NSView) -> NSHostingView<AddressFooter>? {
                view as? NSHostingView<AddressFooter> ?? view.subviews.lazy.compactMap { find($0) }.first
            }
            return find(panel.contentView!)!.rootView.hints.filter { $0.keys.contains("↩") }.map { "\($0.keys) \($0.action)" }
        }

        func shown(command: Bool) -> String {
            let line = shown.first { $0.split(separator: " ").contains(command ? "⌘↩" : "↩") } ?? ""
            return line.split(separator: " ").drop { $0.contains("↩") }.joined(separator: " ")
        }

        func press(command: Bool) {
            panel.commandHeld = { command }
            _ = panel.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }

        /// The profile of a web view by the identity of its WebKit store.
        func profileName(_ webView: WKWebView) -> String {
            let store = webView.configuration.websiteDataStore
            if store === ordinaryStore { return "shared ordinary profile" }
            guard let id = savedStores.first(where: { $0.value === store })?.key else { return "unknown store" }
            return id == notes.id ? "profile “Notes”" : "profile “Mail (\(id == work.id ? work.alias : home.alias))”"
        }
    }

    private enum Target: CaseIterable { case none, ordinary, saved, savedPopup, ordinaryPopup, nestedPopup, closed, closedPopup }

    /// Reads what really happened from the windows and compares it with the line that was on the screen.
    @Test(arguments: [false, true], [false, true]) func theFooterPromisesWhatReturnDoes(inProfile: Bool, command: Bool) async throws {
        let address = "http://127.0.0.1:1/typed"
        for target in Target.allCases {
            // An unopened alias, an address, and for the main targets an open alias and nothing usable.
            let main = [.none, .ordinary, .saved, .savedPopup].contains(target)
            for input in ["notes", address] + (main ? ["home", "no such thing"] : []) {
                await Task.yield() // Other suites share the main thread.
                let bench = try Bench()
                defer { bench.close() }
                let app = bench.app
                let home = input == "home" ? app.openSite(bench.home) : nil
                let window: WebWindowController?
                switch target {
                case .none: window = nil
                case .ordinary: window = bench.ordinary()
                case .saved: window = app.openSite(bench.work)
                case .savedPopup: window = bench.popup(of: try #require(app.openSite(bench.work)))
                case .ordinaryPopup: window = bench.popup(of: bench.ordinary())
                case .nestedPopup: window = bench.popup(of: bench.popup(of: try #require(app.openSite(bench.work))))
                case .closed: window = bench.ordinary(); window?.close()
                case .closedPopup: window = bench.popup(of: try #require(app.openSite(bench.work))); window?.close()
                }
                let case_ = "\(target) \(input) inProfile=\(inProfile) command=\(command)"
                bench.panel.configure(target: window, newWindow: false, prefill: input, message: nil, inCurrentProfile: inProfile)
                let promised = bench.shown(command: command)
                let webViews = (app.allBrowsers + (window.map { [$0] } ?? [])).map(\.webView)
                let stores = webViews.map(\.configuration.websiteDataStore)
                let saved = app.siteWindows, ordinary = app.ordinaryWindows, before = window?.webView.url
                let homePage = home?.webView.url, history = app.store.history.entries, forwarded = bench.forwarded.count

                bench.press(command: command)

                let newSaved = app.siteWindows.filter { saved[$0.key] == nil }.values.first
                let newOrdinary = app.ordinaryWindows.first { window in !ordinary.contains { $0 === window } }
                let loadedHere = window != nil && window?.webView.url != before
                let front = bench.forwarded.dropFirst(forwarded)
                let actual: String
                if let newSaved {
                    actual = "open the site window · " + bench.profileName(newSaved.webView)
                    #expect(front.last === newSaved.window, "\(case_)")
                } else if let newOrdinary {
                    actual = "open a new window · " + bench.profileName(newOrdinary.webView)
                    #expect(newOrdinary.webView.url?.absoluteString == address, "\(case_)")
                } else if loadedHere, let window {
                    actual = (inProfile ? "load in this window · " : "replace this page · ") + bench.profileName(window.webView)
                    let url = try #require(window.webView.url)
                    #expect(front.last === window.window, "\(case_)")
                    // One navigation only, and only with ⇧⌘L.
                    #expect(window.consumeProfileLocation(url) == inProfile, "\(case_)")
                    #expect(!window.consumeProfileLocation(url), "\(case_)")
                } else if let window = front.last?.windowController as? BrowserWindowController {
                    actual = "show the open window · " + bench.profileName(window.webView)
                    #expect(window === home && window.webView.url == homePage, "\(case_)")
                } else {
                    actual = "nothing opens"
                    #expect(app.store.history.entries == history && front.isEmpty, "\(case_)")
                }
                if actual == "nothing opens" { #expect(promised.hasPrefix("nothing opens: "), "\(case_): \(promised)") }
                else { #expect(promised == actual, "\(case_)") }

                #expect(app.allBrowsers.count - saved.count - ordinary.count == (newSaved == nil && newOrdinary == nil ? 0 : 1), "\(case_)")
                for (webView, store) in zip(webViews, stores) { #expect(webView.configuration.websiteDataStore === store, "\(case_)") }
                if inProfile {
                    #expect(newSaved == nil && newOrdinary == nil, "\(case_)")
                    #expect(loadedHere == (![.none, .closed, .closedPopup].contains(target) && input != "no such thing"), "\(case_)")
                }
                #expect(app.store.config.sites == [bench.work, bench.home, bench.notes])
            }
        }
    }

    @Test func aResultNeverOutlivesItsWindows() throws {
        let bench = try Bench()
        defer { bench.close() }
        let app = bench.app
        bench.panel.configure(target: nil, newWindow: false, prefill: "work", message: nil)
        #expect(bench.shown == ["↩ ⌘↩ open the site window · profile “Mail (work)”"])
        let work = try #require(app.openSite(bench.work))
        #expect(bench.shown == ["↩ ⌘↩ show the open window · profile “Mail (work)”"])
        work.hide()
        #expect(bench.shown == ["↩ ⌘↩ show the open window · profile “Mail (work)”"])

        let popup = bench.popup(of: work)
        bench.panel.configure(target: popup, newWindow: false, prefill: "notes", message: nil, inCurrentProfile: true)
        #expect(bench.shown == ["↩ ⌘↩ load in this window · profile “Mail (work)”"])
        // A new title of the other profile makes the alias needless; the prompt follows.
        var config = app.store.config
        config.sites[1].title = "Private mail"
        #expect(app.store.update(config).isEmpty)
        #expect(bench.shown == ["↩ ⌘↩ load in this window · profile “Mail”"])
        work.close()
        #expect(popup.isClosed)
        #expect(bench.shown == ["↩ ⌘↩ nothing opens: the profile window is closed"])
        #expect(app.submit("notes", target: popup, newWindow: false, inCurrentProfile: true) == "The profile window is no longer open.")

        let ordinary = bench.ordinary()
        bench.panel.configure(target: ordinary, newWindow: false, prefill: "http://127.0.0.1:1/x", message: nil)
        #expect(bench.shown == ["↩ replace this page · shared ordinary profile", "⌘↩ open a new window · shared ordinary profile"])
        ordinary.close()
        #expect(bench.shown == ["↩ ⌘↩ open a new window · shared ordinary profile"])
        bench.panel.configure(target: nil, newWindow: true, prefill: "http://127.0.0.1:1/x", message: nil)
        #expect(bench.shown == ["↩ ⌘↩ open a new window · shared ordinary profile"])
    }

    /// Real pages and cookies: one address, three profiles, three sign-ins.
    @Test func eachPromisedProfileKeepsItsOwnSignIn() async throws {
        let server = try SignInSite()
        let base = try await server.start()
        let bench = try Bench(base: base)
        defer { bench.close(); server.stop() }
        let app = bench.app

        func text(_ window: WebWindowController, at path: String) async throws -> String {
            let deadline = ContinuousClock.now + .seconds(20)
            while ContinuousClock.now < deadline {
                if !window.webView.isLoading, window.webView.url?.absoluteString == base + path,
                   let text = try? await window.webView.evaluateJavaScript("document.body.innerText") as? String, !text.isEmpty {
                    return text
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("no page at \(path)")
            return ""
        }
        func submit(_ input: String, _ target: WebWindowController?, inProfile: Bool, command: Bool = false) -> String {
            bench.panel.configure(target: target, newWindow: false, prefill: input, message: nil, inCurrentProfile: inProfile)
            let promised = bench.shown(command: command)
            bench.press(command: command)
            return promised
        }

        #expect(submit("work", nil, inProfile: false) == "open the site window · profile “Mail (work)”")
        #expect(submit("home", nil, inProfile: false) == "open the site window · profile “Mail (home)”")
        let work = try #require(app.siteWindows[bench.work.id]), home = try #require(app.siteWindows[bench.home.id])
        #expect(try await text(work, at: "/start") == "signed out")
        #expect(try await text(home, at: "/home") == "signed out")
        _ = submit(base + "/start", nil, inProfile: false)
        let ordinary = try #require(app.ordinaryWindows.first)
        #expect(try await text(ordinary, at: "/start") == "signed out")
        for (window, name) in [(work, "anna"), (home, "boris"), (ordinary, "guest")] as [(WebWindowController, String)] {
            _ = submit(base + "/sign-in/" + name, window, inProfile: true)
            #expect(try await text(window, at: "/sign-in/" + name) == "welcome " + name)
        }

        // The alias of the other profile gives only its address, in both variants.
        for command in [false, true] {
            #expect(submit("home", work, inProfile: true, command: command) == "load in this window · profile “Mail (work)”")
            #expect(try await text(work, at: "/home") == "anna")
            _ = submit(base + "/notes", work, inProfile: true, command: command)
            #expect(try await text(work, at: "/notes") == "anna")
        }
        let popup = bench.popup(of: home)
        #expect(submit(base + "/notes", popup, inProfile: true) == "load in this window · profile “Mail (home)”")
        #expect(try await text(popup, at: "/notes") == "boris")

        // ⌘L from a saved window: a new ordinary window with the shared sign-in, and the saved pages stay.
        #expect(submit(base + "/notes", work, inProfile: false) == "open a new window · shared ordinary profile")
        let other = try #require(app.ordinaryWindows.last)
        #expect(other !== ordinary)
        #expect(try await text(other, at: "/notes") == "guest")
        #expect(submit(base + "/start", other, inProfile: false) == "replace this page · shared ordinary profile")
        #expect(try await text(other, at: "/start") == "guest")
        #expect(submit("home", other, inProfile: false, command: true) == "show the open window · profile “Mail (home)”")
        #expect(app.siteWindows[bench.home.id] === home)
        #expect(try await text(home, at: "/sign-in/boris") == "welcome boris")
        #expect(app.ordinaryWindows.count == 2)
    }

    /// `/sign-in/NAME` sets a cookie; every other page prints it.
    private final class SignInSite: @unchecked Sendable {
        private let listener: NWListener

        init() throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let lines = String(decoding: data ?? Data(), as: UTF8.self).components(separatedBy: "\r\n")
                    let path = lines[0].split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    var headers = ["HTTP/1.1 200 OK", "Content-Type: text/html", "Cache-Control: no-store", "Connection: close"]
                    var body = lines.first { $0.lowercased().hasPrefix("cookie:") }?.components(separatedBy: "demo=").last ?? "signed out"
                    if path.hasPrefix("/sign-in/") {
                        let name = String(path.dropFirst("/sign-in/".count))
                        headers.append("Set-Cookie: demo=\(name); Path=/")
                        body = "welcome " + name
                    }
                    headers.append("Content-Length: \(body.utf8.count)")
                    connection.send(content: Data((headers.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8),
                                    completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }

        func start() async throws -> String {
            listener.start(queue: .main)
            let deadline = ContinuousClock.now + .seconds(10)
            while (listener.port?.rawValue ?? 0) == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            return "http://127.0.0.1:\(try #require(listener.port?.rawValue))"
        }

        func stop() { listener.cancel() }
    }
}
