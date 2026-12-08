import Foundation
import Testing
import LowkeyCore

private let site = Site(id: UUID(), alias: "NEWS", startURL: "https://news.example.com/start",
                        extraOrigins: ["https://cdn.example.org", "*.example.net", "http://lan.example:8080"])

@Suite struct PageNavigationTests {
    @Test(arguments: [
        "https://news.example.com/other/path?q=1#top",
        "https://news.example.com:443/",
        "HTTPS://NEWS.EXAMPLE.COM/upper",
    ]) func acceptsTheSavedOrigin(_ text: String) throws {
        let url = try PageNavigation.target(text, site: site).get()
        #expect(url.absoluteString == text)
    }

    @Test(arguments: [
        "https://evil.example.com/",
        "https://example.net/",
        "http://news.example.com/",
        "https://news.example.com:8443/",
        "http://cdn.example.org/",
        "http://lan.example/x",
        "https://cdn.example.org/a",
        "https://a.example.net/b",
        "http://lan.example:8080/x",
    ]) func refusesOtherOriginsIncludingExtraOrigins(_ text: String) {
        #expect(PageNavigation.target(text, site: site) == .failure(.wrongSiteOrigin))
    }

    @Test(arguments: [
        "", "/relative/path", "news.example.com/page", "//news.example.com/x",
        "javascript:alert(1)", "file:///etc/hosts", "data:text/html,<p>x</p>",
        "ftp://news.example.com/", "https:///nohost",
        "https://user:pass@news.example.com/", "https://user@news.example.com/",
    ]) func refusesInvalidURLs(_ text: String) {
        #expect(PageNavigation.target(text, site: site) == .failure(.invalidURL))
    }

    @Test func refusalsAreControlReplies() {
        #expect(PageNavigation.Refusal.invalidURL.rawValue == "invalid url")
        #expect(PageNavigation.Refusal.wrongSiteOrigin.rawValue == "wrong site origin")
    }

    @Test func fragmentOnlyTargetsAreSameDocument() {
        let page = URL(string: "https://demo.example.test/list?page=2")!
        #expect(PageNavigation.differsOnlyByFragment(page, URL(string: "https://demo.example.test/list?page=2#item")!))
        #expect(PageNavigation.differsOnlyByFragment(URL(string: "https://demo.example.test/list?page=2#top")!,
                                                     URL(string: "https://demo.example.test/list?page=2#item")!))
        #expect(!PageNavigation.differsOnlyByFragment(page, page))
        #expect(!PageNavigation.differsOnlyByFragment(page, URL(string: "https://demo.example.test/list?page=3#item")!))
        #expect(!PageNavigation.differsOnlyByFragment(page, URL(string: "http://demo.example.test/list?page=2#item")!))
        #expect(!PageNavigation.differsOnlyByFragment(URL(string: "https://demo.example.test/list#a")!,
                                                      URL(string: "https://demo.example.test/list")!))
    }
}

@Suite struct NavigationStepTests {
    @Test func onlyTheSavedOriginIsFollowed() {
        #expect(PageNavigation.step(to: URL(string: "https://news.example.com/next")!, site: site) == .follow)
        #expect(PageNavigation.step(to: URL(string: "https://cdn.example.org/a")!, site: site) == .offSite)
        #expect(PageNavigation.step(to: URL(string: "http://news.example.com/")!, site: site) == .offSite)
        #expect(PageNavigation.step(to: URL(string: "https://elsewhere.example/")!, site: site) == .offSite)
        #expect(PageNavigation.step(to: URL(string: "https://accounts.google.com/signin")!, site: site) == .signIn)
    }
}

@Suite struct NavigationRequestTests {
    private let target = URL(string: "https://news.example.com/next#top")!

    @Test func pendingAndGuardedUntilItsOwnLoadCommits() {
        var request = NavigationRequest<Int>()
        // A fragment on a different document is still a load.
        request.requested(1, target: target, sameDocument: false)
        #expect(request.isPending && request.isGuarded)
        request.failed(9)  // A load this one cancelled reports late.
        request.decided(URL(string: "https://elsewhere.example/")!, allowed: false)  // Not this request's action.
        request.started(1)
        #expect(request.isPending && request.isGuarded)
        request.committed(1, web: true)
        #expect(!request.isPending && !request.isGuarded && request.failure == nil)
    }

