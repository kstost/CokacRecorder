import AppKit
import AVFoundation
import Combine
import QuickRecordCore
import ServiceManagement
import SwiftUI

enum SettingsTab: Hashable {
    case general, hotkey, recording, storage
}

/// State behind the settings and onboarding windows.
@MainActor
final class SettingsModel: ObservableObject {
    @Published var selectedTab: SettingsTab = .general
    @Published private(set) var settings: AppSettings
    /// Why a shortcut could not be set or does nothing, per action.
    @Published var hotkeyErrors: [ShortcutAction: String] = [:]
    /// The shortcut being changed, if any: the next key pressed becomes it.
    @Published private(set) var capturingAction: ShortcutAction?
    var isCapturingHotkey: Bool { capturingAction != nil }
    @Published private(set) var usedBytes: Int64 = 0
    @Published private(set) var recordingCount = 0
    /// Where finished recordings go now (the store's folder).
    @Published private(set) var recordingsFolder = URL(fileURLWithPath: "/")
    @Published var recordingsFolderError: String?
    @Published private(set) var hasPermission = false
    @Published private(set) var hasInputMonitoring = false
    @Published private(set) var microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    static let microphoneSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
    /// Read from macOS (SMAppService), never stored by the app, so it always matches
    /// System Settings › General › Login Items.
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published private(set) var launchAtLoginError: String?

    static let inputMonitoringSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!

    let store: SettingsStore
    let coordinator: RecordingCoordinator
    /// One service per shortcut (`ShortcutAction.hotkeyID`).
    let hotkeys: [ShortcutAction: HotkeyService]
    let permission: PermissionService
    let feedback: FeedbackService
    var onHotkeyRegistered: (() -> Void)?

    private var keyMonitor: Any?

    init(store: SettingsStore, coordinator: RecordingCoordinator, hotkeys: [ShortcutAction: HotkeyService],
         permission: PermissionService, feedback: FeedbackService) {
        self.store = store
        self.coordinator = coordinator
        self.hotkeys = hotkeys
        self.permission = permission
        self.feedback = feedback
        self.settings = store.settings
        refreshStorage()
        probePermission()
    }

    static let settingsDidChange = Notification.Name("com.cokac.CokacRecorder.settingsDidChange")

    func update(_ change: (inout AppSettings) -> Void) {
        store.update(change)
        settings = store.settings
        NotificationCenter.default.post(name: Self.settingsDidChange, object: nil)
    }

