import Foundation

/// One frame of a site window.
public struct FrameInfo: Equatable, Sendable {
    public let id: Int
    public let domain: String
    public let origin: String
    public let url: String
    public let title: String
    public let allowed: Bool

    public init(id: Int, domain: String, origin: String, url: String, title: String, allowed: Bool) {
        self.id = id
        self.domain = domain
        self.origin = origin
        self.url = url
        self.title = title
        self.allowed = allowed
    }
}

/// The check of the value that WebKit gives, and the text that the helper prints.
/// `checkedText(from:tag:json:)` validates the value and writes the text in one pass, with an explicit stack:
/// there is no intermediate value, a result has no limit of depth, and the writer stops as soon as the text
/// is above the cap.
public enum ScriptOutput {
    /// The cap of the result, in bytes of UTF-8.
    public static let maximumResultBytes = 8_388_608

    /// The text of a result, or the reason why there is none.
    public enum Text: Equatable, Sendable {
        case text(String)
        /// The reply `unsupported result type`.
        case unsupported
        /// The reply `result too large`.
        case tooLarge
    }

    /// The tags that a top-level value can have.
    public static let allowedTags = ["[object Undefined]", "[object Null]", "[object Boolean]", "[object Number]",
                                     "[object String]", "[object Array]", "[object Object]"]

    private static let numberEncoder = JSONEncoder()

    private typealias Key = (key: Any, name: String)

    /// One value of WebKit, after the check. A container is open, but its items are not read.
    private enum Reading {
        case scalar(Scalar)
        case container(ObjectIdentifier, Container)
        case invalid
    }

    private enum Scalar {
        case null
        case bool(Bool)
        case number(Double)
        case string(String)

        /// The text in JSON.
        var jsonText: String {
            switch self {
            case .null: "null"
            case .bool(let bool): bool ? "true" : "false"
            case .number(let number): numberText(number)
            case .string(let string): jsonString(string)
            }
        }

        /// The text of the top-level value when `json` is `false`.
        var plainText: String {
            switch self {
            case .null: ""
            case .bool(let bool): bool ? "true" : "false"
            case .number(let number): numberText(number)
            case .string(let string): string
            }
        }
    }

    private enum Container {
        case array(NSArray)
        /// The keys are strings without a lone surrogate, in the order of `<` on `String`.
        case object(NSDictionary, keys: [Key])
    }

    /// One part of the stack of the writer.
    private enum Piece {
        case text(String)
        /// A value to read. `plain` is `true` for the top-level value only, when `json` is `false`.
        case value(Any, plain: Bool)
        /// An open container, with the index of the item that is next.
        case array(NSArray, identity: ObjectIdentifier, index: Int)
        case object(NSDictionary, keys: [Key], identity: ObjectIdentifier, index: Int)
    }

    // MARK: - The result of a script

    /// The text that the helper prints for a result of `js`. `nil` means that there is no text: the reply
    /// is `unsupported result type` or `result too large`. The tag is the result of
    /// `Object.prototype.toString` for the top-level value.
    ///
    /// With `json == false`: a Boolean gives `true` or `false`, a number gives its text, a string gives the
    /// text as it is, `null` gives `""`, an array or an object gives the JSON text.
    /// With `json == true`: `{"result":<value>}`, where `null` gives `{"result":null}`.
    public static func text(from result: Any, tag: String, json: Bool) -> String? {
        switch checkedText(from: result, tag: tag, json: json) {
        case .text(let text): return text
        case .unsupported, .tooLarge: return nil
        }
    }

