import Foundation
import Testing
import LowkeyCore

@Suite struct ControlRequestTests {
    @Test(arguments: ["open", "hide", "toggle"]) func roundTrip(_ command: String) throws {
        let request = try #require(ControlRequest(["HA-1", command]))
        let decoded = try #require(ControlRequest(payload: request.payload))
        #expect(decoded.command == request.command)
        #expect(decoded.alias == "HA-1")
    }

    @Test func portNameKeepsTheV1Format() {
        #expect(ControlRequest.portName(pid: 4242) == "io.bobuk.lowkey.control.v1.4242")
    }

    @Test func pdfRoundTrip() throws {
        let request = try #require(ControlRequest(["HA", "save-pdf", "/tmp/Full page.pdf"]))
        #expect(request.command.isPDFExport)
        #expect(ControlRequest(payload: request.payload)?.command == request.command)
        for args in [[], ["relative.pdf"], ["/tmp/page.txt"], ["/tmp/page.pdf", "extra"], ["/tmp/bad\0.pdf"]] {
            #expect(ControlRequest(["HA", "save-pdf"] + args) == nil)
        }
    }

    @Test(arguments: [["navigate", "https://example.org/news?page=2"], ["read"], ["read", "--json"]])
    func navigateAndReadRoundTrip(_ arguments: [String]) throws {
        let request = try #require(ControlRequest(["HA"] + arguments))
        #expect(request.command == .page(PageCommand(rawValue: arguments[0])!, Array(arguments.dropFirst())))
        let decoded = try #require(ControlRequest(payload: request.payload))
        #expect(decoded.command == request.command)
        #expect(decoded.alias == "HA")
    }

    @Test(arguments: [["navigate"], ["navigate", ""], ["navigate", "  "], ["navigate", "https://a.org", "https://b.org"],
                      ["read", "--text"], ["read", "--json", "--json"], ["read", "--timeout", "20"], ["read", "extra"]])
    func rejectsInvalidNavigateAndRead(_ arguments: [String]) {
        #expect(ControlRequest(["HA"] + arguments) == nil)
    }

    @Test func uploadRoundTrip() throws {
        let file = Data([0, 255, 10, 0])
        let request = try #require(ControlRequest(alias: "HA", filename: "Файл 1.pdf", bytes: file))
        #expect(ControlRequest(payload: request.payload)?.command == .upload(name: "Файл 1.pdf", bytes: file))
        #expect(ControlRequest(payload: Data("upload HA /tmp/private.pdf".utf8)) == nil)
        #expect(ControlRequest(alias: "HA", filename: "../test.pdf", bytes: file) == nil)
        #expect(ControlRequest(["HA", "click", "Обновить"])?.command == .click("Обновить"))
    }

    @Test(arguments: ["toggle", "toggle *", "open https://example.org", "reload HA", "open HA extra", "toggle HA\n"])
    func rejectsInvalidInput(_ text: String) {
        #expect(ControlRequest(payload: Data(text.utf8)) == nil)
    }

    @Test func jsAcceptsEachOptionAndAllTogether() throws {
        func request(_ options: [String]) throws -> ControlRequest {
            try #require(ControlRequest(["HA", "js", "1 + 1"] + options))
        }
        let plain = try request([])
        #expect(plain.command == .page(.js, ["1 + 1"]))
        #expect(plain.usesScriptPort)
        #expect(plain.isScriptVerb)
        #expect(plain.scriptCode == "1 + 1")
        #expect(plain.timeoutMilliseconds == 4000)
        #expect(ControlRequest.defaultScriptTimeout == 4000)
        #expect(plain.frameNumber == 0)
        #expect(!plain.jsonOutput)

        let zero = try request(["--timeout", "0"])
        #expect(zero.timeoutMilliseconds == 0)
        #expect(zero.scriptCode == "1 + 1")
        let long = try request(["--timeout", "9000"])
        #expect(long.timeoutMilliseconds == 9000)
        #expect(long.scriptCode == "1 + 1")
        let frame = try request(["--frame", "3"])
        #expect(frame.frameNumber == 3)
        #expect(frame.timeoutMilliseconds == 4000)
        #expect(frame.scriptCode == "1 + 1")
        let json = try request(["--json"])
        #expect(json.jsonOutput)
        #expect(json.timeoutMilliseconds == 4000)
        #expect(json.frameNumber == 0)
        #expect(json.scriptCode == "1 + 1")

        for options in [["--timeout", "9000", "--frame", "3", "--json"], ["--json", "--frame", "3", "--timeout", "9000"],
                        ["--frame", "3", "--json", "--timeout", "0"]] {
            let all = try request(options)
            #expect(all.timeoutMilliseconds == (options.last == "0" ? 0 : 9000))
            #expect(all.frameNumber == 3)
            #expect(all.jsonOutput)
            #expect(all.scriptCode == "1 + 1")
            #expect(all.command == .page(.js, ["1 + 1"] + options))
        }
    }

