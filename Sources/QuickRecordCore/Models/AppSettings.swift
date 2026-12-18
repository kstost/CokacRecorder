import Foundation

public enum ResolutionPreset: String, Codable, CaseIterable, Sendable {
    case original
    case hd720
    case fullHD1080
    case uhd2160

    public var title: String {
        switch self {
        case .original: return L(ko: "원본", en: "Original", ja: "オリジナル", zh: "原始尺寸")
        case .hd720: return L(ko: "1280×720 이내", en: "Up to 1280×720", ja: "1280×720以内", zh: "不超过 1280×720")
        case .fullHD1080: return L(ko: "1920×1080 이내", en: "Up to 1920×1080", ja: "1920×1080以内", zh: "不超过 1920×1080")
        case .uhd2160: return L(ko: "3840×2160 이내", en: "Up to 3840×2160", ja: "3840×2160以内", zh: "不超过 3840×2160")
        }
    }

    /// The bounding box as (long edge, short edge); nil for original.
    public var boundingBox: (long: Int, short: Int)? {
        switch self {
        case .original: return nil
        case .hd720: return (1280, 720)
        case .fullHD1080: return (1920, 1080)
        case .uhd2160: return (3840, 2160)
        }
    }
}

/// The video codec of the MP4.
public enum VideoCodec: String, Codable, CaseIterable, Sendable {
    /// Plays almost everywhere. The default.
    case h264
    /// Some older apps, browsers and Windows setups can't play it. With `SCRecordingOutput`
    /// macOS picks the bit rate and the app can't set it; in use HEVC files came out
    /// larger than H.264, so it is not offered as the smaller choice.
    case hevc

    public var shortName: String {
        switch self {
        case .hevc: return "HEVC"
        case .h264: return "H.264"
        }
    }

    public var title: String {
        switch self {
        case .h264: return L(ko: "H.264 · 기본", en: "H.264 · default", ja: "H.264 · 標準", zh: "H.264 · 默认")
        case .hevc: return "HEVC (H.265)"
        }
    }

