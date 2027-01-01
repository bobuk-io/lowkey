import Foundation
import Testing
@testable import LowkeyCore

private let ha = Site(alias: "HA", title: "Home Assistant", startURL: "https://homeassistant.local",
                      extraOrigins: ["*.nabu.casa", "http://ha.lan:8123"])

/// A folder of made-up files. `body` may take the permissions away; they come back before the removal.
private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "lowkey-files-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer {
        setPermissions(0o700, folder)
        try? FileManager.default.removeItem(at: folder)
    }
    try body(folder)
}

private func setPermissions(_ mode: Int, _ url: URL) {
    try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
}

@Suite struct DeepLinkTests {
    @Test func parsesSiteCommands() throws {
        #expect(try DeepLink.parse(URL(string: "lowkey://HA/open")!).get() == .site(alias: "HA", command: .open))
        #expect(try DeepLink.parse(URL(string: "lowkey://ha/Reload")!).get() == .site(alias: "ha", command: .reload))
        #expect(try DeepLink.parse(URL(string: "lowkey://HA")!).get() == .site(alias: "HA", command: .open))
        #expect(try DeepLink.parse(URL(string: "lowkey://HA/")!).get() == .site(alias: "HA", command: .open))
        #expect(try DeepLink.parse(URL(string: "LOWKEY://my_site/close")!).get() == .site(alias: "my_site", command: .close))
    }

    @Test func emptyAliasShowsPrompt() throws {
        #expect(try DeepLink.parse(URL(string: "lowkey://")!).get() == .prompt)
    }

    @Test func rejectsUnknownCommandsAndSchemes() {
        #expect(DeepLink.parse(URL(string: "lowkey://HA/eval")!) == .failure(.unknownCommand("eval")))
        #expect(DeepLink.parse(URL(string: "lowkey://HA/open/extra")!) == .failure(.unknownCommand("open/extra")))
        #expect(DeepLink.parse(URL(string: "https://HA/open")!) == .failure(.notLowkey))
    }
}

@Suite struct AddressTests {
    @Test func aliasWinsCaseInsensitively() {
        #expect(AddressResolver.resolve("ha", sites: [ha]) == .site(ha))
    }

    @Test func bareHostsGetHTTPS() {
        #expect(AddressResolver.resolve("google.com", sites: [ha]) == .url(URL(string: "https://google.com")!))
        #expect(AddressResolver.resolve("nas.local:5000/x", sites: []) == .url(URL(string: "https://nas.local:5000/x")!))
    }

    @Test func loopbackGetsHTTP() {
        #expect(AddressResolver.resolve("localhost:3000", sites: []) == .url(URL(string: "http://localhost:3000")!))
        #expect(AddressResolver.resolve("127.0.0.1:8080", sites: []) == .url(URL(string: "http://127.0.0.1:8080")!))
    }

    @Test func keepsExplicitWebSchemes() {
        #expect(AddressResolver.resolve("http://ha.lan:8123", sites: []) == .url(URL(string: "http://ha.lan:8123")!))
    }

    @Test func rejectsWordsAndOtherSchemes() {
        #expect(AddressResolver.resolve("unknown", sites: [ha]) == .invalid)
        #expect(AddressResolver.resolve("two words.com", sites: []) == .invalid)
        #expect(AddressResolver.resolve("file:///etc/passwd", sites: []) == .invalid)
        #expect(AddressResolver.resolve("javascript://x.com", sites: []) == .invalid)
        #expect(AddressResolver.resolve("   ", sites: []) == .invalid)
    }
}

@Suite struct HistoryTests {
    @Test func recordsNewestFirstWithoutDuplicates() {
        var history = InputHistory()
        history.record("a.com")
        history.record("b.com")
        history.record("A.com")
        #expect(history.entries == ["A.com", "b.com"])
    }

    @Test func keepsLastThousand() {
        var history = InputHistory()
        for i in 0..<1005 { history.record("site\(i).com") }
        #expect(history.entries.count == 1000)
        #expect(history.entries.first == "site1004.com")
        #expect(history.entries.last == "site5.com")
    }

    @Test func removedEntryReturnsWhenSubmitted() {
        var history = InputHistory(entries: ["a.com", "b.com"])
        history.remove("A.COM")
        #expect(history.entries == ["b.com"])
        history.record("a.com")
        #expect(history.entries == ["a.com", "b.com"])
    }

