import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import QuickRecordCore

final class HotkeyToggleGateTests: XCTestCase {
    func testAutoRepeatWhileHeldIsIgnored() {
        var gate = HotkeyToggleGate()
        XCTAssertTrue(gate.keyDown())
        XCTAssertFalse(gate.keyDown())
        XCTAssertFalse(gate.keyDown())
        gate.keyUp()
        XCTAssertTrue(gate.keyDown())
    }

    func testEachPressAndReleaseToggles() {
        var gate = HotkeyToggleGate()
        for _ in 0..<5 {
            XCTAssertTrue(gate.keyDown())
            gate.keyUp()
        }
    }

    func testResetForgetsHeldKey() {
        var gate = HotkeyToggleGate()
        XCTAssertTrue(gate.keyDown())
        gate.reset()
        XCTAssertTrue(gate.keyDown())
    }
}

final class KeyComboTests: XCTestCase {
    func testDefaultIsControlOptionCommandR() {
        XCTAssertEqual(KeyCombo.defaultToggle.displayString, "⌃⌥⌘R")
        XCTAssertNil(KeyCombo.defaultToggle.validate())
    }

    func testValidation() {
        typealias M = KeyCombo.Modifier
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.r, modifiers: 0).validate(), .needsCommandOrControl)
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.r, modifiers: M.option).validate(), .needsCommandOrControl)
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.r, modifiers: M.option | M.shift).validate(), .needsCommandOrControl)
        XCTAssertNil(KeyCombo(keyCode: KeyCombo.Key.r, modifiers: M.control | M.shift).validate())
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.escape, modifiers: M.command).validate(), .escapeNotAllowed)
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.q, modifiers: M.command).validate(), .reservedBySystem)
        XCTAssertEqual(KeyCombo(keyCode: KeyCombo.Key.five, modifiers: M.command | M.shift).validate(), .reservedBySystem)
        XCTAssertNil(KeyCombo(keyCode: 0x69, modifiers: 0).validate(), "F13 alone is fine")
        XCTAssertNil(KeyCombo.openFolder.validate())
        XCTAssertNil(KeyCombo.copyLast.validate())
        XCTAssertNil(KeyCombo(keyCode: KeyCombo.Key.f, modifiers: M.control | M.command).validate())
    }

    func testDisplayOrder() {
        typealias M = KeyCombo.Modifier
        XCTAssertEqual(KeyCombo(keyCode: 0x01, modifiers: M.all).displayString, "⌃⌥⇧⌘S")
        XCTAssertEqual(KeyCombo(keyCode: 0x7A, modifiers: M.shift).displayString, "⇧F1")
    }
}

final class OutputSizeTests: XCTestCase {
    func size(_ w: Int, _ h: Int, _ preset: ResolutionPreset) -> PixelSize {
        OutputSizeCalculator.outputSize(source: PixelSize(width: w, height: h), preset: preset)
    }

    func testRetinaLaptopFitsInside1080Box() {
        // 1512×982 pt @2x = 3024×1964 px (aspect 1.54): height bound.
        XCTAssertEqual(size(3024, 1964, .fullHD1080), PixelSize(width: 1662, height: 1080))
    }

    func testExact1080pIsUnchanged() {
        XCTAssertEqual(size(1920, 1080, .fullHD1080), PixelSize(width: 1920, height: 1080))
        XCTAssertEqual(size(3840, 2160, .fullHD1080), PixelSize(width: 1920, height: 1080))
    }

    func testNeverUpscales() {
        XCTAssertEqual(size(1280, 800, .fullHD1080), PixelSize(width: 1280, height: 800))
        XCTAssertEqual(size(1280, 800, .uhd2160), PixelSize(width: 1280, height: 800))
    }

    func testUltrawideIsWidthBound() {
        XCTAssertEqual(size(3440, 1440, .fullHD1080), PixelSize(width: 1920, height: 802))
    }

    func testPortraitUsesRotatedBox() {
        XCTAssertEqual(size(1440, 2560, .fullHD1080), PixelSize(width: 1080, height: 1920))
    }

    func testDimensionsAreEven() {
        let s = size(1367, 769, .original)
        XCTAssertEqual(s.width % 2, 0)
        XCTAssertEqual(s.height % 2, 0)
        XCTAssertEqual(s, PixelSize(width: 1366, height: 768))
    }

    func testHEVCKeepsHighResolutionOriginal() {
        XCTAssertEqual(OutputSizeCalculator.outputSize(source: PixelSize(width: 5120, height: 2880), preset: .original, codec: .hevc),
                       PixelSize(width: 5120, height: 2880))
        XCTAssertEqual(OutputSizeCalculator.outputSize(source: PixelSize(width: 3024, height: 1964), preset: .fullHD1080, codec: .hevc),
                       PixelSize(width: 1662, height: 1080), "presets are the same for both codecs")
    }

    func testOriginalIsClampedToH264Limit() {
        // 5K Studio Display: 5120×2880.
        XCTAssertEqual(size(5120, 2880, .original), PixelSize(width: 4096, height: 2304))
        XCTAssertEqual(size(3024, 1964, .original), PixelSize(width: 3024, height: 1964))
    }

    func testAspectRatioIsPreserved() {
        for (w, h) in [(3024, 1964), (3456, 2234), (2560, 1600), (5120, 2160), (1080, 1920)] {
            for preset in ResolutionPreset.allCases {
                let s = size(w, h, preset)
                let ratioIn = Double(w) / Double(h), ratioOut = Double(s.width) / Double(s.height)
                XCTAssertEqual(ratioIn, ratioOut, accuracy: 0.01, "\(w)×\(h) \(preset) → \(s)")
                XCTAssertLessThanOrEqual(s.width, w)
                XCTAssertLessThanOrEqual(s.height, h)
            }
        }
    }
}

final class DisplayChooserTests: XCTestCase {
    let main = DisplayInfo(id: 1, x: 0, y: 0, width: 1512, height: 982, backingScale: 2)
    let right = DisplayInfo(id: 2, x: 1512, y: -200, width: 2560, height: 1440, backingScale: 1)
    let above = DisplayInfo(id: 3, x: 0, y: 982, width: 1920, height: 1080, backingScale: 1)