    /// The text of a result, or the reason why there is none. The tag and the forms are the ones of
    /// `text(from:tag:json:)`.
    ///
    /// The function calls no recursive function. The value of WebKit is not copied: the objects release themselves.
    ///
    /// The writer stops as soon as the text that it wrote is above `maximumResultBytes`: the text only grows,
    /// thus `.tooLarge` is exact. The text of a result far above the cap is never built.
    public static func checkedText(from result: Any, tag: String, json: Bool) -> Text {
        guard allowedTags.contains(tag) else { return .unsupported }
        var writer = Writer(prefix: json ? "{\"result\":" : "")
        var stack: [Piece] = [.value(result, plain: !json)]
        var ancestors: Set<ObjectIdentifier> = []

        while let piece = stack.popLast() {
            switch piece {
            case .text(let text):
                guard writer.write(text) else { return .tooLarge }

            case .value(let value, let plain):
                switch read(value) {
                case .scalar(let scalar):
                    // A string in quotes is a new text, which is built before it is written. Its bytes are
                    // known before the quotes exist: a string that alone is above the cap is refused first.
                    if case .string(let string) = scalar, !plain, writer.wouldExceed(string) { return .tooLarge }
                    guard writer.write(plain ? scalar.plainText : scalar.jsonText) else { return .tooLarge }
                case .invalid:
                    return .unsupported
                case .container(let identity, let container):
                    guard !ancestors.contains(identity) else { return .unsupported }  // A cycle.
                    ancestors.insert(identity)
                    switch container {
                    case .array(let array):
                        guard writer.write("[") else { return .tooLarge }
                        stack.append(.array(array, identity: identity, index: 0))
                    case .object(let dictionary, let keys):
                        guard writer.write("{") else { return .tooLarge }
                        stack.append(.object(dictionary, keys: keys, identity: identity, index: 0))
                    }
                }

            // The parts of the next item go on the stack in the reverse order of the output: the frame
            // with the next index, then the item, then the comma and the key. Thus the frame comes back
            // after the item is complete.
            case .array(let array, let identity, let index):
                if index == array.count {
                    guard writer.write("]") else { return .tooLarge }
                    ancestors.remove(identity)
                    continue
                }
                stack.append(.array(array, identity: identity, index: index + 1))
                stack.append(.value(array.object(at: index), plain: false))
                if index > 0 { stack.append(.text(",")) }

            case .object(let dictionary, let keys, let identity, let index):
                if index == keys.count {
                    guard writer.write("}") else { return .tooLarge }
                    ancestors.remove(identity)
                    continue
                }
                // The key in quotes is built before it is written: a key that alone is above the cap is
                // refused first.
                if writer.wouldExceed(keys[index].name) { return .tooLarge }
                stack.append(.object(dictionary, keys: keys, identity: identity, index: index + 1))
                // A key of `keys` comes from the dictionary, thus its value is never absent; `NSNull` is for the type.
                stack.append(.value(dictionary.object(forKey: keys[index].key) ?? NSNull(), plain: false))
                stack.append(.text((index > 0 ? "," : "") + jsonString(keys[index].name) + ":"))
            }
        }
        if json, !writer.write("}") { return .tooLarge }  // The closing brace of the envelope.
        // `write` refused each part that put the text above the cap: the text fits.
        return .text(writer.text)
    }

    /// The text of the writer, with the count of its bytes of UTF-8. `write` counts the bytes of the part and
    /// adds them to the count: `wouldExceed` knows the size of the text before the part is written, and the
    /// whole text is never counted. The count is not there for the speed. `String.utf8.count` does not read
    /// the bytes of the string: its time is that of a stored number, for a text built with `+=` and for a
    /// string that comes from `NSString` as the values of WebKit do. Measured on 2026-12-15 with Swift 6.4:
    /// one million counts of a string of 200 MB take 0.8 ms, the time of one million counts of a string of
    /// one byte.
    private struct Writer {
        private var output: String
        /// The bytes of UTF-8 of `output`, the envelope included.
        private var bytes = 0

        init(prefix: String) {
            output = prefix
            bytes = prefix.utf8.count
        }

        /// `true` when the part alone puts the text above the cap. Nothing is written.
        func wouldExceed(_ text: String) -> Bool {
            bytes + text.utf8.count > ScriptOutput.maximumResultBytes
        }

        /// Writes a part. `false` when the text is above the cap: the part is not written.
        mutating func write(_ text: String) -> Bool {
            guard !wouldExceed(text) else { return false }
            bytes += text.utf8.count
            output += text
            return true
        }

        var text: String { output }
    }

    // MARK: - The frames

    /// The frames. With `json == false`: one line for each frame, joined with a new line.
    public static func frames(_ frames: [FrameInfo], json: Bool) -> String {
        if json {
            let objects = frames.map { frame in
                "{\"allowed\":\(frame.allowed),\"domain\":\(jsonString(frame.domain)),\"id\":\(frame.id)," +
                "\"origin\":\(jsonString(frame.origin)),\"title\":\(jsonString(frame.title)),\"url\":\(jsonString(frame.url))}"
            }
            return "[" + objects.joined(separator: ",") + "]"
        }
        let lines = frames.map { frame in
            "\(frame.id)\t" + oneLine(frame.domain) + "\t" + oneLine(frame.title) + (frame.allowed ? "" : " [not allowed]")
        }
        return lines.joined(separator: "\n")
    }

    /// `{"error":<reply>}`.
    public static func error(_ reply: String) -> String {
        "{\"error\":" + jsonString(reply) + "}"
    }

