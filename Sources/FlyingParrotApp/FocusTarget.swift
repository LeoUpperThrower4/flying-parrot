import AppKit
import ApplicationServices
import Carbon
import FlyingParrotCore
import ParrotComposition

enum AppIssue: LocalizedError {
    case focus, delivery, hotkey, secureField, settings, install, writeRefused, readback, caret, clipboard
    var errorDescription: String? { switch self {
    case .focus: return "O foco ou a seleção mudou. Ditado cancelado."
    case .clipboard: return "Não foi possível gravar na área de transferência."
    case .delivery, .writeRefused, .readback, .caret: return "O editor não confirmou a entrega. Não repetimos a inserção."
    case .hotkey: return "Atalho indisponível. Escolha outra combinação nas configurações."
    case .secureField: return "Ditado indisponível em um campo protegido."
    case .settings: return "Não foi possível carregar os dados locais."
    case .install: return "Não foi possível registrar a fonte. Confira as fontes de entrada nos Ajustes do Sistema."
    } }
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?; guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }; return value
}
private func selection(_ element: AXUIElement) -> NSRange? {
    guard let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var r = CFRange(); guard AXValueGetValue(value as! AXValue, .cfRange, &r), r.location >= 0, r.length >= 0 else { return nil }
    return NSRange(location: r.location, length: r.length)
}
private func text(_ element: AXUIElement, in range: NSRange) -> String? {
    var r = CFRange(location: range.location, length: range.length), result: CFTypeRef?
    guard let value = AXValueCreate(.cfRange, &r), AXUIElementCopyParameterizedAttributeValue(element,
        kAXStringForRangeParameterizedAttribute as CFString, value, &result) == .success else { return nil }
    return result as? String
}

