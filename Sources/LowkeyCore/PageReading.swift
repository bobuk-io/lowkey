import Foundation

/// Checks `lowkeyctl navigate` targets.
public enum PageNavigation {
    /// Raw values are the control replies.
    public enum Refusal: String, Error, Sendable {
        case invalidURL = "invalid url"
        case wrongSiteOrigin = "wrong site origin"
    }

    /// Why `navigate`'s load ended without its page. Raw values are the control replies.
    public enum Failure: String, Error, Sendable {
        case navigationFailed = "navigation failed"
        case signInRequired = "sign-in required"
        case redirectedOffSite = "redirected off site"
    }

    /// Where `navigate`'s load may go next.
    public enum Step: Equatable, Sendable { case follow, signIn, offSite }

    /// Only the saved origin is followed; a sign-in provider means the session has ended.
    public static func step(to url: URL, site: Site) -> Step {
        if isSavedOrigin(url, site: site) { return .follow }
        return AuthProviders.isSignIn(url) ? .signIn : .offSite
    }

    /// Fragment-only: WebKit scrolls and nothing commits. Case, default ports and an empty path don't count.
    public static func differsOnlyByFragment(_ current: URL, _ target: URL) -> Bool {
        guard target.fragment != nil, let origin = Origin(current), origin == Origin(target) else { return false }
        func rest(_ url: URL) -> String {
            let path = url.path(percentEncoded: true)
            return (path.isEmpty ? "/" : path) + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
        }
        return rest(current) == rest(target)
    }

    public static func target(_ text: String, site: Site) -> Result<URL, Refusal> {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else { return .failure(.invalidURL) }
        return isSavedOrigin(url, site: site) ? .success(url) : .failure(.wrongSiteOrigin)
    }

    /// Page commands work only on the start URL's origin, not on the site's extra origins.
    public static func isSavedOrigin(_ url: URL, site: Site) -> Bool {
        guard let origin = Origin(url), let start = site.url.flatMap(Origin.init) else { return false }
        return origin == start
    }
}

/// The load `navigate` started, fed with WebKit's navigation events. `ID` is `WKNavigation` in the app.
public struct NavigationRequest<ID: Equatable> {
    /// The requested load until it commits or ends; `wait` and `read` reply `pending` meanwhile.
    public private(set) var pending: ID?
    /// The requested load until it commits or ends, also after `fail`: its redirects, password
    /// requests and downloads stay refused.
    public private(set) var guarded: ID?
    /// What `read` replies instead of the page, until the next `navigate` or a later page.
    public private(set) var failure: PageNavigation.Failure?
    private var target: URL?
    private var requestedID: ID?
    private var started = false
    private var resetBy: ID?

    public init() {}

    public var isPending: Bool { pending != nil }
    public var isGuarded: Bool { guarded != nil }

    /// A new request replaces the last one. `sameDocument`: only the fragment differs from the page
    /// shown, so WebKit scrolls and nothing loads. `id` is nil when WebKit did not start a load.
    public mutating func requested(_ id: ID?, target: URL, sameDocument: Bool) {
        failure = nil; resetBy = nil; started = false; self.target = target; requestedID = id
        pending = sameDocument ? nil : id
        guarded = pending
        if id == nil && !sameDocument { failure = .navigationFailed }
    }

    /// A main-frame action decided before the requested load started; only one for the target is the request's.
    public mutating func decided(_ url: URL?, allowed: Bool) {
        guard guarded != nil, !started, !allowed, url == target else { return }
        fail(.navigationFailed)
        guarded = nil
    }

    public mutating func started(_ id: ID?) {
        if guarded == nil, !started, id != nil, id == requestedID {
            pending = id  // Taken for a same-document change, but WebKit loads it after all.
            guarded = id
        }
        if guarded != nil {
            if id != nil, id == guarded { started = true; return }
            fail(.navigationFailed) // Replaced by another load.
            guarded = nil
        } else if failure != nil {
            resetBy = id
        }
    }

