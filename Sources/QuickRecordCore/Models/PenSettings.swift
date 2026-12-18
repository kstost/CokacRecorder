import Foundation

// Drawing on the screen while recording: hold the chosen modifier keys and drag to draw
// a line. While the keys are held the drag goes to CokacRecorder's overlay, not to the
// app underneath, so nothing there is clicked or moved.

/// What a drag draws, picked by the modifier keys held when it starts.
/// The order is the order in Settings.
public enum DrawTool: String, Codable, CaseIterable, Sendable {
    /// Follows the pointer. Holding its keys without a press shows a laser pointer.
    case pen
    /// A level line at the height where the drag started.
    case underline
    /// A wide see-through marker, level like the underline, laid over a line of text.
    case highlighter
    /// From the press to the pointer.
    case rectangle
    /// The ellipse inside the rectangle from the press to the pointer.
    case ellipse
    /// A line from the press to the pointer with a head at the pointer.
    case arrow
    /// Dims everything outside the rectangle from the press to the pointer.
    case spotlight
    /// Not a drawing: with its keys held the wheel (or a pinch) zooms the whole screen in
    /// and out around the pointer, and a click goes back to normal size.
    case zoom

    public var title: String {
        switch self {
        case .pen: return L(ko: "자유 펜", en: "Pen", ja: "フリーペン", zh: "自由画笔")
        case .underline: return L(ko: "밑줄", en: "Underline", ja: "下線", zh: "下划线")
        case .highlighter: return L(ko: "형광펜", en: "Highlighter", ja: "蛍光ペン", zh: "荧光笔")
        case .rectangle: return L(ko: "사각형", en: "Rectangle", ja: "四角形", zh: "矩形")
        case .ellipse: return L(ko: "동그라미", en: "Ellipse", ja: "楕円", zh: "椭圆")
        case .arrow: return L(ko: "화살표", en: "Arrow", ja: "矢印", zh: "箭头")
        case .spotlight: return L(ko: "스포트라이트", en: "Spotlight", ja: "スポットライト", zh: "聚光灯")
        case .zoom: return L(ko: "화면 확대 (휠)", en: "Zoom (wheel)", ja: "画面拡大（ホイール）", zh: "屏幕放大（滚轮）")
        }
    }

    /// The spotlight only darkens and zoom draws nothing, so neither has a colour.
    public var usesColor: Bool { self != .spotlight && self != .zoom }

    /// Every tool but zoom draws when dragged.
    public var draws: Bool { self != .zoom }

    /// Yellow for the highlighter, red for the rest (the system's sRGB red and yellow).
    public var defaultColor: RGBColor {
        self == .highlighter ? RGBColor(red: 1.0, green: 0.84, blue: 0.04) : RGBColor(red: 1.0, green: 0.23, blue: 0.19)
    }

    /// Tools on a single key (⇧ underline, ⌘ rectangle) start off: with them on, an
    /// ordinary ⇧-click or ⌘-click in the app being recorded would draw instead.
    public var enabledByDefault: Bool { defaultModifiers.nonzeroBitCount > 1 }

    /// ⌃⌥⌘ pen, ⇧ underline, ⌘ rectangle (those two start off), ⇧⌘ arrow; the other tools take combinations no
    /// other tool uses: ⌥⇧ highlighter, ⌃⌘ ellipse, ⌥⌘ spotlight. Zoom: ⌃⌥, free and
    /// apart from ⌃ alone, which macOS's own zoom may use with the wheel.
    public var defaultModifiers: UInt32 {
        let m = KeyCombo.Modifier.self
        switch self {
        case .pen: return m.control | m.option | m.command
        case .underline: return m.shift
        case .highlighter: return m.option | m.shift
        case .rectangle: return m.command
        case .ellipse: return m.control | m.command
        case .arrow: return m.shift | m.command
        case .spotlight: return m.option | m.command
        case .zoom: return m.control | m.option
        }
    }
}

/// One tool's keys, colour and whether it is on.
public struct DrawToolSetting: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var modifiers: UInt32
    /// "#RRGGBB"; nil for the tool's default colour.
    public var color: String?

    public init(enabled: Bool = true, modifiers: UInt32, color: String? = nil) {
        self.enabled = enabled
        self.modifiers = modifiers
        self.color = color
    }
}

