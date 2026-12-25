import AppKit
import BobukCore
import LowkeyCore
import Testing
import WebKit
@testable import Lowkey

/// No window is shown, the store is not persistent, the configuration is temporary and the pages are below `.invalid`.
/// The requests go through `app.handle(_:)`, so the checks of `AppController` are in the tests; the tests of the
/// time of `js` go through the ports, where the deadline is.
@MainActor @Suite(.serialized) struct PageJSTests {
    private typealias Instant = ContinuousClock.Instant

    private nonisolated static let pageURL = URL(string: "https://js-test.invalid/")!
    private nonisolated static let html = "<meta charset=\"utf-8\"><title>JS</title><script>window.pageVar = 7</script><p>Main</p>"
        + "<iframe srcdoc='<title>Child</title><p>c</p>'></iframe>"

    @MainActor private struct Fixture {
        let app: AppController
        let site: Site
        let browser: BrowserWindowController
        let folder: URL

        func cleanUp() {
            browser.close()
            NSWindow.removeFrame(usingName: SiteWindowPlacement(siteID: site.id).name)
            try? FileManager.default.removeItem(at: folder)
            withExtendedLifetime(app) {}
        }
    }

    private func site(alias: String = "JS", startURL: String = "https://js-test.invalid/", optIn: Bool = true) -> Site {
        Site(alias: alias, startURL: startURL, ctlJsExecutionEnabled: optIn)
    }

    /// A site window with the opt-in, registered in the app and never shown.
    private func fixture(site: Site? = nil) throws -> Fixture {
        let site = site ?? self.site()
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lowkey-js-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = AppController(store: Store(configURL: folder.appendingPathComponent("config.json")))
        #expect(app.store.update(Config(sites: [site])).isEmpty)
        let browser = BrowserWindowController(kind: .saved(site.id), startURL: site.url!,
                                              dataStore: .nonPersistent(), app: app)
        app.register(browser)
        return Fixture(app: app, site: site, browser: browser, folder: folder)
    }

    /// A second site in the app of `f`, on the pattern of `fixture(site:)`: its own window, registered in the
    /// same app and never shown. lowkey takes one `js` call at a time for each site of an app.
    private func secondSite(_ site: Site, in f: Fixture) throws -> Fixture {
        var config = f.app.store.config
        config.sites.append(site)
        #expect(f.app.store.update(config).isEmpty)
        let browser = BrowserWindowController(kind: .saved(site.id), startURL: site.url!,
                                              dataStore: .nonPersistent(), app: f.app)
        f.app.register(browser)
        return Fixture(app: f.app, site: site, browser: browser, folder: f.folder)
    }