    /// The cap counts the bytes of UTF-8 of the text, the envelope included.
    public static func fitsCap(_ text: String) -> Bool {
        text.utf8.count <= maximumResultBytes
    }

    // MARK: - The private parts

    /// Reads one value. An optional of Swift that holds `nil` is `null`: the bridge of WebKit gives it.
    private static func read(_ input: Any) -> Reading {
        var value = input
        while true {
            if value is NSNull { return .scalar(.null) }
            if let number = value as? NSNumber {
                // A Boolean is an NSNumber also. Only the type ID tells them apart: `-0.0` passes `as? Bool`.
                if CFGetTypeID(number) == CFBooleanGetTypeID() { return .scalar(.bool(number.boolValue)) }
                let double = number.doubleValue
                return double.isFinite ? .scalar(.number(double)) : .invalid
            }
            if let string = value as? NSString {
                return hasPairedSurrogates(string) ? .scalar(.string(String(string))) : .invalid
            }
            if let array = value as? NSArray {
                return .container(ObjectIdentifier(array), .array(array))
            }
            if let dictionary = value as? NSDictionary {
                var keys: [Key] = []
                keys.reserveCapacity(dictionary.count)
                for key in dictionary.allKeys {
                    guard let string = key as? NSString, hasPairedSurrogates(string) else { return .invalid }
                    keys.append((key, String(string)))
                }
                keys.sort { $0.name < $1.name }
                return .container(ObjectIdentifier(dictionary), .object(dictionary, keys: keys))
            }
            let mirror = Mirror(reflecting: value)
            guard mirror.displayStyle == .optional else { return .invalid }
            guard let child = mirror.children.first else { return .scalar(.null) }
            value = child.value
        }
    }

    /// The UTF-16 units of an `NSString` have a lone surrogate or not. The test is before the bridge
    /// to `String`, because the bridge changes a lone surrogate to U+FFFD.
    private static func hasPairedSurrogates(_ string: NSString) -> Bool {
        var index = 0
        while index < string.length {
            let unit = string.character(at: index)
            if (0xD800...0xDBFF).contains(unit) {
                index += 1
                guard index < string.length else { return false }
                let next = string.character(at: index)
                guard (0xDC00...0xDFFF).contains(next) else { return false }
            } else if (0xDC00...0xDFFF).contains(unit) {
                return false
            }
            index += 1
        }
        return true
    }

    /// The text of `JSONEncoder` for one `Double`.
    private static func numberText(_ number: Double) -> String {
        if let data = try? numberEncoder.encode(number), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "\(number)"  // Not reached: a finite `Double` always encodes.
    }

    private static func jsonString(_ string: String) -> String {
        // An escape is necessary for a byte only: `"` and `\` are ASCII, and a control character is one byte.
        let bytes = Array(string.utf8)
        if !bytes.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x5C }) { return "\"" + string + "\"" }
        var output: [UInt8] = [0x22]
        output.reserveCapacity(bytes.count + 16)
        var start = 0
        for (index, byte) in bytes.enumerated() {
            let escape: [UInt8]?
            switch byte {
            case 0x22: escape = [0x5C, 0x22]  // \"
            case 0x5C: escape = [0x5C, 0x5C]  // \\
            case 0x08: escape = [0x5C, 0x62]  // \b
            case 0x0C: escape = [0x5C, 0x66]  // \f
            case 0x0A: escape = [0x5C, 0x6E]  // \n
            case 0x0D: escape = [0x5C, 0x72]  // \r
            case 0x09: escape = [0x5C, 0x74]  // \t
            case ..<0x20:
                let hex = Array(String(byte, radix: 16).utf8)
                escape = [0x5C, 0x75, 0x30, 0x30] + (hex.count == 1 ? [0x30] : []) + hex  // \u00xx
            default: escape = nil
            }
            guard let escape else { continue }
            output += bytes[start..<index]
            output += escape
            start = index + 1
        }
        output += bytes[start...]
        output.append(0x22)
        return String(decoding: output, as: UTF8.self)
    }

    /// A tab or a new line becomes a space: one line holds one frame. The test is on the bytes, because a
    /// pair CR LF is one `Character` for Swift.
    private static func oneLine(_ text: String) -> String {
        let bytes = text.utf8
        guard bytes.contains(where: { $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }) else { return text }
        return String(decoding: bytes.map { $0 == 0x09 || $0 == 0x0A || $0 == 0x0D ? 0x20 : $0 }, as: UTF8.self)
    }
}