    @Test func roundTripsThroughFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "lowkey-history-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try InputHistory(entries: ["x.com", "y.com"]).save(to: url)
        #expect(InputHistory.load(from: url).entries == ["x.com", "y.com"])
        // The file format is a plain JSON array without escaped slashes.
        try InputHistory(entries: ["https://a.example/x"]).save(to: url)
        #expect(String(decoding: try Data(contentsOf: url), as: UTF8.self) == #"["https://a.example/x"]"#)
        // Codable keeps its `entries` key and drops nothing.
        let coded = try JSONEncoder().encode(InputHistory(entries: ["b.com"]))
        #expect(String(decoding: coded, as: UTF8.self) == #"{"entries":["b.com"]}"#)
        #expect(try JSONDecoder().decode(InputHistory.self, from: coded) == InputHistory(entries: ["b.com"]))
        // A file of an older version keeps its order through a change, without repeats and above the limit.
        let old = ["B.com", "https://a.example/x", "b.com"] + (0..<1005).map { "site\($0).com" }
        try JSONEncoder().encode(old).write(to: url)
        var history = InputHistory.load(from: url)
        #expect(history.entries == ["B.com", "https://a.example/x"] + (0..<998).map { "site\($0).com" })
        history.record("new.com")
        try history.save(to: url)
        #expect(InputHistory.load(from: url) == history)
        #expect(InputHistory.load(from: url).entries.prefix(3) == ["new.com", "B.com", "https://a.example/x"])
    }

    @Test func badFilesGiveAnEmptyHistory() throws {
        try withFolder { folder in
            let url = folder.appending(path: "history.json")
            #expect(InputHistory.load(from: url).entries.isEmpty)
            for text in ["[\"a.com\"", #"{"entries":["a.com"]}"#] { // The second is the Codable form, never the file's.
                try Data(text.utf8).write(to: url)
                #expect(InputHistory.load(from: url).entries.isEmpty)
                #expect(try String(contentsOf: url, encoding: .utf8) == text) // Loading changes nothing.
            }
            // The next entry replaces a bad file; no copy stays beside it.
            try InputHistory(entries: ["b.com"]).save(to: url)
            #expect(try String(contentsOf: url, encoding: .utf8) == #"["b.com"]"#)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["history.json"])
            setPermissions(0o500, folder)
            #expect(throws: (any Error).self) { try InputHistory(entries: ["c.com"]).save(to: url) }
            #expect(InputHistory.load(from: url).entries == ["b.com"])
            setPermissions(0o000, url)
            #expect(InputHistory.load(from: url).entries.isEmpty)
        }
    }
}

@Suite struct SuggestionTests {
    let grafana = Site(alias: "GRAF", title: "Grafana", startURL: "https://grafana.lan:3000")

    @Test func sitesComeFirstThenHistory() {
        let history = InputHistory(entries: ["https://github.com", "https://graphql.org", "HA"])
        let result = Suggestions.make(query: "gr", sites: [ha, grafana], history: history)
        #expect(result == [.site(grafana), .history("https://graphql.org")])
    }

    @Test(arguments: ["", "  \t"]) func blankQueryListsOnlySavedSites(_ query: String) {
        let history = InputHistory(entries: ["https://github.com"])
        #expect(Suggestions.make(query: query, sites: [ha, grafana], history: history) == [.site(ha), .site(grafana)])
        #expect(Suggestions.make(query: query, sites: [], history: history).isEmpty)
    }

    @Test func historyPrefixBeatsContains() {
        let history = InputHistory(entries: ["https://maps.google.com", "https://google.com"])
        let result = Suggestions.make(query: "goo", sites: [], history: history)
        #expect(result == [.history("https://google.com"), .history("https://maps.google.com")])
    }
}

@Suite struct LinkPolicyTests {
    @Test func originsNormalizeDefaultPorts() {
        #expect(Origin(URL(string: "https://A.com")!) == Origin(URL(string: "https://a.com:443/x")!))
        #expect(Origin(URL(string: "https://a.com")!) != Origin(URL(string: "http://a.com")!))
    }

