import AppKit
import Carbon
import FlyingParrotCore

extension NSEvent.ModifierFlags {
    var hotkeyModifiers: Set<Hotkey.Modifier> {
        var result: Set<Hotkey.Modifier> = []
        if contains(.control) { result.insert(.control) }
        if contains(.option) { result.insert(.option) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.command) { result.insert(.command) }
        return result
    }
}

extension Hotkey {
    var carbon: UInt32 { modifiers.reduce(0) { value, mod in
        value | UInt32([Modifier.command: cmdKey, .shift: shiftKey, .option: optionKey, .control: controlKey][mod]!)
    } }
    var label: String {
        let prefix = [(Modifier.control,"⌃"),(.option,"⌥"),(.shift,"⇧"),(.command,"⌘")].filter { modifiers.contains($0.0) }.map(\.1).joined()
        guard let keyCode else { return prefix }
        if keyCode == 49 { return prefix + " Espaço" }
        let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let ptr = TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData) else { return prefix + " Tecla \(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue()
        let keyboard = UnsafeRawPointer(CFDataGetBytePtr(data)!).assumingMemoryBound(to: UCKeyboardLayout.self)
        var dead: UInt32 = 0, count = 0, buffer = [UniChar](repeating: 0, count: 8)
        if UCKeyTranslate(keyboard, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 8, &count, &buffer) == noErr, count > 0 {
            let name = String(utf16CodeUnits: buffer, count: count); if !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) { return prefix + " " + name.uppercased() }
        }; return prefix + " Tecla \(keyCode)"
    }
}

/// The idle app registers only its shortcut. The Escape filter exists only during a session.
final class GlobalHotkey {
    var action: ((UInt32, Bool, Double) -> Void)?
    private var chord: EventHotKeyRef?, handler: EventHandlerRef?
    private var localFlags: Any?, globalFlags: Any?
    private var modifierChord: ModifierHotkey?
    private var escapeTap: CFMachPort?, escapeSource: CFRunLoopSource?
    private static let signature: UInt32 = 0x46504431
    init() throws {
        let events = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                      EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID(); guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout.size(ofValue: id), nil, &id) == noErr, id.signature == GlobalHotkey.signature else { return OSStatus(eventNotHandledErr) }
            Unmanaged<GlobalHotkey>.fromOpaque(data).takeUnretainedValue().action?(id.id, GetEventKind(event) == kEventHotKeyPressed, GetEventTime(event)); return noErr
        }, events.count, events, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { throw AppIssue.hotkey }
    }
    func set(_ shortcut: Hotkey) throws {
        guard !shortcut.modifiers.isEmpty, shortcut.keyCode != 53 else { throw AppIssue.hotkey }
        if let code = shortcut.keyCode {
            var new: EventHotKeyRef?
            guard RegisterEventHotKey(UInt32(code), shortcut.carbon, .init(signature: Self.signature, id: 1), GetApplicationEventTarget(), 0, &new) == noErr else { throw AppIssue.hotkey }
            suspend(); chord = new
        } else {
            // AppKit's global monitor excludes this app, so observe local flags too.
            guard let global = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] in self?.flagsChanged($0) }) else { throw AppIssue.hotkey }
            guard let local = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] event in
                self?.flagsChanged(event); return event
            }) else { NSEvent.removeMonitor(global); throw AppIssue.hotkey }
            suspend(); localFlags = local; globalFlags = global
            modifierChord = ModifierHotkey(required: shortcut.modifiers, currentlyDown: NSEvent.modifierFlags.hotkeyModifiers)
        }
    }
    private func flagsChanged(_ event: NSEvent) {
        if let press = modifierChord?.update(event.modifierFlags.hotkeyModifiers) {
            action?(1, press, event.timestamp)
        }
    }
    func suspend() {
        if let chord { UnregisterEventHotKey(chord); self.chord = nil }
        if let localFlags { NSEvent.removeMonitor(localFlags); self.localFlags = nil }
        if let globalFlags { NSEvent.removeMonitor(globalFlags); self.globalFlags = nil }
        modifierChord = nil
    }
    func armEscape() throws {
        guard escapeTap == nil, let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: (1 << CGEventType.keyDown.rawValue), callback: { _, type, event, data in
                guard let data else { return Unmanaged.passUnretained(event) }
                let keys = Unmanaged<GlobalHotkey>.fromOpaque(data).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    keys.action?(2, true, ProcessInfo.processInfo.systemUptime); return Unmanaged.passUnretained(event)
                }
                if type == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                    keys.action?(2, true, Double(event.timestamp) / 1e9); return nil
                }; return Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { throw AppIssue.hotkey }
        escapeTap = tap; escapeSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), escapeSource, .commonModes); CGEvent.tapEnable(tap: tap, enable: true)
    }
    func disarmEscape() {
        if let escapeTap { CFMachPortInvalidate(escapeTap) }
        if let escapeSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), escapeSource, .commonModes) }
        escapeTap = nil; escapeSource = nil
    }
    deinit { suspend(); disarmEscape(); if let handler { RemoveEventHandler(handler) } }
}