    /// A two-way binding to one setting.
    func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { self.settings[keyPath: keyPath] },
            set: { newValue in self.update { $0[keyPath: keyPath] = newValue } }
        )
    }

    func refreshStorage() {
        recordingsFolder = coordinator.store.recordingsDirectory
        coordinator.store.pruneMissingFiles()
        usedBytes = coordinator.store.totalBytes
        recordingCount = coordinator.store.items.count
    }

    /// Cheap check for polling: only ever turns the status on.
    func refreshPermission() {
        if permission.preflight { hasPermission = true }
    }

    func refreshLaunchAtLogin() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        launchAtLoginNeedsApproval = status == .requiresApproval
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLogin()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func refreshMicrophone() {
        microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    }

    /// Turning the microphone on asks for the Microphone permission the first time.
    func setRecordsMicrophone(_ on: Bool) {
        update { $0.recordsMicrophone = on }
        if on, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.refreshMicrophone() }
                }
            }
        }
        refreshMicrophone()
    }

    func refreshInputMonitoring() {
        hasInputMonitoring = CGPreflightListenEventAccess()
    }

    /// Turning the key display on asks for Input Monitoring (the system prompt the first time).
    func setShowsKeystrokes(_ on: Bool) {
        update { $0.showsKeystrokes = on }
        if on, !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
        }
        refreshInputMonitoring()
    }

    /// The real check through ScreenCaptureKit.
    func probePermission() {
        Task { hasPermission = await permission.probe() }
    }

    // MARK: Recordings folder

    /// A folder was chosen in settings, but recordings go to the default folder because
    /// it could not be used at launch (an unplugged drive, a deleted folder).
    var isRecordingsFolderUnavailable: Bool {
        settings.recordingsFolderPath != nil && !coordinator.store.usesCustomDirectory
    }

    /// Asks for a folder and saves new recordings there.
    func chooseRecordingsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = coordinator.store.recordingsDirectory
        panel.prompt = L(ko: "선택", en: "Choose", ja: "選択", zh: "选择")
        panel.message = L(ko: "새 녹화를 저장할 폴더를 고르세요.", en: "Choose the folder for new recordings.", ja: "新しい録画を保存するフォルダを選んでください。", zh: "请选择保存新录制的文件夹。")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setRecordingsFolder(url)
    }

    /// Back to the default folder in Application Support.
    func useDefaultRecordingsFolder() {
        setRecordingsFolder(nil)
    }

    private func setRecordingsFolder(_ url: URL?) {
        do {
            try coordinator.setRecordingsFolder(url)
            update { $0.recordingsFolderPath = url?.standardizedFileURL.path }
            recordingsFolderError = nil
        } catch {
            recordingsFolderError = String(describing: error)
        }
        refreshStorage()
    }

    func applyRetentionNow() {
        coordinator.applyRetention(policy: settings.retentionPolicy)
        refreshStorage()
    }

    /// Deletes every recording that is not pinned and not on the clipboard.
    func deleteUnpinned() {
        let protected = ClipboardProtection.protectedIDs(
            items: coordinator.store.items,
            directory: coordinator.store.recordingsDirectory,
            clipboard: ClipboardService().snapshot(),
            now: Date(),
            grace: 0
        )
        for item in coordinator.store.items where !item.isPinned && !protected.contains(item.id) {
            coordinator.delete(item)
        }
        refreshStorage()
    }

    // MARK: Shortcuts

    /// The service holding the shortcut for `action`.
    private func service(for action: ShortcutAction) -> HotkeyService? { hotkeys[action] }

    func beginHotkeyCapture(for action: ShortcutAction) {
        guard capturingAction == nil else { return }
        hotkeyErrors[action] = nil
        capturingAction = action
        // Every shortcut of the app steps aside, so pressing one is seen here and can be
        // reported as taken instead of doing what it does.
        for service in hotkeys.values { service.suspend() }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            // Pass only Sendable values into the main-actor closure, not the NSEvent.
            let keyCode = event.keyCode
            let flags = event.modifierFlags
            MainActor.assumeIsolated {
                self.captured(keyCode: keyCode, modifierFlags: flags)
            }
            return nil
        }
    }

    func cancelHotkeyCapture() {
        endCapture()
    }

    private func captured(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        guard let action = capturingAction else { return }
        let flags = modifierFlags.intersection(.deviceIndependentFlagsMask)
        if keyCode == UInt16(KeyCombo.Key.escape), flags.intersection([.command, .control, .option, .shift]).isEmpty {
            cancelHotkeyCapture()
            return
        }
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= KeyCombo.Modifier.command }
        if flags.contains(.shift) { modifiers |= KeyCombo.Modifier.shift }
        if flags.contains(.option) { modifiers |= KeyCombo.Modifier.option }
        if flags.contains(.control) { modifiers |= KeyCombo.Modifier.control }
        let combo = KeyCombo(keyCode: UInt32(keyCode), modifiers: modifiers)

        if let problem = combo.validate() {
            hotkeyErrors[action] = problem.userMessage
            return  // keep capturing
        }
        if let taken = takenMessage(for: combo, except: action) {
            hotkeyErrors[action] = taken
            return  // keep capturing
        }
        endCapture()
        setHotkey(combo, for: action)
    }

    /// Why `combo` can't be `action`'s shortcut: another shortcut of the app, or the
    /// drawing undo (Settings › Draw on screen), already uses it.
    private func takenMessage(for combo: KeyCombo, except action: ShortcutAction) -> String? {
        if let other = settings.action(using: combo, except: action) { return other.takenMessage }
        if settings.penUndoUses(combo) { return PenSettings.undoTakenMessage }
        return nil
    }

    /// Makes `combo` the shortcut for `action`. A turned-off one is only stored.
    func setHotkey(_ combo: KeyCombo, for action: ShortcutAction) {
        if let taken = takenMessage(for: combo, except: action) {
            hotkeyErrors[action] = taken
            return
        }
        guard settings.isEnabled(action), let service = service(for: action) else {
            update { $0.setCombo(combo, for: action) }
            hotkeyErrors[action] = nil
            return
        }
        do {
            try service.register(combo)
            update { $0.setCombo(combo, for: action) }
            hotkeyErrors[action] = nil
            if action == .toggleRecording { onHotkeyRegistered?() }
        } catch {
            // The previous shortcut stays registered (HotkeyService restores it).
            hotkeyErrors[action] = error.localizedDescription
            if service.current == nil { service.resume() }
        }
    }

    /// Turns a shortcut other than recording's on or off.
    func setHotkeyEnabled(_ on: Bool, for action: ShortcutAction) {
        guard action.canBeTurnedOff, let service = service(for: action) else { return }
        hotkeyErrors[action] = nil
        if on {
            do {
                try service.register(settings.combo(for: action))
            } catch {
                // Kept on, so it is tried again at the next launch; the error says why it
                // does nothing now (most often another app holds the combination).
                hotkeyErrors[action] = error.localizedDescription
            }
        } else {
            service.unregister()
        }
        update { $0.setEnabled(on, for: action) }
    }

    private func endCapture() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        capturingAction = nil
        for service in hotkeys.values { service.resume() }
    }
}