    /// Largest frame the encoder takes, as (long edge, short edge).
    public var sizeLimit: (long: Int, short: Int) {
        switch self {
        case .hevc: return (8192, 4320)
        case .h264: return (4096, 2304)
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public static let supportedFrameRates = [15, 30, 60]
    public static let gigabyte: Int64 = 1_000_000_000
    /// Point sizes the key display offers; 22 was the size before it could be changed.
    public static let keystrokeFontSizes = 12...48
    /// Choices for the free-space limit, in bytes: 100 MB to 100 GB.
    public static let minimumFreeBytesChoices: [Int64] =
        [100, 300, 500, 1_000, 2_000, 5_000, 10_000, 20_000, 50_000, 100_000].map { $0 * 1_000_000 }

    public var hotkey: KeyCombo = .defaultToggle
    public var resolution: ResolutionPreset = .fullHD1080
    /// H.264 by default, as in PRD 5.2. HEVC was the default for a while for smaller
    /// files, but its files came out larger (the user's decision, 2026-12-15).
    public var videoCodec: VideoCodec = .h264
    public var framesPerSecond: Int = 30
    public var showsCursor: Bool = true
    /// Click and drag indicator (a circle around the cursor while a button is down).
    public var showsMouseClicks: Bool = true
    /// Sound the Mac plays (apps, browser). Uses the Screen Recording permission only.
    public var recordsSystemAudio: Bool = true
    /// The microphone. Off by default: it needs the Microphone permission and would pick
    /// up voices and room sound.
    public var recordsMicrophone: Bool = false
    /// Shows every key pressed while recording. On by default (the user's decision,
    /// 2026-12-15), although it needs the Input Monitoring permission and puts what is
    /// typed into the video; PRD 7 had asked not to require that permission by default.
    public var showsKeystrokes: Bool = true
    /// Where the keys show; bottom centre as before the setting existed.
    public var keystrokePosition: KeystrokePosition = .bottomCenter
    /// Point size of the key display's text; the caps grow with it.
    public var keystrokeFontSize: Int = 22
    public var autoCopy: Bool = true
    public var playsSound: Bool = true
    public var showsNotification: Bool = true
    /// Off by default: the elapsed time widens the menu bar item, and on a full menu
    /// bar (notched MacBooks) macOS then hides the item, which looks like a quit.
    public var showsElapsedTime: Bool = false
    /// The size of the recording so far next to the menu bar icon (the user's decision,
    /// 2026-12-17). Off by default for the same reason as the elapsed time.
    public var showsRecordedSize: Bool = false
    /// The other global shortcuts (`ShortcutAction`), each changeable and on by default.
    public var openFolderHotkey: KeyCombo = .openFolder
    public var openFolderHotkeyEnabled: Bool = true
    public var copyLastHotkey: KeyCombo = .copyLast
    public var copyLastHotkeyEnabled: Bool = true
    /// Drawing while recording (`DrawTool`): hold a tool's keys (`drawTools`) and drag.
    /// Off until turned on in Settings: while on, the tools' keys take the mouse from the
    /// app being recorded.
    public var penEnabled: Bool = false
    public var drawTools = DrawToolKeys()
    public var penUndoHotkey: KeyCombo = PenSettings.defaultUndo
    /// Holding the pen's keys without pressing shows a laser pointer that fades behind.
    public var penLaser: Bool = true
    /// ①②③ next to each drawing, for steps. Off by default: one drawing needs no number.
    public var penNumbering: Bool = false
    public var penLineWidth: Int = PenSettings.defaultLineWidth
    public var penClearDelay: Int = PenSettings.defaultClearDelay
    /// Automatic cleanup (at launch, before and after each recording). When off nothing
    /// is deleted automatically and the storage limit does not block recording.
    /// Folder for finished recordings, chosen by the user; nil for the default
    /// (`Recordings/` in Application Support).
    public var recordingsFolderPath: String?
    public var autoCleanup: Bool = true
    public var retentionDays: Int = 7
    public var maxStorageBytes: Int64 = 5 * AppSettings.gigabyte
    /// A recording stops when free disk space falls below this, and a window says so.
    /// Starting needs `CoordinatorTiming.startHeadroomBytes` more. 300 MB as before it
    /// could be set.
    public var minimumFreeBytes: Int64 = 300_000_000
    public var hasCompletedOnboarding: Bool = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case hotkey, resolution, framesPerSecond, showsCursor, showsMouseClicks, recordsSystemAudio, recordsMicrophone, autoCopy, playsSound, showsNotification
        // A new key, so a stored `true` from builds where it was the default is not carried over.
        case showsElapsedTime = "showsElapsedTimeInMenuBar"
        case showsRecordedSize = "showsRecordedSizeInMenuBar"
        case openFolderHotkey, openFolderHotkeyEnabled, copyLastHotkey, copyLastHotkeyEnabled
        // A new key, so the `false` stored while the default was off is not carried over.
        case showsKeystrokes = "showsKeystrokesV2"
        // A new key, so the `hevc` stored while it was the default is not carried over.
        case videoCodec = "videoCodecV2"
        case keystrokePosition, keystrokeFontSize
        case penEnabled, drawTools, penUndoHotkey, penLaser, penNumbering, penLineWidth, penClearDelay
        case autoCleanup, retentionDays, maxStorageBytes, hasCompletedOnboarding, recordingsFolderPath, minimumFreeBytes
    }

    /// Missing keys keep their defaults, so older saved settings still load; a key with a
    /// value of the wrong type (an edited file) keeps its default too, instead of the whole
    /// file being dropped for one bad value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        hotkey = (try? c.decodeIfPresent(KeyCombo.self, forKey: .hotkey)) ?? d.hotkey
        resolution = (try? c.decodeIfPresent(ResolutionPreset.self, forKey: .resolution)) ?? d.resolution
        videoCodec = (try? c.decodeIfPresent(VideoCodec.self, forKey: .videoCodec)) ?? d.videoCodec
        framesPerSecond = (try? c.decodeIfPresent(Int.self, forKey: .framesPerSecond)) ?? d.framesPerSecond
        showsCursor = (try? c.decodeIfPresent(Bool.self, forKey: .showsCursor)) ?? d.showsCursor
        showsMouseClicks = (try? c.decodeIfPresent(Bool.self, forKey: .showsMouseClicks)) ?? d.showsMouseClicks
        recordsSystemAudio = (try? c.decodeIfPresent(Bool.self, forKey: .recordsSystemAudio)) ?? d.recordsSystemAudio
        recordsMicrophone = (try? c.decodeIfPresent(Bool.self, forKey: .recordsMicrophone)) ?? d.recordsMicrophone
        showsKeystrokes = (try? c.decodeIfPresent(Bool.self, forKey: .showsKeystrokes)) ?? d.showsKeystrokes
        keystrokePosition = (try? c.decodeIfPresent(KeystrokePosition.self, forKey: .keystrokePosition)) ?? d.keystrokePosition
        keystrokeFontSize = (try? c.decodeIfPresent(Int.self, forKey: .keystrokeFontSize)) ?? d.keystrokeFontSize
        autoCopy = (try? c.decodeIfPresent(Bool.self, forKey: .autoCopy)) ?? d.autoCopy
        playsSound = (try? c.decodeIfPresent(Bool.self, forKey: .playsSound)) ?? d.playsSound
        showsNotification = (try? c.decodeIfPresent(Bool.self, forKey: .showsNotification)) ?? d.showsNotification
        showsElapsedTime = (try? c.decodeIfPresent(Bool.self, forKey: .showsElapsedTime)) ?? d.showsElapsedTime
        showsRecordedSize = (try? c.decodeIfPresent(Bool.self, forKey: .showsRecordedSize)) ?? d.showsRecordedSize
        openFolderHotkey = (try? c.decodeIfPresent(KeyCombo.self, forKey: .openFolderHotkey)) ?? d.openFolderHotkey
        openFolderHotkeyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .openFolderHotkeyEnabled)) ?? d.openFolderHotkeyEnabled
        copyLastHotkey = (try? c.decodeIfPresent(KeyCombo.self, forKey: .copyLastHotkey)) ?? d.copyLastHotkey
        copyLastHotkeyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .copyLastHotkeyEnabled)) ?? d.copyLastHotkeyEnabled
        penEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .penEnabled)) ?? d.penEnabled
        drawTools = (try? c.decodeIfPresent(DrawToolKeys.self, forKey: .drawTools)) ?? d.drawTools
        penUndoHotkey = (try? c.decodeIfPresent(KeyCombo.self, forKey: .penUndoHotkey)) ?? d.penUndoHotkey
        penLaser = (try? c.decodeIfPresent(Bool.self, forKey: .penLaser)) ?? d.penLaser
        penNumbering = (try? c.decodeIfPresent(Bool.self, forKey: .penNumbering)) ?? d.penNumbering
        penLineWidth = (try? c.decodeIfPresent(Int.self, forKey: .penLineWidth)) ?? d.penLineWidth
        penClearDelay = (try? c.decodeIfPresent(Int.self, forKey: .penClearDelay)) ?? d.penClearDelay
        autoCleanup = (try? c.decodeIfPresent(Bool.self, forKey: .autoCleanup)) ?? d.autoCleanup
        retentionDays = (try? c.decodeIfPresent(Int.self, forKey: .retentionDays)) ?? d.retentionDays
        maxStorageBytes = (try? c.decodeIfPresent(Int64.self, forKey: .maxStorageBytes)) ?? d.maxStorageBytes
        hasCompletedOnboarding = (try? c.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding)) ?? d.hasCompletedOnboarding
        recordingsFolderPath = (try? c.decodeIfPresent(String.self, forKey: .recordingsFolderPath)) ?? nil
        minimumFreeBytes = (try? c.decodeIfPresent(Int64.self, forKey: .minimumFreeBytes)) ?? d.minimumFreeBytes
        self = sanitized()
    }

    /// Clamps values that came from an edited or corrupted file.
    public func sanitized() -> AppSettings {
        var s = self
        if !AppSettings.supportedFrameRates.contains(s.framesPerSecond) { s.framesPerSecond = 30 }
        s.retentionDays = min(max(s.retentionDays, 1), 365)
        s.maxStorageBytes = min(max(s.maxStorageBytes, AppSettings.gigabyte), 500 * AppSettings.gigabyte)
        s.sanitizeShortcuts()
        s.keystrokePosition = s.keystrokePosition.clamped()
        let freeChoices = AppSettings.minimumFreeBytesChoices
        // One of the choices, so the picker shows it: the largest not above the value.
        if !freeChoices.contains(s.minimumFreeBytes) {
            s.minimumFreeBytes = freeChoices.last { $0 <= s.minimumFreeBytes } ?? freeChoices[0]
        }
        if let path = s.recordingsFolderPath, path.isEmpty || !path.hasPrefix("/") { s.recordingsFolderPath = nil }
        let sizes = AppSettings.keystrokeFontSizes
        s.keystrokeFontSize = min(max(s.keystrokeFontSize, sizes.lowerBound), sizes.upperBound)
        s.drawTools = s.drawTools.sanitized()
        if s.penUndoHotkey.validate() != nil { s.penUndoHotkey = PenSettings.defaultUndo }
        let widths = PenSettings.lineWidths
        s.penLineWidth = min(max(s.penLineWidth, widths.lowerBound), widths.upperBound)
        if !PenSettings.clearDelayChoices.contains(s.penClearDelay) { s.penClearDelay = PenSettings.defaultClearDelay }
        return s
    }

    public var retentionPolicy: RetentionPolicy {
        RetentionPolicy(maxAge: TimeInterval(retentionDays) * 86_400, maxTotalBytes: maxStorageBytes)
    }
}

/// Settings saved as one JSON value in UserDefaults.
public final class SettingsStore: @unchecked Sendable {
    public static let key = "CokacRecorder.settings.v1"
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cached: AppSettings

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: SettingsStore.key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            cached = decoded
        } else {
            cached = AppSettings()
        }
    }

    public var settings: AppSettings {
        lock.lock(); defer { lock.unlock() }
        return cached
    }

    public func update(_ change: (inout AppSettings) -> Void) {
        lock.lock()
        var copy = cached
        change(&copy)
        copy = copy.sanitized()
        cached = copy
        lock.unlock()
        if let data = try? JSONEncoder().encode(copy) {
            defaults.set(data, forKey: SettingsStore.key)
        }
    }
}