    @Test func siteOriginsAndPatterns() {
        #expect(LinkPolicy.isPartOfSite(URL(string: "https://homeassistant.local/lovelace")!, site: ha))
        #expect(!LinkPolicy.isPartOfSite(URL(string: "https://sub.homeassistant.local/")!, site: ha))
        #expect(LinkPolicy.isPartOfSite(URL(string: "https://abc.ui.nabu.casa/")!, site: ha))
        #expect(LinkPolicy.isPartOfSite(URL(string: "https://nabu.casa/")!, site: ha) == false)
        #expect(LinkPolicy.isPartOfSite(URL(string: "http://ha.lan:8123/")!, site: ha))
        #expect(!LinkPolicy.isPartOfSite(URL(string: "https://ha.lan:8123/")!, site: ha))
    }

    @Test func checksAnOriginThatComesAsText() {
        // A frame reports `location.origin`, not its URL: a frame `srcdoc` or `about:blank` has the URL `about:`.
        #expect(LinkPolicy.isPartOfSite(origin: "https://homeassistant.local", site: ha))
        #expect(LinkPolicy.isPartOfSite(origin: "https://abc.ui.nabu.casa", site: ha))
        #expect(LinkPolicy.isPartOfSite(origin: "http://ha.lan:8123", site: ha))
        #expect(!LinkPolicy.isPartOfSite(origin: "https://ha.lan:8123", site: ha))
        #expect(!LinkPolicy.isPartOfSite(origin: "null", site: ha))
        #expect(!LinkPolicy.isPartOfSite(origin: "", site: ha))
        #expect(!LinkPolicy.isPartOfSite(origin: "about:srcdoc", site: ha))
        #expect(!LinkPolicy.isPartOfSite(origin: "sub.homeassistant.local", site: ha))
    }

    @Test func externalLinksFollowSitePolicy() {
        let external = URL(string: "https://example.com")!
        #expect(LinkPolicy.decide(linkTo: external, site: ha) == .openExternally)
        var inside = ha
        inside.externalLinks = .lowkey
        #expect(LinkPolicy.decide(linkTo: external, site: inside) == .stay)
        #expect(LinkPolicy.decide(linkTo: external, site: nil) == .stay)
        #expect(LinkPolicy.decide(linkTo: URL(string: "https://homeassistant.local/x")!, site: ha) == .stay)
    }

    @Test func signInPagesStay() {
        #expect(LinkPolicy.decide(linkTo: URL(string: "https://accounts.google.com/o/oauth2/auth")!, site: ha) == .stay)
        #expect(AuthProviders.isSignIn(URL(string: "https://github.com/login/oauth/authorize")!))
        #expect(!AuthProviders.isSignIn(URL(string: "https://github.com/bobuk")!))
        #expect(AuthProviders.isSignIn(URL(string: "https://dev-x.eu.auth0.com/authorize")!))
    }

    @Test func otherSchemesLeaveEvenInOrdinaryWindows() {
        #expect(LinkPolicy.decide(linkTo: URL(string: "mailto:a@b.c")!, site: nil) == .openExternally)
        #expect(LinkPolicy.decide(linkTo: URL(string: "about:blank")!, site: ha) == .stay)
    }

    @Test func rejectsBadPatterns() {
        #expect(OriginPattern("ftp://x.com") == nil)
        #expect(OriginPattern("a.*.com") == nil)
        #expect(OriginPattern("") == nil)
    }
}

@Suite struct ConfigTests {
    @Test func validatesAliasesAndURLs() {
        #expect(Site.isValidAlias("HA"))
        #expect(Site.isValidAlias("my-site_2"))
        #expect(!Site.isValidAlias("-x"))
        #expect(!Site.isValidAlias("a.b"))
        #expect(!Site.isValidAlias("сайт"))
        let config = Config(sites: [ha, Site(alias: "ha", startURL: "ftp://x"), Site(alias: "bad alias", startURL: "x.com")])
        #expect(config.problems().count == 3)
    }