    @Test func aSameDocumentTargetLoadsNothing() {
        var request = NavigationRequest<Int>()
        request.requested(1, target: target, sameDocument: true)
        #expect(!request.isPending && !request.isGuarded && request.failure == nil)
    }

    @Test func notStartedDeclinedReplacedOrCrashedLoadsFail() {
        var request = NavigationRequest<Int>()
        request.requested(nil, target: target, sameDocument: false)
        #expect(!request.isPending && request.failure == .navigationFailed)

        request.requested(1, target: target, sameDocument: false)
        request.decided(target, allowed: false)
        #expect(!request.isGuarded && request.failure == .navigationFailed)

        request.requested(2, target: target, sameDocument: false)
        request.started(3)
        #expect(!request.isPending && !request.isGuarded && request.failure == .navigationFailed)

        request.requested(4, target: target, sameDocument: false)
        request.started(4)
        request.failed(4)
        #expect(!request.isGuarded && request.failure == .navigationFailed)

        request.requested(5, target: target, sameDocument: false)
        request.interrupted()
        #expect(!request.isPending && !request.isGuarded && request.failure == .navigationFailed)
    }

    /// A failure ends `read`'s wait, but the load itself stays guarded until WebKit ends it.
    @Test func aFailedLoadStaysGuardedUntilItEnds() {
        var request = NavigationRequest<Int>()
        var ended = request.fail(.signInRequired)
        #expect(!ended)
        request.requested(1, target: target, sameDocument: false)
        request.started(1)
        ended = request.fail(.signInRequired)
        #expect(ended && !request.isPending && request.isGuarded)
        ended = request.fail(.redirectedOffSite)
        #expect(!ended && request.failure == .signInRequired)
        request.failed(1)
        #expect(!request.isGuarded && request.failure == .signInRequired)
    }

    @Test func failureLastsUntilALaterPageOrTheNextRequest() {
        var request = NavigationRequest<Int>()
        request.requested(1, target: target, sameDocument: false)
        request.started(1)
        request.fail(.signInRequired)  // The old page asked for a password.
        // The requested load committing after all clears it; its error page would not.
        request.committed(1, web: true)
        #expect(request.failure == nil && !request.isGuarded)

        request.requested(2, target: target, sameDocument: false)
        request.started(2)
        request.fail(.redirectedOffSite)
        request.failed(2)
        request.committed(2, web: false)
        #expect(request.failure == .redirectedOffSite)
        request.started(6)
        request.committed(6, web: true)
        #expect(request.failure == nil)

        request.requested(7, target: target, sameDocument: false)
        request.fail(.signInRequired)
        request.requested(8, target: target, sameDocument: false)
        #expect(request.failure == nil && request.isPending)
    }
}

@Suite struct PageReadoutScriptResultTests {
    @Test func buildsTheReadoutFromTheScriptObject() {
        let result: [String: Any] = [
            "url": "https://news.example.com/", "title": "News", "text": "Hello", "truncated": true,
            "links": [["href": "https://news.example.com/a", "text": "A"], ["href": "https://news.example.com/b"],
                      ["text": "no href"], ["href": 5]] as [[String: Any]],
        ]
        #expect(PageReadout(scriptResult: result) == PageReadout(
            url: "https://news.example.com/", title: "News", text: "Hello",
            links: [PageReadout.Link(href: "https://news.example.com/a", text: "A"),
                    PageReadout.Link(href: "https://news.example.com/b", text: "")],
            truncated: true))
    }

    @Test func missingFieldsAreEmpty() {
        #expect(PageReadout(scriptResult: ["url": "https://news.example.com/"])
            == PageReadout(url: "https://news.example.com/", title: "", text: "", links: []))
    }

    @Test func refusesAnythingWithoutAURLString() {
        #expect(PageReadout(scriptResult: nil) == nil)
        #expect(PageReadout(scriptResult: "pending") == nil)
        #expect(PageReadout(scriptResult: ["title": "x"]) == nil)
        #expect(PageReadout(scriptResult: ["url": 1]) == nil)
    }
}

private func decode(_ output: String) throws -> PageReadout {
    try JSONDecoder().decode(PageReadout.self, from: Data(output.utf8))
}