/// No AXValue writes or temporary clipboard. Bind the app, field and selection before listening.
final class FocusTarget {
    let pid: pid_t
    private let app: AXUIElement
    private let field: AXUIElement?
    private let original: NSRange?
    private let originalSelection: String?
    private var socket: CompositionSocket?
    private var live: LiveFieldWriting?
    private let editable: Bool
    private let allowCaretRepair: Bool
    var target: DictationTarget { live != nil ? .liveField : (editable || socket != nil ? .plainField : .noField) }
    init(front: NSRunningApplication?, preview: Bool, helperHash: Data?) throws {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), let front,
              front.processIdentifier != getpid() else { throw AppIssue.focus }
        pid = front.processIdentifier; app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 0.12)
        // cmux can report zero with no selection regardless of the visible terminal cursor.
        allowCaretRepair = front.bundleIdentifier != nil && front.bundleIdentifier != "com.cmuxterm.app"
        field = try Self.focused(app)
        if let field {
            AXUIElementSetMessagingTimeout(field, 0.12)
            guard attribute(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { throw AppIssue.secureField }
            original = selection(field)
            var settable = DarwinBoolean(false)
            editable = original != nil && AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable) == .success && settable.boolValue
            originalSelection = original?.length == 0 ? nil : attribute(field, kAXSelectedTextAttribute) as? String
            if let original, original.length > 0 && editable && originalSelection?.utf16.count != original.length { throw AppIssue.focus }
        } else { original = nil; editable = false; originalSelection = nil }
        if preview, editable, allowCaretRepair, let field, let original, original.length == 0, original.location < NSNotFound {
            var writable = DarwinBoolean(false), names: CFArray?
            if AXUIElementIsAttributeSettable(field, kAXSelectedTextRangeAttribute as CFString, &writable) == .success, writable.boolValue,
               AXUIElementCopyParameterizedAttributeNames(field, &names) == .success,
               (names as? [String])?.contains(kAXStringForRangeParameterizedAttribute) == true {
                live = LiveFieldWriting(caret: original.location)
            }
        }
        // The optional input source can still deliver the final text in non-AX clients.
        if !editable, field != nil, let original, original.length == 0, let helperHash,
           let candidate = try? CompositionSocket.client(helperHash: helperHash),
           (try? candidate.request(.begin(pid: pid, caret: original.location))) == .accepted { socket = candidate }
    }
    private static func focused(_ app: AXUIElement) throws -> AXUIElement? {
        var object: CFTypeRef?; let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &object)
        if status == .noValue || status == .attributeUnsupported { return nil }
        guard status == .success, let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { throw AppIssue.focus }; return (object as! AXUIElement)
    }
    private func validateField() throws {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw AppIssue.focus }
        let now = try Self.focused(app)
        switch (now, field) {
        case (nil, nil): return
        case let (current?, old?) where CFEqual(current, old):
            guard attribute(old, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else { throw AppIssue.focus }
        default: throw AppIssue.focus
        }
    }
    /// Snapshot once, before the first preview write. Unsupported reads are not
    /// delivery failures. Never request content from a protected or non-target field.
    func reviewContext() throws -> String? {
        try validate()
        guard editable || socket != nil, let field else { return nil }
        return Self.readContext(value: { attribute(field, kAXValueAttribute) as? String },
            count: { attribute(field, kAXNumberOfCharactersAttribute) as? Int }, range: { text(field, in: $0) })
    }
    static func readContext(value: () -> String?, count: () -> Int?, range: (NSRange) -> String?) -> String? {
        if let value = value() { return value }
        guard let size = count(), size >= 0, size < NSNotFound else { return nil }
        return range(NSRange(location: 0, length: size))
    }
    func validate() throws {
        try validateField()
        if socket == nil, let field {
            guard selection(field) == (live?.caret ?? original),
                  originalSelection == nil || attribute(field, kAXSelectedTextAttribute) as? String == originalSelection else { throw AppIssue.focus }
        }
    }
    func compose(_ confirmed: String, _ marked: String, final: Bool) throws -> CompositionReply {
        try validate(); guard let socket else { throw AppIssue.delivery }
        let reply = try socket.request(.change(confirmed: confirmed, marked: marked, final: final,
            deadline: ProcessInfo.processInfo.systemUptime + 0.3))
        guard reply == .accepted || (reply == .firstMarkIgnored && confirmed.isEmpty && !final) else { throw AppIssue.delivery }
        return reply
    }
    @discardableResult func cancel() -> Bool {
        defer { socket = nil }; guard let socket else { return true }
        return (try? socket.request(.abandon)) == .accepted
    }
    func updateField(_ delta: String, _ tail: String) throws {
        guard let live, let field else { throw AppIssue.delivery }
        try live.update(committing: delta, tail: tail, using: writer(for: field), allowRepair: allowCaretRepair)
    }
    func insert(_ string: String) throws {
        if socket != nil { _ = try compose(string, "", final: true); return }
        guard editable, let field, let original else { throw AppIssue.delivery }
        try validateField()
        try writer(for: field).deliver(string, replacing: original, previousSelection: originalSelection, allowRepair: allowCaretRepair)
    }
    private func writer(for field: AXUIElement) -> PlainInsertion {
        PlainInsertion(validateBeforeWrite: validate, validateField: validateField,
            selection: { selection(field) }, characterCount: { attribute(field, kAXNumberOfCharactersAttribute) as? Int },
            text: { text(field, in: $0) }, insert: {
                AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, $0 as CFString) == .success
            }, moveCaret: { caret in
                var range = CFRange(location: caret.location, length: caret.length)
                guard let value = AXValueCreate(.cfRange, &range) else { return false }
                return AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, value) == .success
            })
    }
}

enum InputSourceSetup {
    static var selected: Bool {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let value = TISGetInputSourceProperty(current, kTISPropertyInputSourceID) else { return false }
        return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String == CompositionLink.sourceID
    }
    static func install() throws {
        let fm = FileManager.default, source = CompositionLink.component
        let hash = try CompositionLink.signingHash(of: source, identifier: CompositionLink.sourceID)
        let parent = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Input Methods", isDirectory: true)
        let dest = parent.appendingPathComponent(source.lastPathComponent)
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: dest.path) { try fm.copyItem(at: source, to: dest) }
        guard try CompositionLink.signingHash(of: dest) == hash else {
            throw NSError(domain: "InputSource", code: 1, userInfo: [NSLocalizedDescriptionKey: "Já existe outra versão de ParrotInput.app em ~/Library/Input Methods. Remova-a antes de instalar esta versão."])
        }
        try CompositionLink.pair(host: Bundle.main.bundleURL)
        guard TISRegisterInputSource(dest as CFURL) == noErr,
              let list = TISCreateInputSourceList([kTISPropertyInputSourceID as String: CompositionLink.sourceID] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first, TISEnableInputSource(source) == noErr,
              TISSelectInputSource(source) == noErr, selected else { throw AppIssue.install }
    }
}