    func choose(_ x: Double, _ y: Double, primary: UInt32? = 1) -> UInt32? {
        DisplayChooser.choose(cursorX: x, cursorY: y, displays: [main, right, above], primaryID: primary)?.id
    }

    func testCursorDisplayWins() {
        XCTAssertEqual(choose(10, 10), 1)
        XCTAssertEqual(choose(2000, 500), 2)
        XCTAssertEqual(choose(2000, -100), 2, "negative coordinates")
        XCTAssertEqual(choose(100, 1500), 3)
    }

    func testEdgesBelongToOneDisplay() {
        XCTAssertEqual(choose(1512, 100), 2, "left edge of right display")
        XCTAssertEqual(choose(1511.9, 100), 1)
    }

    func testOffScreenCursorFallsBackToNearest() {
        XCTAssertEqual(choose(5000, 0), 2)
        XCTAssertEqual(choose(-50, 10), 1)
    }

    func testNonFiniteCursorFallsBackToPrimary() {
        XCTAssertEqual(choose(.nan, .nan, primary: 3), 3)
        XCTAssertEqual(choose(.nan, .nan, primary: 99), 1, "unknown primary → first")
    }

    func testNoDisplays() {
        XCTAssertNil(DisplayChooser.choose(cursorX: 0, cursorY: 0, displays: [], primaryID: 1))
    }

    func testPixelSizeUsesBackingScale() {
        XCTAssertEqual(main.pixelSize, PixelSize(width: 3024, height: 1964))
    }
}

final class FileNamerTests: XCTestCase {
    func testFormat() {
        // 2026-12-15 10:38:21 UTC
        let date = Date(timeIntervalSince1970: 1_797_331_101)
        let id = UUID(uuidString: "a1b2c3d4-0000-0000-0000-000000000000")!
        let name = RecordingFileNamer.fileName(date: date, timeZone: TimeZone(identifier: "UTC")!, uniqueID: id)
        XCTAssertEqual(name, "CokacRecorder_2026-12-15_10-38-21_A1B2.mp4")
    }

    func testSameSecondGivesDifferentNames() {
        let date = Date()
        let names = Set((0..<200).map { _ in RecordingFileNamer.fileName(date: date) })
        XCTAssertGreaterThan(names.count, 190)
    }
}

final class RetentionPolicyTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let gb = AppSettings.gigabyte
    let policy = RetentionPolicy(maxAge: 7 * 86_400, maxTotalBytes: 5 * AppSettings.gigabyte)

    func item(daysAgo: Double, gb size: Double = 0.1, pinned: Bool = false) -> RecordingItem {
        RecordingItem(
            fileName: "\(UUID()).mp4",
            createdAt: now.addingTimeInterval(-daysAgo * 86_400),
            durationSeconds: 10,
            sizeBytes: Int64(size * Double(AppSettings.gigabyte)),
            isPinned: pinned
        )
    }

    func testDeletesOlderThanMaxAge() {
        let old = item(daysAgo: 8), fresh = item(daysAgo: 1)
        let plan = policy.plan(items: [fresh, old], protectedIDs: [], now: now)
        XCTAssertEqual(plan.deletions, [old.id])
        XCTAssertTrue(plan.isWithinLimit)
    }

    func testDeletesOldestUntilUnderSizeLimit() {
        let a = item(daysAgo: 3, gb: 2), b = item(daysAgo: 2, gb: 2), c = item(daysAgo: 1, gb: 2)
        let plan = policy.plan(items: [c, a, b], protectedIDs: [], now: now)
        XCTAssertEqual(plan.deletions, [a.id])
        XCTAssertEqual(plan.remainingBytes, 4 * gb)
        XCTAssertTrue(plan.isWithinLimit)
    }

    func testPinnedAndProtectedAreKept() {
        let pinned = item(daysAgo: 30, gb: 1, pinned: true)
        let protected = item(daysAgo: 30, gb: 1)
        let plain = item(daysAgo: 30, gb: 1)
        let plan = policy.plan(items: [pinned, protected, plain], protectedIDs: [protected.id], now: now)
        XCTAssertEqual(plan.deletions, [plain.id])
    }

    func testReportsWhenProtectedItemsAloneExceedLimit() {
        let pinned = item(daysAgo: 1, gb: 4, pinned: true)
        let protected = item(daysAgo: 2, gb: 2)
        let deletable = item(daysAgo: 3, gb: 1)
        let plan = policy.plan(items: [pinned, protected, deletable], protectedIDs: [protected.id], now: now)
        XCTAssertEqual(plan.deletions, [deletable.id])
        XCTAssertEqual(plan.remainingBytes, 6 * gb)
        XCTAssertFalse(plan.isWithinLimit)
    }

    func testExactlyAtLimitIsNotWithinLimit() {
        let a = item(daysAgo: 1, gb: 5, pinned: true)
        XCTAssertFalse(policy.plan(items: [a], protectedIDs: [], now: now).isWithinLimit)
    }

    func testExactlyAtLimitDeletesTheOldestDeletable() {
        let old = item(daysAgo: 2, gb: 2), new = item(daysAgo: 1, gb: 3)
        let plan = policy.plan(items: [new, old], protectedIDs: [], now: now)
        XCTAssertEqual(plan.deletions, [old.id], "5 GB is not below the 5 GB limit")
        XCTAssertTrue(plan.isWithinLimit)
    }
}

