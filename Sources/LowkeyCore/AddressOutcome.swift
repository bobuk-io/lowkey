import Foundation

/// Whose cookies, storage and sign-ins a window uses.
public enum WindowProfile: Hashable, Sendable {
    /// The profile that all ordinary windows share.
    case ordinary
    /// The profile of a saved site; its popups inherit it.
    case saved(UUID)
}

/// A profile as the address prompt names it.
public struct ProfileName: Equatable, Sendable {
    /// `profile “Work (work2)”`
    public let text: String
    /// The same for VoiceOver, without punctuation: `profile Work, alias work2`.
    public let spoken: String

    /// Titles name the profiles. Titles that look or sound the same also get their alias, which is unique.
    /// The address never names a profile: two profiles can share one domain.
    public init(_ profile: WindowProfile, sites: [Site]) {
        guard case .saved(let id) = profile else {
            text = "shared ordinary profile"
            spoken = text
            return
        }
        guard let site = sites.first(where: { $0.id == id }) else {
            text = "profile of a removed site"
            spoken = text
            return
        }
        let title = Self.title(site)
        let ambiguous = sites.contains { other in
            other.id != id && [Self.title(other), Self.qualified(other)].contains {
                $0.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
        text = "profile “\(ambiguous ? Self.qualified(site) : title)”"
        spoken = "profile \(title)" + (ambiguous ? ", alias \(site.alias)" : "")
    }

    private static func title(_ site: Site) -> String {
        let title = site.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? site.alias : title
    }

    private static func qualified(_ site: Site) -> String { "\(title(site)) (\(site.alias))" }
}

/// What the address prompt works on. The app builds it from its windows each time, never once per prompt.
public struct AddressContext: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// ⌘L and ⌘N. `ordinaryTarget`: the prompt belongs to an ordinary window whose page an address replaces.
        case location(ordinaryTarget: Bool)
        /// ⇧⌘L with the profile of the target window; nil when that window is gone.
        case currentProfile(WindowProfile?)
    }

    public var mode: Mode
    /// Saved sites that have a window, hidden or not.
    public var openSites: Set<UUID>

    public init(mode: Mode, openSites: Set<UUID> = []) {
        self.mode = mode
        self.openSites = openSites
    }
}

public enum AddressFailure: Equatable, Sendable {
    case targetClosed
    case invalid(String)
    case invalidInProfile
    /// A saved site whose start address is broken in a configuration file edited by hand.
    case brokenSite(alias: String)

    /// The error of a submission.
    public var message: String {
        switch self {
        case .targetClosed: "The profile window is no longer open."
        case .invalid(let text): "“\(text.trimmingCharacters(in: .whitespaces))” is not a site alias or a web address."
        case .invalidInProfile: "Enter a site alias or a web address."
        case .brokenSite(let alias): "The start address of “\(alias)” is not a web address."
        }
    }

    /// The same before the submission.
    var reason: String {
        switch self {
        case .targetClosed: "the profile window is closed"
        case .invalid, .invalidInProfile: "not a site alias or a web address"
        case .brokenSite: "the site has no valid start address"
        }
    }
}

/// The result of Return in the address prompt. The prompt shows it, and the app carries out the same value.
public enum AddressOutcome: Equatable, Sendable {
    /// Bring the site's existing window forward with its current page.
    case showSite(Site)
    case openSite(Site)
    /// Load in the ordinary window that the prompt belongs to.
    case replacePage(URL)
    case newWindow(URL)
    /// Load in the exact web view that the prompt belongs to.
    case loadHere(URL, WindowProfile)
    case failure(AddressFailure)

    public init(_ text: String, newWindow: Bool, context: AddressContext, sites: [Site]) {
        let resolved = AddressResolver.resolve(text, sites: sites)
        switch context.mode {
        case .currentProfile(nil):
            self = .failure(.targetClosed)
        case .currentProfile(let profile?):
            let url: URL? = switch resolved {
            case .site(let site): site.url
            case .url(let url): url
            case .invalid: nil
            }
            self = url.map { .loadHere($0, profile) } ?? .failure(.invalidInProfile)
        case .location(let ordinaryTarget):
            switch resolved {
            case .site(let site) where context.openSites.contains(site.id): self = .showSite(site)
            case .site(let site): self = site.url == nil ? .failure(.brokenSite(alias: site.alias)) : .openSite(site)
            case .url(let url): self = ordinaryTarget && !newWindow ? .replacePage(url) : .newWindow(url)
            case .invalid: self = .failure(.invalid(text))
            }
        }
    }

    /// The text that Return submits: the selected suggestion, else the typed text. Typed text that is
    /// neither an alias nor an address falls back to the first suggestion.
    public static func input(typed: String, selected: Int?, suggestions: [Suggestion], sites: [Site]) -> String {
        if let selected, suggestions.indices.contains(selected) { return suggestions[selected].text }
        if AddressResolver.resolve(typed, sites: sites) == .invalid, let first = suggestions.first { return first.text }
        return typed
    }

    /// The profile that the page will use; nil for a failure.
    public var profile: WindowProfile? {
        switch self {
        case .showSite(let site), .openSite(let site): .saved(site.id)
        case .replacePage, .newWindow: .ordinary
        case .loadHere(_, let profile): profile
        case .failure: nil
        }
    }

    fileprivate var action: String {
        switch self {
        case .showSite: "show the open window"
        case .openSite: "open the site window"
        case .replacePage: "replace this page"
        case .newWindow: "open a new window"
        case .loadHere: "load in this window"
        case .failure: "nothing opens"
        }
    }
}

/// One result in the footer of the address prompt.
public struct AddressHint: Equatable, Sendable {
    public let keys: String
    public let caption: String
    public let spoken: String
    public let isProblem: Bool

    /// The results of Return and ⌘Return; one hint when both do the same.
    public static func hints(return plain: AddressOutcome, commandReturn command: AddressOutcome, sites: [Site]) -> [AddressHint] {
        guard plain != command else { return [AddressHint("↩ ⌘↩", "Return or Command Return", plain, sites)] }
        return [AddressHint("↩", "Return", plain, sites), AddressHint("⌘↩", "Command Return", command, sites)]
    }

    private init(_ keys: String, _ spokenKeys: String, _ outcome: AddressOutcome, _ sites: [Site]) {
        self.keys = keys
        if case .failure(let failure) = outcome {
            caption = "\(outcome.action): \(failure.reason)"
            spoken = "\(spokenKeys): \(caption)"
            isProblem = true
        } else {
            let name = outcome.profile.map { ProfileName($0, sites: sites) }
            caption = "\(outcome.action) · \(name?.text ?? "")"
            spoken = "\(spokenKeys): \(outcome.action), \(name?.spoken ?? "")"
            isProblem = false
        }
    }
}
