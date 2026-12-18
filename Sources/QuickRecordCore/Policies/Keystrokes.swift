import Foundation
#if canImport(CoreGraphics)
// CGRect's minX, maxX, midX, minY, maxY come from CoreGraphics on macOS
// (on Linux, Foundation has them).
import CoreGraphics
#endif

/// One key press as shown on screen.
public enum KeystrokeToken: Equatable, Sendable {
    /// Typed text: consecutive printable keys without ⌘ ⌃ ⌥ join into one run.
    case text(String)
    /// A shortcut or a special key, shown on its own cap: "⌘C", "⇧⌘4", "↩", "⌫", "F5".
    case key(String)
}

public enum KeystrokeFormatter {
    /// Keys shown by name even when typed without modifiers.
    static let namedKeys: Set<UInt32> = [
        0x24, 0x4C,             // Return, keypad Enter
        0x30,                   // Tab
        0x33, 0x75,             // Delete, Forward Delete
        0x35,                   // Escape
        0x73, 0x77, 0x74, 0x79, // Home, End, Page Up, Page Down
        0x7B, 0x7C, 0x7D, 0x7E, // arrows
    ]

    /// - Parameters:
    ///   - keyCode: the virtual key code (`kVK_*`).
    ///   - modifiers: Carbon modifier flags, as `KeyCombo.Modifier`.
    ///   - characters: what the key typed with the current keyboard layout, if anything.
    public static func token(keyCode: UInt32, modifiers: UInt32, characters: String?) -> KeystrokeToken {
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        // With ⌘, ⌃ or ⌥ it is a shortcut: show the layout-independent key name.
        if combo.hasCommand || combo.hasControl || combo.hasOption {
            return .key(combo.displayString)
        }
        if namedKeys.contains(keyCode) || combo.isFunctionKey {
            return .key(combo.displayString)
        }
        if let characters, !characters.isEmpty, characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return .text(characters)
        }
        return .key(combo.displayString)
    }

    /// The cap for a media or system key (volume, brightness, playback, keyboard light,
    /// eject…), from its `NX_KEYTYPE_*` number: these come as system-defined events, not
    /// key presses. Nil only for Caps Lock, which shows from its own key press. Unknown
    /// ones still show, by number.
    public static func systemKeyName(_ code: Int) -> String? {
        switch code {
        case 0: return "🔊"   // volume up
        case 1: return "🔉"   // volume down
        case 2: return "🔆"   // brightness up
        case 3: return "🔅"   // brightness down
        case 4: return nil    // Caps Lock: shown as ⇪ from its key
        case 5: return "Help"
        case 6: return "⏻"   // power
        case 7: return "🔇"   // mute
        case 10: return "⌧"  // Num Lock
        case 14: return "⏏"  // eject
        case 15: return "Mirror"
        case 16: return "⏯"
        case 17, 19: return "⏭"
        case 18, 20: return "⏮"
        case 21: return "⌨︎🔆" // keyboard light up
        case 22: return "⌨︎🔅" // keyboard light down
        case 23: return "⌨︎"   // keyboard light on/off
        default: return "Key S\(code)"
        }
    }

    /// The cap for modifiers held down with no other key yet: "⌘", "⇧⌘", "⌃⌥", "⇧".
    /// Every key shows the moment it is pressed (the user's rule, 2026-12-18), ⇧ alone
    /// too: typing a capital doesn't break up the text, since the letter takes the ⇧
    /// cap's place and joins the run before it (`KeystrokeStrip.add`). Nil when none is
    /// held.
    public static func modifiersToken(modifiers: UInt32) -> KeystrokeToken? {
        let combo = KeyCombo(keyCode: 0, modifiers: modifiers & KeyCombo.Modifier.all)
        guard combo.modifiers != 0 else { return nil }
        return .key(combo.modifierSymbols)
    }
}

/// The row of keys on screen: typed text joins into one run, every other key is its own
/// cap, and only the most recent ones are kept so the row fits on the screen (`fit`).
public struct KeystrokeStrip: Equatable, Sendable {
    public private(set) var tokens: [KeystrokeToken] = []
    /// Whether the last token is the modifiers held right now (`holdModifiers`): the next
    /// key replaces it, so ⌘ then C shows one "⌘C" cap, not "⌘" and "⌘C".
    public private(set) var holdsModifiers = false
    /// The key the last cap is, and how many times it has been pressed in a row by
    /// holding it down (`addRepeat`).
    private var repeating: String?
    private var repeatCount = 1
    public let maxTokens: Int
    public let maxTextLength: Int