final class ClipboardProtectionTests: XCTestCase {
    let dir = URL(fileURLWithPath: "/tmp/qr/Recordings", isDirectory: true)
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testFileOnClipboardIsProtected() {
        let a = RecordingItem(fileName: "a.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1)
        let b = RecordingItem(fileName: "b.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1)
        let snap = ClipboardSnapshot(changeCount: 3, fileURLs: [dir.appendingPathComponent("b.mp4")])
        XCTAssertEqual(ClipboardProtection.protectedIDs(items: [a, b], directory: dir, clipboard: snap, now: now), [b.id])
    }

    func testUnreadableClipboardProtectsLastCopied() {
        let a = RecordingItem(fileName: "a.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1,
                              lastCopiedAt: now.addingTimeInterval(-10 * 86_400))
        let b = RecordingItem(fileName: "b.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1,
                              lastCopiedAt: now.addingTimeInterval(-9 * 86_400))
        let c = RecordingItem(fileName: "c.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1)
        XCTAssertEqual(ClipboardProtection.protectedIDs(items: [a, b, c], directory: dir, clipboard: nil, now: now), [b.id])
    }

    func testRecentlyCopiedStaysProtectedAfterClipboardChanges() {
        let a = RecordingItem(fileName: "a.mp4", createdAt: now, durationSeconds: 1, sizeBytes: 1,
                              lastCopiedAt: now.addingTimeInterval(-60))
        let snap = ClipboardSnapshot(changeCount: 9, fileURLs: [])
        XCTAssertEqual(ClipboardProtection.protectedIDs(items: [a], directory: dir, clipboard: snap, now: now), [a.id])
        XCTAssertEqual(ClipboardProtection.protectedIDs(items: [a], directory: dir, clipboard: snap,
                                                        now: now.addingTimeInterval(2 * 3600)), [])
    }
}

final class SettingsTests: XCTestCase {
    func testMissingKeysUseDefaults() throws {
        let json = #"{"framesPerSecond": 60, "autoCopy": false}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.framesPerSecond, 60)
        XCTAssertFalse(s.autoCopy)
        XCTAssertEqual(s.hotkey, .defaultToggle)
        XCTAssertEqual(s.resolution, .fullHD1080)
        XCTAssertEqual(s.videoCodec, .h264, "H.264 by default")
        XCTAssertEqual(s.retentionDays, 7)
        XCTAssertEqual(s.maxStorageBytes, 5 * AppSettings.gigabyte)
    }

    func testShortcutDefaultsAreOnAndDistinct() {
        let s = AppSettings()
        XCTAssertEqual(s.combo(for: .openFolder), .openFolder)
        XCTAssertEqual(s.combo(for: .copyLast), .copyLast)
        XCTAssertTrue(s.isEnabled(.openFolder) && s.isEnabled(.copyLast) && s.isEnabled(.toggleRecording))
        XCTAssertEqual(Set(ShortcutAction.allCases.map { s.combo(for: $0) }).count, 3)
        XCTAssertEqual(Set(ShortcutAction.allCases.map(\.hotkeyID)).count, 3)
    }

    func testShortcutTakenByAnotherAction() {
        var s = AppSettings()
        XCTAssertEqual(s.action(using: .openFolder, except: .toggleRecording), .openFolder)
        XCTAssertNil(s.action(using: .openFolder, except: .openFolder), "its own shortcut")
        s.setEnabled(false, for: .copyLast)
        XCTAssertEqual(s.action(using: .copyLast, except: .openFolder), .copyLast, "a turned-off one still counts")
        let shifted = KeyCombo(keyCode: KeyCombo.Key.f, modifiers: KeyCombo.Modifier.all)
        XCTAssertNil(s.action(using: shifted, except: .toggleRecording))
    }

    func testShortcutsRoundTripAndOldRecordingShortcutWins() throws {
        var s = AppSettings()
        let custom = KeyCombo(keyCode: KeyCombo.Key.r, modifiers: KeyCombo.Modifier.control | KeyCombo.Modifier.shift)
        s.setCombo(custom, for: .copyLast)
        s.setEnabled(false, for: .openFolder)
        let round = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(round.combo(for: .copyLast), custom)
        XCTAssertFalse(round.isEnabled(.openFolder))

        // Saved before the shortcuts existed, with ⌃⌥⌘F as the recording shortcut: it stays,
        // and Open Recordings Folder, whose default it is, is turned off instead.
        var old = AppSettings()
        old.hotkey = .openFolder
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        for key in ["openFolderHotkey", "openFolderHotkeyEnabled", "copyLastHotkey", "copyLastHotkeyEnabled"] { json[key] = nil }
        let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(loaded.hotkey, .openFolder)
        XCTAssertFalse(loaded.isEnabled(.openFolder))
        XCTAssertTrue(loaded.isEnabled(.copyLast))
    }

    func testOneBadValueKeepsTheOtherSettings() throws {
        let json = #"{"autoCopy": "yes", "retentionDays": 30, "recordingsFolderPath": "/Volumes/Work"}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.autoCopy, AppSettings().autoCopy, "the bad value falls back to its default")
        XCTAssertEqual(s.retentionDays, 30)
        XCTAssertEqual(s.recordingsFolderPath, "/Volumes/Work")
    }

    func testRecordedSizeIsOffByDefaultAndRoundTrips() throws {
        XCTAssertFalse(AppSettings().showsRecordedSize)
        var s = AppSettings(); s.showsRecordedSize = true
        let round = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(round.showsRecordedSize)
    }

    func testElapsedTimeIsOffAndOldKeyIsNotCarriedOver() throws {
        XCTAssertFalse(AppSettings().showsElapsedTime)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"showsElapsedTime": true}"#.utf8))
        XCTAssertFalse(old.showsElapsedTime)
        var s = AppSettings(); s.showsElapsedTime = true
        let round = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        XCTAssertTrue(round.showsElapsedTime)
    }

    func testAudioSettingsFollowTheSettings() async throws {
        let h = try await Harness()
        await MainActor.run {
            h.settings.recordsSystemAudio = false
            h.settings.recordsMicrophone = true
            h.coordinator.toggle()
        }
        await waitUntil { h.coordinator.phase.isRecording }
        let request = try await MainActor.run { try XCTUnwrap(h.recorder.requests.first) }
        XCTAssertFalse(request.capturesSystemAudio)
        XCTAssertTrue(request.capturesMicrophone)
    }

    func testMouseClicksNeedTheCursor() {
        let url = URL(fileURLWithPath: "/tmp/x.mp4")
        let size = PixelSize(width: 2, height: 2)
        XCTAssertTrue(RecordingRequest(displayID: 1, outputURL: url, outputSize: size, framesPerSecond: 30,
                                       showsCursor: true, showsMouseClicks: true).showsMouseClicks)
        XCTAssertFalse(RecordingRequest(displayID: 1, outputURL: url, outputSize: size, framesPerSecond: 30,
                                        showsCursor: false, showsMouseClicks: true).showsMouseClicks)
    }

    func testInvalidValuesAreSanitized() throws {
        let json = #"{"framesPerSecond": 24, "resolution": "8k", "hotkey": {"keyCode": 15, "modifiers": 0}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.framesPerSecond, 30)
        XCTAssertEqual(s.resolution, .fullHD1080)
        XCTAssertEqual(s.hotkey, .defaultToggle)
    }

    func testStorePersists() {
        let suite = "CokacRecorderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.update { $0.showsCursor = false; $0.framesPerSecond = 15 }
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertFalse(reloaded.settings.showsCursor)
        XCTAssertEqual(reloaded.settings.framesPerSecond, 15)
    }
}

@MainActor
final class RecordingStoreTests: XCTestCase {
    func testLoadAdoptsUnknownFilesAndDropsMissingOnes() throws {
        let root = try makeTempDirectory()
        let store = RecordingStore(rootDirectory: root)
        try store.load()

        let temp = store.makeInProgressURL(date: Date())
        try Data(repeating: 1, count: 10).write(to: temp)
        let item = try store.commit(inProgressURL: temp, createdAt: Date(), durationSeconds: 1, pixelSize: nil)

        let stray = store.recordingsDirectory.appendingPathComponent("CokacRecorder_stray.mp4")
        try Data(repeating: 1, count: 20).write(to: stray)

        let reloaded = RecordingStore(rootDirectory: root)
        try reloaded.load()
        XCTAssertEqual(Set(reloaded.items.map(\.fileName)), [item.fileName, "CokacRecorder_stray.mp4"])

        try FileManager.default.removeItem(at: reloaded.url(for: item))
        XCTAssertEqual(reloaded.pruneMissingFiles().map(\.id), [item.id])
        XCTAssertEqual(reloaded.items.map(\.fileName), ["CokacRecorder_stray.mp4"])
    }

    func testCommitAvoidsOverwritingExistingFile() throws {
        let root = try makeTempDirectory()
        let store = RecordingStore(rootDirectory: root)
        try store.load()
        let name = "CokacRecorder_same.mp4"
        try Data([1]).write(to: store.recordingsDirectory.appendingPathComponent(name))
        let temp = store.inProgressDirectory.appendingPathComponent(name)
        try Data([2, 2]).write(to: temp)
        let item = try store.commit(inProgressURL: temp, createdAt: Date(), durationSeconds: 1, pixelSize: nil)
        XCTAssertNotEqual(item.fileName, name)
        XCTAssertEqual(try Data(contentsOf: store.recordingsDirectory.appendingPathComponent(name)), Data([1]))
    }

    func testRecentListsAtMostTen() throws {
        let root = try makeTempDirectory()
        let store = RecordingStore(rootDirectory: root)
        try store.load()
        for i in 0..<12 {
            let temp = store.makeInProgressURL(date: Date())
            try Data([1]).write(to: temp)
            _ = try store.commit(inProgressURL: temp, createdAt: Date(timeIntervalSince1970: Double(i)), durationSeconds: 1, pixelSize: nil)
        }
        XCTAssertEqual(store.recent.count, 10)
        XCTAssertEqual(store.recent.first?.createdAt, Date(timeIntervalSince1970: 11))
    }

    private func record(_ store: RecordingStore, at seconds: Double = 0) throws -> RecordingItem {
        let temp = store.makeInProgressURL(date: Date())
        try Data([1, 2, 3]).write(to: temp)
        return try store.commit(inProgressURL: temp, createdAt: Date(timeIntervalSince1970: seconds), durationSeconds: 1, pixelSize: nil)
    }

    func testChosenFolderGetsNewRecordingsAndOnlyItsOwnFiles() throws {
        let root = try makeTempDirectory()
        let chosen = try makeTempDirectory()
        // The user's own files in the chosen folder are never taken for recordings.
        try Data([9]).write(to: chosen.appendingPathComponent("holiday.mp4"))
        try Data([9]).write(to: chosen.appendingPathComponent("notes.txt"))
        let store = RecordingStore(rootDirectory: root)
        try store.load()
        let old = try record(store)

        try store.useRecordingsDirectory(chosen)
        XCTAssertTrue(store.usesCustomDirectory)
        XCTAssertEqual(store.items, [], "holiday.mp4 is not ours; the old recording stays in the default folder")
        let new = try record(store, at: 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.appendingPathComponent(new.fileName).path))
        store.setPinned(true, id: new.id)

        // Cleanup that deletes everything unpinned and old still leaves holiday.mp4 alone.
        store.applyRetention(RetentionPolicy(maxAge: 1, maxTotalBytes: 0), protectedIDs: [], now: Date())
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen.appendingPathComponent("holiday.mp4").path))

