import WebKit
import LowkeyCore

/// Checks the origin of the URL the script returned, so check and content come from one document.
@MainActor enum PageRead {
    static let maximumLinks = 10_000
    static let maximumLinkText = 1_000

    /// `status`: the HTTP status of the page's response, when known.
    static func run(view: WKWebView, site: Site, json: Bool, status: Int? = nil) async -> String {
        let result: Any?
        do {
            result = try await view.callAsyncJavaScript(script, arguments: [
                "maxText": PageReadout.maximumOutputBytes + 1,
                "maxLinks": maximumLinks,
                "maxLinkText": maximumLinkText,
            ], in: nil, contentWorld: .defaultClient)
        } catch { return "page unavailable" }
        if let reply = result as? String { return reply }
        guard var readout = PageReadout(scriptResult: result) else { return "page unavailable" }
        guard let url = URL(string: readout.url), PageNavigation.isSavedOrigin(url, site: site) else { return "wrong site origin" }
        readout.status = status
        // Plain text has no `truncated` field; the helper reports a cut text on stderr.
        let textCut = (result as? [String: Any])?["textTruncated"] as? Bool == true
        let cut = !json && (textCut || readout.text.utf8.count > PageReadout.maximumOutputBytes)
        return (cut ? "truncated:" : "output:") + readout.output(json: json)
    }

    private static let script = #"""
    // After the load event, so the page's own scripts and images have had their turn.
    if (document.readyState !== 'complete') return 'pending';
    if (!['http:', 'https:'].includes(location.protocol)) return 'wrong site origin';
    const norm = s => (s || '').trim().replace(/\s+/gu, ' ');
    const cut = (s, n) => {
        if (s.length <= n) return s;
        const code = s.charCodeAt(n - 1);
        return s.slice(0, code >= 0xD800 && code <= 0xDBFF ? n - 1 : n);
    };
    let truncated = false;
    // innerText stops at shadow roots: the text of each open shadow root follows, in document order.
    const texts = [document.body ? document.body.innerText || '' : ''];
    const unrendered = new Set(['STYLE', 'SCRIPT', 'TEMPLATE', 'LINK', 'META', 'SLOT']);
    const shown = el => getComputedStyle(el).display !== 'none';
    // A `display: contents` wrapper has no box of its own: its children carry the text.
    const shadowText = node => {
        for (const child of node.childNodes) {
            if (child.nodeType === Node.TEXT_NODE) texts.push(child.nodeValue || '');
            else if (!(child instanceof HTMLElement) || unrendered.has(child.tagName) || !shown(child)) continue;
            else if (getComputedStyle(child).display === 'contents') shadowText(child);
            else texts.push(child.innerText || '');
        }
    };
    const links = [];
    const walk = root => {
        for (const el of root.querySelectorAll('*')) {
            if (el.matches('a[href]') && typeof el.href === 'string' && /^https?:/iu.test(el.href)) {
                if (links.length >= maxLinks) { truncated = true; continue; }
                let label = norm(el.innerText) || norm(el.getAttribute('aria-label'));
                // The text is in `text` anyway; a long label is cut, not reported as truncation.
                if (label.length > maxLinkText) label = cut(label, maxLinkText);
                links.push({href: el.href, text: label});
            }
            if (!el.shadowRoot) continue;
            // A host inside a hidden subtree has no boxes; `display: contents` hosts never do.
            if (el.getClientRects().length || getComputedStyle(el).display === 'contents') shadowText(el.shadowRoot);
            walk(el.shadowRoot);
        }
    };
    walk(document);
    let text = texts.filter(t => t.trim()).join('\n');
    const textTruncated = text.length > maxText;
    if (textTruncated) { text = cut(text, maxText); truncated = true; }
    return {url: location.href, title: document.title, text, links, truncated, textTruncated};
    """#
}
