import Foundation

/// A global hotkey as a virtual key code plus Carbon modifier flags,
/// the form `RegisterEventHotKey` takes.
public struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Carbon modifier masks (`cmdKey`, `shiftKey`, `optionKey`, `controlKey` in Carbon.HIToolbox).
    public enum Modifier {
        public static let command: UInt32 = 1 << 8
        public static let shift: UInt32 = 1 << 9
        public static let option: UInt32 = 1 << 11
        public static let control: UInt32 = 1 << 12
        public static let all: UInt32 = command | shift | option | control
    }

    /// Virtual key codes used here (`kVK_*` in Carbon.HIToolbox).
    public enum Key {
        public static let r: UInt32 = 0x0F
        public static let z: UInt32 = 0x06
        public static let f: UInt32 = 0x03
        public static let c: UInt32 = 0x08
        public static let escape: UInt32 = 0x35
        public static let space: UInt32 = 0x31
        public static let tab: UInt32 = 0x30
        public static let q: UInt32 = 0x0C
        public static let w: UInt32 = 0x0D
        public static let three: UInt32 = 0x14
        public static let four: UInt32 = 0x15
        public static let five: UInt32 = 0x17
    }

    /// PRD 5.1 default: Control + Option + Command + R.
    public static let defaultToggle = KeyCombo(
        keyCode: Key.r,
        modifiers: Modifier.control | Modifier.option | Modifier.command
    )

    /// Default for opening the recordings folder in Finder (`ShortcutAction.openFolder`).
    public static let openFolder = KeyCombo(
        keyCode: Key.f,
        modifiers: Modifier.control | Modifier.option | Modifier.command
    )

    /// Default for copying the newest recording again (`ShortcutAction.copyLast`).
    public static let copyLast = KeyCombo(
        keyCode: Key.c,
        modifiers: Modifier.control | Modifier.option | Modifier.command
    )

    public var hasCommand: Bool { modifiers & Modifier.command != 0 }
    public var hasShift: Bool { modifiers & Modifier.shift != 0 }
    public var hasOption: Bool { modifiers & Modifier.option != 0 }
    public var hasControl: Bool { modifiers & Modifier.control != 0 }

    public var isFunctionKey: Bool { KeyCombo.functionKeyNames[keyCode] != nil }

    /// "⌃⌥⌘R"
    public var displayString: String {
        modifierSymbols + KeyCombo.keyName(for: keyCode)
    }

    /// The modifiers alone, in the macOS order: "⌃⌥⇧⌘".
    public var modifierSymbols: String {
        var s = ""
        if hasControl { s += "⌃" }
        if hasOption { s += "⌥" }
        if hasShift { s += "⇧" }
        if hasCommand { s += "⌘" }
        return s
    }

    public static func keyName(for keyCode: UInt32) -> String {
        if let name = keyNames[keyCode] { return name }
        if let name = functionKeyNames[keyCode] { return name }
        return "Key\(keyCode)"
    }

    private static let keyNames: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H", 0x05: "G", 0x06: "Z", 0x07: "X",
        0x08: "C", 0x09: "V", 0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R", 0x10: "Y",
        0x11: "T", 0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x16: "6", 0x17: "5", 0x18: "=",
        0x19: "9", 0x1A: "7", 0x1B: "-", 0x1C: "8", 0x1D: "0", 0x1E: "]", 0x1F: "O", 0x20: "U",
        0x21: "[", 0x22: "I", 0x23: "P", 0x24: "↩", 0x25: "L", 0x26: "J", 0x27: "'", 0x28: "K",
        0x29: ";", 0x2A: "\\", 0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".", 0x30: "⇥",
        0x31: "Space", 0x32: "`", 0x33: "⌫", 0x35: "⎋", 0x4C: "⌤", 0x73: "↖", 0x74: "⇞", 0x75: "⌦",
        0x77: "↘", 0x79: "⇟", 0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        // Keypad, so ⌘ with a keypad key reads as a key, not "Key83".
        0x41: "Keypad .", 0x43: "Keypad *", 0x45: "Keypad +", 0x47: "⌧", 0x4B: "Keypad /",
        0x4E: "Keypad -", 0x51: "Keypad =", 0x52: "Keypad 0", 0x53: "Keypad 1",
        0x54: "Keypad 2", 0x55: "Keypad 3", 0x56: "Keypad 4", 0x57: "Keypad 5",
        0x58: "Keypad 6", 0x59: "Keypad 7", 0x5B: "Keypad 8", 0x5C: "Keypad 9",
        // ISO and JIS keyboards, and Help.
        0x0A: "§", 0x5D: "¥", 0x5E: "_", 0x5F: "Keypad ,", 0x66: "英数", 0x68: "かな", 0x72: "Help",
    ]

    private static let functionKeyNames: [UInt32: String] = [
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7",
        0x64: "F8", 0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14",
        0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
    ]

    /// Shortcuts macOS or nearly every app already uses.
    static let reserved: Set<KeyCombo> = [
        KeyCombo(keyCode: Key.q, modifiers: Modifier.command),
        KeyCombo(keyCode: Key.w, modifiers: Modifier.command),
        KeyCombo(keyCode: Key.tab, modifiers: Modifier.command),
        KeyCombo(keyCode: Key.space, modifiers: Modifier.command),
        KeyCombo(keyCode: Key.space, modifiers: Modifier.control),
        KeyCombo(keyCode: Key.space, modifiers: Modifier.command | Modifier.option),
        KeyCombo(keyCode: Key.three, modifiers: Modifier.command | Modifier.shift),
        KeyCombo(keyCode: Key.four, modifiers: Modifier.command | Modifier.shift),
        KeyCombo(keyCode: Key.five, modifiers: Modifier.command | Modifier.shift),
    ]

    public enum ValidationError: Error, Equatable, Sendable {
        case escapeNotAllowed
        case needsCommandOrControl
        case reservedBySystem

        public var userMessage: String {
            switch self {
            case .escapeNotAllowed: return L(ko: "Esc 키는 단축키로 쓸 수 없습니다.", en: "Esc can't be used as a shortcut.", ja: "Escキーはショートカットに使えません。", zh: "Esc 键不能用作快捷键。")
            case .needsCommandOrControl: return L(ko: "⌘ 또는 ⌃ 키를 함께 눌러야 합니다. (F1–F20은 예외)", en: "Include ⌘ or ⌃ (F1–F20 work alone).", ja: "⌘または⌃と一緒に押してください（F1〜F20は単独可）。", zh: "请同时按下 ⌘ 或 ⌃（F1–F20 可单独使用）。")
            case .reservedBySystem: return L(ko: "macOS가 이미 사용하는 단축키입니다.", en: "macOS already uses this shortcut.", ja: "このショートカットはmacOSが使用しています。", zh: "macOS 已使用此快捷键。")
            }
        }
    }

    /// Function keys may be used alone. Other keys need ⌘ or ⌃, which also keeps
    /// clear of the macOS 15 restriction on Option-only hotkeys.
    public func validate() -> ValidationError? {
        if keyCode == Key.escape { return .escapeNotAllowed }
        let normalized = KeyCombo(keyCode: keyCode, modifiers: modifiers & Modifier.all)
        if KeyCombo.reserved.contains(normalized) { return .reservedBySystem }
        if isFunctionKey { return nil }
        if !hasCommand && !hasControl { return .needsCommandOrControl }
        return nil
    }
}