        try store.useRecordingsDirectory(nil)
        XCTAssertFalse(store.usesCustomDirectory)
        XCTAssertEqual(store.items.map(\.id), [old.id], "back to the default folder and its history")

        try store.useRecordingsDirectory(chosen)
        XCTAssertEqual(store.items.map(\.id), [new.id], "the chosen folder's history comes back")
        XCTAssertTrue(store.items[0].isPinned)
    }

    func testUnusableFoldersAreRefusedAndChangeNothing() throws {
        let root = try makeTempDirectory()
        let store = RecordingStore(rootDirectory: root)
        try store.load()
        let missing = root.deletingLastPathComponent().appendingPathComponent("no-such-\(UUID().uuidString)")
        XCTAssertThrowsError(try store.useRecordingsDirectory(missing)) {
            guard case .missing? = $0 as? RecordingStore.FolderError else { return XCTFail("\($0)") }
        }
        XCTAssertThrowsError(try store.useRecordingsDirectory(store.inProgressDirectory)) {
            guard case .insideAppFolder? = $0 as? RecordingStore.FolderError else { return XCTFail("\($0)") }
        }
        XCTAssertFalse(store.usesCustomDirectory)
        XCTAssertEqual(store.recordingsDirectory, store.defaultRecordingsDirectory)
    }

    func testAChosenFolderThatIsGoneKeepsItsHistoryAndRefusesCommits() throws {
        let root = try makeTempDirectory()
        let chosen = try makeTempDirectory()
        let store = RecordingStore(rootDirectory: root)
        try store.load()
        try store.useRecordingsDirectory(chosen)
        let item = try record(store)
        try FileManager.default.removeItem(at: chosen)   // like an unplugged drive

        XCTAssertEqual(store.pruneMissingFiles(), [], "the whole folder is gone, not the file")
        XCTAssertEqual(store.items.map(\.id), [item.id])
        let temp = store.makeInProgressURL(date: Date())
        try Data([1]).write(to: temp)
        XCTAssertThrowsError(try store.commit(inProgressURL: temp, createdAt: Date(), durationSeconds: 1, pixelSize: nil))
        XCTAssertTrue(FileManager.default.fileExists(atPath: temp.path), "kept in InProgress for recovery")
        XCTAssertFalse(FileManager.default.fileExists(atPath: chosen.path), "the chosen folder is not recreated")
    }
}

