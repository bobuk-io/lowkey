import AppKit
import BobukCore
import LowkeyCore

@main struct CLI {
    static let pageUsage = "\n       lowkeyctl <site-alias> <inspect|status> [--json]\n       lowkeyctl <site-alias> wait [label] [--timeout seconds]\n       lowkeyctl <site-alias> navigate <url>\n       lowkeyctl <site-alias> read [--json] [--timeout seconds]\n       lowkeyctl <site-alias> <fill|select> <label> <value>\n       lowkeyctl <site-alias> save-pdf <file.pdf>"
    static let scriptUsage = "\n       lowkeyctl <site-alias> js \"<code>\" [--timeout <ms>] [--frame <n>] [--json]\n       lowkeyctl <site-alias> list-frames [--json]"
    static let usage = "Usage: lowkeyctl <site-alias> <toggle|open|hide|rewind>\n       lowkeyctl <site-alias> click \"<button or link label>\"\n       lowkeyctl <site-alias> upload <file> [--field \"<field label>\"]" + pageUsage + scriptUsage
    /// `js` and `list-frames` with `--json`: each failure after the parse is the envelope `{"error":…}` on the
    /// standard output, also a failure before lowkey answers. A usage error comes before the parse: it stays plain.
    static var jsonErrors = false

    static func readUpload(_ path: String, alias: String, field: String?) -> ControlRequest {
        guard Site.isValidAlias(alias) else { fail(usage, code: 64) }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { fail("cannot open file") }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else { fail("expected a regular file") }
        guard metadata.st_size <= ControlRequest.maximumFileSize else { fail("file exceeds 8 MiB") }
        do {
            let bytes = try file.read(upToCount: ControlRequest.maximumFileSize + 1) ?? Data()
            guard let request = ControlRequest(alias: alias, filename: URL(fileURLWithPath: path).lastPathComponent, bytes: bytes, field: field) else { fail("invalid filename, field label or file size") }
            return request
        } catch { fail("cannot read file") }
    }

    static func fail(_ message: String, code: Int32 = 1) -> Never {
        if jsonErrors, code == 1 {
            print(ScriptOutput.error(message))
            exit(1)
        }
        FileHandle.standardError.write(Data("lowkeyctl: \(message)\n".utf8))
        exit(code)
    }

    @MainActor static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        var waitSeconds = 10
        if args.count >= 2, ["wait", "read"].contains(args[1]), let i = args.dropFirst(2).firstIndex(of: "--timeout") {
            guard i + 2 == args.count, let n = Int(args[i+1]), (1...300).contains(n) else { fail(usage, code: 64) }
            args.removeLast(2); waitSeconds = n
        }
        if args.count == 3, args[1] == "save-pdf" {
            args[2] = URL(fileURLWithPath: (args[2] as NSString).expandingTildeInPath).standardizedFileURL.path
        }
        if args == ["--help"] || args == ["-h"] { print(usage); return }
        var request: ControlRequest
        if (args.count == 3 || (args.count == 5 && args[3] == "--field")), args[1] == "upload" {
            request = readUpload(args[2], alias: args[0], field: args.count == 5 ? args[4] : nil)
        }
        else if let parsed = ControlRequest(args) { request = parsed }
        else { fail(usage, code: 64) }
        jsonErrors = request.isScriptVerb && request.jsonOutput
        guard let executable = Bundle.main.executableURL else { fail("cannot locate executable") }
        let app = executable.resolvingSymlinksInPath().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", let id = Bundle(url: app)?.bundleIdentifier else {
            fail("run the helper inside lowkey.app/Contents/Helpers")
        }
        let client = NSWorkspace.shared
        let target: NSRunningApplication
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: {
            $0.bundleURL?.resolvingSymlinksInPath().path == app.path
        }) { target = running } else {
            if request.command == .window(.hide) { return }
            switch request.command {
            case .page(.status, let params): print(WindowStatus(alias: request.alias).output(json: params == ["--json"])); return
            case .page, .click, .upload: fail("window not open: \(request.alias)")
            case .window: break
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            do { target = try await client.openApplication(at: app, configuration: config) }
            catch { fail(error.localizedDescription) }
        }
        guard target.bundleURL?.resolvingSymlinksInPath().path == app.path else { fail("another copy of lowkey is running") }
        // Only `js` goes to the second port, which waits for the script; the main port keeps answering.
        let name = request.usesScriptPort ? ControlRequest.scriptPortName(pid: target.processIdentifier)
                                          : ControlRequest.portName(pid: target.processIdentifier)
        // Stop waiting early when the app quits while starting.
        guard await MessagePortClient.waitForServer(name, timeout: 4, keepWaiting: { !target.isTerminated }) else {
            fail("lowkey did not open its control port")
        }
        let waitUntil = ContinuousClock.now + .seconds(waitSeconds)
        func send() -> String {
            // The time of the send: lowkey counts `--timeout` of `js` from that time (`ControlRequest.sentUptime`);
            // a call held behind another script has less time, and one past its time gets `timed out` at once,
            // with no script. The command is sent one time, so `js` gets one time.
            if request.usesScriptPort { request.sentUptime = ProcessInfo.processInfo.systemUptime }
            // Retry discovery, never the command: a timed-out toggle may already have run.
            switch MessagePortClient.send(request.payload, to: name, messageID: 1, sendTimeout: 1,
                                          timeout: request.clientTimeoutSeconds) {
            case .success(let bytes): return String(decoding: bytes, as: UTF8.self)
            case .failure: fail("no reply from lowkey")
            }
        }
        var reply = send()
        if case .page(let command, _) = request.command, command == .wait || command == .read {
            while reply == "pending" {
                guard ContinuousClock.now < waitUntil else { fail("\(command.rawValue) timed out") }
                try? await Task.sleep(for: .milliseconds(120))
                reply = send()
            }
        }
        if reply.hasPrefix("PDF export failed:") { fail(reply) }
        if reply.hasPrefix("output:") { print(reply.dropFirst(7)); return }
        if reply.hasPrefix("truncated:") {
            print(reply.dropFirst(10))
            FileHandle.standardError.write(Data("lowkeyctl: output truncated at 1 MiB\n".utf8))
            return
        }
        if reply.hasPrefix("js error:") { fail(reply) }
        switch reply {
        case "ok": break
        case "focus":
            if !target.isActive && !target.activate(options: []) { fail("macOS declined activation") }
        case "unknown site": fail("unknown site: \(request.alias)")
        case "inspection too large", "control read only", "multiple select unsupported", "option not found", "ambiguous option",
             "window not open", "wrong site origin", "invalid url", "navigation failed", "sign-in required",
             "redirected off site", "label not found", "ambiguous label", "control disabled",
             "no file input", "multiple file inputs", "field not found", "ambiguous field", "file type not accepted", "directory input unsupported", "unsupported link", "page unavailable", "page loading", "result unknown",
             "js disabled", "frame not found", "frame not allowed", "unsupported result type", "result too large", "timed out",
             "busy": fail(reply)
        default: fail("command rejected by lowkey")
        }
    }
}