@Suite struct PageReadoutTests {
    private let links = [PageReadout.Link(href: "https://news.example.com/a", text: "First"),
                         PageReadout.Link(href: "https://news.example.com/b?x=1", text: "Second")]

    @Test func jsonShapeAndRoundTrip() throws {
        let readout = PageReadout(url: "https://news.example.com/", title: "News", text: "Hello\nworld", links: links)
        let output = readout.output(json: true)
        let object = try #require(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        #expect(Set(object.keys) == ["url", "title", "text", "links", "truncated"])
        #expect(object["truncated"] as? Bool == false)
        let first = try #require((object["links"] as? [[String: Any]])?.first)
        #expect(Set(first.keys) == ["href", "text"])
        #expect(output.contains("\"https://news.example.com/a\""))
        #expect(try decode(output) == readout)
        #expect(readout.output(json: true) == output)
    }

    @Test func keepsTruncatedFromThePageScript() throws {
        let readout = PageReadout(url: "https://news.example.com/", title: "", text: "short", links: [], truncated: true)
        #expect(try decode(readout.output(json: true)).truncated)
    }

    @Test func oversizedTextIsShortenedAndLinksKept() throws {
        let text = String(repeating: "é ab\n", count: 300_000)
        let readout = PageReadout(url: "https://news.example.com/", title: "News", text: text, links: links)
        let output = readout.output(json: true)
        #expect(output.utf8.count <= PageReadout.maximumOutputBytes)
        let result = try decode(output)
        #expect(result.truncated)
        #expect(result.links == links)
        #expect(!result.text.isEmpty && result.text.count < text.count)
        #expect(text.hasPrefix(result.text))
    }

    @Test func shortenedTextIsTheLongestFittingPrefix() throws {
        let text = String(repeating: "abc", count: 100)
        let readout = PageReadout(url: "https://news.example.com/", title: "", text: text, links: links)
        let output = readout.output(json: true, limit: 300)
        #expect(output.utf8.count <= 300)
        var longer = try decode(output)
        #expect(longer.truncated && longer.links == links)
        #expect(text.hasPrefix(longer.text) && longer.text.count < text.count)
        longer.text = String(text.prefix(longer.text.count + 1))
        // One more character no longer fits: the readout with it would itself need shortening.
        #expect(try decode(longer.output(json: true, limit: 300)).text.count < longer.text.count)
    }

    @Test func oversizedLinkListDropsTheTail() throws {
        let many = (0..<20_000).map { PageReadout.Link(href: "https://news.example.com/item/\($0)", text: "Item number \($0) of the listing") }
        let readout = PageReadout(url: "https://news.example.com/", title: "List", text: "intro", links: many)
        let output = readout.output(json: true)
        #expect(output.utf8.count <= PageReadout.maximumOutputBytes)
        let result = try decode(output)
        #expect(result.truncated)
        #expect(result.text.isEmpty)
        #expect(!result.links.isEmpty && result.links.count < many.count)
        #expect(result.links == Array(many.prefix(result.links.count)))
    }

    @Test func multiByteTextIsNotSplit() throws {
        let family = "👨‍👩‍👧"
        let readout = PageReadout(url: "https://news.example.com/", title: "", text: String(repeating: family, count: 50), links: [])
        let result = try decode(readout.output(json: true, limit: 200))
        #expect(result.truncated)
        #expect(result.text.count > 0)
        #expect(result.text == String(repeating: family, count: result.text.count))
    }

    @Test func textModeReturnsOnlyTheText() {
        let readout = PageReadout(url: "https://news.example.com/", title: "News", text: "Hello\nworld", links: links)
        #expect(readout.output(json: false) == "Hello\nworld")
    }

    @Test func textModeCutsAtTheLimitOnACharacterBoundary() {
        let text = String(repeating: "aé€😀", count: 200_000)
        let readout = PageReadout(url: "", title: "", text: text, links: [])
        let output = readout.output(json: false)
        #expect(output.utf8.count <= PageReadout.maximumOutputBytes)
        #expect(output.utf8.count > PageReadout.maximumOutputBytes - 4)
        #expect(text.hasPrefix(output))
        #expect(readout.output(json: false, limit: 6) == "aé€")
        #expect(readout.output(json: false, limit: 5) == "aé")
        #expect(readout.output(json: false, limit: 9) == "aé€")
        #expect(readout.output(json: false, limit: 2) == "a")
    }
}