final class KeystrokeTests: XCTestCase {
    typealias M = KeyCombo.Modifier

    func testPlainKeysAreText() {
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x04, modifiers: 0, characters: "h"), .text("h"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x04, modifiers: M.shift, characters: "H"), .text("H"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x31, modifiers: 0, characters: " "), .text(" "))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x04, modifiers: 0, characters: "ㅗ"), .text("ㅗ"), "Korean layout")
    }

    func testShortcutsUseKeyNames() {
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x08, modifiers: M.command, characters: "c"), .key("⌘C"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x15, modifiers: M.command | M.shift, characters: "$"), .key("⇧⌘4"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x0E, modifiers: M.option, characters: "´"), .key("⌥E"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x31, modifiers: M.command, characters: " "), .key("⌘Space"))
    }

    func testSpecialKeysAreNamed() {
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x24, modifiers: 0, characters: "\r"), .key("↩"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x33, modifiers: 0, characters: "\u{7f}"), .key("⌫"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x35, modifiers: 0, characters: "\u{1b}"), .key("⎋"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x30, modifiers: M.shift, characters: "\t"), .key("⇧⇥"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x7B, modifiers: 0, characters: nil), .key("←"))
        XCTAssertEqual(KeystrokeFormatter.token(keyCode: 0x60, modifiers: 0, characters: nil), .key("F5"))
    }

    func testStripJoinsTypedTextAndKeepsRecentKeys() {
        var strip = KeystrokeStrip(maxTokens: 3, maxTextLength: 5)
        for c in "hello world" { strip.add(.text(String(c))) }
        XCTAssertEqual(strip.tokens, [.text("world")])
        strip.add(.key("↩"))
        strip.add(.text("a"))
        XCTAssertEqual(strip.tokens, [.text("world"), .key("↩"), .text("a")])
        strip.add(.key("⌘S"))
        XCTAssertEqual(strip.tokens, [.key("↩"), .text("a"), .key("⌘S")])
        strip.clear()
        XCTAssertTrue(strip.tokens.isEmpty)
    }

    func testModifiersAloneShowAsACap() {
        XCTAssertEqual(KeystrokeFormatter.modifiersToken(modifiers: M.command), .key("⌘"))
        XCTAssertEqual(KeystrokeFormatter.modifiersToken(modifiers: M.command | M.shift), .key("⇧⌘"))
        XCTAssertEqual(KeystrokeFormatter.modifiersToken(modifiers: M.control | M.option), .key("⌃⌥"))
        XCTAssertEqual(KeystrokeFormatter.modifiersToken(modifiers: M.shift), .key("⇧"), "every key shows when pressed")
        XCTAssertNil(KeystrokeFormatter.modifiersToken(modifiers: 0))
    }

    func testHeldModifiersGiveWayToTheShortcut() {
        var strip = KeystrokeStrip()
        strip.add(.text("hi"))
        strip.holdModifiers(.key("⌘"))
        XCTAssertEqual(strip.tokens, [.text("hi"), .key("⌘")])
        strip.holdModifiers(.key("⇧⌘"))
        XCTAssertEqual(strip.tokens, [.text("hi"), .key("⇧⌘")], "one cap for every modifier held")
        strip.add(.key("⇧⌘4"))
        XCTAssertEqual(strip.tokens, [.text("hi"), .key("⇧⌘4")])
        strip.add(.key("⇧⌘5"))
        XCTAssertEqual(strip.tokens, [.text("hi"), .key("⇧⌘4"), .key("⇧⌘5")], "a shortcut replaces only the modifier cap")
    }

    func testReleasingOneModifierShowsTheOnesLeft() {
        var strip = KeystrokeStrip()
        XCTAssertTrue(strip.modifiersChanged(to: M.control, pressed: true))
        XCTAssertEqual(strip.tokens, [.key("⌃")])
        XCTAssertTrue(strip.modifiersChanged(to: M.control | M.option, pressed: true))
        XCTAssertEqual(strip.tokens, [.key("⌃⌥")])
        XCTAssertTrue(strip.modifiersChanged(to: M.control, pressed: false), "⌥ up, ⌃ still down")
        XCTAssertEqual(strip.tokens, [.key("⌃")])
        XCTAssertTrue(strip.holdsModifiers)
        strip.add(.key("⌃K"))
        XCTAssertEqual(strip.tokens, [.key("⌃K")], "the next key still makes its shortcut in place")
        XCTAssertFalse(strip.modifiersChanged(to: 0, pressed: false))
        XCTAssertEqual(strip.tokens, [.key("⌃K")])
    }

    func testReleaseAfterAShortcutKeepsIt() {
        var strip = KeystrokeStrip()
        strip.modifiersChanged(to: M.control | M.option, pressed: true)
        strip.add(.key("⌃⌥K"))
        XCTAssertFalse(strip.modifiersChanged(to: M.control, pressed: false))
        XCTAssertEqual(strip.tokens, [.key("⌃⌥K")])
        XCTAssertTrue(strip.modifiersChanged(to: M.control | M.option, pressed: true), "⌥ down again")
        XCTAssertEqual(strip.tokens, [.key("⌃⌥K"), .key("⌃⌥")])
    }

    func testOnlyShiftLeftShowsShift() {
        var strip = KeystrokeStrip()
        strip.modifiersChanged(to: M.command, pressed: true)
        strip.modifiersChanged(to: M.command | M.shift, pressed: true)
        XCTAssertEqual(strip.tokens, [.key("⇧⌘")])
        XCTAssertTrue(strip.modifiersChanged(to: M.shift, pressed: false), "⌘ up, ⇧ still down")
        XCTAssertEqual(strip.tokens, [.key("⇧")])
        XCTAssertTrue(strip.holdsModifiers)
        XCTAssertFalse(strip.modifiersChanged(to: 0, pressed: false))
        XCTAssertEqual(strip.tokens, [.key("⇧")], "stays as pressed once let go")
    }

    func testShiftShowsAtOnceAndACapitalTakesItsPlace() {
        var strip = KeystrokeStrip()
        strip.add(.text("hi "))
        XCTAssertTrue(strip.modifiersChanged(to: M.shift, pressed: true), "⇧ shows the moment it goes down")
        XCTAssertEqual(strip.tokens, [.text("hi "), .key("⇧")])
        strip.add(KeystrokeFormatter.token(keyCode: 0x04, modifiers: M.shift, characters: "H"))
        XCTAssertEqual(strip.tokens, [.text("hi H")], "the capital joins the text: no break")
        strip.add(KeystrokeFormatter.token(keyCode: 0x0E, modifiers: M.shift, characters: "E"))
        XCTAssertFalse(strip.modifiersChanged(to: 0, pressed: false))
        XCTAssertEqual(strip.tokens, [.text("hi HE")])
        // ⇧-click: ⇧ alone, then let go.
        XCTAssertTrue(strip.modifiersChanged(to: M.shift, pressed: true))
        strip.modifiersChanged(to: 0, pressed: false)
        XCTAssertEqual(strip.tokens, [.text("hi HE"), .key("⇧")])
    }

    func testUnchangedModifiersRedrawNothing() {
        var strip = KeystrokeStrip()
        strip.modifiersChanged(to: M.command, pressed: true)
        XCTAssertFalse(strip.modifiersChanged(to: M.command, pressed: false), "Caps Lock and the like")
        XCTAssertEqual(strip.tokens, [.key("⌘")])
    }

    func testHeldKeys() {
        var held = HeldKeys()
        XCTAssertFalse(held.isHolding)
        held.press(0x00)
        held.press(0x01)
        held.release(0x00)
        XCTAssertTrue(held.isHolding, "one key still down")
        held.release(0x01)
        XCTAssertFalse(held.isHolding)

        XCTAssertTrue(held.setModifiers(M.command))
        XCTAssertTrue(held.isHolding)
        XCTAssertTrue(held.setModifiers(M.command | M.shift), "⇧ went down")
        XCTAssertFalse(held.setModifiers(M.shift), "only a release")
        XCTAssertTrue(held.isHolding, "⇧ alone is held like any other")
        held.setModifiers(0)

        held.press(0x02)
        held.press(0x03)
        held.keep { $0 == 0x03 }
        XCTAssertEqual(held.keyCodes, [0x03], "a lost release is dropped")
        held.clear()
        XCTAssertFalse(held.isHolding)
    }

    func testModifierPressedAloneStays() {
        var strip = KeystrokeStrip()
        strip.holdModifiers(.key("⌘"))
        strip.releaseModifiers()
        strip.add(.text("a"))
        XCTAssertEqual(strip.tokens, [.key("⌘"), .text("a")])
        strip.holdModifiers(.key("⌥"))
        strip.clear()
        strip.add(.text("b"))
        XCTAssertEqual(strip.tokens, [.text("b")], "clearing forgets the held cap")
    }

    func testKeystrokePositionDefaultsSavesAndClamps() throws {
        XCTAssertEqual(KeystrokePosition.steps, 20)
        XCTAssertEqual(AppSettings().keystrokePosition, KeystrokePosition(horizontal: 10, vertical: 0),
                       "bottom centre, where keys showed before the setting")
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keystrokePosition": "topRight"}"#.utf8))
        XCTAssertEqual(old.keystrokePosition, .bottomCenter, "a value of the wrong shape falls back")
        let wild = try JSONDecoder().decode(AppSettings.self,
                                            from: Data(#"{"keystrokePosition": {"horizontal": 99, "vertical": -3}}"#.utf8))
        XCTAssertEqual(wild.keystrokePosition, KeystrokePosition(horizontal: 20, vertical: 0))
        var s = AppSettings(); s.keystrokePosition = KeystrokePosition(horizontal: 3, vertical: 17)
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).keystrokePosition,
                       KeystrokePosition(horizontal: 3, vertical: 17))
    }

    func testMinimumFreeBytesSetting() throws {
        XCTAssertEqual(AppSettings().minimumFreeBytes, 300_000_000, "as before it could be set")
        XCTAssertTrue(AppSettings.minimumFreeBytesChoices.contains(300_000_000))
        func decoded(_ value: Int64) throws -> Int64 {
            try JSONDecoder().decode(AppSettings.self, from: Data(#"{"minimumFreeBytes": \#(value)}"#.utf8)).minimumFreeBytes
        }
        XCTAssertEqual(try decoded(2_000_000_000), 2_000_000_000)
        XCTAssertEqual(try decoded(1), 100_000_000, "below the smallest choice")
        XCTAssertEqual(try decoded(30_000_000_000), 20_000_000_000, "between large choices: the one below")
        XCTAssertEqual(try decoded(999_000_000_000), 100_000_000_000, "above the largest")
        XCTAssertEqual(try decoded(700_000_000), 500_000_000, "between choices: the one below")
    }

    func testCodecIsH264AndTheOldHEVCDefaultIsNotCarriedOver() throws {
        XCTAssertEqual(AppSettings().videoCodec, .h264)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"videoCodec": "hevc"}"#.utf8))
        XCTAssertEqual(old.videoCodec, .h264)
        var s = AppSettings(); s.videoCodec = .hevc
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).videoCodec, .hevc)
    }

    func testRecordingsFolderSetting() throws {
        XCTAssertNil(AppSettings().recordingsFolderPath, "the default folder")
        var s = AppSettings(); s.recordingsFolderPath = "/Users/me/Movies"
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).recordingsFolderPath, "/Users/me/Movies")
        let relative = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"recordingsFolderPath": "Movies"}"#.utf8))
        XCTAssertNil(relative.recordingsFolderPath)
    }

    func testKeystrokeFontSizeDefaultsSavesAndClamps() throws {
        XCTAssertEqual(AppSettings().keystrokeFontSize, 22, "the size before it could be changed")
        XCTAssertTrue(AppSettings.keystrokeFontSizes.contains(22))
        var s = AppSettings(); s.keystrokeFontSize = 36
        XCTAssertEqual(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).keystrokeFontSize, 36)
        let small = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keystrokeFontSize": 2}"#.utf8))
        XCTAssertEqual(small.keystrokeFontSize, 12)
        let big = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keystrokeFontSize": 500}"#.utf8))
        XCTAssertEqual(big.keystrokeFontSize, 48)
        let wrong = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"keystrokeFontSize": "big"}"#.utf8))
        XCTAssertEqual(wrong.keystrokeFontSize, 22)
    }

    func testKeystrokeRowOrigin() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let row = CGSize(width: 200, height: 40)
        func origin(_ h: Int, _ v: Int, _ size: CGSize = row) -> CGPoint {
            KeystrokePosition(horizontal: h, vertical: v).rowOrigin(rowSize: size, in: screen)
        }
        // Room: x from 40 to 760 (36 per step), y from 72 to 760 (34.4 per step).
        XCTAssertEqual(origin(10, 0), CGPoint(x: 400, y: 72), "bottom centre: the old place")
        XCTAssertEqual(origin(0, 0), CGPoint(x: 40, y: 72))
        XCTAssertEqual(origin(20, 0), CGPoint(x: 760, y: 72))
        XCTAssertEqual(origin(0, 20), CGPoint(x: 40, y: 800 - 40), "top: the very top of the display")
        XCTAssertEqual(origin(1, 0).x, 76, accuracy: 0.001, "one step")
        XCTAssertEqual(origin(10, 10).y, 416, accuracy: 0.001, "halfway up")
        XCTAssertEqual(origin(25, -1), origin(20, 0), "out of range steps are clamped")
        XCTAssertEqual(origin(20, 0, CGSize(width: 1200, height: 40)).x, 0, "too wide: starts at the left edge")
        XCTAssertEqual(origin(10, 20, CGSize(width: 200, height: 900)).y, 72, "too tall: stays at the bottom")
    }

    func testKeystrokeStripFitsTheWidthDroppingTheOldest() {
        // Each character 10 wide, 5 between caps.
        func width(_ tokens: [KeystrokeToken]) -> CGFloat {
            tokens.reduce(CGFloat(0)) { sum, token in
                switch token {
                case .text(let s), .key(let s): return sum + CGFloat(s.count) * 10 + 5
                }
            }
        }
        var strip = KeystrokeStrip()
        strip.add(.key("⌘C")); strip.add(.text("hello")); strip.add(.key("↩"))
        strip.fit(maxWidth: 200, width: width)
        XCTAssertEqual(strip.tokens, [.key("⌘C"), .text("hello"), .key("↩")], "fits: nothing dropped")
        strip.fit(maxWidth: 70, width: width)
        XCTAssertEqual(strip.tokens, [.text("hello"), .key("↩")], "the oldest goes first")
        strip.fit(maxWidth: 30, width: width)
        XCTAssertEqual(strip.tokens, [.key("↩")])

        var long = KeystrokeStrip()
        long.add(.text("abcdefghij"))
        long.fit(maxWidth: 45, width: width)
        XCTAssertEqual(long.tokens, [.text("ghij")], "one run too wide: its oldest characters go")
        long.fit(maxWidth: 0, width: width)
        XCTAssertEqual(long.tokens, [], "no room at all: nothing shown")
        XCTAssertLessThanOrEqual(width(long.tokens), 0)
    }

    func testKeystrokesOnByDefaultAndOldOffIsNotCarriedOver() throws {
        XCTAssertTrue(AppSettings().showsKeystrokes)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"showsKeystrokes": false}"#.utf8))
        XCTAssertTrue(old.showsKeystrokes)
        var s = AppSettings(); s.showsKeystrokes = false
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).showsKeystrokes)
    }

    func testHeldDownRepeatsAllShow() {
        var strip = KeystrokeStrip()
        strip.add(.text("a"))
        strip.addRepeat(.text("a"))
        strip.addRepeat(.text("a"))
        XCTAssertEqual(strip.tokens, [.text("aaa")], "every repeated letter is in the text")
        strip.add(.key("⌫"))
        for _ in 0..<11 { strip.addRepeat(.key("⌫")) }
        XCTAssertEqual(strip.tokens, [.text("aaa"), .key("⌫ ×12")], "a held key counts on its cap")
        strip.add(.key("⌫"))
        XCTAssertEqual(strip.tokens, [.text("aaa"), .key("⌫ ×12"), .key("⌫")], "a new press is a new cap")
        // A repeat that doesn't follow its own key (the row was cleared, a modifier came
        // between) still shows.
        strip.holdModifiers(.key("⌘"))
        strip.addRepeat(.key("→"))
        XCTAssertEqual(strip.tokens.last, .key("→"))
        strip.clear()
        strip.addRepeat(.key("↓"))
        XCTAssertEqual(strip.tokens, [.key("↓")])
    }

    func testTheSameModifierPressedAgainGetsItsOwnCap() {
        var strip = KeystrokeStrip()
        strip.modifiersChanged(to: M.command, pressed: true)
        strip.modifierPressedAgain(.key("⌘")) // right ⌘ with left ⌘ still down
        XCTAssertEqual(strip.tokens, [.key("⌘"), .key("⌘")])
        strip.add(.key("⌘C"))
        XCTAssertEqual(strip.tokens, [.key("⌘"), .key("⌘C")], "the shortcut takes the held cap's place")
    }

    func testMediaKeysHaveCaps() {
        XCTAssertEqual(KeystrokeFormatter.systemKeyName(0), "🔊")
        XCTAssertEqual(KeystrokeFormatter.systemKeyName(7), "🔇")
        XCTAssertEqual(KeystrokeFormatter.systemKeyName(16), "⏯")
        XCTAssertNil(KeystrokeFormatter.systemKeyName(4), "Caps Lock shows from its key, once")
        XCTAssertEqual(KeystrokeFormatter.systemKeyName(99), "Key S99", "an unknown one still shows")
    }

    func testKeypadAndOtherKeysHaveNames() {
        XCTAssertEqual(KeyCombo(keyCode: 0x53, modifiers: M.command).displayString, "⌘Keypad 1")
        XCTAssertEqual(KeyCombo(keyCode: 0x68, modifiers: 0).displayString, "かな")
        XCTAssertEqual(KeyCombo.keyName(for: 0xEE), "Key238", "an unknown key still shows")
    }
}