    @Test func toleratesMissingFields() throws {
        let json = #"{"sites":[{"alias":"HA","startURL":"https://homeassistant.local"}]}"#
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.site(alias: "ha")?.externalLinks == .defaultBrowser)
        #expect(config.appearance.mode == .tint)
        // The same file of an older version keeps its values through a load and a save.
        try withFolder { folder in
            let url = folder.appending(path: "config.json")
            try Data(json.utf8).write(to: url)
            let loaded = try Config.load(from: url)
            try loaded.save(to: url)
            #expect(try Config.load(from: url) == loaded)
            #expect(loaded.sites.map(\.alias) == ["HA"])
            #expect(loaded.sites.map(\.startURL) == ["https://homeassistant.local"])
        }
    }

    @Test func badFilesThrowAndStayUntilTheNextSave() throws {
        try withFolder { folder in
            let url = folder.appending(path: "lowkey/config.json")
            #expect(try Config.load(from: url) == Config())
            #expect(!FileManager.default.fileExists(atPath: url.path)) // Loading writes no defaults.
            let config = Config(sites: [ha])
            try config.save(to: url) // Makes the folder.
            let bad = #"{"sites":["#
            try Data(bad.utf8).write(to: url)
            #expect(throws: (any Error).self) { try Config.load(from: url) }
            #expect(try String(contentsOf: url, encoding: .utf8) == bad)
            try config.save(to: url)
            #expect(try Config.load(from: url) == config)
            #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["config.json"])
            // A linked folder, as dotfiles have it, is written through.
            let link = folder.appending(path: "linked")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url.deletingLastPathComponent())
            try Config().save(to: link.appending(path: "config.json"))
            #expect(try Config.load(from: url) == Config())
            setPermissions(0o500, url.deletingLastPathComponent())
            #expect(throws: (any Error).self) { try config.save(to: url) }
            #expect(try Config.load(from: url) == Config())
            setPermissions(0o000, url)
            #expect(throws: (any Error).self) { try Config.load(from: url) }
            setPermissions(0o700, url.deletingLastPathComponent())
        }
    }

    @Test(arguments: [
        ([:], "/Users/demo/.config/lowkey/config.json", "/Users/demo/Library/Application Support/Lowkey/history.json"),
        (["LOWKEY_CONFIG": ""], "/Users/demo/.config/lowkey/config.json", "/Users/demo/Library/Application Support/Lowkey/history.json"),
        (["LOWKEY_CONFIG": "/tmp/x.json"], "/tmp/x.json", "/tmp/x.json.history.json"),
        (["LOWKEY_CONFIG": "~/x.json"], NSHomeDirectory() + "/x.json", NSHomeDirectory() + "/x.json.history.json"),
    ]) func filesKeepTheirPlaces(environment: [String: String], config: String, history: String) {
        let paths = AppPaths.lowkey(environment: environment, home: URL(fileURLWithPath: "/Users/demo"))
        #expect(paths.config.path == config)
        #expect(paths.dataFile("history.json").path == history)
    }

    @Test func roundTripsThroughFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "lowkey-config-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let config = Config(sites: [ha], appearance: AppearanceConfig(mode: .dark))
        try config.save(to: url)
        #expect(try Config.load(from: url) == config)
    }

    @Test func pdfButtonIsOffByDefaultAndWrittenOnlyWhenOn() throws {
        #expect(!Config().appearance.pdfButton)
        let off = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppearanceConfig())) as? [String: Any]
        #expect(off?["pdfButton"] == nil)
        let on = AppearanceConfig(pdfButton: true)
        let data = try JSONEncoder().encode(on)
        #expect((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["pdfButton"] as? Bool == true)
        #expect(try JSONDecoder().decode(AppearanceConfig.self, from: data) == on)
    }

    @Test func invalidThemeColorsFallBack() throws {
        let json = ##"{"appearance":{"mode":"light","light":{"preset":"x","panel":"red","accent":"#000000"}}}"##
        let config = try JSONDecoder().decode(Config.self, from: Data(json.utf8))
        #expect(config.appearance.light == ThemePreset.amber.colors(dark: false))
    }
}

