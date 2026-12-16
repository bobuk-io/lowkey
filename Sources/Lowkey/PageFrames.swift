import WebKit

/// What the probe read in one live frame.
struct FrameSnapshot: Equatable {
    /// `0` for the main frame, else the number the registry gave the subframe.
    let id: Int
    /// `location.href`.
    let href: String
    /// `self.origin`: the origin of the document. A frame `srcdoc` or `about:blank` has the URL `about:`
    /// and the origin of its parent; a frame `data:` has the origin `null`.
    let origin: String
    /// `document.title`.
    let title: String
}

/// The frames of one window. WebKit has no public list of frames, so the registration script reports each
/// subframe when its document ends loading. The main frame is `0` and has no entry.
///
/// A frame has no stable ID, thus an entry keeps the token of the document it registered with. A probe that
/// reads another token shows a replaced document: the entry goes away and the new document registers under
/// a new number. lowkey never uses a number two times in one window.
@MainActor final class FrameRegistry {
    struct Entry {
        let id: Int
        /// 1 for a child of the main frame.
        let depth: Int
        /// The token of the document in the isolated world `.defaultClient`.
        let token: String
        /// The handle of the frame. It reaches the current document of that frame, and gives an error
        /// when the frame is gone.
        let frameInfo: WKFrameInfo
    }

    static let maximumFrames = 128

    /// In the order of the ids.
    private(set) var entries: [Entry] = []
    private var nextID = 1
    /// Changes on `removeAll()`: a registration that started before it must not add an entry after it.
    private var generation = 0
    /// The last prune at the cap found no stale entry, and no entry left since. The next registration at the
    /// cap does not prune again: it reads one entry (`readOne()`). `remove(_:)` and `removeAll()` clear it:
    /// an entry left, thus the next registration has room, or the next one at the cap prunes all the entries
    /// again. The flag alone is not enough: a frame that goes after the prune is seen only by a probe.
    private var prunedAtCap = false
    /// The place in `entries` of the entry that `readOne()` reads. The place moves after each read.
    private var nextRead = 0
    private unowned let webView: WKWebView

    init(webView: WKWebView) {
        self.webView = webView
    }

    /// The registration script ran in a subframe: `depth` is its depth below the main frame and `token`
    /// identifies the document.
    ///
    /// The registration does not probe the other entries: a page with N frames of one depth would cause
    /// N×(N−1)/2 evaluations of the web process when it loads. The entry of a frame that navigated stays
    /// until a probe reaches it: `probe()` removes it, and `PageJS.target` and `liveFrames()` probe an
    /// entry before they use it. The registry is pruned here only when it is full, to make room, and one
    /// time in a row: a registration that finds the cap after that prune reads one entry (`prunedAtCap`).
    func documentDidEnd(_ frameInfo: WKFrameInfo, depth: Int, token: String) async {
        // The main frame is `0` and needs no entry.
        guard !frameInfo.isMainFrame else { return }
        let start = generation
        if entries.count >= Self.maximumFrames {
            if prunedAtCap {
                await readOne()
            } else {
                prunedAtCap = true
                await prune()
            }
        }
        guard start == generation, entries.count < Self.maximumFrames else { return }
        entries.append(Entry(id: nextID, depth: depth, token: token, frameInfo: frameInfo))
        nextID += 1
    }

    /// Probes each entry, in the order of the ids: an entry whose document was replaced or whose frame is
    /// gone leaves. The entries are the ones that are there when the prune starts.
    func prune() async {
        for entry in entries {
            _ = await probe(entry.id)
        }
    }

    /// The read of one registration at the cap, after the full prune: one entry, then the next one at the
    /// next registration. A page with many frames above the cap costs one probe for each, and a stale entry
    /// leaves in at most `maximumFrames` registrations.
    private func readOne() async {
        guard !entries.isEmpty else { return }
        let index = min(nextRead, entries.count - 1)
        _ = await probe(entries[index].id)
        nextRead = index + 1 < entries.count ? index + 1 : 0
    }

    /// Reads the location, the origin and the title of a frame. `nil` when the frame is not known or is gone;
    /// a subframe whose document was replaced or that gives an error leaves the registry.
    func probe(_ id: Int) async -> FrameSnapshot? {
        let frame: WKFrameInfo?
        let token: String
        if id == 0 {
            frame = nil
            token = ""
        } else {
            guard let entry = entries.first(where: { $0.id == id }) else { return nil }
            frame = entry.frameInfo
            token = entry.token
        }
        guard let values = await read(in: frame) else {
            if id != 0 { remove(id) }
            return nil
        }
        if id != 0 && values[3] != token {
            remove(id)
            return nil
        }
        return FrameSnapshot(id: id, href: values[0], origin: values[1], title: values[2])
    }

    /// The main frame, then each live entry, in the order of the ids.
    func liveFrames() async -> [FrameSnapshot] {
        var result = await probe(0).map { [$0] } ?? []
        for entry in entries {
            if let snapshot = await probe(entry.id) { result.append(snapshot) }
        }
        return result
    }

    /// Removes one entry. Only `probe()` calls it: a stale entry leaves through a probe and in no other way.
    func remove(_ id: Int) {
        entries.removeAll { $0.id == id }
        prunedAtCap = false
    }

    func removeAll() {
        entries.removeAll()
        prunedAtCap = false
        generation += 1
    }

    // MARK: Probe

    /// `location.origin` gives `null` for a frame `srcdoc` and a frame `about:blank` in WebKit, although
    /// the document has the origin of its parent. `self.origin` gives that origin. Measured on 2026-12-14.
    private static let probeScript = """
    [location.href, self.origin, document.title,
     typeof globalThis.__lowkeyFrameToken === 'string' ? globalThis.__lowkeyFrameToken : '']
    """

    /// The form with a completion handler is the one that gives a `Result`.
    private func read(in frame: WKFrameInfo?) async -> [String]? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(Self.probeScript, in: frame, in: .defaultClient,
                                       completionHandler: { continuation.resume(returning: Self.values(from: $0)) })
        }
    }

    /// `[href, origin, title, token]`, or `nil` when the evaluation fails or gives another shape.
    /// An error is also `WKErrorDomain` code 12: the frame is gone.
    private static func values(from result: Result<Any, Error>) -> [String]? {
        switch result {
        case .success(let value):
            guard let strings = value as? [String], strings.count == 4 else { return nil }
            return strings
        case .failure:
            return nil
        }
    }
}