    @Test(arguments: [
        [], ["  \n "], ["1 + 1", "x"], ["1 + 1", "--timeout"], ["1 + 1", "--frame"],
        ["1 + 1", "--timeout", "-1"], ["1 + 1", "--timeout", "1.5"], ["1 + 1", "--timeout", "4_000"],
        ["1 + 1", "--timeout", "+5"], ["1 + 1", "--timeout", "x"], ["1 + 1", "--timeout", ""],
        ["1 + 1", "--timeout", "99999999999999999999"], ["1 + 1", "--timeout", " 5"], ["1 + 1", "--timeout", "٥"],
        ["1 + 1", "--frame", "-1"], ["1 + 1", "--frame", "x"],
        ["1 + 1", "--timeout", "5", "--timeout", "6"], ["1 + 1", "--json", "--json"], ["1 + 1", "--frame", "1", "--frame", "2"],
        ["1 + 1", "--unknown"], ["1 + 1", "--json=true"], ["1 + 1", "-"], ["1 + 1", "--json", "x"],
    ])
    func jsRejectsBadArguments(_ rest: [String]) {
        #expect(ControlRequest(["HA", "js"] + rest) == nil)
    }

    @Test func jsRejectsBadCode() {
        #expect(ControlRequest(["HA", "js", "a\0b"]) == nil)
        #expect(ControlRequest(["HA", "js", String(repeating: "a", count: 16_385)]) == nil)
        #expect(ControlRequest(["HA", "js", String(repeating: "a", count: 16_384), "--json", "--json"]) == nil)
        #expect(ControlRequest(["HA", "js", "1 + 1", "--timeout", String(repeating: "9", count: 16_385)]) == nil)
    }

    @Test func jsCodeCanLookLikeAnOption() throws {
        let request = try #require(ControlRequest(["HA", "js", "--timeout"]))
        #expect(request.scriptCode == "--timeout")
        #expect(request.timeoutMilliseconds == 4000)
        #expect(request.frameNumber == 0)
        #expect(!request.jsonOutput)
        let option = try #require(ControlRequest(["HA", "js", "--json"]))
        #expect(option.scriptCode == "--json")
        #expect(!option.jsonOutput)
        let long = try #require(ControlRequest(["HA", "js", String(repeating: "a", count: 16_384)]))
        #expect(long.scriptCode?.utf8.count == 16_384)
    }

    @Test func listFramesParses() throws {
        for args in [[], ["--json"]] {
            let request = try #require(ControlRequest(["HA", "list-frames"] + args))
            #expect(request.command == .page(.listFrames, args))
            #expect(request.isScriptVerb)
            #expect(!request.usesScriptPort)
            #expect(request.scriptCode == nil)
            #expect(request.frameNumber == 0)
            #expect(request.timeoutMilliseconds == 0)
            #expect(request.jsonOutput == (args == ["--json"]))
        }
        for rest in [["a"], ["--frame", "1"], ["--json", "--json"], ["--json", "a"], ["--timeout", "1"]] {
            #expect(ControlRequest(["HA", "list-frames"] + rest) == nil)
        }
    }

    @Test func scriptPortNameKeepsTheV1Format() {
        #expect(ControlRequest.scriptPortName(pid: 4242) == "io.bobuk.lowkey.js.v1.4242")
        #expect(ControlRequest.portName(pid: 4242) == "io.bobuk.lowkey.control.v1.4242")
    }

