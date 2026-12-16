import LowkeyCore
import WebKit

/// `lowkeyctl js` and `list-frames`. The script of the user runs in the page world of one frame of a site
/// window, after the checks of the origin; the frames are the ones of the window's registry.
@MainActor enum PageJS {
    /// One frame that passed the checks: what the script needs to run there.
    struct Target {
        /// The location and the origin the probe read.
        let snapshot: FrameSnapshot
        /// `nil` for the main frame, else the handle of the frame.
        let frame: WKFrameInfo?
    }

    /// What the checks before the script give: the frame, or the reply of the first check that failed.
    enum Checked {
        case frame(Target)
        case reply(String)

        /// The frame, or `nil` when a check failed.
        var target: Target? {
            if case .frame(let target) = self { return target }
            return nil
        }
    }

    static func run(code: String, frame: Int, json: Bool,
                    in browser: BrowserWindowController, site: Site) async -> String {
        switch await target(frame, in: browser, site: site) {
        case .reply(let reply): return reply
        case .frame(let target): return await execute(code: code, json: json, in: target, browser: browser)
        }
    }

    /// The checks before the script. The first that fails gives the reply.
    static func target(_ frame: Int, in browser: BrowserWindowController, site: Site) async -> Checked {
        guard !browser.pendingDocument else { return .reply("page loading") }
        guard let registry = browser.frameRegistry else { return .reply("page unavailable") }
        // The probe reads the location in the isolated world. A subframe that is gone or replaced leaves the registry.
        let snapshot: FrameSnapshot
        var handle: WKFrameInfo?
        if frame == 0 {
            guard let main = await registry.probe(0) else { return .reply("page unavailable") }
            snapshot = main
        } else {
            guard let entry = registry.entries.first(where: { $0.id == frame }) else { return .reply("frame not found") }
            guard let subframe = await registry.probe(frame) else { return .reply("frame not found") }
            snapshot = subframe
            handle = entry.frameInfo
        }
        // The origin is the one the probe read: `null` (a frame `data:`) is not part of the site. The main frame
        // has the reply of the page commands; a subframe out of the site has its own reply.
        guard LinkPolicy.isPartOfSite(origin: snapshot.origin, site: site) else {
            return .reply(frame == 0 ? wrongOrigin : "frame not allowed")
        }
        return .frame(Target(snapshot: snapshot, frame: handle))
    }

    /// The evaluation in the page world of the frame, then the checks of the result.
    static func execute(code: String, json: Bool, in target: Target, browser: BrowserWindowController) async -> String {
        let result: Result<Any, Error>
        do {
            // `undefined` gives `nil`: it stays in the `Any` as an optional, and `ScriptOutput` reads `null` there.
            let value: Any = try await browser.webView.callAsyncJavaScript(
                script(code), arguments: ["__lowkeyHref": target.snapshot.href], in: target.frame, contentWorld: .page) as Any
            result = .success(value)
        } catch {
            result = .failure(error)
        }
        switch result {
        case .failure(let error): return Self.reply(to: error)
        case .success(let value):
            // The document changed between the probe and the script.
            guard value as? String != Self.wrongOrigin else { return Self.wrongOrigin }
            return Self.output(value, json: json)
        }
    }

    static func listFrames(json: Bool, in browser: BrowserWindowController, site: Site) async -> String {
        guard !browser.pendingDocument else { return "page loading" }
        guard let registry = browser.frameRegistry else { return "page unavailable" }
        let frames = await registry.liveFrames()
        guard frames.first?.id == 0 else { return "page unavailable" }
        let infos = frames.map { snapshot in
            FrameInfo(id: snapshot.id, domain: URL(string: snapshot.href)?.host() ?? "",
                      origin: snapshot.origin == "null" ? "" : snapshot.origin,
                      url: snapshot.href, title: snapshot.title,
                      allowed: LinkPolicy.isPartOfSite(origin: snapshot.origin, site: site))
        }
        let text = ScriptOutput.frames(infos, json: json)
        return ScriptOutput.fitsCap(text) ? "output:" + text : "result too large"
    }

    // MARK: The result of the evaluation

    private static let wrongOrigin = "wrong site origin"

    /// The result is `[tag, value]`, or the string `wrong site origin` when the document changed between
    /// the probe and the script.
    private static func output(_ value: Any, json: Bool) -> String {
        guard let items = value as? NSArray, items.count == 2, let tag = items[0] as? String else {
            return "unsupported result type"
        }
        // The writer stops when the text is above the cap: a result far above the cap is never built.
        switch ScriptOutput.checkedText(from: items[1], tag: tag, json: json) {
        case .text(let text): return "output:" + text
        case .unsupported: return "unsupported result type"
        case .tooLarge: return "result too large"
        }
    }

    private static func reply(to error: Error) -> String {
        let failure = error as NSError
        guard failure.domain == WKError.errorDomain else { return "page unavailable" }
        switch WKError.Code(rawValue: failure.code) {
        case .javaScriptExceptionOccurred:
            let message = failure.userInfo[exceptionMessage] as? String
            guard message != unreachableHandler else { return "page unavailable" }
            // The message is the text of WebKit. The line and the column are not in the reply (D3).
            return "js error: " + (message ?? failure.localizedDescription)
        case .javaScriptResultTypeIsUnsupported:
            return "unsupported result type"
        default:
            return "page unavailable"
        }
    }

    /// The key of the message in `userInfo` of `WKErrorDomain` code 4. WebKit has no Swift name for it.
    private static let exceptionMessage = "WKJavaScriptExceptionMessage"

    /// The message of code 4 when the document or the web view went away before the script ended: about one
    /// second after a navigation of the frame or the close of the window. WebKit reports it as an exception,
    /// but the script did not throw, thus the reply is `page unavailable`. Measured on 2026-12-15.
    private static let unreachableHandler = "Completion handler for function call is no longer reachable"

    /// The body of an async function, so the code of the user can `await` and `return`. The code of the user
    /// is in the source, because a source cannot be an argument; the `href` goes through `arguments:`.
    /// The inner function gives the value of `return` of the user to the tag and to the result: without
    /// `return`, the value is `undefined`. The guard compares the `href` the probe read with the `href` at the
    /// start of the script.
    private static func script(_ code: String) -> String {
        """
        if (location.href !== __lowkeyHref) return '\(wrongOrigin)';
        const __lowkeyResult = await (async () => {
        \(code)
        })();
        return [Object.prototype.toString.call(__lowkeyResult), __lowkeyResult];
        """
    }
}
