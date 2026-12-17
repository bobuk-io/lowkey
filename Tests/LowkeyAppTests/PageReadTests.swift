import AppKit
import Network
import Testing
import WebKit
import LowkeyCore
@testable import Lowkey

/// Temporary configuration, random site UUIDs and nonpersistent WebKit stores; no window is shown
/// except one transparent window ordered behind everything, never activated.
@MainActor @Suite(.serialized) struct PageReadTests {
    private func fixture(_ sites: [Site] = []) throws -> (AppController, URL) {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lowkey-read-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = Store(configURL: folder.appendingPathComponent("config.json"))
        #expect(store.update(Config(sites: sites)).isEmpty)
        return (AppController(store: store), folder)
    }

    private func request(_ arguments: [String]) throws -> ControlRequest {
        try #require(ControlRequest(arguments))
    }

    @Test func unknownAliasIsRefusedForNavigateAndRead() async throws {
        let (app, folder) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await app.handle(try request(["nosuch", "navigate", "https://example.test/"])) == "unknown site")
        #expect(await app.handle(try request(["nosuch", "read"])) == "unknown site")
        #expect(app.siteWindows.isEmpty)
    }

    @Test func navigateRefusesForeignOriginsAndInvalidAddressesWithoutOpeningAWindow() async throws {
        let site = Site(id: UUID(), alias: "demo", startURL: "https://demo.example.test/start",
                        extraOrigins: ["https://*.cdn.example.test"])
        let (app, folder) = try fixture([site])
        defer { try? FileManager.default.removeItem(at: folder) }
        for target in ["https://other.example.test/", "http://demo.example.test/", "https://demo.example.test:8443/",
                       "https://img.cdn.example.test/"] {
            #expect(await app.handle(try request(["demo", "navigate", target])) == "wrong site origin")
        }
        for target in ["/relative", "javascript:alert(1)", "file:///etc/hosts", "https://user:pass@demo.example.test/"] {
            #expect(await app.handle(try request(["demo", "navigate", target])) == "invalid url")
        }
        // Like `click`, `navigate` needs an open window and never creates one.
        #expect(await app.handle(try request(["demo", "navigate", "https://demo.example.test/next"])) == "window not open")
        #expect(app.siteWindows.isEmpty)
        #expect(await app.handle(try request(["demo", "read"])) == "window not open")
    }

    @Test func navigationMarksThePageAsPendingUntilItEnds() async throws {
        let (app, folder) = try fixture()
        let browser = BrowserWindowController(kind: .ordinary, startURL: URL(string: "http://127.0.0.1:1/")!,
                                              dataStore: .nonPersistent(), app: app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        #expect(!browser.pendingDocument)
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        // Pending before WebKit has started anything, so a read sent now cannot see the previous page.
        #expect(browser.pendingDocument)
        // A load this navigation cancelled reports its failure; the navigation itself is still pending.
        let other = WKWebView(frame: .zero, configuration: {
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); return config
        }())
        let stale = try #require(other.loadHTMLString("", baseURL: nil))
        browser.webView(browser.webView, didFailProvisionalNavigation: stale,
                        withError: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled))
        #expect(browser.pendingDocument)
        // Nothing listens on port 1 (WebKit may block the port and commit `about:blank` instead):
        // the load fails, and the flag must not stick.
        let deadline = ContinuousClock.now + .seconds(10)
        while browser.pendingDocument && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!browser.pendingDocument)
        #expect(browser.window?.isVisible == false)
        // The load failed: read must report it, also after the error page has loaded in its place.
        #expect(browser.navigationFailure == .navigationFailed)
        try await settle(browser)
        #expect(browser.navigationFailure == .navigationFailed)
        // A page that loads later ends the failure.
        browser.webView.loadSimulatedRequest(URLRequest(url: URL(string: "http://127.0.0.1:1/later")!),
                                             responseHTML: "<p>later</p>")
        try await settle(browser)
        #expect(browser.navigationFailure == nil)
    }

    private func settle(_ browser: WebWindowController) async throws {
        try await Task.sleep(for: .milliseconds(100))
        let deadline = ContinuousClock.now + .seconds(30)
        while (browser.webView.isLoading || browser.pendingDocument) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func loadedBrowser(_ app: AppController, kind: WindowKind = .ordinary,
                               page: String = "https://demo.invalid/list") async throws -> BrowserWindowController {
        let url = URL(string: page)!
        let browser = BrowserWindowController(kind: kind, startURL: url, dataStore: .nonPersistent(), app: app)
        browser.webView.loadSimulatedRequest(URLRequest(url: url), responseHTML: "<p id=item>Item</p>")
        try await settle(browser)
        #expect(browser.webView.url?.host() == "demo.invalid")
        return browser
    }

    /// WebKit spells the address its own way; a fragment-only change must not stay pending for any spelling.
    @Test(arguments: [
        ("https://demo.invalid/list", "HTTPS://DEMO.INVALID/list#item"),
        ("https://demo.invalid/list", "https://demo.invalid:443/list#item"),
        ("https://demo.invalid", "https://demo.invalid#item"),
        ("https://demo.invalid/list#top", "https://demo.invalid/list#item"),
    ])
    func fragmentOnlyNavigationDoesNotStayPending(page: String, target: String) async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app, page: page)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        let document = browser.webView.url
        browser.navigate(to: URL(string: target)!)
        let deadline = ContinuousClock.now + .seconds(30)
        while browser.pendingDocument && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!browser.pendingDocument)
        #expect(browser.navigationFailure == nil)
        #expect(browser.webView.url?.fragment == "item")
        #expect(PageNavigation.differsOnlyByFragment(try #require(document), try #require(browser.webView.url)))
    }

    /// While `navigate`'s load is in flight, no main-frame action reaches another app, and one that is
    /// not the request's own does not end it.
    @Test func navigateHandsNothingToAnotherApp() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        let handOffs = Recorder()
        browser.handOff = { handOffs.urls.append($0) }
        let appLink = URL(string: "lowkey-test-no-handler://x")!
        // Without `navigate`, the window hands the address to its app as always.
        browser.webView(browser.webView, decidePolicyFor: FakeAction(appLink)) { _ in }
        #expect(handOffs.urls == [appLink])
        handOffs.urls = []
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        var decided: WKNavigationActionPolicy?
        browser.webView(browser.webView, decidePolicyFor: FakeAction(appLink)) { decided = $0 }
        #expect(decided == .cancel)
        #expect(handOffs.urls.isEmpty)
        #expect(browser.navigationFailure == nil && browser.pendingDocument)
        browser.webView.stopLoading()
    }

    @MainActor private final class Recorder {
        var urls: [URL] = []
    }

    @Test func signInRedirectFailsTheNavigationWithoutOpeningAWindow() async throws {
        let site = Site(id: UUID(), alias: "demo", startURL: "https://demo.invalid/list")
        let (app, folder) = try fixture([site])
        let browser = try await loadedBrowser(app, kind: .saved(site.id))
        defer {
            browser.close(); try? FileManager.default.removeItem(at: folder)
            NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name)
        }
        let signIn = URL(string: "https://accounts.google.com/signin")!
        #expect(AuthProviders.isSignIn(signIn))
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        var decided: WKNavigationActionPolicy?
        browser.webView(browser.webView, decidePolicyFor: FakeAction(signIn)) { decided = $0 }
        #expect(decided == .cancel)
        #expect(browser.popups.isEmpty)
        #expect(browser.navigationFailure == .signInRequired)
        try await settle(browser)
        // The requested load's own failure does not overwrite the reason.
        #expect(browser.navigationFailure == .signInRequired)
        #expect(browser.popups.isEmpty)
        #expect(browser.window?.isVisible == false)
        #expect(NSApp.windows.allSatisfy { !$0.isVisible || !($0.windowController is PopupWindowController) })
    }

    @Test func redirectOffTheSavedOriginFailsTheNavigation() async throws {
        let site = Site(id: UUID(), alias: "demo", startURL: "https://demo.invalid/list",
                        extraOrigins: ["https://cdn.demo.invalid"])
        let (app, folder) = try fixture([site])
        let browser = try await loadedBrowser(app, kind: .saved(site.id))
        defer {
            browser.close(); try? FileManager.default.removeItem(at: folder)
            NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name)
        }
        browser.navigate(to: URL(string: "https://demo.invalid/next")!)
        var decided: WKNavigationActionPolicy?
        browser.webView(browser.webView, decidePolicyFor: FakeAction(URL(string: "https://demo.invalid/other")!)) {
            decided = $0
        }
        #expect(decided == .allow)
        #expect(browser.navigationRequested)
        // Extra origins are part of the site for links, not for `navigate`.
        browser.webView(browser.webView, decidePolicyFor: FakeAction(URL(string: "https://cdn.demo.invalid/x")!)) {
            decided = $0
        }
        #expect(decided == .cancel)
        #expect(browser.navigationFailure == .redirectedOffSite)
        browser.webView.stopLoading()
    }

    /// A local site: pages, a redirect to another origin or to sign-in, a password request and a download.
    private final class LocalSite: @unchecked Sendable {
        private let listener: NWListener
        private(set) var port: UInt16 = 0

        init() throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    let line = data.flatMap { String(data: $0, encoding: .utf8) }?.prefix { $0 != "\r" } ?? ""
                    let path = line.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    guard let response = self?.response(for: path) else { return connection.cancel() }
                    connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }

        private func response(for path: String) -> String {
            func reply(_ status: String, _ headers: [String] = [], body: String = "") -> String {
                (["HTTP/1.1 \(status)", "Content-Length: \(body.utf8.count)", "Connection: close"] + headers)
                    .joined(separator: "\r\n") + "\r\n\r\n" + body
            }
            switch path {
            case "/off": return reply("302 Found", ["Location: http://localhost:\(port)/next"])
            case "/signin": return reply("302 Found", ["Location: https://accounts.google.com/signin"])
            case "/auth": return reply("401 Unauthorized", ["WWW-Authenticate: Basic realm=\"demo\""])
            case "/file": return reply("200 OK", ["Content-Type: text/csv", "Content-Disposition: attachment; filename=x.csv"],
                                       body: "a,b\n")
            default: return reply("200 OK", ["Content-Type: text/html"], body: "<p>\(path)</p>")
            }
        }

        func start() async throws -> URL {
            listener.start(queue: .main)
            let deadline = ContinuousClock.now + .seconds(30)
            while (listener.port?.rawValue ?? 0) == 0 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            port = try #require(listener.port?.rawValue)
            return try #require(URL(string: "http://127.0.0.1:\(port)/page"))
        }

        func stop() { listener.cancel() }
    }

    /// Real WebKit loads, not delegate calls: each way `navigate`'s load can end, also for a target with
    /// a fragment, which WebKit spells into `webView.url` before the load starts.
    @Test func navigateLoadsEndWithoutAWindowAFileOrAnotherSite() async throws {
        let server = try LocalSite()
        let page = try await server.start()
        let site = Site(id: UUID(), alias: "demo", startURL: page.absoluteString)
        let (app, folder) = try fixture([site])
        let browser = BrowserWindowController(kind: .saved(site.id), startURL: page, dataStore: .nonPersistent(), app: app)
        defer {
            server.stop(); browser.close(); try? FileManager.default.removeItem(at: folder)
            NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name)
        }
        browser.load(page)
        try await settle(browser)
        #expect(browser.webView.url?.path() == "/page")
        let cases: [(String, PageNavigation.Failure?, String)] = [
            ("/off", .redirectedOffSite, "/page"),
            ("/off#top", .redirectedOffSite, "/page"),
            ("/signin#top", .signInRequired, "/page"),
            ("/file#top", .navigationFailed, "/page"),
            // Over plain HTTP older WebKit asks for no password and shows the 401 page; macOS 26 sends a
            // challenge, which ends the load (checked below). HTTPS challenges are covered by
            // `passwordRequestFailsTheNavigationWithoutAPrompt`.
            ("/auth", nil, "/auth"),
            ("/next#top", nil, "/next"),
        ]
        for (path, failure, shown) in cases {
            browser.navigate(to: try #require(URL(string: path, relativeTo: page)?.absoluteURL))
            #expect(browser.pendingDocument, "\(path)")
            try await settle(browser)
            if path == "/auth", browser.navigationFailure == .signInRequired {
                #expect(browser.webView.url?.path() == "/page", "\(path)")
            } else {
                #expect(browser.navigationFailure == failure, "\(path)")
                #expect(browser.webView.url?.path() == shown, "\(path)")
            }
            #expect(browser.popups.isEmpty, "\(path)")
            #expect(!browser.navigationRequested, "\(path)")
        }
        #expect(browser.documentStatus == 200)
    }

    @Test func passwordRequestFailsTheNavigationWithoutAPrompt() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        let space = URLProtectionSpace(host: "127.0.0.1", port: 1, protocol: "http", realm: "demo",
                                       authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                                   failureResponse: nil, error: nil, sender: ChallengeSender())
        var disposition: URLSession.AuthChallengeDisposition?
        browser.webView(browser.webView, didReceive: challenge) { result, _ in disposition = result }
        #expect(disposition == .cancelAuthenticationChallenge)
        #expect(browser.navigationFailure == .signInRequired)
    }

    /// Another load replaced the requested one before it committed: reading it would read the wrong page.
    @Test func replacedNavigationFails() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        browser.webView.loadSimulatedRequest(URLRequest(url: URL(string: "https://demo.invalid/other")!),
                                             responseHTML: "<p>other</p>")
        try await settle(browser)
        #expect(browser.webView.url?.path() == "/other")
        #expect(browser.navigationFailure == .navigationFailed)
    }

    @Test func requestedNavigationEndsOnItsOwnCommit() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        let navigation = try #require(browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!))
        browser.webView(browser.webView, didStartProvisionalNavigation: navigation)
        #expect(browser.pendingDocument)
        browser.webView(browser.webView, didCommit: navigation)
        #expect(!browser.pendingDocument)
        #expect(browser.navigationFailure == nil)
        browser.webView.stopLoading()
    }

    private func passwordChallenge(host: String) -> URLAuthenticationChallenge {
        let space = URLProtectionSpace(host: host, port: 443, protocol: "https", realm: "demo",
                                       authenticationMethod: NSURLAuthenticationMethodHTTPBasic)
        return URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil, previousFailureCount: 0,
                                          failureResponse: nil, error: nil, sender: ChallengeSender())
    }

    /// The old page asks for a password while the requested load is in flight; that load still commits,
    /// and its page is the one `read` reads.
    @Test func oldPagePasswordRequestEndsWhenTheRequestedPageCommits() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        let navigation = try #require(browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!))
        browser.webView(browser.webView, didStartProvisionalNavigation: navigation)
        var disposition: URLSession.AuthChallengeDisposition?
        browser.webView(browser.webView, didReceive: passwordChallenge(host: "demo.invalid")) { result, _ in
            disposition = result
        }
        #expect(disposition == .cancelAuthenticationChallenge)
        #expect(browser.navigationFailure == .signInRequired)
        // Another load's commit does not end it; the requested one's does.
        let other = WKWebView(frame: .zero, configuration: {
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); return config
        }())
        let stale = try #require(other.loadHTMLString("", baseURL: nil))
        browser.webView(browser.webView, didCommit: stale)
        #expect(browser.navigationFailure == .signInRequired)
        browser.webView(browser.webView, didCommit: navigation)
        #expect(browser.navigationFailure == nil)
        browser.webView.stopLoading()
    }

    /// A file served as an attachment never downloads from `navigate`'s load: the decision is cancel,
    /// and the request fails. Other loads download as always.
    @Test func navigateNeverSavesAFile() async throws {
        let (app, folder) = try fixture()
        let browser = try await loadedBrowser(app)
        defer { browser.close(); try? FileManager.default.removeItem(at: folder) }
        let export = URL(string: "https://demo.invalid/export.csv")!
        func decision() -> WKNavigationResponsePolicy? {
            var response: WKNavigationResponsePolicy?
            browser.webView(browser.webView, decidePolicyFor: FakeResponse.make(export)) { response = $0 }
            return response
        }
        #expect(decision() == .download)
        browser.navigate(to: URL(string: "http://127.0.0.1:1/next")!)
        #expect(decision() == .cancel)
    }

    private func simulatedPage(_ url: URL, html: String) async throws -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 480, height: 300), configuration: config)
        view.loadSimulatedRequest(URLRequest(url: url), responseHTML: html)
        let deadline = ContinuousClock.now + .seconds(30)
        while view.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        return view
    }

    @Test func readReturnsTextTitleAndAbsoluteLinks() async throws {
        let site = Site(id: UUID(), alias: "demo", startURL: "https://demo.invalid/start")
        let view = try await simulatedPage(URL(string: "https://demo.invalid/list/")!, html: """
        <title>Listing</title>
        <p>First   headline</p>
        <a href="item/1">Item <b>one</b></a>
        <a href="https://other.invalid/x" aria-label="Elsewhere"></a>
        <a href="mailto:someone@demo.invalid">Mail</a><a href="javascript:void 0">Script</a><a name="anchor">No href</a>
        <input aria-label="Comment" value="private-content"><textarea>draft-secret</textarea>
        <div id="host"></div>
        <a href="/last">Last</a>
        <script>
        host.attachShadow({mode: 'open'}).innerHTML = '<style>p { color: red }</style><a href="/shadow">In shadow</a> tail';
        </script>
        """)
        let raw = await PageRead.run(view: view, site: site, json: true)
        #expect(raw.hasPrefix("output:"))
        let body = Data(raw.dropFirst(7).utf8)
        let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(Set(object.keys) == ["url", "title", "text", "links", "truncated"])
        let readout = try JSONDecoder().decode(PageReadout.self, from: body)
        #expect(readout.url == "https://demo.invalid/list/")
        #expect(readout.title == "Listing")
        #expect(readout.text.contains("First headline") && readout.text.contains("Item one"))
        // Open shadow roots add their text; styles and scripts add nothing.
        #expect(readout.text.contains("In shadow") && readout.text.contains("tail"))
        #expect(!readout.text.contains("color: red"))
        #expect(readout.links == [
            PageReadout.Link(href: "https://demo.invalid/list/item/1", text: "Item one"),
            PageReadout.Link(href: "https://other.invalid/x", text: "Elsewhere"),
            PageReadout.Link(href: "https://demo.invalid/shadow", text: "In shadow"),
            PageReadout.Link(href: "https://demo.invalid/last", text: "Last"),
        ])
        #expect(!readout.truncated)
        #expect(!raw.contains("private-content") && !raw.contains("draft-secret"))
        #expect(!raw.contains("mailto:") && !raw.contains("javascript:"))

        let text = await PageRead.run(view: view, site: site, json: false)
        #expect(text == "output:" + readout.text)
        // Reading changes nothing on the page.
        #expect(try await view.evaluateJavaScript("document.querySelector('input').value") as? String == "private-content")
    }

    @Test func longLinkLabelsAreCutWithoutMarkingTheReadoutTruncated() async throws {
        let site = Site(id: UUID(), alias: "demo", startURL: "https://demo.invalid/")
        let label = String(repeating: "word ", count: 400)
        let view = try await simulatedPage(URL(string: "https://demo.invalid/post")!,
                                           html: "<a href=\"/post/1\">\(label)</a>")
        let raw = await PageRead.run(view: view, site: site, json: true)
        let readout = try JSONDecoder().decode(PageReadout.self, from: Data(raw.dropFirst(7).utf8))
        #expect(readout.links.first?.text.count == PageRead.maximumLinkText)
        #expect(readout.text.count > PageRead.maximumLinkText)
        #expect(!readout.truncated)
    }

    @Test func readRefusesPagesOutsideTheSavedOrigin() async throws {
        let view = try await simulatedPage(URL(string: "https://static.cdn.invalid/page")!, html: "<p>Hello</p>")
        let saved = Site(id: UUID(), alias: "demo", startURL: "https://static.cdn.invalid/")
        #expect(await PageRead.run(view: view, site: saved, json: false) == "output:Hello")
        let extra = Site(id: UUID(), alias: "demo", startURL: "https://demo.invalid/", extraOrigins: ["https://*.cdn.invalid"])
        #expect(await PageRead.run(view: view, site: extra, json: true) == "wrong site origin")
        let blank = WKWebView(frame: .zero, configuration: {
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); return config
        }())
        blank.loadHTMLString("<p>x</p>", baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(30)
        while blank.isLoading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await PageRead.run(view: blank, site: saved, json: true) == "wrong site origin")
    }

    /// A redirect WebKit asks about; the real navigation is already loading.
    private final class FakeAction: WKNavigationAction {
        private let fakeRequest: URLRequest
        private let fakeType: WKNavigationType
        private let fakeFlags: NSEvent.ModifierFlags
        private let fakeDownload: Bool
        init(_ url: URL, type: WKNavigationType = .other, flags: NSEvent.ModifierFlags = [], download: Bool = false) {
            fakeRequest = URLRequest(url: url)
            fakeType = type
            fakeFlags = flags
            fakeDownload = download
            super.init()
        }
        override var request: URLRequest { fakeRequest }
        override var targetFrame: WKFrameInfo? { nil }
        override var navigationType: WKNavigationType { fakeType }
        override var shouldPerformDownload: Bool { fakeDownload }
        override var modifierFlags: NSEvent.ModifierFlags { fakeFlags }
    }

    /// A main-frame response served as an attachment. WebKit's dealloc expects its own internal object,
    /// so a fake is never released: use `make`.
    private final class FakeResponse: WKNavigationResponse {
        private let fakeResponse: URLResponse
        static func make(_ url: URL) -> FakeResponse {
            let response = FakeResponse(url)
            _ = Unmanaged.passRetained(response)
            return response
        }
        private init(_ url: URL) {
            fakeResponse = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/csv",
                                                          "Content-Disposition": "attachment; filename=export.csv"])!
            super.init()
        }
        override var isForMainFrame: Bool { true }
        override var response: URLResponse { fakeResponse }
        override var canShowMIMEType: Bool { true }
    }

    private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
        func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
        func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
        func cancel(_ challenge: URLAuthenticationChallenge) {}
    }
}
