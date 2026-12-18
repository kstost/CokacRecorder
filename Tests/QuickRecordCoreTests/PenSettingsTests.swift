import XCTest
@testable import QuickRecordCore

final class PenSettingsTests: XCTestCase {
    private let ctrl = KeyCombo.Modifier.control
    private let opt = KeyCombo.Modifier.option
    private let cmd = KeyCombo.Modifier.command
    private let shift = KeyCombo.Modifier.shift

    func testActiveOnlyForExactModifiers() {
        let wanted = ctrl | opt | cmd
        XCTAssertTrue(PenSettings.isActive(held: ctrl | opt | cmd, wanted: wanted))
        XCTAssertFalse(PenSettings.isActive(held: ctrl | opt, wanted: wanted))
        XCTAssertFalse(PenSettings.isActive(held: ctrl | opt | cmd | shift, wanted: wanted))
        XCTAssertFalse(PenSettings.isActive(held: 0, wanted: 0))
    }

    func testSymbolsInAppleOrder() {
        XCTAssertEqual(PenSettings.symbols(cmd | shift | ctrl | opt), "⌃⌥⇧⌘")
        XCTAssertEqual(PenSettings.symbols(cmd | ctrl), "⌃⌘")
    }

    func testDefaultsAndSanitizing() throws {
        let d = AppSettings()
        XCTAssertFalse(d.penEnabled)
        XCTAssertEqual(d.drawTools[.pen].modifiers, ctrl | opt | cmd)
        var s = d
        s.drawTools[.pen].modifiers = 0
        s.penLineWidth = 99
        s.penClearDelay = 7
        s = s.sanitized()
        XCTAssertEqual(s.drawTools[.pen].modifiers, ctrl | opt | cmd)
        XCTAssertEqual(s.penLineWidth, PenSettings.lineWidths.upperBound)
        XCTAssertEqual(s.penClearDelay, PenSettings.defaultClearDelay)
    }