@MainActor
final class LegacyFolderTests: XCTestCase {
    func testLegacyFolderMovesOnlyWhenNewOneIsMissing() throws {
        let base = try makeTempDirectory()
        let legacy = base.appendingPathComponent("QuickRecord/Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data([1]).write(to: legacy.appendingPathComponent("QuickRecord_old.mp4"))
        let root = base.appendingPathComponent("CokacRecorder", isDirectory: true)

        XCTAssertTrue(RecordingStore.migrateLegacyRoot(to: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Recordings/QuickRecord_old.mp4").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("QuickRecord").path))
        XCTAssertFalse(RecordingStore.migrateLegacyRoot(to: root), "nothing left to move")

        let store = RecordingStore(rootDirectory: root)
        try store.load()
        XCTAssertEqual(store.items.map(\.fileName), ["QuickRecord_old.mp4"], "old recordings are adopted")
    }
}

final class LocalizationTests: XCTestCase {
    func testFirstSupportedPreferredLanguageWins() {
        XCTAssertEqual(AppLanguage.resolve(preferred: ["ko-KR", "en-US"]), .ko)
        XCTAssertEqual(AppLanguage.resolve(preferred: ["ja-JP"]), .ja)
        XCTAssertEqual(AppLanguage.resolve(preferred: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(preferred: ["zh-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(preferred: ["fr-FR", "ja-JP", "en"]), .ja, "skips unsupported")
        XCTAssertEqual(AppLanguage.resolve(preferred: ["zh-Hant-TW", "ko"]), .ko, "Traditional Chinese is not offered")
        XCTAssertEqual(AppLanguage.resolve(preferred: ["de-DE"]), .en, "fallback")
        XCTAssertEqual(AppLanguage.resolve(preferred: []), .en)
    }

    func testTextFollowsCurrentLanguage() {
        let saved = AppLanguage.current
        defer { AppLanguage.current = saved }
        for (lang, expected) in [(AppLanguage.ko, "녹화를 종료했습니다."), (.en, "Recording stopped."),
                                 (.ja, "録画を終了しました。"), (.zhHans, "录制已停止。")] {
            AppLanguage.current = lang
            XCTAssertEqual(StopReason.user.userMessage, expected)
        }
    }
}

final class PointerGestureTests: XCTestCase {
    func testPressLabels() {
        XCTAssertEqual(PointerLabels.press(buttonNumber: 0, clickCount: 1), "Click")
        XCTAssertEqual(PointerLabels.press(buttonNumber: 1, clickCount: 2), "Double Right Click")
        XCTAssertEqual(PointerLabels.press(buttonNumber: 2, clickCount: 3), "Triple Middle Click")
        XCTAssertEqual(PointerLabels.press(buttonNumber: 3, clickCount: 2), "Back", "side buttons are named, never doubled")
        XCTAssertEqual(PointerLabels.press(buttonNumber: 4, clickCount: 1), "Forward")
        XCTAssertEqual(PointerLabels.press(buttonNumber: 5, clickCount: 1), "Button 6")
        XCTAssertEqual(PointerLabels.zoom(magnification: -0.1), "Zoom Out")
        XCTAssertEqual(PointerLabels.rotate(degrees: -3), "Rotate ↻")
    }

    func testScrollDirectionFollowsTheLargerDelta() {
        XCTAssertNil(ScrollDirection(deltaX: 0, deltaY: 0))
        XCTAssertEqual(ScrollDirection(deltaX: 0, deltaY: 4), .up, "positive Y moves the content down: toward the top")
        XCTAssertEqual(ScrollDirection(deltaX: 1, deltaY: -5), .down)
        XCTAssertEqual(ScrollDirection(deltaX: 6, deltaY: 2), .left)
        XCTAssertEqual(ScrollDirection(deltaX: -6, deltaY: 2), .right)
    }

    func testThinnedKeepsEndsAndSpacing() {
        let points = (0...10).map { CGPoint(x: CGFloat($0), y: 0) }
        let kept = TrailGeometry.thinned(points, minDistance: 3)
        XCTAssertEqual(kept.first, points.first)
        XCTAssertEqual(kept.last, points.last)
        for (a, b) in zip(kept, kept.dropFirst().dropLast()) {
            XCTAssertGreaterThanOrEqual(TrailGeometry.distance(a, b), 3)
        }
        XCTAssertEqual(TrailGeometry.thinned([CGPoint(x: 1, y: 1)], minDistance: 3), [CGPoint(x: 1, y: 1)])
    }

    func testSmoothedPassesThroughThePoints() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 0), CGPoint(x: 30, y: 10)]
        let curve = TrailGeometry.smoothed(points, samples: 4)
        XCTAssertEqual(curve.count, 1 + 3 * 4)
        XCTAssertEqual(curve.first, points[0])
        for (i, point) in points.enumerated() {
            let sample = curve[i * 4]
            XCTAssertEqual(sample.x, point.x, accuracy: 0.0001)
            XCTAssertEqual(sample.y, point.y, accuracy: 0.0001)
        }
    }

    func testTaperedOutlineWidensTowardTheHead() {
        let points = (0...4).map { CGPoint(x: CGFloat($0) * 10, y: 0) }
        let outline = TrailGeometry.taperedOutline(points, tailWidth: 2, headWidth: 10)
        XCTAssertEqual(outline.count, 10)
        XCTAssertEqual(outline[0].y - outline[9].y, 2, accuracy: 0.0001, "tail width")
        XCTAssertEqual(outline[4].y - outline[5].y, 10, accuracy: 0.0001, "head width")
        XCTAssertTrue(TrailGeometry.taperedOutline([CGPoint(x: 1, y: 1)], tailWidth: 1, headWidth: 5).isEmpty)
    }

    func testEndDirection() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 0, y: 40)]
        let d = TrailGeometry.endDirection(points, lookBack: 10)
        XCTAssertEqual(d?.x ?? 9, 0, accuracy: 0.0001)
        XCTAssertEqual(d?.y ?? 9, 1, accuracy: 0.0001)
        XCTAssertNil(TrailGeometry.endDirection([CGPoint(x: 3, y: 3), CGPoint(x: 3, y: 3)], lookBack: 10))
    }
}