/// sRGB colour as "#RRGGBB", the form colours are stored in.
public struct RGBColor: Equatable, Sendable {
    public var red: Double, green: Double, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    public var hex: String {
        String(format: "#%02X%02X%02X", Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()))
    }
}

/// Every tool's keys, stored by the tool's raw value so new tools can be added later.
public struct DrawToolKeys: Codable, Equatable, Sendable {
    private var values: [String: DrawToolSetting]

    public init() {
        values = Dictionary(uniqueKeysWithValues: DrawTool.allCases.map { ($0.rawValue, Self.defaultSetting($0)) })
    }

    public init(from decoder: Decoder) throws {
        self.init()
        let stored = (try? decoder.singleValueContainer().decode([String: DrawToolSetting].self)) ?? [:]
        for tool in DrawTool.allCases { if let v = stored[tool.rawValue] { values[tool.rawValue] = v } }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(values)
    }

    /// The colour a tool draws in: its own, or the tool's default.
    public func color(of tool: DrawTool) -> RGBColor {
        self[tool].color.flatMap(RGBColor.init(hex:)) ?? tool.defaultColor
    }

    public subscript(tool: DrawTool) -> DrawToolSetting {
        get { values[tool.rawValue] ?? Self.defaultSetting(tool) }
        set { values[tool.rawValue] = newValue }
    }

    /// The tool whose keys are exactly the ones held, if it is on.
    public func tool(forHeld held: UInt32) -> DrawTool? {
        DrawTool.allCases.first { self[$0].enabled && PenSettings.isActive(held: held, wanted: self[$0].modifiers) }
    }

    /// What the modifiers held mean for drawing, for the key display.
    public enum HeldRole: Equatable, Sendable {
        /// Exactly a tool's keys: drawing (or zooming), not typing a shortcut.
        case drawing
        /// Some of a tool's keys and nothing else: maybe on the way to them (⌃ before
        /// ⌃⌥ for the zoom), maybe a key of its own (⌃ for ⌃-click).
        case maybeDrawing
        /// Nothing to do with drawing.
        case other
    }

    public func role(ofHeld held: UInt32) -> HeldRole {
        let m = held & KeyCombo.Modifier.all
        guard m != 0 else { return .other }
        if tool(forHeld: m) != nil { return .drawing }
        let part = DrawTool.allCases.contains { self[$0].enabled && m & ~self[$0].modifiers == 0 }
        return part ? .maybeDrawing : .other
    }

    /// Another tool, on, with these keys.
    public func conflict(with modifiers: UInt32, except tool: DrawTool) -> DrawTool? {
        DrawTool.allCases.first { $0 != tool && self[$0].enabled && self[$0].modifiers == modifiers }
    }

    /// No keys becomes the default; two tools on with the same keys: the later one is turned off.
    public func sanitized() -> DrawToolKeys {
        var s = self
        var used = Set<UInt32>()
        for tool in DrawTool.allCases {
            var t = s[tool]
            t.modifiers &= KeyCombo.Modifier.all
            if t.modifiers == 0 { t.modifiers = tool.defaultModifiers }
            if let c = t.color { t.color = RGBColor(hex: c)?.hex }
            if t.enabled {
                if used.contains(t.modifiers) { t.enabled = false } else { used.insert(t.modifiers) }
            }
            s[tool] = t
        }
        return s
    }

    private static func defaultSetting(_ tool: DrawTool) -> DrawToolSetting {
        DrawToolSetting(enabled: tool.enabledByDefault, modifiers: tool.defaultModifiers)
    }

    public static let defaults = DrawToolKeys()
}

public enum PenSettings {
    public static let lineWidths = 2...16
    public static let defaultLineWidth = 5
    /// Seconds the lines stay after the keys are released; 0 clears them at once.
    public static let clearDelayChoices = [0, 1, 3, 5, 10]
    public static let defaultClearDelay = 3
    /// Removes the newest drawing; held only while drawings are on screen.
    public static let defaultUndo = KeyCombo(keyCode: KeyCombo.Key.z, modifiers: KeyCombo.Modifier.command)

