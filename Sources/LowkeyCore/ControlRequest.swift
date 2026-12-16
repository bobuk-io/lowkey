import BobukCore
import Foundation

/// Versioned, login-session-local control channel. One port per running copy.
public struct ControlRequest: Sendable {
    public enum Command: Equatable, Sendable {
        case window(SiteCommand)
        case page(PageCommand, [String])
        case click(String)
        case upload(name: String, bytes: Data, field: String? = nil)

        public var isPDFExport: Bool {
            if case .page(.savePDF, _) = self { return true }
            return false
        }
    }
    public static let maximumFileSize = 8 * 1024 * 1024
    public let command: Command
    public let alias: String
    /// The system uptime (`ProcessInfo.processInfo.systemUptime`) at the moment the helper sends a `js` request:
    /// the time of `js` counts from it (`appDeadline`).
    /// `nil` for the other verbs and for a request built from the command line: only the helper sets it.
    public var sentUptime: Double?

    public init?(_ arguments: [String]) {
        guard arguments.count >= 2, Site.isValidAlias(arguments[0]) else { return nil }
        alias = arguments[0]
        if let verb = PageCommand(rawValue: arguments[1]) {
            let args = Array(arguments.dropFirst(2))
            guard args.allSatisfy({ $0.utf8.count <= 16384 && !$0.utf8.contains(0) }) else { return nil }
            switch verb {
            case .savePDF: guard args.count == 1, args[0].hasPrefix("/"), args[0].lowercased().hasSuffix(".pdf") else { return nil }
            case .inspect, .status, .read: guard args.isEmpty || args == ["--json"] else { return nil }
            case .navigate: guard args.count == 1 && !args[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            case .wait: guard args.isEmpty || (args.count == 1 && !args[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else { return nil }
            case .fill, .select: guard args.count == 2 && !args[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // The code is the first argument, even when it starts with `--`. The options follow.
            case .js:
                guard let code = args.first, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      Self.scriptOptions(Array(args.dropFirst())) != nil else { return nil }
            case .listFrames: guard args.isEmpty || args == ["--json"] else { return nil }
            }
            command = .page(verb, args)
        } else if arguments.count == 3, arguments[1] == "click" {
            let label = arguments[2]
            guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  label.utf8.count <= 1024, !label.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            command = .click(label)
        } else {
            guard arguments.count == 2, let action = SiteCommand(rawValue: arguments[1]),
                  [.open, .hide, .toggle, .rewind].contains(action) else { return nil }
            command = .window(action)
        }
    }

    public init?(alias: String, filename: String, bytes: Data, field: String? = nil) {
        if let field {
            guard !field.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, field.utf8.count <= 1024,
                  !field.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        }
        guard Site.isValidAlias(alias), !filename.isEmpty, filename.utf8.count <= 255,
              filename != ".", filename != "..", !filename.contains("/"),
              !filename.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              bytes.count <= Self.maximumFileSize else { return nil }
        self.alias = alias
        command = .upload(name: filename, bytes: bytes, field: field)
    }

    /// `io.bobuk.lowkey.control.v1.<pid>`.
    public static func portName(pid: Int32) -> String {
        MessagePortServer.name(prefix: "io.bobuk.lowkey.control", version: 1, pid: pid)
    }
    /// `io.bobuk.lowkey.js.v1.<pid>`: the second port, for `js` only, so the main port answers during a script.
    public static func scriptPortName(pid: Int32) -> String {
        MessagePortServer.name(prefix: "io.bobuk.lowkey.js", version: 1, pid: pid)
    }

    /// The timeout of `js` in milliseconds when the arguments have no `--timeout`.
    public static let defaultScriptTimeout = 4000

    /// The options of `js` after the code: `--timeout <ms>`, `--frame <n>`, `--json`, each at most one time, any order.
    /// Each value is `nil` when the option is absent. The result is `nil` for a bad option.
    private static func scriptOptions(_ options: [String]) -> (timeout: Int?, frame: Int?, json: Bool)? {
        var timeout: Int?, frame: Int?, json = false
        var index = 0
        while index < options.count {
            switch options[index] {
            case "--timeout", "--frame":
                // Digits 0 to 9 only: `+5`, `-1`, `1.5`, `4_000`, an empty value and a value too large for `Int` are refused.
                guard index + 1 < options.count, let number = wholeNumber(options[index + 1]) else { return nil }
                if options[index] == "--timeout" {
                    guard timeout == nil else { return nil }
                    timeout = number
                } else {
                    guard frame == nil else { return nil }
                    frame = number
                }
                index += 2
            case "--json":
                guard !json else { return nil }
                json = true
                index += 1
            default:
                return nil
            }
        }
        return (timeout, frame, json)
    }

    private static func wholeNumber(_ text: String) -> Int? {
        guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    /// The options of the request when it is `js`; `nil` for the other verbs.
    private var jsOptions: (timeout: Int?, frame: Int?, json: Bool)? {
        guard case .page(.js, let args) = command, let code = args.first,
              !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return Self.scriptOptions(Array(args.dropFirst()))
    }

    /// `true` only for `js`, the one verb that goes to the second port.
    public var usesScriptPort: Bool {
        if case .page(.js, _) = command { return true }
        return false
    }

    /// `true` for `js` and `list-frames`: their failures use the JSON error envelope.
    public var isScriptVerb: Bool {
        if case .page(let verb, _) = command { return verb == .js || verb == .listFrames }
        return false
    }

    /// The code of `js`, else `nil`.
    public var scriptCode: String? {
        if case .page(.js, let args) = command { return args.first }
        return nil
    }

    /// The value of `--frame`. `0`, the main frame, when the option is absent and for each other verb.
    public var frameNumber: Int {
        jsOptions?.frame ?? 0
    }

    /// The value of `--timeout` for `js`, `defaultScriptTimeout` without the option, `0` for the other verbs.
    /// `0` means no limit.
    public var timeoutMilliseconds: Int {
        guard case .page(.js, _) = command else { return 0 }
        return jsOptions?.timeout ?? Self.defaultScriptTimeout
    }

    /// `true` when the arguments hold `--json`: `js`, `list-frames`, `inspect` and `status`.
    public var jsonOutput: Bool {
        if case .page(.js, _) = command { return jsOptions?.json ?? false }
        if case .page(let verb, let args) = command, [.inspect, .status, .listFrames].contains(verb) { return args == ["--json"] }
        return false
    }

    /// The seconds the client waits for the reply: the timeout of `js` plus one second, without a limit for `0`.
    public var clientTimeoutSeconds: Double {
        if usesScriptPort { return timeoutMilliseconds == 0 ? 1e12 : Double(timeoutMilliseconds) / 1000 + 1 }
        if case .page(.savePDF, _) = command { return 65 }
        if case .page(.listFrames, _) = command { return 31 }
        return 5
    }

    /// The seconds since the send of a `js` request: `0` when the request carries no time, for a time in the
    /// future, and for a time that is not a number (the bits of a hand-made payload). At most one year, longer
    /// than any timeout.
    private static func age(of sentUptime: Double?) -> Double {
        guard let sentUptime else { return 0 }
        let age = ProcessInfo.processInfo.systemUptime - sentUptime
        guard age.isFinite else { return age > 0 ? maximumAge : 0 }
        return min(max(0, age), maximumAge)
    }
    private static let maximumAge: Double = 365 * 24 * 3600

    /// The time until the app replies on its own: `timed out` for `js`, `result unknown` for the other verbs.
    /// The time of `js` counts from its send: the deadline is the send plus `--timeout`. A request that the port
    /// held, behind another script, keeps only the time that remains. When the deadline is in the past, the port
    /// answers `timed out` at once: the script never starts. `--timeout 0` has no limit.
    public var appDeadline: DispatchTime {
        if usesScriptPort {
            guard timeoutMilliseconds != 0 else { return .distantFuture }
            return DispatchTime.now() + .milliseconds(timeoutMilliseconds)
                - .nanoseconds(Int(Self.age(of: sentUptime) * 1_000_000_000))
        }
        if case .page(.savePDF, _) = command { return DispatchTime.now() + .seconds(60) }
        if case .page(.listFrames, _) = command { return DispatchTime.now() + .seconds(30) }
        return DispatchTime.now() + .seconds(4)
    }
    public var payload: Data {
        switch command {
        case .page(let verb, let args):
            let text = Data("page ".utf8) + ((try? JSONEncoder().encode([alias, verb.rawValue] + args)) ?? Data())
            // Only `js` carries the time of the send, after a byte `0`: the arguments never hold one.
            if usesScriptPort, let sentUptime { return text + Data([0]) + Data(String(sentUptime.bitPattern, radix: 16).utf8) }
            return text
        case .click(let label): return Data("click \(alias) \(label)".utf8)
        case .window(let action): return Data("\(action.rawValue) \(alias)".utf8)
        case .upload(let name, let bytes, let field):
            return Data((field.map { "upload-field \(alias) \(name)\0\($0)\0" } ?? "upload \(alias) \(name)\0").utf8) + bytes
        }
    }
    public init?(payload: Data) {
        // The wire format remains verb-first for existing v1 clients. Uploads carry bytes, never paths.
        if payload.starts(with: "page ".utf8) {
            guard payload.count <= 210_000 else { return nil }
            var body = payload.dropFirst(5)
            var sentUptime: Double?
            if let separator = body.firstIndex(of: 0) {
                // The time of the send of `js`, after the byte `0`.
                guard let time = String(data: body[(separator + 1)...], encoding: .utf8),
                      let bits = UInt64(time, radix: 16) else { return nil }
                sentUptime = Double(bitPattern: bits)
                body = body[..<separator]
            }
            guard let args = try? JSONDecoder().decode([String].self, from: body),
                  args.count >= 2, PageCommand(rawValue: args[1]) != nil else { return nil }
            self.init(args)
            // A time on another verb is not the format of v1.
            guard sentUptime == nil || usesScriptPort else { return nil }
            self.sentUptime = sentUptime
            return
        }
        let named = payload.starts(with: "upload-field ".utf8)
        if named || payload.starts(with: "upload ".utf8) {
            guard payload.count <= Self.maximumFileSize + 1330,
                  let end = payload.prefix(301).firstIndex(of: 0), let text = String(data: payload[..<end], encoding: .utf8) else { return nil }
            let parts = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            var body = payload.suffix(from: end + 1)
            var field: String?
            if named {
                guard let separator = body.prefix(1025).firstIndex(of: 0),
                      let label = String(data: body[..<separator], encoding: .utf8) else { return nil }
                field = label
                body = body.suffix(from: separator + 1)
            }
            self.init(alias: String(parts[1]), filename: String(parts[2]), bytes: body, field: field)
        } else {
            guard payload.count <= 1063, let text = String(data: payload, encoding: .utf8) else { return nil }
            var args = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard args.count >= 2 else { return nil }
            args.swapAt(0, 1)
            self.init(args)
        }
    }
}