@Suite struct SiteSwitchTests {
    @Test func decodesTheSwitchWithADefault() throws {
        func site(_ json: String) throws -> Site {
            try JSONDecoder().decode(Site.self, from: Data(json.utf8))
        }
        let absent = try site(#"{"alias":"HA","startURL":"https://homeassistant.local"}"#)
        let on = try site(#"{"alias":"HA","startURL":"https://homeassistant.local","ctlJsExecutionEnabled":true}"#)
        let off = try site(#"{"alias":"HA","startURL":"https://homeassistant.local","ctlJsExecutionEnabled":false}"#)
        #expect(!absent.ctlJsExecutionEnabled)
        #expect(on.ctlJsExecutionEnabled)
        #expect(!off.ctlJsExecutionEnabled)
        #expect(!Site(alias: "HA", startURL: "https://homeassistant.local").ctlJsExecutionEnabled)
        #expect(Site(alias: "HA", startURL: "https://homeassistant.local", ctlJsExecutionEnabled: true).ctlJsExecutionEnabled)
    }

    @Test func writesTheSwitchOnlyWhenOn() throws {
        // The formatting of `Config.save`: with sorted keys the text is stable from one encode to the next.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        func keys(_ site: Site) throws -> Set<String> {
            Set((try JSONSerialization.jsonObject(with: encoder.encode(site)) as? [String: Any])?.keys ?? [:].keys)
        }
        let on = Site(alias: "HA", startURL: "https://homeassistant.local", ctlJsExecutionEnabled: true)
        let oldKeys: Set<String> = ["id", "alias", "title", "startURL", "externalLinks", "extraOrigins"]
        #expect(try keys(ha) == oldKeys)
        #expect(try keys(on) == oldKeys.union(["ctlJsExecutionEnabled"]))
        #expect(!String(decoding: try encoder.encode(ha), as: UTF8.self).contains("ctlJsExecutionEnabled"))
        #expect(String(decoding: try encoder.encode(on), as: UTF8.self).contains("ctlJsExecutionEnabled"))

        let old = Config(sites: [ha], appearance: AppearanceConfig())
        let withSwitch = Config(sites: [Site(alias: "HA", startURL: "https://homeassistant.local", extraOrigins: ["*.nabu.casa", "http://ha.lan:8123"],
                                            ctlJsExecutionEnabled: true)])
        for config in [old, withSwitch] {
            let first = try encoder.encode(config)
            let second = try encoder.encode(JSONDecoder().decode(Config.self, from: first))
            #expect(first == second)
            #expect(String(decoding: first, as: UTF8.self).contains("ctlJsExecutionEnabled") == config.sites[0].ctlJsExecutionEnabled)
        }
    }
}

@Suite struct ThemeTests {
    @Test func inkFollowsPanelBrightness() {
        #expect(!ThemeTokens(colors: ThemePreset.amber.colors(dark: false)).isDark)
        #expect(ThemeTokens(colors: ThemePreset.amber.colors(dark: true)).isDark)
    }

    @Test func presetsAreValidHex() {
        #expect(ThemePreset.all.count == 18)
        for preset in ThemePreset.all {
            for dark in [false, true] {
                let colors = preset.colors(dark: dark)
                #expect(colors.isValid, "\(preset.id)")
            }
        }
        #expect(Set(ThemePreset.all.map(\.id)).count == ThemePreset.all.count)
    }

    @Test func flagsLowContrastAccent() {
        #expect(ThemeTokens(colors: ThemeColors(preset: "custom", panel: "#222222", accent: "#2a2a2a")).lowAccentContrast)
        #expect(RGB(hex: "#885500")?.hex == "#885500")
    }

    @Test func fullPaletteRoundTripsAndRemainsBackwardCompatible() throws {
        // Legacy 2-color JSON still decodes cleanly with auto-derived semantic tokens.
        let legacyJSON = ##"{"version":2,"appearance":{"mode":"dark","dark":{"preset":"catppuccin","panel":"#1e1e2e","accent":"#cba6f7"}}}"##
        let legacy = try JSONDecoder().decode(Config.self, from: Data(legacyJSON.utf8))
        #expect(legacy.appearance.dark.preset == "catppuccin")
        #expect(legacy.appearance.dark.link == nil)

        // Full 10-color preset round-trips every role.
        let full = Config(appearance: AppearanceConfig(mode: .dark,
                                                       light: ThemePreset.named("kanagawa")!.colors(dark: false),
                                                       dark: ThemePreset.named("catppuccin")!.colors(dark: true)))
        let encoded = try JSONEncoder().encode(full)
        let decoded = try JSONDecoder().decode(Config.self, from: encoded)
        #expect(decoded == full)
        #expect(decoded.appearance.dark.link == "#89b4fa")
        #expect(decoded.appearance.light.selection == "#d8d6b2")
    }
}