    public init(maxTokens: Int = 8, maxTextLength: Int = 32) {
        self.maxTokens = maxTokens
        self.maxTextLength = maxTextLength
    }

    public mutating func add(_ token: KeystrokeToken) {
        dropHeldModifiers()
        if case .text(let typed) = token, case .text(let previous)? = tokens.last {
            tokens[tokens.count - 1] = .text(String((previous + typed).suffix(maxTextLength)))
        } else if case .text(let typed) = token {
            tokens.append(.text(String(typed.suffix(maxTextLength))))
        } else {
            tokens.append(token)
        }
        if case .key(let name) = token { repeating = name } else { repeating = nil }
        repeatCount = 1
        trim()
    }

    /// A key held down repeating (the system's key repeat): every repeat is input too,
    /// so none is left out. Typed text runs on ("aaaa"); any other key counts on its
    /// cap ("⌫ ×12") rather than filling the row with copies.
    public mutating func addRepeat(_ token: KeystrokeToken) {
        guard case .key(let name) = token, name == repeating, !holdsModifiers, case .key? = tokens.last else {
            add(token)
            return
        }
        repeatCount += 1
        tokens[tokens.count - 1] = .key("\(name) ×\(repeatCount)")
    }

    /// Shows the modifiers held right now (`KeystrokeFormatter.modifiersToken`) as the
    /// last cap, in place of the one an earlier modifier press put there.
    public mutating func holdModifiers(_ token: KeystrokeToken) {
        dropHeldModifiers()
        tokens.append(token)
        holdsModifiers = true
        repeating = nil
        trim()
    }

    /// A modifier went down whose kind was already held (right ⌘ with left ⌘ down): a
    /// press of its own, so it gets a cap of its own instead of merging into the one up.
    public mutating func modifierPressedAgain(_ token: KeystrokeToken) {
        holdsModifiers = false
        holdModifiers(token)
    }

    /// Every modifier is up: the cap stays as pressed, and the next key comes after it.
    public mutating func releaseModifiers() {
        holdsModifiers = false
    }

    /// The modifiers held changed, by a press or a release, and the row follows them
    /// (the user's decision, 2026-12-15: ⌃ then ⌥ then ⌥ up shows "⌃", not "⌃⌥"):
    /// - one went down: the last cap shows every modifier now held ("⌃" → "⌃⌥");
    /// - one came up and the last cap is still modifiers alone: it shows the ones left
    ///   ("⌃⌥" → "⌃");
    /// - one came up after a shortcut was made ("⌃⌥K"): the shortcut stays as made;
    /// - none is left: the cap stays as last shown and the next key comes after it.
    /// - Parameters:
    ///   - modifiers: Carbon modifier flags now down, as `KeyCombo.Modifier`.
    ///   - pressed: whether a modifier went down that was not down before
    ///     (`HeldKeys.setModifiers`).
    /// - Returns: whether the row changed and needs drawing again.
    @discardableResult
    public mutating func modifiersChanged(to modifiers: UInt32, pressed: Bool) -> Bool {
        guard let token = KeystrokeFormatter.modifiersToken(modifiers: modifiers) else {
            releaseModifiers()
            return false
        }
        if pressed {
            holdModifiers(token)
            return true
        }
        guard holdsModifiers, let last = tokens.last else { return false }
        guard last != token else { return false }
        tokens[tokens.count - 1] = token
        return true
    }

    public mutating func clear() {
        tokens.removeAll()
        holdsModifiers = false
        repeating = nil
    }

    private mutating func dropHeldModifiers() {
        if holdsModifiers, !tokens.isEmpty { tokens.removeLast() }
        holdsModifiers = false
    }

    private mutating func trim() {
        if tokens.count > maxTokens {
            tokens.removeFirst(tokens.count - maxTokens)
        }
    }

    /// Makes the row fit `maxWidth`, never wider (the user's decision, 2026-12-15): the
    /// oldest tokens go first; if the one left is still too wide, its oldest characters go.
    /// - Parameter width: the row's width with the given tokens.
    public mutating func fit(maxWidth: CGFloat, width: ([KeystrokeToken]) -> CGFloat) {
        while tokens.count > 1, width(tokens) > maxWidth {
            tokens.removeFirst()
        }
        while let only = tokens.first, width(tokens) > maxWidth {
            let shorter: KeystrokeToken
            switch only {
            case .text(let typed): shorter = .text(String(typed.dropFirst()))
            case .key(let name): shorter = .key(String(name.dropFirst()))
            }
            switch shorter {
            case .text(let rest), .key(let rest):
                tokens = rest.isEmpty ? [] : [shorter]
            }
        }
        if tokens.isEmpty { holdsModifiers = false }
    }
}

