import AppKit
import BobukCore
import LowkeyCore

/// The local control ports of `lowkeyctl`: one BobukCore `MessagePortServer` per running copy on
/// `ControlRequest.portName(pid:)`, and a second one on `ControlRequest.scriptPortName(pid:)`.
/// Only `js` goes to the second port, which waits for the timeout of the script; the main port keeps
/// answering the other verbs during a script.
@MainActor final class ControlPort {
    private let server: MessagePortServer
    /// `nil` when the name is taken: `js` then has no port, and the other verbs work.
    private(set) var scriptServer: MessagePortServer?

    init?(controller: AppController) {
        let main = MessagePortServer(name: ControlRequest.portName(pid: getpid()), queueLabel: "io.bobuk.lowkey.control") { _, payload in
            Self.reply(payload, onScriptPort: false, controller: controller)
        }
        guard let main else { return nil }
        server = main
        scriptServer = MessagePortServer(name: ControlRequest.scriptPortName(pid: getpid()), queueLabel: "io.bobuk.lowkey.js") { _, payload in
            Self.reply(payload, onScriptPort: true, controller: controller)
        }
        if scriptServer == nil { Log.app.error("script control port unavailable") }
    }

    /// One payload of one port. A request of `js` on the main port, or another request on the script port,
    /// is `invalid`. CFMessagePort requires a synchronous reply: only the serial queue of the port waits,
    /// and WebKit and the controller stay on the main actor. When the deadline passes, the caller gets the
    /// fallback; the task of a script that timed out continues, and its result goes nowhere.
    nonisolated static func reply(_ payload: Data, onScriptPort: Bool, controller: AppController) -> Data {
        guard let request = ControlRequest(payload: payload), request.usesScriptPort == onScriptPort
        else { return Data("invalid".utf8) }
        return MessagePortServer.replyFromMainActor(
            deadline: request.appDeadline,
            fallback: Data((onScriptPort ? "timed out" : "result unknown").utf8)) {
            Data(await controller.handle(request).utf8)
        }
    }
}
