import Foundation
import Testing
@testable import LowkeyCore

@Suite struct AddressOutcomeTests {
    private let work = Site(alias: "work", title: "Mail", startURL: "https://mail.example.test/")
    private let home = Site(alias: "home", title: "Mail", startURL: "https://mail.example.test/")
    private let notes = Site(alias: "notes", startURL: "https://notes.example.test/")
    private var sites: [Site] { [work, home, notes] }
    private let url = URL(string: "https://example.test/page")!

    private func outcome(_ text: String, newWindow: Bool = false, _ mode: AddressContext.Mode, open: Set<UUID> = []) -> AddressOutcome {
        AddressOutcome(text, newWindow: newWindow, context: AddressContext(mode: mode, openSites: open), sites: sites)
    }

    private func captions(_ plain: AddressOutcome, _ command: AddressOutcome) -> [String] {
        AddressHint.hints(return: plain, commandReturn: command, sites: sites).map { "\($0.keys) \($0.caption)" }
    }

    @Test func anAliasOpensOrShowsItsSiteWithBothReturns() {
        for newWindow in [false, true] {
            for ordinary in [false, true] {
                let mode = AddressContext.Mode.location(ordinaryTarget: ordinary)
                #expect(outcome("WORK", newWindow: newWindow, mode) == .openSite(work))
                #expect(outcome("work", newWindow: newWindow, mode, open: [work.id]) == .showSite(work))
                #expect(outcome("work", newWindow: newWindow, mode, open: [home.id]) == .openSite(work))
            }
        }
        #expect(captions(.openSite(notes), .openSite(notes)) == ["↩ ⌘↩ open the site window · profile “notes”"])
    }

    @Test func anAddressReplacesOnlyAnOrdinaryPageWithoutCommand() {
        #expect(outcome(url.absoluteString, .location(ordinaryTarget: true)) == .replacePage(url))
        #expect(outcome(url.absoluteString, newWindow: true, .location(ordinaryTarget: true)) == .newWindow(url))
        #expect(outcome(url.absoluteString, .location(ordinaryTarget: false)) == .newWindow(url))
        // The domain of a saved site does not name the profile.
        let same = outcome("https://mail.example.test/", .location(ordinaryTarget: false), open: [work.id])
        #expect(same.profile == .ordinary)
        #expect(captions(.replacePage(url), .newWindow(url)) == ["↩ replace this page · shared ordinary profile",
                                                                "⌘↩ open a new window · shared ordinary profile"])
    }

    @Test func theCurrentProfileStaysTheProfileOfTheTarget() {
        for newWindow in [false, true] {
            for profile in [WindowProfile.ordinary, .saved(work.id)] {
                let mode = AddressContext.Mode.currentProfile(profile)
                #expect(outcome(url.absoluteString, newWindow: newWindow, mode) == .loadHere(url, profile))
                // The entered alias gives only its address, also when its own window is open.
                #expect(outcome("notes", newWindow: newWindow, mode, open: [notes.id]) == .loadHere(notes.url!, profile))
                #expect(outcome("no such", newWindow: newWindow, mode) == .failure(.invalidInProfile))
            }
            #expect(outcome("notes", newWindow: newWindow, .currentProfile(nil)) == .failure(.targetClosed))
            #expect(outcome("no such", newWindow: newWindow, .currentProfile(nil)) == .failure(.targetClosed))
        }
    }

    @Test func failuresNeverPromiseAWindowOrAProfile() {
        let broken = Site(alias: "broken", startURL: "not an address")
        let context = AddressContext(mode: .location(ordinaryTarget: true))
        let failures = [outcome("no such", .location(ordinaryTarget: true)), outcome("", .location(ordinaryTarget: false)),
                        outcome("work", .currentProfile(nil)), outcome("?", .currentProfile(.ordinary)),
                        AddressOutcome("broken", newWindow: false, context: context, sites: [broken])]
        for failure in failures {
            guard case .failure(let reason) = failure else { Issue.record("\(failure)"); continue }
            #expect(failure.profile == nil && !reason.message.isEmpty)
            let hint = AddressHint.hints(return: failure, commandReturn: failure, sites: sites)
            #expect(hint.count == 1 && hint[0].isProblem && hint[0].caption.hasPrefix("nothing opens: "))
            #expect(!hint[0].caption.contains("profile “"))
        }
    }

    @Test func profileNamesComeFromTitlesAndDuplicatesGetTheirAlias() {
        func name(_ site: Site, _ sites: [Site]) -> String { ProfileName(.saved(site.id), sites: sites).text }
        #expect(name(work, sites) == "profile “Mail (work)”")
        #expect(name(home, sites) == "profile “Mail (home)”")
        #expect(name(notes, sites) == "profile “notes”")
        #expect(name(work, [work, notes]) == "profile “Mail”")
        #expect(ProfileName(.saved(work.id), sites: sites).spoken == "profile Mail, alias work")
        #expect(ProfileName(.ordinary, sites: sites).text == "shared ordinary profile")
        #expect(name(work, []) == "profile of a removed site")
        // Titles that only look different, an alias used as a title, and a title that copies a qualified name.
        let spaced = Site(alias: "a", title: " mail ", startURL: "https://a.test")
        let aliased = Site(alias: "Mail", startURL: "https://b.test")
        let copied = Site(alias: "c", title: "Mail (work)", startURL: "https://c.test")
        let all = [work, spaced, aliased, copied]
        #expect(Set(all.map { name($0, all) }).count == all.count)
        #expect(name(copied, all) == "profile “Mail (work) (c)”")
        let blank = Site(alias: "blank", title: "  ", startURL: "https://d.test")
        #expect(name(blank, [blank]) == "profile “blank”")
    }

    @Test func spokenResultsNameTheKeysTheActionAndTheProfile() {
        let hints = AddressHint.hints(return: .replacePage(url), commandReturn: .newWindow(url), sites: sites)
        #expect(hints.map(\.spoken) == ["Return: replace this page, shared ordinary profile",
                                        "Command Return: open a new window, shared ordinary profile"])
        let same = AddressHint.hints(return: .showSite(home), commandReturn: .showSite(home), sites: sites)
        #expect(same.map(\.spoken) == ["Return or Command Return: show the open window, profile Mail, alias home"])
    }

    @Test func theInputIsTheSelectionThenTheTextThenTheFirstSuggestion() {
        let suggestions: [Suggestion] = [.site(work), .history("https://example.test/old")]
        func input(_ typed: String, _ selected: Int?, _ list: [Suggestion]) -> String {
            AddressOutcome.input(typed: typed, selected: selected, suggestions: list, sites: sites)
        }
        #expect(input("notes", 1, suggestions) == "https://example.test/old")
        #expect(input("notes", nil, suggestions) == "notes")
        #expect(input("example.test", nil, suggestions) == "example.test")
        #expect(input("exa", nil, suggestions) == "work")
        #expect(input("", nil, suggestions) == "work")
        #expect(input("exa", nil, []) == "exa")
        #expect(input("notes", 7, suggestions) == "notes")
    }
}