    @Test func jsPayloadRoundTrip() throws {
        let script = try #require(ControlRequest(["HA", "js", "return 1 + 1", "--timeout", "9000", "--frame", "3", "--json"]))
        #expect(script.payload == Data(#"page ["HA","js","return 1 + 1","--timeout","9000","--frame","3","--json"]"#.utf8))
        let decoded = try #require(ControlRequest(payload: script.payload))
        #expect(decoded.command == script.command)
        #expect(decoded.alias == "HA")
        #expect(decoded.timeoutMilliseconds == 9000)
        #expect(decoded.frameNumber == 3)
        #expect(decoded.jsonOutput)
        let frames = try #require(ControlRequest(["HA", "list-frames", "--json"]))
        #expect(ControlRequest(payload: frames.payload)?.command == frames.command)
        #expect(ControlRequest(payload: Data(#"page ["HA","js","1 + 1","x"]"#.utf8)) == nil)
        #expect(ControlRequest(payload: Data(#"page ["HA","list-frames","a"]"#.utf8)) == nil)
    }

    @Test func timeoutsOfEachVerb() throws {
        func request(_ arguments: [String]) throws -> ControlRequest { try #require(ControlRequest(arguments)) }
        let plain = try request(["HA", "js", "1"])
        let long = try request(["HA", "js", "1", "--timeout", "9000"])
        let unlimited = try request(["HA", "js", "1", "--timeout", "0"])
        #expect(plain.clientTimeoutSeconds == 5)
        #expect(long.clientTimeoutSeconds == 10)
        #expect(unlimited.clientTimeoutSeconds == 1e12)
        #expect(try request(["HA", "list-frames"]).clientTimeoutSeconds == 31)
        #expect(try request(["HA", "list-frames", "--json"]).clientTimeoutSeconds == 31)
        #expect(try request(["HA", "save-pdf", "/tmp/page.pdf"]).clientTimeoutSeconds == 65)
        #expect(try request(["HA", "inspect"]).clientTimeoutSeconds == 5)
        #expect(try request(["HA", "toggle"]).clientTimeoutSeconds == 5)

        #expect(unlimited.appDeadline == .distantFuture)
        let before = DispatchTime.now() + .seconds(4)
        let deadline = plain.appDeadline
        let after = DispatchTime.now() + .seconds(5)
        #expect(deadline > before && deadline < after)
        let framesBefore = DispatchTime.now() + .seconds(29)
        let framesDeadline = try request(["HA", "list-frames"]).appDeadline
        let framesAfter = DispatchTime.now() + .seconds(31)
        #expect(framesDeadline > framesBefore && framesDeadline < framesAfter)
        let longBefore = DispatchTime.now() + .seconds(9)
        let longDeadline = long.appDeadline
        let longAfter = DispatchTime.now() + .seconds(10)
        #expect(longDeadline > longBefore && longDeadline < longAfter)
        let inspectBefore = DispatchTime.now() + .seconds(3)
        let inspectDeadline = try request(["HA", "inspect"]).appDeadline
        let inspectAfter = DispatchTime.now() + .seconds(5)
        #expect(inspectDeadline > inspectBefore && inspectDeadline < inspectAfter)
    }

    @Test func jsRequestCarriesTheTimeOfTheSend() throws {
        // From the command line: no time and the payload of before. `appDeadline` counts the full timeout.
        var script = try #require(ControlRequest(["HA", "js", "return 1 + 1", "--timeout", "9000"]))
        #expect(script.sentUptime == nil)
        #expect(script.payload == Data(#"page ["HA","js","return 1 + 1","--timeout","9000"]"#.utf8))
        let sent = 987_654.375
        script.sentUptime = sent
        // The bytes of before, then a byte `0` and the bit pattern of the time in hex.
        #expect(script.payload == Data(#"page ["HA","js","return 1 + 1","--timeout","9000"]"#.utf8)
            + Data([0]) + Data(String(sent.bitPattern, radix: 16).utf8))
        let decoded = try #require(ControlRequest(payload: script.payload))
        #expect(decoded.command == script.command)
        #expect(decoded.alias == "HA")
        #expect(decoded.timeoutMilliseconds == 9000)
        #expect(decoded.sentUptime == sent)
        // The time travels with each `js`, with `--timeout 0` too.
        for arguments in [["return 1"], ["return 1", "--timeout", "0"]] {
            var request = try #require(ControlRequest(["HA", "js"] + arguments))
            request.sentUptime = sent
            #expect(try #require(ControlRequest(payload: request.payload)).sentUptime == sent)
        }
        // A time that is not a number, or on another verb, is not the format.
        #expect(ControlRequest(payload: Data(#"page ["HA","js","return 1"]"#.utf8) + Data([0])) == nil)
        #expect(ControlRequest(payload: Data(#"page ["HA","js","return 1"]"#.utf8) + Data([0]) + Data("x".utf8)) == nil)
        #expect(ControlRequest(payload: Data(#"page ["HA","status"]"#.utf8) + Data([0]) + Data("0".utf8)) == nil)
    }

