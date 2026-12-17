import Foundation
import Testing
@testable import LowkeyCore

/// The inputs use `NSArray`, `NSDictionary`, `NSString` and `NSNumber`, because WebKit gives these classes.
/// Serialized: the tests of the cap and of deep values each take seconds of CPU and tens of MB; one at a time
/// leaves the cores to the page tests that run beside them.
@Suite(.serialized) struct ScriptOutputTests {
    private static let objectTag = "[object Object]"
    private static let arrayTag = "[object Array]"
    private static let numberTag = "[object Number]"
    private static let stringTag = "[object String]"

    /// The plain text of an object, as `text(from:tag:json:)` gives it with `json == false`.
    private func object(_ dictionary: NSDictionary) -> String? {
        ScriptOutput.text(from: dictionary, tag: Self.objectTag, json: false)
    }

    /// The plain text of an array.
    private func array(_ items: [Any]) -> String? {
        ScriptOutput.text(from: items as NSArray, tag: Self.arrayTag, json: false)
    }

    @Test func plainTextOfEachValue() {
        let values: [(Any, String, String)] = [
            (NSNumber(value: 42), Self.numberTag, "42"), (NSNumber(value: 1.5), Self.numberTag, "1.5"),
            (NSNumber(value: true), "[object Boolean]", "true"), (NSNumber(value: false), "[object Boolean]", "false"),
            ("text" as NSString, Self.stringTag, "text"), (NSNull(), "[object Null]", ""),
            (["b": 1, "a": 2] as NSDictionary, Self.objectTag, "{\"a\":2,\"b\":1}"),
            ([1, "x", NSNull()] as NSArray, Self.arrayTag, "[1,\"x\",null]"),
        ]
        for (value, tag, expected) in values {
            #expect(ScriptOutput.text(from: value, tag: tag, json: false) == expected)
        }
        #expect(array([]) == "[]")
        #expect(object([:] as NSDictionary) == "{}")
        // A string gives its text as it is, also with a quote, a new line and a tab.
        #expect(ScriptOutput.text(from: "a\"b\\c\nd\te" as NSString, tag: Self.stringTag, json: false) == "a\"b\\c\nd\te")
    }

    @Test func jsonEnvelopeOfEachValue() {
        let values: [(Any, String, String)] = [
            (NSNumber(value: 42), Self.numberTag, "{\"result\":42}"),
            (NSNumber(value: 1.5), Self.numberTag, "{\"result\":1.5}"),
            (NSNumber(value: true), "[object Boolean]", "{\"result\":true}"),
            ("text" as NSString, Self.stringTag, "{\"result\":\"text\"}"),
            (NSNull(), "[object Null]", "{\"result\":null}"),
            (["b": 1, "a": 2] as NSDictionary, Self.objectTag, "{\"result\":{\"a\":2,\"b\":1}}"),
            ([1, "x", NSNull()] as NSArray, Self.arrayTag, "{\"result\":[1,\"x\",null]}"),
            ("a\"b" as NSString, Self.stringTag, "{\"result\":\"a\\\"b\"}"),
            ([1, [true, NSNull()]] as NSArray, Self.arrayTag, "{\"result\":[1,[true,null]]}"),
        ]
        for (value, tag, expected) in values {
            #expect(ScriptOutput.text(from: value, tag: tag, json: true) == expected)
        }
        #expect(ScriptOutput.text(from: [] as NSArray, tag: Self.arrayTag, json: true) == "{\"result\":[]}")
        #expect(ScriptOutput.text(from: [:] as NSDictionary, tag: Self.objectTag, json: true) == "{\"result\":{}}")
    }

