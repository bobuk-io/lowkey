import AppKit
import SwiftUI
import Testing
import LowkeyCore
import BobukUI
@testable import Lowkey

@Suite(.serialized) @MainActor
struct AddressPanelTests {
    @Test func sharedRowsKeepColumnsAlignedAndNavigationReturnsToTypedInput() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(configURL: root.appendingPathComponent("config.json"))
        let sites = [Site(alias: "HA", title: "Home Control", startURL: "https://home.example.test"),
                     Site(alias: "NOTES", title: "Project Notes", startURL: "https://notes.example.test")]
        #expect(store.update(Config(sites: sites)).isEmpty)
        store.record("https://example.com/demo")
        let app = AppController(store: store)
        let panel = AddressPanel(app: app)
        defer { panel.close() }
        let key = NSApp.keyWindow
        panel.configure(target: nil, newWindow: false, prefill: nil, message: nil)
        #expect(NSApp.keyWindow === key)
        #expect(!panel.isVisible)
        guard let content = panel.contentView else { Issue.record("Missing content"); return }
        func rows(_ view: NSView) -> [NSHostingView<SuggestionRow>] {
            if let row = view as? NSHostingView<SuggestionRow> { return [row] }
            return view.subviews.flatMap { rows($0) }
        }
        func fields(_ view: NSView) -> [NSTextField] {
            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { fields($0) }
        }
        let initial = rows(content)
        #expect(initial.map { $0.rootView.suggestion } == sites.map(Suggestion.site))
        #expect(initial.allSatisfy { !$0.rootView.selected })
        #expect(Set(initial.map { $0.rootView.badgeWidth }).count == 1)
        #expect(initial.allSatisfy { abs($0.frame.height - PickerMetrics.rowHeight) < 0.01 })
        #expect(Set(initial.map { $0.frame.width }).count == 1)
        #expect(abs(panel.frame.width - AddressPanel.width) < 0.01)
        let editable = fields(content).first { $0.isEditable }
        let field = try #require(editable)
        let editor = NSTextView()
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        #expect(rows(content).map { $0.rootView.selected } == [true, false])
        #expect(panel.control(field, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))))
        #expect(rows(content).allSatisfy { !$0.rootView.selected })
        #expect(app.allBrowsers.isEmpty)