    /// The time of `js` counts from its send: the deadline is the send plus `--timeout`.
    @Test func jsDeadlineCountsFromTheSend() throws {
        let uptime = ProcessInfo.processInfo.systemUptime
        func request(_ arguments: [String], sent: Double? = nil) throws -> ControlRequest {
            var request = try #require(ControlRequest(arguments))
            request.sentUptime = sent
            return request
        }
        // A request that waited 3.5 seconds behind another script: about 5.5 seconds remain.
        let waited = try request(["HA", "js", "return 1", "--timeout", "9000"], sent: uptime - 3.5)
        let before = DispatchTime.now() + .milliseconds(5400)
        let deadline = waited.appDeadline
        let after = DispatchTime.now() + .milliseconds(5600)
        #expect(deadline > before && deadline < after)
        // The default timeout: about 1 second remains after 3 seconds.
        let partly = try request(["HA", "js", "return 1"], sent: uptime - 3)
        let partlyBefore = DispatchTime.now() + .milliseconds(900)
        let partlyDeadline = partly.appDeadline
        let partlyAfter = DispatchTime.now() + .milliseconds(1100)
        #expect(partlyDeadline > partlyBefore && partlyDeadline < partlyAfter)

        // An age above the timeout: the deadline is in the past, thus the port runs no script.
        let late = try request(["HA", "js", "return 1"], sent: uptime - 60)
        #expect(late.appDeadline < DispatchTime.now())
        #expect(try request(["HA", "js", "return 1", "--timeout", "800"], sent: uptime - 1).appDeadline < DispatchTime.now())
        // The same time through the payload.
        #expect(try #require(ControlRequest(payload: late.payload)).appDeadline < DispatchTime.now())
        // An age equal to the timeout leaves no time: the deadline is not in the future.
        #expect(try request(["HA", "js", "return 1"], sent: uptime - 4).appDeadline <= DispatchTime.now())

        // Without a time, or with a time in the future, the deadline is as before: the full timeout from now.
        let plain = try request(["HA", "js", "return 1"])
        let plainBefore = DispatchTime.now() + .milliseconds(3900)
        let plainDeadline = plain.appDeadline
        let plainAfter = DispatchTime.now() + .milliseconds(4100)
        #expect(plainDeadline > plainBefore && plainDeadline < plainAfter)
        let future = try request(["HA", "js", "return 1", "--timeout", "9000"], sent: uptime + 100)
        let futureBefore = DispatchTime.now() + .milliseconds(8900)
        let futureDeadline = future.appDeadline
        let futureAfter = DispatchTime.now() + .milliseconds(9100)
        #expect(futureDeadline > futureBefore && futureDeadline < futureAfter)

        // `--timeout 0` has no limit, with any time.
        #expect(try request(["HA", "js", "return 1", "--timeout", "0"]).appDeadline == .distantFuture)
        #expect(try request(["HA", "js", "return 1", "--timeout", "0"], sent: uptime).appDeadline == .distantFuture)
        #expect(try request(["HA", "js", "return 1", "--timeout", "0"], sent: uptime - 60).appDeadline == .distantFuture)

        // The bits of a hand-made payload: a time that is not a number or infinite gives a deadline, never a trap.
        // Not a number, or infinitely far in the future: no age. Infinitely far in the past: the time is over.
        #expect(try request(["HA", "js", "return 1"], sent: .nan).appDeadline > DispatchTime.now())
        #expect(try request(["HA", "js", "return 1"], sent: .infinity).appDeadline > DispatchTime.now())
        #expect(try request(["HA", "js", "return 1"], sent: -.infinity).appDeadline < DispatchTime.now())
        #expect(try request(["HA", "js", "return 1"], sent: -1e300).appDeadline < DispatchTime.now())

        // The other verbs do not change: a time changes nothing.
        for arguments in [["HA", "inspect"], ["HA", "list-frames"], ["HA", "save-pdf", "/tmp/page.pdf"], ["HA", "toggle"]] {
            let seconds = arguments[1] == "save-pdf" ? 60 : arguments[1] == "list-frames" ? 30 : 4
            for sent in [nil, uptime - 60, uptime + 100] as [Double?] {
                let request = try request(arguments, sent: sent)
                let before = DispatchTime.now() + .seconds(seconds - 1)
                let deadline = request.appDeadline
                let after = DispatchTime.now() + .seconds(seconds + 1)
                #expect(deadline > before && deadline < after, "\(arguments) \(String(describing: sent))")
            }
        }
    }

