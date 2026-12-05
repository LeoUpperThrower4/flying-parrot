/// Records the first valid chord and returns it once all its keys are up.
public struct HotkeyCapture {
    public enum Event {
        case keyDown(UInt16, isRepeat: Bool), keyUp(UInt16), modifiersChanged
    }

    private var candidate: Hotkey?
    private var mainKeyReleased = false

    public init() {}

    public mutating func handle(_ event: Event, modifiers: Set<Hotkey.Modifier>) -> Hotkey? {
        switch event {
        case let .keyDown(code, isRepeat):
            if candidate == nil, !isRepeat, !modifiers.isEmpty {
                candidate = Hotkey(keyCode: code, modifiers: modifiers)
            }
            if code == candidate?.keyCode { mainKeyReleased = false }
        case let .keyUp(code):
            if code == candidate?.keyCode { mainKeyReleased = true }
        case .modifiersChanged: break
        }
        guard let candidate, mainKeyReleased, candidate.modifiers.isDisjoint(with: modifiers) else { return nil }
        self = HotkeyCapture()
        return candidate
    }
}