    /// `web`: an http(s) page, not the error page of a failure.
    public mutating func committed(_ id: ID?, web: Bool) {
        if guarded != nil {
            guard id != nil, id == guarded else {
                fail(.navigationFailed)
                guarded = nil
                return
            }
            guarded = nil
            if pending != nil { pending = nil; return }
        }
        // The request's own page after all (an old page's password request failed it), or a later one.
        if web, id != nil, id == resetBy { failure = nil; resetBy = nil }
    }

    public mutating func failed(_ id: ID?) {
        guard id != nil, id == guarded else { return }
        fail(.navigationFailed)
        guarded = nil
    }

    /// The page's web process ended; the requested load reports nothing more.
    public mutating func interrupted() {
        fail(.navigationFailed)
        guarded = nil
    }

    /// Ends the request without its page; false when none is pending. The load stays guarded.
    @discardableResult public mutating func fail(_ reason: PageNavigation.Failure) -> Bool {
        guard let id = pending else { return false }
        pending = nil; failure = reason; resetBy = id
        return true
    }
}

/// What `lowkeyctl read` prints.
public struct PageReadout: Codable, Equatable, Sendable {
    public struct Link: Codable, Equatable, Sendable {
        public var href: String
        public var text: String
        public init(href: String, text: String) { self.href = href; self.text = text }
    }

    public static let maximumOutputBytes = 1_048_576

    public var url: String
    public var title: String
    public var text: String
    public var links: [Link]
    /// The HTTP status of the page's response, when known.
    public var status: Int?
    public var truncated: Bool

    public init(url: String, title: String, text: String, links: [Link], truncated: Bool = false) {
        self.url = url; self.title = title; self.text = text; self.links = links; self.truncated = truncated
    }

    public init?(scriptResult: Any?) {
        guard let object = scriptResult as? [String: Any], let url = object["url"] as? String else { return nil }
        let links = (object["links"] as? [[String: Any]] ?? []).compactMap { link -> Link? in
            guard let href = link["href"] as? String else { return nil }
            return Link(href: href, text: link["text"] as? String ?? "")
        }
        self.init(url: url, title: object["title"] as? String ?? "", text: object["text"] as? String ?? "",
                  links: links, truncated: object["truncated"] as? Bool ?? false)
    }

    /// JSON shortens the text first, then drops links: on a listing page the links are the data.
    public func output(json: Bool, limit: Int = PageReadout.maximumOutputBytes) -> String {
        guard json else { return Self.prefix(text, utf8Bytes: limit) }
        if let whole = encoded(self, limit: limit) { return whole }

        var readout = self
        readout.truncated = true
        // Binary search: O(log n) encodes.
        let characters = Array(text)
        readout.text = ""
        if encoded(readout, limit: limit) != nil {
            let kept = Self.longestFitting(characters.count) { count in
                var candidate = readout
                candidate.text = String(characters[..<count])
                return encoded(candidate, limit: limit) != nil
            }
            readout.text = String(characters[..<kept])
            return encoded(readout, limit: limit) ?? ""
        }
        let kept = Self.longestFitting(links.count) { count in
            var candidate = readout
            candidate.links = Array(links[..<count])
            return encoded(candidate, limit: limit) != nil
        }
        readout.links = Array(links[..<kept])
        if let fitting = encoded(readout, limit: limit) { return fitting }
        // Last resort.
        let titleCharacters = Array(title)
        let keptTitle = Self.longestFitting(titleCharacters.count) { count in
            var candidate = readout
            candidate.title = String(titleCharacters[..<count])
            return encoded(candidate, limit: limit) != nil
        }
        readout.title = String(titleCharacters[..<keptTitle])
        if let fitting = encoded(readout, limit: limit) { return fitting }
        readout.url = ""
        return encoded(readout, limit: limit) ?? ""
    }

    private func encoded(_ readout: PageReadout, limit: Int) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(readout), data.count <= limit else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func longestFitting(_ upperBound: Int, fits: (Int) -> Bool) -> Int {
        var low = 0, high = upperBound
        while low < high {
            let middle = (low + high + 1) / 2
            if fits(middle) { low = middle } else { high = middle - 1 }
        }
        return low
    }

    private static func prefix(_ text: String, utf8Bytes limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var bytes = 0, count = 0
        for character in text {
            bytes += character.utf8.count
            if bytes > limit { break }
            count += 1
        }
        return String(text.prefix(count))
    }
}