    @Test func numbersPrintAsTheEncoderPrints() {
        let numbers: [(Double, String)] = [
            (-0.0, "-0"), (1e21, "1e+21"), (1e-7, "1e-07"), (9_007_199_254_740_992, "9007199254740992"),
            (0, "0"), (42, "42"), (1.5, "1.5"),
        ]
        let encoder = JSONEncoder()
        for (number, expected) in numbers {
            let value = NSNumber(value: number)
            #expect(ScriptOutput.text(from: value, tag: Self.numberTag, json: false) == expected)
            #expect(ScriptOutput.text(from: value, tag: Self.numberTag, json: true) == "{\"result\":\(expected)}")
            #expect(ScriptOutput.text(from: value, tag: Self.numberTag, json: false)
                    == String(decoding: try! encoder.encode(number), as: UTF8.self))
            // A number in a container has the same text.
            #expect(ScriptOutput.text(from: [NSNumber(value: number)] as NSArray, tag: Self.arrayTag, json: false)
                    == "[\(expected)]")
        }
    }

    @Test func keysAreSorted() {
        let dictionary = ["z": 1, "a": 2, "B": 3, "é": 4] as NSDictionary
        #expect(object(dictionary) == "{\"B\":3,\"a\":2,\"z\":1,\"é\":4}")
        #expect(ScriptOutput.text(from: dictionary, tag: Self.objectTag, json: true)
                == "{\"result\":{\"B\":3,\"a\":2,\"z\":1,\"é\":4}}")
        // The order is in each object, also in the objects that are nested.
        #expect(object(["z": ["b": 1, "a": 2] as NSDictionary, "a": ["y": 1, "x": 2] as NSDictionary] as NSDictionary)
                == "{\"a\":{\"x\":2,\"y\":1},\"z\":{\"a\":2,\"b\":1}}")
        #expect(array([["b": 1, "a": 2] as NSDictionary, ["d": 1, "c": 2] as NSDictionary]) == "[{\"a\":2,\"b\":1},{\"c\":2,\"d\":1}]")
        // An object with three keys or more has a comma between each pair.
        #expect(object(["k1": 1, "k2": 2, "k3": 3] as NSDictionary) == "{\"k1\":1,\"k2\":2,\"k3\":3}")
        #expect(array([1, 2, 3]) == "[1,2,3]")
    }

    @Test func stringsAreEscapedAsJson() {
        let string = "a\"b\\c\nd\te\u{1}é😀 /" as NSString
        #expect(ScriptOutput.text(from: string, tag: Self.stringTag, json: true)
                == "{\"result\":\"a\\\"b\\\\c\\nd\\te\\u0001é😀 /\"}")
        #expect(ScriptOutput.text(from: string, tag: Self.stringTag, json: false) == String(string))  // As it is.
        // The other control characters below 0x20, in a key and in a value.
        #expect(object(["k\u{1F}\u{8}\u{C}\u{D}\u{0}": "\u{B}"] as NSDictionary)
                == "{\"k\\u001f\\b\\f\\r\\u0000\":\"\\u000b\"}")
        // A character out of ASCII that is not below 0x20 stays as it is.
        #expect(ScriptOutput.text(from: "\u{7F}\u{2028}" as NSString, tag: Self.stringTag, json: true)
                == "{\"result\":\"\u{7F}\u{2028}\"}")
        #expect(ScriptOutput.text(from: "" as NSString, tag: Self.stringTag, json: true) == "{\"result\":\"\"}")
        #expect(ScriptOutput.text(from: ["x/y", "a\"b"] as NSArray, tag: Self.arrayTag, json: true)
                == "{\"result\":[\"x/y\",\"a\\\"b\"]}")
    }

    @Test func refusesValuesThatAreNotJson() {
        let nan = NSNumber(value: Double.nan)
        let infinity = NSNumber(value: Double.infinity)
        let keyed = NSMutableDictionary()
        keyed.setObject("x" as NSString, forKey: NSNumber(value: 1))
        let cycleInObject = NSMutableDictionary()
        cycleInObject["self"] = cycleInObject
        let cycleInArray = NSMutableArray()
        cycleInArray.add(cycleInArray)
        let indirectCycle = NSMutableDictionary()
        indirectCycle["a"] = ["b": indirectCycle] as NSDictionary
        let inputs: [Any] = [
            nan, infinity, NSNumber(value: -Double.infinity), [nan] as NSArray, [1, [infinity]] as NSArray,
            ["a": infinity] as NSDictionary, Date(), ["d": Date()] as NSDictionary, [["d": Date()] as NSDictionary],
            keyed, Data(), cycleInObject, cycleInArray, indirectCycle,
        ]
        for input in inputs {
            for json in [false, true] {
                #expect(ScriptOutput.text(from: input, tag: Self.objectTag, json: json) == nil)
                #expect(ScriptOutput.text(from: input, tag: Self.arrayTag, json: json) == nil)
            }
        }
        #expect(ScriptOutput.text(from: [1, 2, [NSNumber(value: Double.nan)]] as NSArray, tag: Self.arrayTag, json: true) == nil)
        #expect(object(["a": ["b": ["c": Data()]]] as NSDictionary) == nil)
        // An object after the invalid value, in the output, does not hide the invalid value.
        #expect(object(["a": 1, "b": [1, Date()], "c": ["d": 2] as NSDictionary] as NSDictionary) == nil)
    }

    @Test func acceptsAContainerTwice() {
        let shared: NSArray = [1, "x"] as NSArray
        let inner: NSDictionary = ["n": 2] as NSDictionary
        let dictionary = ["a": shared, "b": shared, "c": [shared, inner] as NSArray, "d": inner] as NSDictionary
        let expected = "{\"a\":[1,\"x\"],\"b\":[1,\"x\"],\"c\":[[1,\"x\"],{\"n\":2}],\"d\":{\"n\":2}}"
        #expect(object(dictionary) == expected)
        #expect(ScriptOutput.text(from: dictionary, tag: Self.objectTag, json: true) == "{\"result\":\(expected)}")
    }

    @Test func refusesALoneSurrogate() {
        let loneHigh = NSString(characters: [0xD800], length: 1)
        let loneLow = NSString(characters: [0xDC00, 0x0041], length: 2)
        let highThenNormal = NSString(characters: [0xD83D, 0x0041], length: 2)
        let emoji = NSString(characters: [0xD83D, 0xDE00, 0x0041], length: 3)
        #expect(String(loneHigh) == "\u{FFFD}")  // The bridge repairs the unit: the test is before the bridge.
        for tag in ScriptOutput.allowedTags {
            for json in [false, true] { #expect(ScriptOutput.text(from: loneHigh, tag: tag, json: json) == nil) }
        }
        #expect(ScriptOutput.text(from: loneLow, tag: Self.stringTag, json: false) == nil)
        #expect(ScriptOutput.text(from: highThenNormal, tag: Self.stringTag, json: true) == nil)
        #expect(ScriptOutput.text(from: [1, loneHigh] as NSArray, tag: Self.arrayTag, json: false) == nil)
        #expect(object(["a": loneLow] as NSDictionary) == nil)
        #expect(object(["a": [loneHigh]] as NSDictionary) == nil)
        #expect(object([loneHigh: 1] as NSDictionary) == nil)
        #expect(object(["ok": 1, loneHigh: 2] as NSDictionary) == nil)  // A key after a valid key.
        #expect(ScriptOutput.text(from: emoji, tag: Self.stringTag, json: false) == "😀A")
        #expect(ScriptOutput.text(from: emoji, tag: Self.stringTag, json: true) == "{\"result\":\"😀A\"}")
        #expect(object(["a": emoji] as NSDictionary) == "{\"a\":\"😀A\"}")
    }

    @Test func booleanAndNumberAreDifferent() {
        #expect(ScriptOutput.text(from: NSNumber(value: true), tag: "[object Boolean]", json: false) == "true")
        #expect(ScriptOutput.text(from: NSNumber(value: false), tag: "[object Boolean]", json: true) == "{\"result\":false}")
        #expect(ScriptOutput.text(from: NSNumber(value: 1), tag: Self.numberTag, json: false) == "1")
        #expect(ScriptOutput.text(from: NSNumber(value: 0), tag: Self.numberTag, json: false) == "0")
        #expect(ScriptOutput.text(from: NSNumber(value: 2), tag: Self.numberTag, json: false) == "2")
        // `-0.0` passes `as? Bool` in Swift. It is a number, and its text keeps the sign.
        #expect(NSNumber(value: -0.0) as? Bool != nil)
        #expect(ScriptOutput.text(from: NSNumber(value: -0.0), tag: Self.numberTag, json: false) == "-0")
        #expect(ScriptOutput.text(from: NSNumber(value: -0.0), tag: Self.numberTag, json: true) == "{\"result\":-0}")
        #expect(ScriptOutput.text(from: [NSNumber(value: true), NSNumber(value: -0.0)] as NSArray, tag: Self.arrayTag, json: false)
                == "[true,-0]")
        #expect(object(["a": NSNumber(value: false), "b": -0.0] as NSDictionary) == "{\"a\":false,\"b\":-0}")
    }

    @Test func tagSelectsTheTopLevelType() {
        let empty: NSDictionary = [:] as NSDictionary
        #expect(ScriptOutput.text(from: empty, tag: "[object Map]", json: false) == nil)
        #expect(object(empty) == "{}")
        #expect(array([1, 2]) == "[1,2]")
        #expect(ScriptOutput.text(from: NSNumber(value: 1), tag: Self.numberTag, json: false) == "1")
        #expect(ScriptOutput.text(from: NSNumber(value: 1), tag: "Number", json: false) == nil)
        #expect(ScriptOutput.text(from: NSNumber(value: 1), tag: "[object number]", json: false) == nil)
        #expect(ScriptOutput.text(from: "", tag: "", json: false) == nil)
        for json in [false, true] { #expect(ScriptOutput.text(from: empty, tag: "", json: json) == nil) }
        #expect(ScriptOutput.allowedTags == ["[object Undefined]", "[object Null]", "[object Boolean]", "[object Number]",
                                            "[object String]", "[object Array]", "[object Object]"])
        // The tag applies to the top-level value only: a Boolean inside an object needs no tag.
        #expect(object(["a": true, "b": [false] as NSArray] as NSDictionary) == "{\"a\":true,\"b\":[false]}")
    }

    @Test func nullIsNilOrNSNull() {
        let nothing = Optional<Any>.none as Any
        #expect(ScriptOutput.text(from: nothing, tag: "[object Null]", json: false) == "")
        #expect(ScriptOutput.text(from: nothing, tag: "[object Null]", json: true) == "{\"result\":null}")
        #expect(ScriptOutput.text(from: nothing, tag: "[object Undefined]", json: false) == "")
        #expect(ScriptOutput.text(from: nothing, tag: "[object Undefined]", json: true) == "{\"result\":null}")
        #expect(ScriptOutput.text(from: nothing, tag: "[object Object]", json: true) == "{\"result\":null}")
        #expect(ScriptOutput.text(from: NSNull(), tag: "[object Null]", json: false) == "")
        #expect(ScriptOutput.text(from: NSNull(), tag: "[object Null]", json: true) == "{\"result\":null}")
        let dictionary = NSMutableDictionary()
        dictionary.setObject(NSNull(), forKey: "a" as NSString)
        #expect(ScriptOutput.text(from: [Optional<Int>.none as Any, NSNull()] as NSArray, tag: Self.arrayTag, json: true)
                == "{\"result\":[null,null]}")
        #expect(ScriptOutput.text(from: dictionary, tag: Self.objectTag, json: true) == "{\"result\":{\"a\":null}}")
        #expect(ScriptOutput.text(from: Date(), tag: "[object Null]", json: false) == nil)  // A tag does not hide an invalid value.
    }

    /// The value of WebKit releases itself without recursion. The test runs on its own thread with the stack of the
    /// main thread, as the application does, and leaves the main actor to the page tests of the same process.
    @Test func deepResultHasNoLimit() async {
        let texts = await OwnThread.run { () -> (String?, String?, String?, String?) in
            // A scalar at the end, then 100,000 containers around it: the text has exactly 100,000 opening brackets.
            var nestedArray: Any = NSNumber(value: 1)
            for _ in 0..<100_000 { nestedArray = [nestedArray] as NSArray }
            var nestedObject: Any = NSNumber(value: 1)
            for _ in 0..<100_000 { nestedObject = ["a": nestedObject] as NSDictionary }
            let arrayText = ScriptOutput.text(from: nestedArray, tag: Self.arrayTag, json: false)
            let objectText = ScriptOutput.text(from: nestedObject, tag: Self.objectTag, json: false)
            // The objects of WebKit are released here, on the stack of the main thread, before the test ends.
            nestedArray = NSNull()
            nestedObject = NSNull()
            // The same values in the JSON envelope. The chains are built again, because the first ones are released.
            var nested: Any = NSNumber(value: 1)
            for _ in 0..<100_000 { nested = ["a": nested] as NSDictionary }
            let objectEnvelope = ScriptOutput.text(from: nested, tag: Self.objectTag, json: true)
            nested = NSNumber(value: 1)
            for _ in 0..<100_000 { nested = [nested] as NSArray }
            let arrayEnvelope = ScriptOutput.text(from: nested, tag: Self.arrayTag, json: true)
            nested = NSNull()
            return (arrayText, objectText, objectEnvelope, arrayEnvelope)
        }
        guard let arrayText = texts.0, let objectText = texts.1 else {
            Issue.record("a result of 100,000 levels gives a text")
            return
        }
        #expect(arrayText.utf8.filter { $0 == 0x5B }.count == 100_000)
        #expect(arrayText.utf8.filter { $0 == 0x5D }.count == 100_000)
        #expect(arrayText.count == 200_001)
        #expect(arrayText.hasPrefix("[[["))
        #expect(arrayText.hasSuffix("1" + String(repeating: "]", count: 100_000)))
        #expect(ScriptOutput.fitsCap(arrayText))

        #expect(objectText.utf8.filter { $0 == 0x7B }.count == 100_000)
        #expect(objectText.utf8.filter { $0 == 0x7D }.count == 100_000)
        #expect(objectText == String(repeating: "{\"a\":", count: 100_000) + "1" + String(repeating: "}", count: 100_000))
        #expect(objectText.count == 600_001)
        #expect(ScriptOutput.fitsCap(objectText))
        #expect(texts.2 == "{\"result\":" + objectText + "}")
        #expect(texts.3 == "{\"result\":" + arrayText + "}")
    }

    @Test func deepValuesInTwoBranchesAreNotACycle() async {
        let texts = await OwnThread.run { () -> (String?, String?) in
            var left: NSArray = [1] as NSArray
            var right: NSDictionary = ["k": [2] as NSArray] as NSDictionary
            for _ in 0..<50_000 {
                left = [left] as NSArray
                right = ["k": right] as NSDictionary
            }
            let text = ScriptOutput.text(from: [left, right] as NSArray, tag: Self.arrayTag, json: false)
            let envelope = ScriptOutput.text(from: [left, right] as NSArray, tag: Self.arrayTag, json: true)
            left = []
            right = [:] as NSDictionary  // The chains are released here, on the stack of the main thread.
            return (text, envelope)
        }
        guard let text = texts.0, let envelope = texts.1 else {
            Issue.record("a result of 50,001 levels in two branches gives a text")
            return
        }
        // 50,000 arrays and one more on the left, the root, and the array at the end of the right branch.
        #expect(text.utf8.filter { $0 == 0x5B }.count == 50_003)
        // 50,000 dictionaries and the one that holds the array of the right branch.
        #expect(text.utf8.filter { $0 == 0x7B }.count == 50_001)
        #expect(text.hasSuffix("[2]" + String(repeating: "}", count: 50_001) + "]"))
        #expect(envelope == "{\"result\":" + text + "}")
    }

    @Test func aCycleDeepInTheResultIsRefused() {
        var nested: NSArray = [1] as NSArray
        for _ in 0..<10_000 { nested = [nested] as NSArray }
        let root = NSMutableArray()
        root.add(nested)
        root.add(root)  // The root is in its own path: a cycle.
        #expect(ScriptOutput.text(from: root, tag: Self.arrayTag, json: false) == nil)
        let outer = [root, nested] as NSArray  // `nested` two times in two branches is valid; `root` is still a cycle.
        #expect(ScriptOutput.text(from: outer, tag: Self.arrayTag, json: false) == nil)
        let valid = [nested, ["k": nested] as NSDictionary] as NSArray
        let text = ScriptOutput.text(from: valid, tag: Self.arrayTag, json: false)
        // The root and 10,001 arrays in each of the two branches: 20,003.
        #expect(text?.utf8.filter { $0 == 0x5B }.count == 20_003)
        #expect(text?.hasSuffix("[1]" + String(repeating: "]", count: 10_000) + "}]") == true)
    }

    private static let frames = [
        FrameInfo(id: 0, domain: "a.invalid", origin: "https://a.invalid", url: "https://a.invalid/", title: "T", allowed: true),
        FrameInfo(id: 1, domain: "b.invalid", origin: "https://b.invalid", url: "https://b.invalid/x", title: "A\ttitle\n2", allowed: false),
        FrameInfo(id: 2, domain: "c.\r\ninvalid", origin: "https://c.invalid", url: "https://c.invalid/y z", title: "Three \"q\"", allowed: true),
    ]

    @Test func framesInPlainText() {
        #expect(ScriptOutput.frames(Self.frames, json: false)
                == "0\ta.invalid\tT\n1\tb.invalid\tA title 2 [not allowed]\n2\tc.  invalid\tThree \"q\"")
        #expect(ScriptOutput.frames([], json: false) == "")
        #expect(ScriptOutput.frames([FrameInfo(id: 7, domain: "d.invalid", origin: "https://d.invalid", url: "https://d.invalid/",
                                               title: "", allowed: false)], json: false) == "7\td.invalid\t [not allowed]")
    }

    @Test func framesInJson() {
        let first = "{\"allowed\":true,\"domain\":\"a.invalid\",\"id\":0,\"origin\":\"https://a.invalid\"," +
                    "\"title\":\"T\",\"url\":\"https://a.invalid/\"}"
        #expect(ScriptOutput.frames(Self.frames, json: true)
                == "[" + first + ","
                    + "{\"allowed\":false,\"domain\":\"b.invalid\",\"id\":1,\"origin\":\"https://b.invalid\","
                    + "\"title\":\"A\\ttitle\\n2\",\"url\":\"https://b.invalid/x\"},"
                    + "{\"allowed\":true,\"domain\":\"c.\\r\\ninvalid\",\"id\":2,\"origin\":\"https://c.invalid\","
                    + "\"title\":\"Three \\\"q\\\"\",\"url\":\"https://c.invalid/y z\"}]")
        #expect(ScriptOutput.frames(Array(Self.frames.prefix(1)), json: true) == "[" + first + "]")
        #expect(ScriptOutput.frames([], json: true) == "[]")
    }

    @Test func errorEnvelope() {
        #expect(ScriptOutput.error("js error: \"x\"") == "{\"error\":\"js error: \\\"x\\\"\"}")
        #expect(ScriptOutput.error("wrong site origin") == "{\"error\":\"wrong site origin\"}")
        #expect(ScriptOutput.error("line\n\t\\") == "{\"error\":\"line\\n\\t\\\\\"}")
        #expect(ScriptOutput.error("") == "{\"error\":\"\"}")
    }

    @Test func theCapCountsBytes() {
        #expect(ScriptOutput.maximumResultBytes == 8_388_608)
        let full = String(repeating: "a", count: ScriptOutput.maximumResultBytes)
        #expect(ScriptOutput.fitsCap(full))
        #expect(!ScriptOutput.fitsCap(full + "a"))
        #expect(ScriptOutput.fitsCap(""))
        let cyrillic = String(repeating: "д", count: 4_000_000)
        #expect(cyrillic.utf8.count == 8_000_000)
        // The sub-plan says that this string fails, "because the envelope of the result has more". 8,000,013 bytes
        // are below the cap of 8,388,608: the string and its envelope pass.
        #expect(ScriptOutput.fitsCap(cyrillic))
        let envelope = ScriptOutput.text(from: cyrillic as NSString, tag: Self.stringTag, json: true)
        #expect(envelope?.utf8.count == 8_000_000 + 13)
        #expect(envelope == "{\"result\":\"" + cyrillic + "\"}")
        #expect(ScriptOutput.fitsCap(envelope!))
        // The intent of the sub-plan: a string below the cap, with an envelope above the cap. The envelope decides:
        // `checkedText` gives `.tooLarge`, and `text(from:tag:json:)` gives `nil` for it.
        let almostFull = String(repeating: "д", count: 4_194_300)  // 8,388,600 bytes.
        #expect(ScriptOutput.fitsCap(almostFull))
        let almostEnvelope = "{\"result\":\"" + almostFull + "\"}"
        #expect(almostEnvelope.utf8.count == 8_388_608 + 5)
        #expect(!ScriptOutput.fitsCap(almostEnvelope))
        #expect(ScriptOutput.checkedText(from: almostFull as NSString, tag: Self.stringTag, json: true) == .tooLarge)
        #expect(ScriptOutput.text(from: almostFull as NSString, tag: Self.stringTag, json: true) == nil)
        #expect(ScriptOutput.checkedText(from: almostFull as NSString, tag: Self.stringTag, json: false) == .text(almostFull))
        #expect(ScriptOutput.fitsCap(ScriptOutput.text(from: cyrillic as NSString, tag: Self.stringTag, json: false)!))
        #expect(!ScriptOutput.fitsCap(String(repeating: "д", count: 4_194_305)))  // 8,388,610 bytes: the count of bytes decides.
        #expect(ScriptOutput.fitsCap(String(repeating: "é", count: 4_194_304)))  // Exactly 8,388,608 bytes.
        #expect(!ScriptOutput.fitsCap(String(repeating: "é", count: 4_194_305)))  // 8,388,610 bytes.
    }

    // MARK: The cap in `checkedText`

    private static let cap = ScriptOutput.maximumResultBytes

    private func checked(_ value: Any, tag: String, json: Bool) -> ScriptOutput.Text {
        ScriptOutput.checkedText(from: value, tag: tag, json: json)
    }

    @Test func aStringAboveTheCapIsTooLarge() {
        let atCap = String(repeating: "a", count: Self.cap)
        let oneMore = atCap + "a"
        // Plain: the text is the string. Exactly at the cap gives the text; one byte more is above the cap.
        #expect(checked(atCap as NSString, tag: Self.stringTag, json: false) == .text(atCap))
        #expect(checked(oneMore as NSString, tag: Self.stringTag, json: false) == .tooLarge)
        // In the envelope, `{"result":"` and `"}` are 13 bytes: the envelope decides.
        #expect(checked(atCap as NSString, tag: Self.stringTag, json: true) == .tooLarge)
        let fitsTheEnvelope = String(repeating: "a", count: Self.cap - 13)
        let envelope = "{\"result\":\"\(fitsTheEnvelope)\"}"
        #expect(envelope.utf8.count == Self.cap)
        #expect(checked(fitsTheEnvelope as NSString, tag: Self.stringTag, json: true) == .text(envelope))
        let oneMoreInEnvelope = fitsTheEnvelope + "a"
        #expect(checked(oneMoreInEnvelope as NSString, tag: Self.stringTag, json: true) == .tooLarge)
        // The count of bytes decides, not the count of characters.
        let twoBytesAtCap = String(repeating: "é", count: Self.cap / 2)  // Exactly the cap, in bytes.
        #expect(checked(twoBytesAtCap as NSString, tag: Self.stringTag, json: false) == .text(twoBytesAtCap))
        let twoBytesOneMore = twoBytesAtCap + "a"
        #expect(checked(twoBytesOneMore as NSString, tag: Self.stringTag, json: false) == .tooLarge)
    }

    @Test func anArrayAboveTheCapIsTooLarge() {
        // `["` and `"]` are 4 bytes around the string.
        let atCap = String(repeating: "a", count: Self.cap - 4)
        let text = "[\"\(atCap)\"]"
        #expect(text.utf8.count == Self.cap)
        #expect(checked([atCap] as NSArray, tag: Self.arrayTag, json: false) == .text(text))
        let oneMore = atCap + "a"
        #expect(checked([oneMore] as NSArray, tag: Self.arrayTag, json: false) == .tooLarge)
        // The envelope adds 11 bytes: `{"result":` and `}`.
        #expect(checked([atCap] as NSArray, tag: Self.arrayTag, json: true) == .tooLarge)
        let fitsTheEnvelope = String(repeating: "a", count: Self.cap - 15)
        let envelope = "{\"result\":[\"\(fitsTheEnvelope)\"]}"
        #expect(envelope.utf8.count == Self.cap)
        #expect(checked([fitsTheEnvelope] as NSArray, tag: Self.arrayTag, json: true) == .text(envelope))
        let oneMoreInEnvelope = fitsTheEnvelope + "a"
        #expect(checked([oneMoreInEnvelope] as NSArray, tag: Self.arrayTag, json: true) == .tooLarge)
        // The bytes between the items count too: one item that ends 2 bytes below the cap, then an empty
        // string: `,""` is 3 bytes.
        let almost = String(repeating: "a", count: Self.cap - 6)
        #expect(checked([almost] as NSArray, tag: Self.arrayTag, json: false) == .text("[\"\(almost)\"]"))
        #expect(checked([almost, ""] as NSArray, tag: Self.arrayTag, json: false) == .tooLarge)
        #expect(checked([almost, "x"] as NSArray, tag: Self.arrayTag, json: false) == .tooLarge)
    }

    @Test func anObjectAboveTheCapIsTooLarge() {
        // `{"k":"` and `"}` are 8 bytes around the string.
        let atCap = String(repeating: "a", count: Self.cap - 8)
        let text = "{\"k\":\"\(atCap)\"}"
        #expect(text.utf8.count == Self.cap)
        #expect(checked(["k": atCap] as NSDictionary, tag: Self.objectTag, json: false) == .text(text))
        let oneMore = atCap + "a"
        #expect(checked(["k": oneMore] as NSDictionary, tag: Self.objectTag, json: false) == .tooLarge)
        // The envelope adds 11 bytes.
        #expect(checked(["k": atCap] as NSDictionary, tag: Self.objectTag, json: true) == .tooLarge)
        let fitsTheEnvelope = String(repeating: "a", count: Self.cap - 19)
        let envelope = "{\"result\":{\"k\":\"\(fitsTheEnvelope)\"}}"
        #expect(envelope.utf8.count == Self.cap)
        #expect(checked(["k": fitsTheEnvelope] as NSDictionary, tag: Self.objectTag, json: true) == .text(envelope))
        let oneMoreInEnvelope = fitsTheEnvelope + "a"
        #expect(checked(["k": oneMoreInEnvelope] as NSDictionary, tag: Self.objectTag, json: true) == .tooLarge)
    }

    @Test func theReasonWithoutText() {
        // A tag that is not allowed, and a value that is not JSON: `.unsupported`, also above the cap.
        let huge = String(repeating: "a", count: Self.cap + 1) as NSString
        #expect(checked(huge, tag: "[object Map]", json: false) == .unsupported)
        #expect(checked([1, Date()] as NSArray, tag: Self.arrayTag, json: false) == .unsupported)
        #expect(checked(Date(), tag: Self.objectTag, json: true) == .unsupported)
        #expect(ScriptOutput.text(from: huge, tag: Self.stringTag, json: false) == nil)
        // The writer stops at the cap and never reads the rest of the value: an invalid value after the
        // cap gives `.tooLarge`. Before the cap, it gives `.unsupported`.
        #expect(checked([huge, Date()] as NSArray, tag: Self.arrayTag, json: false) == .tooLarge)
        #expect(checked([Date(), huge] as NSArray, tag: Self.arrayTag, json: false) == .unsupported)
    }

    /// The writer stops as soon as the text is above the cap: a result far above the cap costs the time of
    /// the cap, not the time of its text. About 0.7 s each in a debug build. The bound is on the CPU time of
    /// the thread, which a parallel test run and a release build beside it do not change; 5 s is still far
    /// below the time of 10 GB of text.
    @Test func aResultFarAboveTheCapStopsTheWriter() {
        // 10,000 arrays of 1,000 strings of 1,000 bytes: 10 GB of text in 10 million pieces. The writer
        // stops in the 9th array, after 9,000 pieces.
        let strings: NSArray = Array(repeating: String(repeating: "x", count: 1_000) as NSString, count: 1_000) as NSArray
        let arrays = NSMutableArray()
        for _ in 0..<10_000 { arrays.add(strings) }
        var start = OwnThread.cpuTime()
        let text = checked(arrays, tag: Self.arrayTag, json: false)
        var elapsed = OwnThread.cpuTime() - start
        #expect(text == .tooLarge)
        #expect(elapsed < .seconds(5))
        // The same value in the JSON envelope.
        start = OwnThread.cpuTime()
        #expect(checked(arrays, tag: Self.arrayTag, json: true) == .tooLarge)
        elapsed = OwnThread.cpuTime() - start
        #expect(elapsed < .seconds(5))
    }

    /// One piece far above the cap: a string of 32 MB, four times the cap. In the JSON form, the writer
    /// refuses the string before the text in quotes is built. The time is not asserted: the validation
    /// reads the units of a string before the writer sees the piece.
    @Test func aHugeStringIsTooLarge() {
        let string = String(repeating: "a", count: 33_554_432) as NSString
        #expect(checked(string, tag: Self.stringTag, json: false) == .tooLarge)
        #expect(checked(string, tag: Self.stringTag, json: true) == .tooLarge)
        // The same string in an array and as the value of an object, in the JSON form.
        #expect(checked([string] as NSArray, tag: Self.arrayTag, json: true) == .tooLarge)
        #expect(checked(["k": string] as NSDictionary, tag: Self.objectTag, json: true) == .tooLarge)
    }
}
