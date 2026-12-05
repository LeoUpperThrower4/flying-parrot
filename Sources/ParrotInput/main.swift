import AppKit
import Carbon
import InputMethodKit
import ParrotComposition

private final class InputClient: MarkedClient {
    let input: IMKTextInput
    init(_ input: IMKTextInput) { self.input = input }
    var length: Int { input.length() }
    var selection: NSRange { input.selectedRange() }
    var marked: NSRange { input.markedRange() }
    func text(in range: NSRange) -> String? { input.attributedSubstring(from: range)?.string }
    func commit(_ text: String, replacing range: NSRange) { input.insertText(text, replacementRange: range) }
    func compose(_ text: String, replacing range: NSRange) {
        // A plain NSString uses the host's native marked-text indication.
        input.setMarkedText(text, selectionRange: NSRange(location: text.utf16.count, length: 0), replacementRange: range)
    }
}

@objc(ParrotInputController) final class ParrotInputController: IMKInputController {
    fileprivate static weak var active: ParrotInputController?
    fileprivate weak var owner: Peer?
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender); Self.active?.owner?.end(); Self.active = self
    }
    override func deactivateServer(_ sender: Any!) {
        owner?.end(); if Self.active === self { Self.active = nil }; super.deactivateServer(sender)
    }
    override func commitComposition(_ sender: Any!) { owner?.end() }
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        // Never consume, log or decode ordinary keystrokes. User edits end ownership.
        owner?.end(); return false
    }
}

private final class Peer {
    weak var controller: ParrotInputController?
    var transaction: MarkedTransaction?
    var pid: Int32 = 0
    private var cleanupConfirmed = true
    func apply(_ command: CompositionRequest) -> CompositionReply {
        switch command {
        case .status: return .accepted
        case let .begin(pid, caret):
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid,
                  let controller = ParrotInputController.active, controller.owner == nil,
                  let client = controller.client(), client.supportsUnicode(), let bundle = client.bundleIdentifier(), bundle == front.bundleIdentifier,
                  let tx = MarkedTransaction(client: InputClient(client), caret: caret) else { return .rejected }
            self.controller = controller; self.pid = pid; controller.owner = self; transaction = tx
        case let .change(confirmed, marked, final, deadline):
            guard deadline >= ProcessInfo.processInfo.systemUptime, let controller, ParrotInputController.active === controller,
                  controller.owner === self, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let transaction else { end(); return .rejected }
            let reply = transaction.update(confirmed: confirmed, marked: marked, final: final)
            if final || reply == .rejected { end() }
            return reply
        case .abandon: end(); return cleanupConfirmed ? .accepted : .rejected
        }; return .accepted
    }
    func end() {
        if let transaction { cleanupConfirmed = transaction.abandon() }
        transaction = nil; if controller?.owner === self { controller?.owner = nil }; controller = nil
    }
}

let app = NSApplication.shared
let server = IMKServer(name: "org.flyingparrot.inputmethod.Parrot.IMK_Connection", bundleIdentifier: CompositionLink.sourceID)
do {
    let listener = try CompositionSocket.listener()
    DispatchQueue.global().async {
        while true {
            do {
                let socket = try listener.accept(hostHash: CompositionLink.pairedHostHash(helper: Bundle.main.bundleURL))
                let peer = Peer()
                defer { DispatchQueue.main.sync { peer.end() } }
                while true {
                    let command = try socket.receive()
                    try socket.acknowledge(DispatchQueue.main.sync { peer.apply(command) })
                }
            } catch { Thread.sleep(forTimeInterval: 0.05) }
        }
    }
    withExtendedLifetime(server) { app.run() }
} catch { exit(EXIT_FAILURE) }