    func testOldSettingsWithoutPenKeysLoad() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(decoded.drawTools, .defaults)
        XCTAssertEqual(decoded.penUndoHotkey, PenSettings.defaultUndo)
        XCTAssertTrue(decoded.penLaser)
        XCTAssertFalse(decoded.penNumbering)
        XCTAssertEqual(decoded.penLineWidth, PenSettings.defaultLineWidth)
    }

    func testRoundTrip() throws {
        var s = AppSettings()
        s.drawTools[.arrow].modifiers = ctrl | shift
        s.drawTools[.rectangle].enabled = true
        s.drawTools[.spotlight].enabled = false
        s.drawTools[.pen].color = "#0A84FF"
        s.penNumbering = true
        s.penLineWidth = 9
        s.penClearDelay = 0
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }

    func testDefaultToolsPickedByExactKeys() {
        let keys = DrawToolKeys()
        XCTAssertEqual(keys.tool(forHeld: ctrl | opt | cmd), .pen)
        XCTAssertNil(keys.tool(forHeld: shift)) // underline starts off
        XCTAssertNil(keys.tool(forHeld: cmd)) // rectangle starts off
        XCTAssertEqual(keys.tool(forHeld: shift | cmd), .arrow)
        XCTAssertNil(keys.tool(forHeld: ctrl | shift))
        XCTAssertNil(keys.tool(forHeld: opt))
        XCTAssertNil(keys.tool(forHeld: 0))
    }

    func testDisabledToolIsSkipped() {
        var keys = DrawToolKeys()
        keys[.arrow].enabled = false
        XCTAssertNil(keys.tool(forHeld: shift | cmd))
    }

    func testSingleKeyToolsStartOffAndWorkOnceOn() {
        var keys = DrawToolKeys()
        let singles = DrawTool.allCases.filter { $0.defaultModifiers.nonzeroBitCount == 1 }
        XCTAssertEqual(Set(singles), [.underline, .rectangle])
        XCTAssertTrue(singles.allSatisfy { !keys[$0].enabled })
        XCTAssertTrue(DrawTool.allCases.filter { !singles.contains($0) }.allSatisfy { keys[$0].enabled })
        keys[.underline].enabled = true
        keys[.rectangle].enabled = true
        XCTAssertEqual(keys.tool(forHeld: shift), .underline)
        XCTAssertEqual(keys.tool(forHeld: cmd), .rectangle)
    }

    func testDuplicateKeysTurnLaterToolOff() {
        var keys = DrawToolKeys()
        keys[.underline].enabled = true
        keys[.arrow].modifiers = shift // same as underline
        let s = keys.sanitized()
        XCTAssertTrue(s[.underline].enabled)
        XCTAssertFalse(s[.arrow].enabled)
        XCTAssertEqual(keys.conflict(with: shift, except: .arrow), .underline)
    }

    func testAllDefaultKeysDifferAndNewToolsPick() {
        let keys = DrawToolKeys()
        let all = DrawTool.allCases.map { $0.defaultModifiers }
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertEqual(keys.tool(forHeld: opt | shift), .highlighter)
        XCTAssertEqual(keys.tool(forHeld: ctrl | cmd), .ellipse)
        XCTAssertEqual(keys.tool(forHeld: opt | cmd), .spotlight)
    }

    func testStoredToolsWithoutNewOnesGetDefaults() throws {
        let json = #"{"drawTools":{"arrow":{"enabled":true,"modifiers":768}}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.drawTools[.arrow].modifiers, shift | cmd)
        XCTAssertEqual(s.drawTools[.highlighter].modifiers, opt | shift)
        XCTAssertTrue(s.drawTools[.spotlight].enabled)
    }

    func testColours() {
        XCTAssertEqual(RGBColor(hex: "#ff3b30")?.hex, "#FF3B30")
        XCTAssertNil(RGBColor(hex: "red"))
        var keys = DrawToolKeys()
        XCTAssertEqual(keys.color(of: .highlighter).hex, DrawTool.highlighter.defaultColor.hex)
        keys[.arrow].color = "#00ff00"
        XCTAssertEqual(keys.color(of: .arrow).hex, "#00FF00")
        keys[.pen].color = "nonsense"
        XCTAssertNil(keys.sanitized()[.pen].color)
    }

    func testInvalidUndoShortcutFallsBack() {
        var s = AppSettings()
        s.penUndoHotkey = KeyCombo(keyCode: KeyCombo.Key.z, modifiers: 0)
        XCTAssertEqual(s.sanitized().penUndoHotkey, PenSettings.defaultUndo)
    }

    func testArrowSnapsNearLevelAndDiagonalOnly() {
        let a = CGPoint(x: 0, y: 0)
        let level = PenGeometry.snappedArrowEnd(from: a, to: CGPoint(x: 100, y: 4))
        XCTAssertEqual(level.y, 0, accuracy: 0.001)
        XCTAssertEqual(level.x, (100 * 100 + 16).squareRoot(), accuracy: 0.001)
        let diagonal = PenGeometry.snappedArrowEnd(from: a, to: CGPoint(x: 100, y: 95))
        XCTAssertEqual(diagonal.x, diagonal.y, accuracy: 0.001)
        let free = CGPoint(x: 100, y: 40) // about 22°
        XCTAssertEqual(PenGeometry.snappedArrowEnd(from: a, to: free), free)
    }

    func testExtent() {
        XCTAssertEqual(PenGeometry.extent([]), 0)
        XCTAssertEqual(PenGeometry.extent([CGPoint(x: 1, y: 1), CGPoint(x: 4, y: 9)]), 8)
    }

    func testZoomDefaultsToControlOptionAndDoesNotDraw() {
        let keys = DrawToolKeys.defaults
        XCTAssertEqual(keys[.zoom].modifiers, ctrl | opt)
        XCTAssertTrue(keys[.zoom].enabled)
        XCTAssertEqual(keys.tool(forHeld: ctrl | opt), .zoom)
        XCTAssertFalse(DrawTool.zoom.draws)
        XCTAssertFalse(DrawTool.zoom.usesColor)
        XCTAssertTrue(DrawTool.allCases.filter { $0 != .zoom }.allSatisfy(\.draws))
    }

    func testStoredKeysOnZoomsDefaultTurnZoomOff() {
        // Someone who had put a drawing tool on ⌃⌥ keeps it; zoom, added later, steps aside.
        var keys = DrawToolKeys()
        keys[.pen].modifiers = ctrl | opt
        let clean = keys.sanitized()
        XCTAssertTrue(clean[.pen].enabled)
        XCTAssertFalse(clean[.zoom].enabled)
    }

    func testDrawingChangesApplyLiveButOnOffDoesNot() {
        var a = AppSettings()
        a.penEnabled = true
        var b = a
        b.drawTools[.pen].color = "#00FF00"
        b.drawTools[.arrow].modifiers = ctrl | shift
        b.penLineWidth = 9
        b.penClearDelay = 10
        b.penNumbering = true
        b.penLaser = false
        b.penUndoHotkey = KeyCombo(keyCode: KeyCombo.Key.z, modifiers: cmd | shift)
        XCTAssertTrue(b.differsOnlyInLiveDrawing(from: a))
        XCTAssertTrue(a.differsOnlyInLiveDrawing(from: a))
        var off = a
        off.penEnabled = false
        XCTAssertFalse(off.differsOnlyInLiveDrawing(from: a))
        var noZoom = a
        noZoom.drawTools[.zoom].enabled = false
        XCTAssertFalse(noZoom.differsOnlyInLiveDrawing(from: a))
        var other = a
        other.showsKeystrokes.toggle()
        XCTAssertFalse(other.differsOnlyInLiveDrawing(from: a))
    }

    func testUndoShortcutTakenOnlyWhileDrawingIsOn() {
        var s = AppSettings()
        XCTAssertFalse(s.penUndoUses(PenSettings.defaultUndo))
        s.penEnabled = true
        XCTAssertTrue(s.penUndoUses(PenSettings.defaultUndo))
        XCTAssertFalse(s.penUndoUses(KeyCombo(keyCode: KeyCombo.Key.z, modifiers: cmd | shift)))
    }

    func testHeldModifiersRoleForTheKeyDisplay() {
        var keys = DrawToolKeys() // pen ⌃⌥⌘, highlighter ⌥⇧, ellipse ⌃⌘, arrow ⇧⌘, spotlight ⌥⌘, zoom ⌃⌥
        XCTAssertEqual(keys.role(ofHeld: ctrl | opt), .drawing)
        XCTAssertEqual(keys.role(ofHeld: ctrl | opt | cmd), .drawing)
        XCTAssertEqual(keys.role(ofHeld: ctrl), .maybeDrawing)
        XCTAssertEqual(keys.role(ofHeld: opt), .maybeDrawing)
        XCTAssertEqual(keys.role(ofHeld: cmd), .maybeDrawing)
        XCTAssertEqual(keys.role(ofHeld: ctrl | shift), .other, "no tool has ⌃⇧")
        XCTAssertEqual(keys.role(ofHeld: ctrl | opt | shift), .other)
        XCTAssertEqual(keys.role(ofHeld: 0), .other)
        // Turned-off tools don't count.
        keys[.zoom].enabled = false
        keys[.pen].enabled = false
        XCTAssertEqual(keys.role(ofHeld: ctrl | opt), .other)
        XCTAssertEqual(keys.role(ofHeld: ctrl), .maybeDrawing, "still part of ⌃⌘")
        keys[.ellipse].enabled = false
        XCTAssertEqual(keys.role(ofHeld: ctrl), .other)
    }
}