    @Test func thePayloadOfTheOtherVerbsDoesNotChange() throws {
        let byteForByte = [
            (["HA", "inspect"], "page [\"HA\",\"inspect\"]"), (["HA", "inspect", "--json"], "page [\"HA\",\"inspect\",\"--json\"]"),
            (["HA", "status"], "page [\"HA\",\"status\"]"), (["HA", "status", "--json"], "page [\"HA\",\"status\",\"--json\"]"),
            (["HA", "list-frames"], "page [\"HA\",\"list-frames\"]"), (["HA", "list-frames", "--json"], "page [\"HA\",\"list-frames\",\"--json\"]"),
            (["HA", "wait", "Send"], "page [\"HA\",\"wait\",\"Send\"]"), (["HA", "fill", "Name", "Ada"], "page [\"HA\",\"fill\",\"Name\",\"Ada\"]"),
            (["HA", "select", "Color", "Red"], "page [\"HA\",\"select\",\"Color\",\"Red\"]"),
            (["HA", "save-pdf", "/tmp/page.pdf"], #"page ["HA","save-pdf","\/tmp\/page.pdf"]"#),
            (["HA", "click", "Save"], "click HA Save"), (["HA", "toggle"], "toggle HA"), (["HA", "open"], "open HA"),
        ]
        for (arguments, text) in byteForByte {
            var request = try #require(ControlRequest(arguments))
            #expect(request.sentUptime == nil, "\(arguments)")
            #expect(request.payload == Data(text.utf8), "\(arguments)")
            // The other verbs never carry the time, also when it is set.
            request.sentUptime = 987_654.375
            #expect(request.payload == Data(text.utf8), "\(arguments)")
            let decoded = try #require(ControlRequest(payload: request.payload), "\(arguments)")
            #expect(decoded.sentUptime == nil, "\(arguments)")
        }
        let file = Data([0, 255, 10, 0])
        var upload = try #require(ControlRequest(alias: "HA", filename: "a.pdf", bytes: file))
        upload.sentUptime = 987_654.375
        #expect(upload.payload == Data("upload HA a.pdf\0".utf8) + file)
        var named = try #require(ControlRequest(alias: "HA", filename: "a.pdf", bytes: file, field: "Doc"))
        named.sentUptime = 987_654.375
        #expect(named.payload == Data("upload-field HA a.pdf\0Doc\0".utf8) + file)
    }

    @Test func otherVerbsDoNotChange() throws {
        let json = try #require(ControlRequest(["HA", "inspect", "--json"]))
        let plain = try #require(ControlRequest(["HA", "inspect"]))
        #expect(json.jsonOutput)
        #expect(!plain.jsonOutput)
        let statusJSON = try #require(ControlRequest(["HA", "status", "--json"]))
        let status = try #require(ControlRequest(["HA", "status"]))
        #expect(statusJSON.jsonOutput)
        #expect(!status.jsonOutput)
        for arguments in [["HA", "inspect"], ["HA", "status"], ["HA", "wait", "Send"], ["HA", "fill", "Name", "Ada"],
                          ["HA", "select", "Color", "Red"], ["HA", "save-pdf", "/tmp/page.pdf"], ["HA", "toggle"], ["HA", "open"],
                          ["HA", "hide"], ["HA", "rewind"], ["HA", "click", "Save"]] {
            let request = try #require(ControlRequest(arguments))
            #expect(!request.usesScriptPort)
            #expect(!request.isScriptVerb)
            #expect(request.scriptCode == nil)
            #expect(request.frameNumber == 0)
            #expect(request.timeoutMilliseconds == 0)
            #expect(!request.jsonOutput)
            #expect(request.clientTimeoutSeconds == (arguments[1] == "save-pdf" ? 65 : 5))
        }
        #expect(ControlRequest(["HA", "inspect", "--json", "--json"]) == nil)
        #expect(ControlRequest(["HA", "wait", "--json"])?.jsonOutput == false)
    }
}