    /// The modifiers in Apple's order (⌃⌥⇧⌘), with their symbols.
    public static let modifierOrder: [(mask: UInt32, symbol: String)] = [
        (KeyCombo.Modifier.control, "⌃"),
        (KeyCombo.Modifier.option, "⌥"),
        (KeyCombo.Modifier.shift, "⇧"),
        (KeyCombo.Modifier.command, "⌘"),
    ]

    public static func symbols(_ modifiers: UInt32) -> String {
        modifierOrder.filter { modifiers & $0.mask != 0 }.map(\.symbol).joined()
    }

    /// Drawing turns on only when exactly these modifiers are held, so ⌃⌥⌘ does not
    /// also fire with ⇧ held.
    public static func isActive(held: UInt32, wanted: UInt32) -> Bool {
        wanted != 0 && (held & KeyCombo.Modifier.all) == wanted
    }

    public static func clearDelayTitle(_ seconds: Int) -> String {
        seconds == 0
            ? L(ko: "키를 떼면 바로", en: "As soon as the keys are released", ja: "キーを離したらすぐ", zh: "松开按键后立即")
            : L(ko: "키를 떼고 \(seconds)초 뒤", en: "\(seconds) s after the keys are released", ja: "キーを離して\(seconds)秒後", zh: "松开按键 \(seconds) 秒后")
    }
}

/// Geometry of drawings that is worth testing on its own.
public enum PenGeometry {
    /// Shorter drags than this (points) are clicks or slips and leave nothing.
    public static let minimumDrag: Double = 6
    /// How close (degrees) an arrow must be to level, upright or diagonal to snap.
    public static let snapDegrees: Double = 5

    /// The end of an arrow from `a` towards `b`, turned onto the nearest 45° direction if
    /// within `snapDegrees` of it; the length is kept.
    public static func snappedArrowEnd(from a: CGPoint, to b: CGPoint) -> CGPoint {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y)
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return b }
        let angle = atan2(dy, dx) * 180 / .pi
        let nearest = (angle / 45).rounded() * 45
        guard abs(angle - nearest) <= snapDegrees else { return b }
        let r = nearest * .pi / 180
        return CGPoint(x: Double(a.x) + length * cos(r), y: Double(a.y) + length * sin(r))
    }

    /// The larger side of the box around the points.
    public static func extent(_ points: [CGPoint]) -> Double {
        guard let first = points.first else { return 0 }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return Double(max(maxX - minX, maxY - minY))
    }
}

extension AppSettings {
    /// Whether this differs from `other` only in drawing settings a running overlay can
    /// take as they come (keys, colours, width, clear delay, numbering, laser, undo), so
    /// a change made during a recording needn't restart the overlay and wipe what is on
    /// screen. Turning drawing or zoom on or off still needs a restart.
    public func differsOnlyInLiveDrawing(from other: AppSettings) -> Bool {
        guard penEnabled == other.penEnabled,
              drawTools[.zoom].enabled == other.drawTools[.zoom].enabled else { return false }
        var same = self
        same.drawTools = other.drawTools
        same.penUndoHotkey = other.penUndoHotkey
        same.penLaser = other.penLaser
        same.penNumbering = other.penNumbering
        same.penLineWidth = other.penLineWidth
        same.penClearDelay = other.penClearDelay
        return same == other
    }

    /// Drawing is on and its undo shortcut is `combo`: the app's other shortcuts can't
    /// take it, or the undo couldn't be registered while drawings are on screen.
    public func penUndoUses(_ combo: KeyCombo) -> Bool {
        penEnabled && penUndoHotkey.normalized == combo.normalized
    }
}

extension PenSettings {
    /// Shown when a shortcut of the app would take the drawing undo's combination.
    public static var undoTakenMessage: String {
        L(ko: "그리기의 ‘마지막 그림 지우기’에 이미 쓰는 단축키입니다.",
          en: "‘Undo last drawing’ already uses this shortcut.",
          ja: "描画の「最後の描画を取り消す」がすでに使っているショートカットです。",
          zh: "绘制的“撤销上一个绘制”已在使用此快捷键。")
    }
}