    private func wait(seconds: Double = 30, step: Double = 15, until condition: @autoclosure () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(step)) }
    }

    /// Loads `html` at the URL of the site and waits for the load and for `count` registered frames.
    private func load(_ html: String = PageJSTests.html, in f: Fixture, entries count: Int = 1) async {
        f.browser.webView.loadSimulatedRequest(URLRequest(url: f.site.url!), responseHTML: html)
        await wait(until: !f.browser.webView.isLoading)
        await wait(until: (f.browser.frameRegistry?.entries.count ?? 0) >= count)
    }

    private func js(_ code: String, _ options: [String] = [], alias: String = "JS", in app: AppController) async -> String {
        await app.handle(ControlRequest([alias, "js", code] + options)!)
    }

    private func listFrames(_ options: [String] = [], alias: String = "JS", in app: AppController) async -> String {
        await app.handle(ControlRequest([alias, "list-frames"] + options)!)
    }

    /// The main port and the script port of one `ControlPort`.
    private struct Ports {
        let port: ControlPort
        let main: String
        let script: String
    }

    private func ports(_ f: Fixture) throws -> Ports {
        let port = try #require(ControlPort(controller: f.app))
        return Ports(port: port, main: ControlRequest.portName(pid: getpid()), script: ControlRequest.scriptPortName(pid: getpid()))
    }

    /// One request to one port, from a task that is not on the main actor: `send` blocks its thread.
    /// `elapsed` is the time from the send to the reply. With `stamped`, the request carries the time of its
    /// send, as the helper sets it (`sentUptime`); else it keeps the time it has, or none.
    private func send(_ request: ControlRequest, stamped: Bool = false, to name: String) async throws -> (reply: String, elapsed: Duration, at: Instant) {
        try await Task.detached {
            var request = request
            let start = ContinuousClock.now
            if stamped { request.sentUptime = ProcessInfo.processInfo.systemUptime }
            let reply = try MessagePortClient.send(request.payload, to: name, timeout: 60).get()
            return (String(decoding: reply, as: UTF8.self), ContinuousClock.now - start, ContinuousClock.now)
        }.value
    }

    /// A script that runs until `release` ends it: then it sets `window.hits` and gives `value`. The test decides
    /// when it ends, so no check needs a script that is quicker or slower than the machine. The page holds the
    /// resolver: the garbage collector of the page ends the call of a promise that nothing holds.
    private func heldScript(_ value: Int, timeout: Int) -> ControlRequest {
        ControlRequest(["JS", "js", "return await new Promise(r => { window.release\(value) = () => r(window.hits = \(value)) })",
                        "--timeout", "\(timeout)"])!
    }

    /// Waits until the script of `heldScript(value)` runs in the page.
    private func waitUntilHeld(_ value: Int, in f: Fixture) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if try await f.browser.webView.evaluateJavaScript("typeof window.release\(value) === 'function'") as? Bool == true { return }
            try await Task.sleep(for: .milliseconds(15))
        }
        Issue.record("the held script \(value) did not start")
    }

    /// Ends the script of `heldScript(value)`. Gives the time before that: nothing that waits for the end of the
    /// script can come earlier.
    @discardableResult private func release(_ value: Int, in f: Fixture) async throws -> Instant {
        let at = ContinuousClock.now
        _ = try await f.browser.webView.evaluateJavaScript("window.release\(value)(); true")
        return at
    }

    /// `js` through `handle` until its reply is not `busy`: the script that ran in the page has ended.
    private func waitUntilNoScriptRuns(in app: AppController) async -> String {
        var reply = await js("return window.hits", in: app)
        for _ in 0..<200 where reply == "busy" {
            try? await Task.sleep(for: .milliseconds(25))
            reply = await js("return window.hits", in: app)
        }
        return reply
    }

    @Test func readsAVariableOfThePageWorld() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        #expect(await js("return pageVar", in: f.app) == "output:7")
        // The script sees the page world, not the isolated world of the probe.
        #expect(await js("return typeof globalThis.__lowkeyFrameToken", in: f.app) == "output:undefined")
    }

    @Test func printsEachKindOfResult() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        #expect(await js("return 42", in: f.app) == "output:42")
        #expect(await js("return 'text'", in: f.app) == "output:text")
        #expect(await js("return {b: 1, a: 2}", in: f.app) == "output:{\"a\":2,\"b\":1}")
        #expect(await js("return true", in: f.app) == "output:true")
        #expect(await js("return null", in: f.app) == "output:")
        #expect(await js("return [1, 'a', null]", in: f.app) == "output:[1,\"a\",null]")
        #expect(await js("1 + 1", in: f.app) == "output:")
        #expect(await js("1 + 1", ["--json"], in: f.app) == "output:{\"result\":null}")
        #expect(await js("return {a: 1}", ["--json"], in: f.app) == "output:{\"result\":{\"a\":1}}")
        #expect(await js("return 'it’s'", ["--json"], in: f.app) == "output:{\"result\":\"it’s\"}")
    }

    @Test func awaitWorksInTwoForms() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        #expect(await js("await new Promise(r => setTimeout(() => r(5), 100))", in: f.app) == "output:")
        #expect(await js("return await new Promise(r => setTimeout(() => r(6), 100))", in: f.app) == "output:6")
        #expect(await js("return (async () => 8)()", in: f.app) == "output:8")
    }

    @Test func reportsScriptErrors() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        #expect(await js("throw new Error('boom')", in: f.app) == "js error: Error: boom")
        #expect(await js("return Promise.reject(new Error('late'))", in: f.app) == "js error: Error: late")
        #expect(await js("let x = ;", in: f.app).hasPrefix("js error: SyntaxError"))
        #expect(await js("throw 'plain'", in: f.app) == "js error: plain")
        // No line and no column. The app gives the plain reply with `--json` too: the helper makes the envelope.
        let json = await js("throw new Error('boom')", ["--json"], in: f.app)
        #expect(json == "js error: Error: boom")
        #expect(ScriptOutput.error(json) == "{\"error\":\"js error: Error: boom\"}")
    }

    @Test func refusesResultsThatAreNotJson() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        for code in ["return new Map()", "return function() {}", "return NaN", "return '\\uD800'", "return Infinity",
                     "const a = {}; a.self = a; return a", "return {d: new Date(0)}", "return Symbol('x')",
                     "return document.body", "const a = []; a.push(a); return a"] {
            #expect(await js(code, in: f.app) == "unsupported result type", "code: \(code)")
            #expect(await js(code, ["--json"], in: f.app) == "unsupported result type", "code: \(code)")
        }
        // WebKit changes a nested `Map` to an empty object before Swift sees it (D4).
        #expect(await js("return {m: new Map()}", in: f.app) == "output:{\"m\":{}}")
    }

    @Test func refusesAResultAboveTheCap() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        // A string one byte above the cap, an array and an object far above it.
        let codes = ["return 'a'.repeat(8388609)", "return ['a'.repeat(9000000)]", "return {a: 'a'.repeat(9000000)}"]
        for code in codes {
            #expect(await js(code, in: f.app) == "result too large", "code: \(code)")
            #expect(await js(code, ["--json"], in: f.app) == "result too large", "code: \(code)")
        }
    }

    @Test func answersWrongSiteOrigin() async throws {
        let f = try fixture(site: site(startURL: "https://other.invalid/"))
        defer { f.cleanUp() }
        await load(in: f, entries: 0)
        // The address changed between the probe and the script: the guard of the script answers.
        let target = try #require(await PageJS.target(0, in: f.browser, site: f.site).target)
        #expect(await PageJS.execute(code: "return 1", json: false, in: target, browser: f.browser) == "output:1")
        _ = try await f.browser.webView.evaluateJavaScript("history.replaceState(null, '', '/elsewhere')")
        #expect(await PageJS.execute(code: "return 1", json: false, in: target, browser: f.browser) == "wrong site origin")
        #expect(await PageJS.execute(code: "return 1", json: true, in: target, browser: f.browser) == "wrong site origin")
        // The next call reads the new address and runs.
        #expect(await js("return location.pathname", in: f.app) == "output:/elsewhere")

        // A page that is not at an origin of the site never reaches the script: the check of the origin answers.
        // The main frame has the reply of the page commands; a subframe out of the site keeps its own reply.
        let away = try fixture(site: site(startURL: "https://other.invalid/"))
        defer { away.cleanUp() }
        away.browser.webView.loadSimulatedRequest(URLRequest(url: PageJSTests.pageURL),
                                                  responseHTML: PageJSTests.html + "<iframe src=\"data:text/html,<title>D</title><p>c</p>\"></iframe>")
        await wait(until: !away.browser.webView.isLoading)
        await wait(until: (away.browser.frameRegistry?.entries.count ?? 0) >= 2)
        #expect(await js("return 1", in: away.app) == "wrong site origin")
        #expect(await js("return 1", ["--json"], in: away.app) == "wrong site origin")
        #expect(await js("return 1", ["--frame", "2"], in: away.app) == "frame not allowed")
        // `list-frames` marks both frames.
        #expect(await listFrames(in: away.app) == "output:0\tjs-test.invalid\tJS [not allowed]\n1\t\tChild [not allowed]\n2\t\tD [not allowed]")
        let other = await listFrames(["--json"], in: away.app)
        let objects = try #require(JSONSerialization.jsonObject(with: Data(other.dropFirst(7).utf8)) as? [[String: Any]])
        #expect(objects.count == 3)
        #expect(frame(objects[0]) == "0 js-test.invalid https://js-test.invalid JS https://js-test.invalid/ refused")
        #expect(frame(objects[2]) == "2  ␀ D data:text/html,<title>D</title><p>c</p> refused")
    }

    @Test func answersTheChecksBeforeTheScript() async throws {
        let off = try fixture(site: site(optIn: false))
        defer { off.cleanUp() }
        #expect(await js("return 1", in: off.app) == "js disabled")
        #expect(await listFrames(in: off.app) == "js disabled")
        #expect(await js("return 1", alias: "NOPE", in: off.app) == "unknown site")

        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        // The window is no longer the window of its site.
        f.app.windowDidClose(f.browser)
        #expect(await js("return 1", in: f.app) == "window not open")
        #expect(await listFrames(in: f.app) == "window not open")
    }

    /// Like the other page commands (`navigate` and `read` came with 0.1.5): after a failed `navigate`, `js` and
    /// `list-frames` reply with the failure, and the script does not run on the page that is still there.
    @Test func answersTheFailureOfANavigateBeforeTheScript() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        #expect(await f.app.handle(ControlRequest(["JS", "navigate", "https://js-test.invalid/next"])!) == "ok")
        // The load of `navigate` meets a sign-in redirect: the app ends it there.
        #expect(f.browser.failRequestedNavigation(.signInRequired))
        #expect(await js("window.__after = 1; return 1", in: f.app) == "sign-in required")
        #expect(await listFrames(in: f.app) == "sign-in required")
        // The load of `navigate` ends with its own error; it does not replace the reason.
        await wait(until: !f.browser.webView.isLoading)
        #expect(f.browser.navigationFailure == .signInRequired)
        // A page that loads later ends the failure. The script of the refused call never ran.
        await load(in: f)
        #expect(f.browser.navigationFailure == nil)
        let after = await js("return typeof window.__after", in: f.app)
        #expect(after == "output:undefined")

        // The switch of the site comes first.
        let off = try fixture(site: site(optIn: false))
        defer { off.cleanUp() }
        #expect(await off.app.handle(ControlRequest(["JS", "navigate", "https://js-test.invalid/next"])!) == "ok")
        #expect(off.browser.failRequestedNavigation(.signInRequired))
        #expect(await js("return 1", in: off.app) == "js disabled")
        #expect(await listFrames(in: off.app) == "js disabled")
    }

    @Test func answersPageUnavailableWhenTheWindowCloses() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        // A script that never settles, then the window goes away: WebKit ends the evaluation.
        let never = ControlRequest(["JS", "js", "return new Promise(() => {})", "--timeout", "5000"])!
        let running = Task { await f.app.handle(never) }
        try await Task.sleep(for: .milliseconds(200))
        f.browser.close()
        #expect(await running.value == "page unavailable")
    }

    /// A local port that takes connections and never answers, until `stop`: the system completes a connection to
    /// a listening socket without `accept`.
    private final class SilentServer {
        let url: URL
        private var socket: Int32

        init() throws {
            socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let descriptor = socket
            let listens = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, size) == 0 && listen(descriptor, 16) == 0 && getsockname(descriptor, $0, &size) == 0
                }
            }
            url = URL(string: "http://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/")!
            try #require(listens)
        }

        /// Ends the connections; the next one is refused.
        func stop() {
            if socket >= 0 { close(socket) }
            socket = -1
        }

        deinit { stop() }
    }

    @Test func answersPageLoadingDuringTheMainDocument() async throws {
        let server = try SilentServer()
        defer { server.stop() }
        let f = try fixture(site: site(startURL: server.url.absoluteString))
        defer { f.cleanUp() }
        await load(in: f)
        // The server takes the connection and never answers: the main document stays in loading until it stops.
        f.browser.webView.load(URLRequest(url: server.url.appending(path: "next")))
        await wait(until: f.browser.pendingDocument)
        try #require(f.browser.pendingDocument)
        #expect(await js("return 1", in: f.app) == "page loading")
        #expect(await listFrames(in: f.app) == "page loading")
        #expect(await js("return 1", ["--json"], in: f.app) == "page loading")
        // When the navigation ends with the error page, the two verbs answer again.
        server.stop()
        await wait(until: !f.browser.pendingDocument && !f.browser.webView.isLoading)
        #expect(await listFrames(in: f.app) != "page loading")
    }

    @Test func runsInASubframe() async throws {
        let f = try fixture()
        await load(in: f)
        // A frame `srcdoc` has the origin of the page, thus it is allowed.
        #expect(await js("return location.href", ["--frame", "1"], in: f.app) == "output:about:srcdoc")
        #expect(await js("return document.title", ["--frame", "1"], in: f.app) == "output:Child")
        #expect(await js("return document.title", ["--frame", "0"], in: f.app) == "output:JS")
        #expect(await js("return 1", ["--frame", "2"], in: f.app) == "frame not found")
        // A frame that was removed leaves the registry at the next probe.
        _ = try await f.browser.webView.evaluateJavaScript("document.querySelector('iframe').remove()")
        #expect(await js("return 1", ["--frame", "1"], in: f.app) == "frame not found")
        f.cleanUp()

        let data = try fixture()
        defer { data.cleanUp() }
        await load(PageJSTests.html + "<iframe src=\"data:text/html,<title>D</title><p>c</p>\"></iframe>", in: data, entries: 2)
        // A frame `data:` has the origin `null`.
        let refused = await js("return 1", ["--frame", "2"], in: data.app)
        #expect(refused == "frame not allowed")
        #expect(await js("return 1", ["--frame", "2", "--json"], in: data.app) == "frame not allowed")
    }

    @Test func listsTheFrames() async throws {
        let f = try fixture()
        await load(in: f)
        #expect(await listFrames(in: f.app) == "output:0\tjs-test.invalid\tJS\n1\t\tChild")
        let json = await listFrames(["--json"], in: f.app)
        let objects = try #require(JSONSerialization.jsonObject(with: Data(json.dropFirst(7).utf8)) as? [[String: Any]])
        #expect(json.hasPrefix("output:["))
        #expect(objects.count == 2)
        #expect(frame(objects[0]) == "0 js-test.invalid https://js-test.invalid JS https://js-test.invalid/ allowed")
        #expect(frame(objects[1]) == "1  https://js-test.invalid Child about:srcdoc allowed")
        f.cleanUp()

        let data = try fixture()
        defer { data.cleanUp() }
        await load(PageJSTests.html + "<iframe src=\"data:text/html,<title>D</title><p>c</p>\"></iframe>", in: data, entries: 2)
        #expect(await listFrames(in: data.app) == "output:0\tjs-test.invalid\tJS\n1\t\tChild\n2\t\tD [not allowed]")
        let other = await listFrames(["--json"], in: data.app)
        let more = try #require(JSONSerialization.jsonObject(with: Data(other.dropFirst(7).utf8)) as? [[String: Any]])
        #expect(more.count == 3)
        #expect(frame(more[2]) == "2  ␀ D data:text/html,<title>D</title><p>c</p> refused")
    }

    /// The six fields of one object of `list-frames --json`, on one line. An empty origin is `␀`.
    private func frame(_ object: [String: Any]) -> String {
        let origin = object["origin"] as? String ?? "?"
        return [object["id"].map { "\($0)" } ?? "?", object["domain"] as? String ?? "?",
                origin.isEmpty ? "␀" : origin, object["title"] as? String ?? "?", object["url"] as? String ?? "?",
                object["allowed"] as? Bool == true ? "allowed" : "refused"].joined(separator: " ")
    }

    @Test func refusesARequestOnTheWrongPort() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        #expect(MessagePortClient.isListening(p.main))
        #expect(MessagePortClient.isListening(p.script))
        let script = ControlRequest(["JS", "js", "return 1"])!
        let list = ControlRequest(["JS", "list-frames"])!
        #expect(try await send(script, to: p.main).reply == "invalid")
        #expect(try await send(list, to: p.script).reply == "invalid")
        // The same requests on their own port work.
        #expect(try await send(script, to: p.script).reply == "output:1")
        #expect(try await send(list, to: p.main).reply.hasPrefix("output:"))
    }

    /// Waits for `signal`, then holds the calling thread for `seconds`. Synchronous: on the main actor it is the
    /// main actor that is busy.
    private nonisolated static func blockTheCallingThread(after signal: DispatchSemaphore, for seconds: Double) {
        signal.wait()
        Thread.sleep(forTimeInterval: seconds)
    }

    /// Sends a script that never settles until it runs, then one more call on the script port; gives that call
    /// and the count of tries. The port runs a call only when the main actor takes it before its deadline
    /// (`MessagePortServer.replyFromMainActor`): on a loaded machine the main actor can take it later, the
    /// caller gets `timed out` and no script ran, which is right, and the next call is not `busy`. The script
    /// marks the page first, so the next call tells the two cases apart; a try without the mark is sent again.
    /// The page holds the resolver of the promise: a promise that nothing holds is collected by the garbage
    /// collector of the page, WebKit then ends the call ("no longer reachable"), and the site is not `busy`.
    /// With `lateFirst`, the main actor is busy past the deadline of the first try, as under the load of a build.
    private func busyAfterANeverSettlingScript(_ p: Ports, lateFirst: Bool = false) async throws
        -> (reply: String, elapsed: Duration, at: Instant, tries: Int) {
        let never = ControlRequest(["JS", "js", "window.neverRan = true; return new Promise(r => { window.neverSettles = r })", "--timeout", "500"])!
        let next = ControlRequest(["JS", "js", "return 'after:' + (window.neverRan === true)"])!
        for tries in 1...5 {
            let start = ContinuousClock.now
            let first: (reply: String, at: Instant)
            if lateFirst && tries == 1 {
                // The send leaves from another thread while the main actor is busy for 1 s, past the 500 ms.
                let sending = DispatchSemaphore(value: 0)
                let name = p.script
                let late = Task.detached { () -> (reply: String, at: Instant) in
                    sending.signal()
                    let reply = try MessagePortClient.send(never.payload, to: name, timeout: 10).get()
                    return (String(decoding: reply, as: UTF8.self), ContinuousClock.now)
                }
                Self.blockTheCallingThread(after: sending, for: 1)
                first = try await late.value
            } else {
                let sent = try await send(never, to: p.script)
                first = (sent.reply, sent.at)
            }
            #expect(first.reply == "timed out")
            #expect(first.at - start >= .milliseconds(500))
            let second = try await send(next, to: p.script)
            if second.reply == "output:after:false" { continue }  // The script never ran: its deadline came first.
            return (second.reply, second.elapsed, second.at, tries)
        }
        Issue.record("the script that never settles never ran in 5 tries")
        return ("", .zero, ContinuousClock.now, 5)
    }

    @Test func timesOutOnTheScriptPort() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        // `--timeout 0` means no limit: the client waits as long as the script needs. Before the script that never
        // settles: after it, `js` answers `busy` for this window until it closes.
        let slow = ControlRequest(["JS", "js", "return await new Promise(r => setTimeout(() => r('slow'), 300))", "--timeout", "0"])!
        #expect(slow.clientTimeoutSeconds == 1e12)
        #expect(try await send(slow, to: p.script).reply == "output:slow")
        // A script that never settles: the next call on the same port is `busy`, at once.
        let second = try await busyAfterANeverSettlingScript(p)
        #expect(second.reply == "busy")
        #expect(second.elapsed < .seconds(2))
        // The fallback of the main port is another one, and the main port answers.
        let status = ControlRequest(["JS", "status"])!
        #expect(try await send(status, to: p.main).reply.hasPrefix("output:"))
    }

    /// The deploy of 0.1.6 failed in `timesOutOnTheScriptPort`: the next call was `output:after`, not `busy`. Two
    /// causes give it: the main actor took the call after its deadline (no script ran), or the page collected a
    /// promise that nothing held (the script ended). Here the first try comes late; the helper sees it and tries
    /// again, and the second try needs the held promise: with `new Promise(() => {})` it ends at once.
    @Test func aLateMainActorDoesNotLoseTheBusyCheck() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        let second = try await busyAfterANeverSettlingScript(p, lateFirst: true)
        #expect(second.tries >= 2)  // The first try came too late and ran no script.
        #expect(second.reply == "busy")
    }

    /// The script continues after `timed out`: `js` answers `busy` until it ends, and the script of that call
    /// does not run. The two calls go through the script port.
    @Test func answersBusyAfterATimeOut() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        // Time enough to start the script on a loaded machine: a call that starts after its deadline runs none.
        let first = try await send(heldScript(1, timeout: 2000), to: p.script)
        #expect(first.reply == "timed out")
        #expect(first.elapsed >= .milliseconds(2000))
        try await waitUntilHeld(1, in: f)
        // The first script does not end before `release`: a reply here did not wait for it.
        let second = try await send(ControlRequest(["JS", "js", "return window.hits = 2", "--timeout", "5000"])!, to: p.script)
        #expect(second.reply == "busy")
        // The first script ended: `js` answers its result, and the second script never ran.
        try await release(1, in: f)
        #expect(await waitUntilNoScriptRuns(in: f.app) == "output:1")
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits"])!, to: p.script).reply == "output:1")
        #expect(try await send(ControlRequest(["JS", "js", "return 'after'"])!, to: p.script).reply == "output:after")
    }

    /// A script that continues after its `timed out` makes `busy` for its site only: a `js` of another site of the
    /// app runs and gives its result. The calls go through the script port.
    @Test func answersBusyForTheSiteOfTheScriptOnly() async throws {
        let first = try fixture()
        defer { first.cleanUp() }
        let second = try secondSite(site(alias: "TWO", startURL: "https://js-two.invalid/"), in: first)
        defer { second.cleanUp() }
        await load(in: first)
        await load(in: second)
        let p = try ports(first)
        defer { withExtendedLifetime(p) {} }
        // The script of the first site continues after its `timed out`, until `release`.
        #expect(try await send(heldScript(1, timeout: 2000), to: p.script).reply == "timed out")
        try await waitUntilHeld(1, in: first)
        // A `js` of the second site runs and gives its result: it does not wait for the script of the first.
        #expect(try await send(ControlRequest(["TWO", "js", "return 'other'", "--timeout", "5000"])!, to: p.script).reply == "output:other")
        // A `js` of the first site is `busy`, before its script ends.
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits = 2", "--timeout", "5000"])!, to: p.script).reply == "busy")
        // The first script ended: `js` answers its result, the `busy` call never ran, and the second site has
        // the page world of its own window.
        try await release(1, in: first)
        #expect(await waitUntilNoScriptRuns(in: first.app) == "output:1")
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits"])!, to: p.script).reply == "output:1")
        #expect(try await send(ControlRequest(["TWO", "js", "return window.hits"])!, to: p.script).reply == "output:")

        // The same during a script that did not time out: its call goes through `handle`, thus the port is free.
        let running = heldScript(3, timeout: 5000)
        let runningTask = Task { await first.app.handle(running) }
        try await waitUntilHeld(3, in: first)
        #expect(try await send(ControlRequest(["TWO", "js", "return 'again'"])!, to: p.script).reply == "output:again")
        #expect(await js("return 1", in: first.app) == "busy")
        #expect(await js("return 1", alias: "TWO", in: first.app) == "output:1")
        try await release(3, in: first)
        #expect(await runningTask.value == "output:3")
    }

    /// The queue of the script port holds a request behind a script. The time of a `js` call counts from its send
    /// (`ControlRequest.appDeadline`): a call whose time is over when it comes out of the queue gets `timed out` at
    /// once, and its script never runs. The control is the same call with the time of its send: it waits, then runs.
    @Test func aCallWhoseTimeIsOverTimesOutWithoutAScript() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        // The second call carries a time 60 seconds in the past: its default timeout of 4 seconds ended long ago.
        var late = ControlRequest(["JS", "js", "return window.hits = 2"])!
        late.sentUptime = ProcessInfo.processInfo.systemUptime - 60
        let firstTask = Task { try await send(heldScript(1, timeout: 60_000), to: p.script) }
        try await waitUntilHeld(1, in: f)
        let secondTask = Task { try await send(late, to: p.script) }
        try await Task.sleep(for: .milliseconds(300))
        let released = try await release(1, in: f)
        #expect(try await firstTask.value.reply == "output:1")
        let second = try await secondTask.value
        // `timed out`, after the first script: the queue held the request while that script ran. Not `busy`, and
        // not the 4 seconds of a new default timeout after it.
        #expect(second.reply == "timed out")
        #expect(second.at >= released)
        #expect(second.at < released + .seconds(3))
        // No script of the second call ran.
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits"])!, to: p.script).reply == "output:1")

        // The control: the same call with the time of its send, and time enough, waits behind the first script,
        // then runs, and the caller gets its result. `output:2` after the release shows the order: the first
        // script sets the same variable to 3 when it ends.
        let controlFirstTask = Task { try await send(heldScript(3, timeout: 60_000), to: p.script) }
        try await waitUntilHeld(3, in: f)
        let next = ControlRequest(["JS", "js", "return [window.hits, window.hits = 2]", "--timeout", "30000"])!
        let controlTask = Task { try await send(next, stamped: true, to: p.script) }
        try await Task.sleep(for: .milliseconds(300))
        let controlReleased = try await release(3, in: f)
        #expect(try await controlFirstTask.value.reply == "output:3")
        let control = try await controlTask.value
        #expect(control.reply == "output:[3,2]")
        #expect(control.at >= controlReleased)

        // Through `handle` a request always runs: `handle` has no deadline, the port has it. `busy` has one cause,
        // a script of the same site that runs.
        var past = ControlRequest(["JS", "js", "return window.hits = 3"])!
        past.sentUptime = ProcessInfo.processInfo.systemUptime - 60
        #expect(await f.app.handle(past) == "output:3")
        var pastUnknown = ControlRequest(["NOPE", "js", "return window.hits = 10"])!
        pastUnknown.sentUptime = ProcessInfo.processInfo.systemUptime - 60
        #expect(await f.app.handle(pastUnknown) == "unknown site")
        #expect(await js("return window.hits", in: f.app) == "output:3")
    }

    /// The time of a `js` call counts from its send: a call that waits behind another script runs with the time
    /// that remains, and its caller gets `timed out` when its script needs more. The calls go through the script port.
    @Test func aCallThatWaitedRunsWithTheTimeThatRemains() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        // The second call waits 2000 ms or more behind the first script. Its `--timeout 4000` ends 4000 ms after its
        // send, and its script does not end before `release`: `timed out`.
        let firstTask = Task { try await send(heldScript(1, timeout: 60_000), to: p.script) }
        try await waitUntilHeld(1, in: f)
        let secondTask = Task { try await send(heldScript(2, timeout: 4000), stamped: true, to: p.script) }
        try await Task.sleep(for: .milliseconds(2000))
        let released = try await release(1, in: f)
        #expect(try await firstTask.value.reply == "output:1")
        // Its script started with the time that remained.
        try await waitUntilHeld(2, in: f)
        let second = try await secondTask.value
        #expect(second.reply == "timed out")
        #expect(second.elapsed >= .milliseconds(4000))
        // Not 4000 ms after the start of its script, which is after the release: the time counts from the send.
        #expect(second.at < released + .milliseconds(4000))
        // Its script continues in the page until its release.
        try await release(2, in: f)
        #expect(await waitUntilNoScriptRuns(in: f.app) == "output:2")

        // The control: a second call with time enough waits behind the first script, runs and gives its result.
        let controlFirstTask = Task { try await send(heldScript(3, timeout: 60_000), to: p.script) }
        try await waitUntilHeld(3, in: f)
        let next = ControlRequest(["JS", "js", "return await new Promise(r => setTimeout(() => r(window.hits = 4), 300))",
                                   "--timeout", "30000"])!
        let controlTask = Task { try await send(next, stamped: true, to: p.script) }
        try await Task.sleep(for: .milliseconds(300))
        let controlReleased = try await release(3, in: f)
        #expect(try await controlFirstTask.value.reply == "output:3")
        let control = try await controlTask.value
        #expect(control.reply == "output:4")
        #expect(control.at >= controlReleased + .milliseconds(300))
    }

    /// The queue of the script port is serial: it holds a request behind a script until that script ends, and the
    /// flag is clear then (`aCallWhoseTimeIsOverTimesOutWithoutAScript` is the case of the port). This test is about
    /// the flag: its first script goes through `handle` in a task, as the task of the port does, and its second
    /// call goes through the script port. `answersBusyAfterATimeOut` is the other case of the port.
    @Test func answersBusyDuringAScript() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        let first = heldScript(1, timeout: 5000)
        let firstTask = Task { await f.app.handle(first) }
        try await waitUntilHeld(1, in: f)
        // The first script does not end before `release`: every reply until then came during it.
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits = 2", "--timeout", "5000"])!, to: p.script).reply == "busy")
        // The other verbs never answer `busy`.
        #expect(try await send(ControlRequest(["JS", "list-frames"])!, to: p.main).reply.hasPrefix("output:"))
        #expect(try await send(ControlRequest(["JS", "status"])!, to: p.main).reply.hasPrefix("output:"))
        #expect(await listFrames(in: f.app).hasPrefix("output:"))
        // `unknown site` comes before `busy`: the check needs the site.
        #expect(try await send(ControlRequest(["NOPE", "js", "return 1"])!, to: p.script).reply == "unknown site")
        #expect(await js("return 1", alias: "NOPE", in: f.app) == "unknown site")
        // The first script ended: `js` answers its result, and the second script never ran.
        try await release(1, in: f)
        #expect(await firstTask.value == "output:1")
        #expect(try await send(ControlRequest(["JS", "js", "return window.hits"])!, to: p.script).reply == "output:1")
        #expect(try await send(ControlRequest(["JS", "js", "return 'again'"])!, to: p.script).reply == "output:again")
    }

    @Test func theMainPortAnswersDuringAScript() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        await load(in: f)
        let p = try ports(f)
        defer { withExtendedLifetime(p) {} }
        let scriptTask = Task { try await send(heldScript(1, timeout: 60_000), to: p.script) }
        // The script is running when the status arrives, and it does not end before `release`: the main port
        // does not wait for it.
        try await waitUntilHeld(1, in: f)
        #expect(try await send(ControlRequest(["JS", "status"])!, to: p.main).reply.hasPrefix("output:"))
        let released = try await release(1, in: f)
        let script = try await scriptTask.value
        #expect(script.reply == "output:1")
        #expect(script.at >= released)
    }

    @Test func oneETwelveSecondsOnTheClient() async throws {
        let name = MessagePortServer.name(prefix: "io.bobuk.lowkey.test.js", version: 1, pid: getpid())
        let server = try #require(MessagePortServer(name: name) { _, _ in
            Thread.sleep(forTimeInterval: 0.3)
            return Data("ok".utf8)
        })
        defer { withExtendedLifetime(server) {} }
        let start = ContinuousClock.now
        let reply = try MessagePortClient.send(Data("x".utf8), to: name, timeout: 1e12).get()
        #expect(reply == Data("ok".utf8))
        #expect(ContinuousClock.now - start >= .milliseconds(300))
    }
}
