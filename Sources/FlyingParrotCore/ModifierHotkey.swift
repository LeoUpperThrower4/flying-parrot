/// Press/release edges for a shortcut with no ordinary key.
public struct ModifierHotkey {
    private let required: Set<Hotkey.Modifier>
    private var previous: Set<Hotkey.Modifier>
    private var held = false

    public init(required: Set<Hotkey.Modifier>, currentlyDown: Set<Hotkey.Modifier>) {
        self.required = required
        previous = currentlyDown
    }

    /// Returns true on press, false on release, and nil for unrelated changes.
    public mutating func update(_ modifiers: Set<Hotkey.Modifier>) -> Bool? {
        defer { previous = modifiers }
        if held, !required.isSubset(of: modifiers) {
            held = false
            return false
        }
        if !held, modifiers == required, !required.isSubset(of: previous) {
            held = true
            return true
        }
        return nil
    }
}