/// Which keys are down right now. While any is, the row stays on screen and its last cap
/// looks pressed in; the moment the last one comes up, the cap springs back and the row
/// starts to fade (the user's decision, 2026-12-15: presses and releases show at once).
public struct HeldKeys: Equatable, Sendable {
    public private(set) var keyCodes: Set<UInt32> = []
    /// Carbon modifier flags, as `KeyCombo.Modifier`.
    public private(set) var modifiers: UInt32 = 0

    public init() {}

    public mutating func press(_ keyCode: UInt32) { keyCodes.insert(keyCode) }
    public mutating func release(_ keyCode: UInt32) { keyCodes.remove(keyCode) }

    /// The modifiers now down. Returns whether one went down that was not before.
    @discardableResult
    public mutating func setModifiers(_ now: UInt32) -> Bool {
        let pressed = now & ~modifiers != 0
        modifiers = now
        return pressed
    }

    /// Drops keys the system no longer reports down: a key whose release never arrived
    /// (secure input, a tap the system turned off for a moment) must not stay held.
    public mutating func keep(where isDown: (UInt32) -> Bool) {
        keyCodes = keyCodes.filter(isDown)
    }

    public mutating func clear() {
        keyCodes.removeAll()
        modifiers = 0
    }

    /// ⇧ alone counts too: it has its cap like any other (`KeystrokeFormatter.modifiersToken`).
    public var isHolding: Bool {
        !keyCodes.isEmpty || modifiers & KeyCombo.Modifier.all != 0
    }
}

/// Where the row of keys sits on the recorded display, in steps along each axis:
/// horizontal 0 is the left edge, `steps` the right edge; vertical 0 is the bottom,
/// `steps` the very top of the display, over the menu bar. `steps` is even, so the middle step centres
/// the row.
public struct KeystrokePosition: Codable, Equatable, Hashable, Sendable {
    /// 20 steps per axis (the user's decision, 2026-12-15): 21 places, from 0 to 20.
    public static let steps = 20
    /// Bottom centre, where the row was before it could be moved.
    public static let bottomCenter = KeystrokePosition(horizontal: steps / 2, vertical: 0)

    public var horizontal: Int
    public var vertical: Int

    public init(horizontal: Int, vertical: Int) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Steps outside 0...steps (an edited file) brought back in range.
    public func clamped() -> KeystrokePosition {
        KeystrokePosition(horizontal: min(max(horizontal, 0), Self.steps),
                          vertical: min(max(vertical, 0), Self.steps))
    }

    /// Space between the row and the bottom edge at vertical 0, as the row has always had.
    public static let bottomMargin: CGFloat = 72
    /// Space between the row and the top edge at the top step: none, so the top step is
    /// the very top of the display, over the menu bar (the user's decision, 2026-12-15).
    public static let topMargin: CGFloat = 0
    /// Space between the row and the left or right edge at the outer steps.
    public static let sideMargin: CGFloat = 40

    /// The row's lower-left corner, in a bottom-left-origin space (AppKit, Core Animation).
    /// Each step moves the row by an equal share of the room left between the margins.
    /// - Parameters:
    ///   - rowSize: the row's size.
    ///   - bounds: the display, in the overlay's coordinates.
    /// A row wider than the room starts at the left edge; one taller sits at the bottom margin.
    public func rowOrigin(rowSize: CGSize, in bounds: CGRect) -> CGPoint {
        let p = clamped()
        let left = bounds.minX + Self.sideMargin
        let right = bounds.maxX - Self.sideMargin - rowSize.width
        let bottom = bounds.minY + Self.bottomMargin
        let top = bounds.maxY - Self.topMargin - rowSize.height
        let fx = CGFloat(p.horizontal) / CGFloat(Self.steps)
        let fy = CGFloat(p.vertical) / CGFloat(Self.steps)
        let x = left + (right - left) * fx
        let y = bottom + max(0, top - bottom) * fy
        return CGPoint(x: max(bounds.minX, x), y: y)
    }
}