        if let folder = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] {
            let output = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: output.appendingPathComponent("lowkey-address.png"))
        }

        func query(_ text: String) {
            field.stringValue = text
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        query("demo")
        #expect(rows(content).map { $0.rootView.suggestion } == [.history("https://example.com/demo")])
        query("")
        #expect(rows(content).map { $0.rootView.suggestion } == sites.map(Suggestion.site))
        query("demo")
        let history = try #require(rows(content).first { if case .history = $0.rootView.suggestion { return true }; return false })
        history.rootView.onRemove()
        #expect(rows(content).isEmpty)
        #expect(store.history.entries.isEmpty)
        #expect(store.config.sites == sites)
    }

    // MARK: The result in the footer

    /// A panel that is never shown, over a temporary configuration.
    @MainActor private final class Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app: AppController
        let panel: AddressPanel
        var spoken: [String] = []

        init(sites: [Site], history: [String] = [], textScale: Double = 1) {
            _ = NSApplication.shared
            let store = Store(configURL: root.appendingPathComponent("config.json"))
            #expect(store.update(Config(sites: sites)).isEmpty)
            history.reversed().forEach { store.record($0) }
            app = AppController(store: store)
            app.ordinaryDataStore = { .nonPersistent() }
            app.savedDataStore = { _ in .nonPersistent() }
            app.bringForward = { _, _ in }
            panel = AddressPanel(app: app, textScale: textScale)
            panel.commandHeld = { false }
            panel.onAnnounce = { [weak self] in self?.spoken.append($0) }
        }

        func close() {
            app.allBrowsers.forEach { $0.close() }
            for site in app.store.config.sites { NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name) }
            panel.close()
            try? FileManager.default.removeItem(at: root)
        }

        private func views<V: NSView>(_ type: V.Type, in view: NSView? = nil) -> [V] {
            let view = view ?? panel.contentView!
            return (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
        }
        var field: NSTextField { views(NSTextField.self).first { $0.isEditable }! }
        var rows: [NSHostingView<SuggestionRow>] { views(NSHostingView<SuggestionRow>.self) }
        var footer: NSHostingView<AddressFooter> { views(NSHostingView<AddressFooter>.self)[0] }
        var result: String {
            footer.rootView.hints.filter { $0.keys.contains("↩") }.map { "\($0.keys) \($0.action)" }.joined(separator: " | ")
        }

        func type(_ text: String) {
            field.stringValue = text
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        func press(_ selector: Selector) {
            #expect(panel.control(field, textView: NSTextView(), doCommandBy: selector))
        }
        func down() { press(#selector(NSResponder.moveDown(_:))) }
        func up() { press(#selector(NSResponder.moveUp(_:))) }
        func enter() { press(#selector(NSResponder.insertNewline(_:))) }
    }

    private static let mail = [Site(alias: "work", title: "Mail", startURL: "http://127.0.0.1:1/mail"),
                               Site(alias: "home", title: "Mail", startURL: "http://127.0.0.1:1/mail")]

    @Test func theResultFollowsTypingSelectionAndTheFallback() async {
        let old = "http://127.0.0.1:1/old"
        let new = "↩ ⌘↩ open a new window · shared ordinary profile"
        func site(_ alias: String) -> String { "↩ ⌘↩ open the site window · profile “Mail (\(alias))”" }
        /// Steps, the result on the screen, and what Return then records and opens.
        struct Case {
            let steps: @MainActor (Fixture) -> Void, result: String, submitted: String?
            init(_ steps: @escaping @MainActor (Fixture) -> Void, _ result: String, _ submitted: String?) {
                (self.steps, self.result, self.submitted) = (steps, result, submitted)
            }
        }
        let cases: [Case] = [
            Case({ _ in }, site("work"), "work"), // An empty field falls back to the first site.
            Case({ $0.type("home") }, site("home"), "home"),
            Case({ $0.type("127.0.0.1:1/new") }, new, "http://127.0.0.1:1/new"),
            Case({ $0.type("ol") }, new, old), // Not an address: the first suggestion.
            Case({ $0.type("zzz") }, "↩ ⌘↩ nothing opens: not a site alias or a web address", nil),
            Case({ $0.type("mail"); $0.down(); $0.down() }, site("home"), "home"),
            Case({ $0.type("127.0.0.1:1"); $0.down() }, site("work"), "work"), // A selection wins over a typed address.
            Case({ $0.type("127.0.0.1:1"); $0.down(); $0.up() }, new, "http://127.0.0.1:1"), // Back to the typed address.
            Case({ $0.type("127.0.0.1:1"); $0.down(); $0.type("home") }, site("home"), "home"), // Typing drops the selection.
            Case({ $0.type("home"); $0.type("") }, site("work"), "work"),
        ]
        for (index, step) in cases.enumerated() {
            await Task.yield()
            let fixture = Fixture(sites: Self.mail, history: [old])
            defer { fixture.close() }
            fixture.panel.configure(target: nil, newWindow: false, prefill: nil, message: nil)
            step.steps(fixture)
            #expect(fixture.result == step.result, "case \(index)")
            fixture.enter()
            let app = fixture.app
            if let submitted = step.submitted {
                #expect(app.store.history.entries.first == submitted, "case \(index)")
                if let site = Self.mail.first(where: { $0.alias == submitted }) {
                    #expect(Array(app.siteWindows.keys) == [site.id] && app.ordinaryWindows.isEmpty, "case \(index)")
                } else {
                    #expect(app.siteWindows.isEmpty && app.ordinaryWindows.count == 1, "case \(index)")
                    // WebKit may add a slash to a bare host.
                    #expect(app.ordinaryWindows.first?.webView.url?.absoluteString.hasPrefix(submitted) == true, "case \(index)")
                }
            } else {
                #expect(app.allBrowsers.isEmpty && app.store.history.entries == [old], "case \(index)")
                #expect(fixture.result == step.result, "case \(index)")
            }
        }
    }

    /// The real key events reach the panel's field editor; nothing is posted to the system.
    @Test func commandReturnReachesTheSubmission() throws {
        for command in [false, true] {
            let fixture = Fixture(sites: Self.mail)
            defer { fixture.close() }
            let address = URL(string: "http://127.0.0.1:1/first")!
            fixture.app.openOrdinary(address)
            let target = try #require(fixture.app.ordinaryWindows.first)
            let panel = fixture.panel
            panel.configure(target: target, newWindow: false, prefill: "http://127.0.0.1:1/next", message: nil)
            #expect(fixture.result == "↩ replace this page · shared ordinary profile | ⌘↩ open a new window · shared ordinary profile")
            #expect(panel.makeFirstResponder(fixture.field))
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
                                                      timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                                      characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            if !command || !panel.performKeyEquivalent(with: event) { fixture.field.currentEditor()?.keyDown(with: event) }
            #expect(fixture.app.ordinaryWindows.count == (command ? 2 : 1))
            #expect(fixture.app.ordinaryWindows.last?.webView.url?.path() == "/next")
            #expect(target.webView.url?.path() == (command ? "/first" : "/next"))
        }
    }

    @Test func voiceOverHearsTheLastResultAndTheSelectedRow() async {
        let fixture = Fixture(sites: Self.mail)
        defer { fixture.close() }
        fixture.panel.configure(target: nil, newWindow: false, prefill: nil, message: nil)
        /// Waits for the announcement itself: other suites share the main thread, so no deadline here.
        func heard() async -> [String] {
            await fixture.panel.announcement?.value
            defer { fixture.spoken = [] }
            return fixture.spoken
        }
        #expect(await heard() == ["Return or Command Return: open the site window, profile Mail, alias work"])
        for text in ["1", "127", "127.0.0.1", "127.0.0.1:1/a"] { fixture.type(text) }
        #expect(await heard() == ["Return or Command Return: open a new window, shared ordinary profile"])
        fixture.type("127.0.0.1:1/b") // The same result is not repeated.
        #expect(await heard() == [])
        fixture.type("mail")
        fixture.down()
        fixture.down()
        #expect(await heard() == ["Site HOME, Mail. Return or Command Return: open the site window, profile Mail, alias home"])
        fixture.type("zzz")
        #expect(await heard() == ["Return or Command Return: nothing opens: not a site alias or a web address"])
        fixture.enter()
        #expect(await heard() == ["“zzz” is not a site alias or a web address."])
    }

    /// SwiftUI builds its accessibility tree without a running assistive program only when asked.
    private func accessibility(_ view: some View, width: CGFloat) -> [NSObject] {
        let host = NSHostingView(rootView: view.environment(\.accessibilityEnabled, true))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func all(_ object: NSObject, _ depth: Int = 0) -> [NSObject] {
            let children = depth > 30 ? [] : value("accessibilityChildren", of: object) as? [NSObject] ?? []
            return [object] + children.flatMap { all($0, depth + 1) }
        }
        return withExtendedLifetime(window) { all(host) }
    }

    private func value(_ name: String, of object: NSObject) -> Any? {
        let selector = NSSelectorFromString(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    @Test func resultsAndRowsHaveAccessibleNamesInTheOrderOfTheFocus() throws {
        let fixture = Fixture(sites: Self.mail)
        defer { fixture.close() }
        let app = fixture.app
        app.openOrdinary(URL(string: "http://127.0.0.1:1/first")!)
        fixture.panel.configure(target: app.ordinaryWindows.first, newWindow: false, prefill: "127.0.0.1:1", message: nil)
        func labels(_ elements: [NSObject]) -> [String] { elements.compactMap { value("accessibilityLabel", of: $0) as? String }.filter { !$0.isEmpty } }
        let footer = labels(accessibility(fixture.footer.rootView, width: 560))
        #expect(footer.prefix(2) == ["Return: replace this page, shared ordinary profile",
                                     "Command Return: open a new window, shared ordinary profile"])
        #expect(footer.last == "Settings")
        fixture.down()
        let selected = fixture.rows.map { row -> Bool in
            let button = accessibility(row.rootView, width: 560).first {
                (value("accessibilityLabel", of: $0) as? String)?.hasPrefix("Site ") == true
            }
            return (button as? any NSAccessibilityElementProtocol & NSObject)
                .map { ($0.value(forKey: "accessibilitySelected") as? Bool) == true } ?? false
        }
        #expect(selected == [true, false])
        #expect(labels(accessibility(fixture.rows[1].rootView, width: 560)).contains("Site HOME, Mail"))
        #expect(fixture.field.accessibilityLabel() == "Alias or address")

        // The eye, VoiceOver and Tab go the same way: the field, the rows, the footer.
        let order: [NSView] = [fixture.field] + fixture.rows + [fixture.footer]
        for (view, next) in zip(order, order.dropFirst() + [fixture.field]) { #expect(view.nextKeyView === next) }
        let content = try #require(fixture.panel.contentView)
        let tops = order.map { content.convert($0.bounds, from: $0).minY } // PickerSurfaceView is flipped.
        #expect(content.isFlipped && tops == tops.sorted())

        // A new selection keeps the row views, so it does not take the keyboard focus away.
        let rows = fixture.rows
        fixture.down()
        #expect(zip(rows, fixture.rows).allSatisfy { $0 === $1 })
        // The focus of a row selects it, and the footer follows; ↑ goes back.
        rows[0].rootView.onFocus()
        #expect(fixture.rows.map(\.rootView.selected) == [true, false])
        #expect(fixture.result == "↩ ⌘↩ open the site window · profile “Mail (work)”")
        rows[0].rootView.onMove(-1)
        #expect(fixture.rows.allSatisfy { !$0.rootView.selected })
    }

    /// Long names wrap in the footer at every supported text size, in both themes.
    /// `BOBUKKIT_PREVIEW_DIR` also writes the pictures.
    @Test(arguments: [0.8, 1, 2], [ThemeMode.light, .dark]) func longProfileNamesStayReadable(scale: Double, mode: ThemeMode) throws {
        let title = "Quarterly planning and customer support mailbox of the northern region"
        let sites = [Site(alias: "north-support-primary-mailbox-01", title: title, startURL: "http://127.0.0.1:1/mail"),
                     Site(alias: "north-support-second-mailbox-02", title: title, startURL: "http://127.0.0.1:1/mail"),
                     Site(alias: "ha", title: "Home", startURL: "http://127.0.0.1:1/home")]
        let fixture = Fixture(sites: sites, history: ["http://127.0.0.1:1/mail/archive"], textScale: scale)
        // After the app, which takes the theme of its configuration.
        let appearance = ThemeCenter.shared.appearance
        ThemeCenter.shared.appearance.mode = mode
        defer { fixture.close(); ThemeCenter.shared.appearance = appearance }
        let app = fixture.app
        app.openSite(sites[1])
        app.openOrdinary(URL(string: "http://127.0.0.1:1/first")!)
        let states: [(name: String, target: WebWindowController?, profile: Bool, text: String, down: Int, message: String?)] = [
            ("alias", app.ordinaryWindows.first, false, "mail", 2, nil),
            ("address", app.ordinaryWindows.first, false, "127.0.0.1:1/new", 0, nil),
            ("profile", app.siteWindows[sites[1].id], true, "ha", 0, nil),
            ("error", nil, true, "ha", 0, "The profile window is no longer open."),
        ]
        for state in states {
            fixture.panel.configure(target: state.target, newWindow: false, prefill: state.text, message: state.message,
                                    inCurrentProfile: state.profile)
            for _ in 0..<state.down { fixture.down() }
            let content = try #require(fixture.panel.contentView)
            content.layoutSubtreeIfNeeded()
            #expect(fixture.panel.appearance?.name == (mode == .dark ? .darkAqua : .aqua))
            #expect(abs(fixture.panel.frame.width - AddressPanel.width * scale) < 0.51)
            #expect(fixture.panel.frame.height + 0.51 >= content.fittingSize.height, "\(state.name)")
            // The footer has the height that its wrapped text needs at this width.
            let footer = fixture.footer
            let needed = NSHostingController(rootView: footer.rootView)
                .sizeThatFits(in: NSSize(width: footer.frame.width, height: .greatestFiniteMagnitude))
            #expect(needed.width <= footer.frame.width + 0.51, "\(state.name)")
            #expect(needed.height <= footer.frame.height + 0.51, "\(state.name) \(needed) \(footer.frame)")
            #expect(content.bounds.insetBy(dx: -0.51, dy: -0.51).contains(content.convert(footer.bounds, from: footer)), "\(state.name)")
            #expect(fixture.rows.allSatisfy { abs($0.frame.height - PickerMetrics.rowHeight * scale) < 0.51 })
            guard let folder = ProcessInfo.processInfo.environment["BOBUKKIT_PREVIEW_DIR"] else { continue }
            let bitmap = try #require(content.bitmapImageRepForCachingDisplay(in: content.bounds))
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let output = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try #require(bitmap.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent("lowkey-\(state.name)-\(mode.rawValue)-\(scale).png"))
        }
    }
}
