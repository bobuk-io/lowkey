import AppKit
import Testing
import WebKit
import LowkeyCore
@testable import Lowkey

/// No window is shown, the store is not persistent, the configuration is temporary and the pages are below `.invalid`.
@MainActor @Suite(.serialized) struct PageFramesTests {
    private let pageURL = URL(string: "https://frames-test.invalid/")!

    @MainActor private struct Fixture {
        let app: AppController
        let site: Site
        let browser: BrowserWindowController
        let folder: URL

        var registry: FrameRegistry? { browser.frameRegistry }
        var userScripts: Int { browser.webView.configuration.userContentController.userScripts.count }

        func cleanUp() {
            browser.close()
            NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name)
            try? FileManager.default.removeItem(at: folder)
            withExtendedLifetime(app) {}
        }
    }

    private func site(optIn: Bool = true) -> Site {
        Site(alias: "FR", startURL: "https://frames-test.invalid/", ctlJsExecutionEnabled: optIn)
    }

    /// A site window with the opt-in, registered in the app and never shown.
    private func fixture(optIn: Bool = true) throws -> Fixture {
        try fixture(site: site(optIn: optIn))
    }

    private func fixture(site: Site, kind: WindowKind? = nil) throws -> Fixture {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lowkey-frames-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppController(store: Store(configURL: folder.appendingPathComponent("config.json")))
        #expect(app.store.update(Config(sites: [site])).isEmpty)
        let browser = BrowserWindowController(kind: kind ?? .saved(site.id), startURL: site.url!,
                                              dataStore: .nonPersistent(), app: app)
        app.register(browser)
        return Fixture(app: app, site: site, browser: browser, folder: folder)
    }

    private func wait(seconds: Double = 30, until condition: @autoclosure () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(15)) }
    }

    /// Loads a page in the window and waits for the load and for `count` registered frames.
    private func load(_ html: String, in browser: BrowserWindowController, entries count: Int) async {
        browser.webView.loadSimulatedRequest(URLRequest(url: pageURL), responseHTML: html)
        await wait(until: !browser.webView.isLoading)
        await wait(until: (browser.frameRegistry?.entries.count ?? 0) >= count)
    }

    private func ids(_ registry: FrameRegistry?) -> [Int] { (registry?.entries ?? []).map(\.id) }

    @Test func mainFrameIsZeroWithoutAnEntry() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><p>No frame here.</p>", in: f.browser, entries: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(f.registry?.entries.isEmpty == true)
        let frames = await f.registry!.liveFrames()
        #expect(frames.count == 1)
        #expect(frames.first?.id == 0)
        #expect(frames.first?.title == "Main")
        #expect(frames.first?.href == "https://frames-test.invalid/")
        #expect(frames.first?.origin == "https://frames-test.invalid")
        #expect(await f.registry!.probe(0)?.title == "Main")
    }

    @Test func eachIframeGetsTheNextNumber() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>"
                   + "<iframe src=\"data:text/html,<title>D</title><p>Two</p>\"></iframe>",
                   in: f.browser, entries: 2)
        #expect(ids(f.registry) == [1, 2])
        let one = await f.registry!.probe(1)
        #expect(one?.href == "about:srcdoc")
        #expect(one?.origin == "https://frames-test.invalid")
        let two = await f.registry!.probe(2)
        #expect(two?.title == "D")
        #expect(two?.href.hasPrefix("data:") == true)
        #expect(two?.origin == "null")
    }

    @Test func aNestedIframeRegistersWithItsDepth() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>One<iframe srcdoc='<p>Two</p>'></iframe></p>\"></iframe>",
                   in: f.browser, entries: 2)
        #expect(ids(f.registry) == [1, 2])
        let depths = f.registry!.entries.map(\.depth)
        #expect(depths == [1, 2])
        #expect(await f.registry!.probe(2)?.href == "about:srcdoc")
    }

    @Test func aRemovedIframeLeavesTheRegistry() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>", in: f.browser, entries: 1)
        #expect(ids(f.registry) == [1])
        _ = try await f.browser.webView.evaluateJavaScript("document.querySelector('iframe').remove()")
        #expect(await f.registry!.probe(1) == nil)
        #expect(ids(f.registry).isEmpty)
    }

    @Test func aNavigationMakesANewNumber() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>first</p>\"></iframe>", in: f.browser, entries: 1)
        #expect(ids(f.registry) == [1])
        let first = await f.registry!.probe(1)
        _ = try await f.browser.webView.evaluateJavaScript(
            "document.querySelector('iframe').srcdoc = '<p>second</p>'")
        // The new document registers under the next number. The entry of the old document stays next to it:
        // the registration probes no entry. The entries are observed through a probe, which reads another
        // token in the old entry and removes it.
        await wait(until: f.registry!.entries.contains { $0.id == 2 })
        #expect(await f.registry!.probe(1) == nil)
        #expect(ids(f.registry) == [2])
        let second = await f.registry!.probe(2)
        #expect(second?.title == "")
        #expect(second != first)
        let frames = await f.registry!.liveFrames()
        #expect(frames.map(\.id) == [0, 2])
    }

    @Test func pruneRemovesTheEntryOfAReplacedDocumentAndKeepsTheOthers() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>first</p>\"></iframe>"
                   + "<iframe srcdoc=\"<p>second</p>\"></iframe>", in: f.browser, entries: 2)
        #expect(ids(f.registry) == [1, 2])
        _ = try await f.browser.webView.evaluateJavaScript("document.querySelector('iframe').srcdoc = '<p>third</p>'")
        await wait(until: f.registry!.entries.contains { $0.id == 3 })
        // The entry of the replaced document is still there, with the entry of the new one.
        #expect(ids(f.registry) == [1, 2, 3])
        await f.registry!.prune()
        #expect(ids(f.registry) == [2, 3])
        // The live entries stay: a second prune changes nothing.
        await f.registry!.prune()
        #expect(ids(f.registry) == [2, 3])
        let frames = await f.registry!.liveFrames()
        #expect(frames.map(\.id) == [0, 2, 3])
    }

    @Test func aFullRegistryRefusesANewFrameAndMakesRoomWhenAnEntryIsStale() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let full = FrameRegistry.maximumFrames
        // One frame more than the registry holds.
        let iframes = (1...full + 1).map { "<iframe srcdoc=\"<p>\($0)</p>\"></iframe>" }.joined()
        await load("<title>Main</title>\(iframes)", in: f.browser, entries: full)
        try await Task.sleep(for: .milliseconds(300))
        // The registry is full of live entries: the 129th frame got no number.
        #expect(ids(f.registry) == Array(1...full))
        // The first frame is gone. Its entry stays: no probe reached it, and the registry is full.
        _ = try await f.browser.webView.evaluateJavaScript("document.querySelector('iframe').remove()")
        #expect(ids(f.registry) == Array(1...full))
        // A new frame registers. The registry is full, thus it is pruned first: the stale entry leaves, and
        // the new frame takes the next number.
        _ = try await f.browser.webView.evaluateJavaScript(
            "document.body.insertAdjacentHTML('beforeend', '<iframe srcdoc=\"<p>new</p>\"></iframe>')")
        await wait(until: f.registry?.entries.count == full && f.registry?.entries.last?.id == full + 1)
        #expect(ids(f.registry) == Array(2...full + 1))
        let frames = await f.registry!.liveFrames()
        #expect(frames.map(\.id) == [0] + Array(2...full + 1))
    }

    /// A script of the isolated world that counts the reads of the token through `globalThis.__lowkeyFrameToken`.
    /// The probe script of the registry reads the token there, and nothing else reads it.
    private static let tokenCounter = """
    (() => {
      let value;
      Object.defineProperty(globalThis, '__lowkeyFrameToken', {
        get() { globalThis.__lowkeyProbeCount = (globalThis.__lowkeyProbeCount || 0) + 1; return value; },
        set(token) { value = token; },
        configurable: true
      });
    })();
    """

    /// The count of reads of the token in the frames of the registry, in the isolated world `.defaultClient`.
    /// The evaluation that reads the count does not read the token.
    private func tokenReads(in browser: BrowserWindowController) async -> Int {
        var total = 0
        for entry in browser.frameRegistry?.entries ?? [] {
            let count: Int? = await withCheckedContinuation { continuation in
                browser.webView.evaluateJavaScript("globalThis.__lowkeyProbeCount || 0", in: entry.frameInfo, in: .defaultClient,
                                                    completionHandler: { continuation.resume(returning: Self.count(from: $0)) })
            }
            total += count ?? 0
        }
        return total
    }

    private static func count(from result: Result<Any, Error>) -> Int? {
        guard case .success(let value) = result else { return nil }
        return value as? Int
    }

    @Test func aLoadProbesNoEntry() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.browser.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: Self.tokenCounter, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                         in: .defaultClient))
        let iframes = (1...20).map { "<iframe srcdoc=\"<p>\($0)</p>\"></iframe>" }.joined()
        await load("<title>Main</title>\(iframes)", in: f.browser, entries: 20)
        #expect(ids(f.registry) == Array(1...20))
        // 20 frames of one depth: the registration of each one probed the entries before it, 190 evaluations
        // of the web process in all. Now the load probes nothing.
        #expect(await tokenReads(in: f.browser) == 0)
        // The count sees a probe: a live frame reads its token two times by probe.
        _ = await f.registry!.probe(1)
        #expect(await tokenReads(in: f.browser) == 2)
        // `liveFrames()` probes each entry before it uses it.
        _ = await f.registry!.liveFrames()
        #expect(await tokenReads(in: f.browser) == 2 + 20 * 2)
    }

    /// The registrations at the cap cause one prune, not one per registration.
    @Test func aFullRegistryPrunesOnce() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.browser.webView.configuration.userContentController.addUserScript(
            WKUserScript(source: Self.tokenCounter, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                         in: .defaultClient))
        let full = FrameRegistry.maximumFrames
        // 12 frames more than the registry holds, and all of them live.
        let iframes = (1...full + 12).map { "<iframe srcdoc=\"<p>\($0)</p>\"></iframe>" }.joined()
        await load("<title>Main</title>\(iframes)", in: f.browser, entries: full)
        try await Task.sleep(for: .milliseconds(300))
        #expect(ids(f.registry) == Array(1...full))
        // The first registration at the cap prunes: 128 probes, and a probe reads the token two times, thus
        // 256 reads, as the page with 129 frames needs. The 11 registrations after it read one entry each:
        // 22 reads. The bound is 128 reads more than the prune: a prune for each registration would read the
        // token 12 × 256 = 3072 times.
        let reads = await tokenReads(in: f.browser)
        #expect(reads <= 2 * full + full)
    }

    @Test func anUnknownNumberGivesNoSnapshot() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>"
                   + "<iframe srcdoc=\"<p>Two</p>\"></iframe>", in: f.browser, entries: 2)
        #expect(await f.registry!.probe(9) == nil)
        #expect(await f.registry!.probe(-1) == nil)
        #expect(ids(f.registry) == [1, 2])
        _ = try await f.browser.webView.evaluateJavaScript("document.querySelectorAll('iframe')[0].remove()")
        // The entry goes away when a probe reaches the removed frame.
        #expect(await f.registry!.probe(1) == nil)
        #expect(ids(f.registry) == [2])
        let frames = await f.registry!.liveFrames()
        #expect(frames.map(\.id) == [0, 2])
        #expect(frames.first?.title == "Main")
    }

    @Test func anAboutBlankIframeHasTheOriginOfItsParent() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe src=\"about:blank\"></iframe><iframe></iframe>", in: f.browser, entries: 2)
        #expect(ids(f.registry) == [1, 2])
        let frames = await f.registry!.liveFrames()
        #expect(frames.map(\.href) == ["https://frames-test.invalid/", "about:blank", "about:blank"])
        #expect(frames.map(\.origin) == ["https://frames-test.invalid", "https://frames-test.invalid",
                                         "https://frames-test.invalid"])
        #expect(frames.dropFirst().allSatisfy { $0.title.isEmpty })
    }

    @Test func theRegistryStopsAt128() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let iframes = (1...130).map { "<iframe srcdoc=\"<p>\($0)</p>\"></iframe>" }.joined()
        await load("<title>Main</title>\(iframes)", in: f.browser, entries: FrameRegistry.maximumFrames)
        try await Task.sleep(for: .milliseconds(300))
        #expect(ids(f.registry) == Array(1...FrameRegistry.maximumFrames))
    }

    @Test func anOrdinaryWindowHasNoRegistry() throws {
        let f = try fixture(site: site(), kind: .ordinary)
        defer { f.cleanUp() }
        #expect(f.registry == nil)
        #expect(f.userScripts == 1)
    }

    @Test func aSiteWithoutTheOptInHasNoRegistry() throws {
        let f = try fixture(optIn: false)
        defer { f.cleanUp() }
        #expect(f.registry == nil)
        #expect(f.userScripts == 1)
    }

    @Test func theSwitchAddsAndRemovesTheScript() async throws {
        let f = try fixture(optIn: false)
        defer { f.cleanUp() }
        f.browser.setFrameRegistration(false)
        #expect(f.registry == nil)
        #expect(f.userScripts == 1)
        f.browser.setFrameRegistration(true)
        #expect(f.registry != nil)
        #expect(f.userScripts == 2)
        // The frames register at their next load, the main frame works at once.
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>", in: f.browser, entries: 1)
        #expect(ids(f.registry) == [1])
        f.browser.setFrameRegistration(true)
        #expect(f.userScripts == 2)
        f.browser.setFrameRegistration(false)
        #expect(f.userScripts == 1)
        #expect(f.browser.webView.onFrameDocument == nil)
    }

    @Test func aChangeOfSettingsReachesAnOpenWindow() async throws {
        let f = try fixture(optIn: false)
        defer { f.cleanUp() }
        f.app.register(f.browser)
        #expect(f.app.siteWindows[f.site.id] === f.browser)
        #expect(f.registry == nil)
        var config = f.app.store.config
        var changed = f.site
        changed.ctlJsExecutionEnabled = true
        config.sites = [changed]
        #expect(f.app.store.update(config).isEmpty)
        f.app.siteSettingsDidChange()
        #expect(f.registry != nil)
        #expect(f.userScripts == 2)
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>", in: f.browser, entries: 1)
        #expect(ids(f.registry) == [1])
        changed.ctlJsExecutionEnabled = false
        config.sites = [changed]
        #expect(f.app.store.update(config).isEmpty)
        f.app.siteSettingsDidChange()
        #expect(f.userScripts == 1)
        #expect(f.browser.webView.onFrameDocument == nil)
    }

    @Test func closingClearsTheRegistry() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load("<title>Main</title><iframe srcdoc=\"<p>One</p>\"></iframe>", in: f.browser, entries: 1)
        #expect(ids(f.registry) == [1])
        f.browser.close()
        #expect(f.registry?.entries.isEmpty == true)
        #expect(f.browser.webView.onFrameDocument == nil)
        f.browser.close()
    }
}
