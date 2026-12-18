import AppKit
import QuickRecordCore
import SwiftUI

/// Settings in four sections: General / Shortcut / Recording / Storage (PRD 4.3).
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            GeneralSettings(model: model)
                .tabItem { Label(L(ko: "일반", en: "General", ja: "一般", zh: "通用"), systemImage: "gearshape") }
                .tag(SettingsTab.general)
            HotkeySettings(model: model)
                .tabItem { Label(L(ko: "단축키", en: "Shortcut", ja: "ショートカット", zh: "快捷键"), systemImage: "keyboard") }
                .tag(SettingsTab.hotkey)
            RecordingSettings(model: model)
                .tabItem { Label(L(ko: "녹화", en: "Recording", ja: "録画", zh: "录制"), systemImage: "record.circle") }
                .tag(SettingsTab.recording)
            StorageSettings(model: model)
                .tabItem { Label(L(ko: "저장소", en: "Storage", ja: "ストレージ", zh: "存储"), systemImage: "internaldrive") }
                .tag(SettingsTab.storage)
        }
        .frame(width: 520, height: 400)
        .padding()
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Toggle(L(ko: "녹화가 끝나면 클립보드에 자동 복사", en: "Copy to the clipboard when a recording ends", ja: "録画終了時にクリップボードへ自動コピー", zh: "录制结束时自动复制到剪贴板"), isOn: model.binding(\.autoCopy))
                Text(L(ko: "켜 두면 녹화를 마칠 때마다 기존 클립보드 내용이 영상 파일로 바뀝니다. 녹화에 실패하면 클립보드는 바꾸지 않습니다. Universal Clipboard를 사용 중이면 복사한 파일 정보가 같은 Apple 계정의 다른 기기로 전달될 수 있습니다.", en: "When on, every finished recording replaces the clipboard with the video file. A failed recording leaves the clipboard alone. With Universal Clipboard, the copied file may reach your other devices on the same Apple Account.", ja: "オンにすると、録画が終わるたびにクリップボードの内容が動画ファイルに置き換わります。録画に失敗した場合は変更しません。ユニバーサルクリップボードを使用している場合、コピーしたファイルが同じApple Accountの他のデバイスに渡ることがあります。", zh: "开启后，每次录制结束都会用视频文件替换剪贴板内容。录制失败时不会更改剪贴板。如果使用通用剪贴板，复制的文件可能会传到同一 Apple 账户的其他设备。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L(ko: "알림", en: "Notifications", ja: "通知", zh: "通知")) {
                Toggle(L(ko: "효과음 재생", en: "Play sounds", ja: "効果音を再生", zh: "播放音效"), isOn: model.binding(\.playsSound))
                Toggle(L(ko: "완료 알림 표시", en: "Show a notification when done", ja: "完了時に通知を表示", zh: "完成时显示通知"), isOn: Binding(
                    get: { model.settings.showsNotification },
                    set: { on in
                        model.update { $0.showsNotification = on }
                        if on { model.feedback.requestNotificationPermission() }
                    }
                ))
                Toggle(L(ko: "메뉴바에 녹화 경과 시간 표시", en: "Show elapsed time in the menu bar", ja: "メニューバーに経過時間を表示", zh: "在菜单栏显示已录制时间"), isOn: model.binding(\.showsElapsedTime))
                Toggle(L(ko: "메뉴바에 녹화 중인 영상 크기 표시", en: "Show the recording's size in the menu bar", ja: "メニューバーに録画中のファイルサイズを表示", zh: "在菜单栏显示录制中的文件大小"), isOn: model.binding(\.showsRecordedSize))
                Text(L(ko: "켜면 녹화 중 아이콘이 넓어집니다. 메뉴바가 가득 차 있으면 macOS가 넓어진 아이콘을 숨길 수 있습니다. 경과 시간과 크기는 메뉴를 열면 항상 볼 수 있습니다.", en: "When on, the icon gets wider while recording. On a full menu bar, macOS may hide the wider icon. The elapsed time and size are always shown when you open the menu.", ja: "オンにすると録画中のアイコンが横に広がります。メニューバーがいっぱいの場合、macOSが広がったアイコンを隠すことがあります。経過時間とサイズはメニューを開けばいつでも確認できます。", zh: "开启后，录制时图标会变宽。菜单栏已满时，macOS 可能会隐藏变宽的图标。打开菜单即可随时查看已录制时间和大小。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(L(ko: "녹화 중에는 메뉴바 아이콘이 빨간색으로 표시됩니다.", en: "While recording, the menu bar icon turns red.", ja: "録画中はメニューバーのアイコンが赤く表示されます。", zh: "录制时，菜单栏图标显示为红色。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section(L(ko: "시작", en: "Startup", ja: "起動", zh: "启动")) {
                Toggle(L(ko: "로그인 시 자동 실행", en: "Open at login", ja: "ログイン時に起動", zh: "登录时打开"), isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Text(L(ko: "Mac을 켜거나 다시 시작해 로그인하면 CokacRecorder가 메뉴바에 자동으로 나타납니다. 시스템 설정 › 일반 › 로그인 항목에서도 켜고 끌 수 있습니다.",
                       en: "CokacRecorder appears in the menu bar by itself when you log in after starting or restarting the Mac. You can also turn this on or off in System Settings › General › Login Items.",
                       ja: "Macを起動または再起動してログインすると、CokacRecorderが自動でメニューバーに表示されます。システム設定 › 一般 › ログイン項目でもオン/オフできます。",
                       zh: "开机或重启 Mac 并登录后，CokacRecorder 会自动出现在菜单栏。也可以在“系统设置 › 通用 › 登录项”中开启或关闭。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.launchAtLoginNeedsApproval {
                    HStack {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(L(ko: "시스템 설정에서 허용해야 합니다", en: "Needs your approval in System Settings", ja: "システム設定での許可が必要です", zh: "需要在系统设置中允许"))
                        Spacer()
                        Button(L(ko: "로그인 항목 열기", en: "Open Login Items", ja: "ログイン項目を開く", zh: "打开登录项")) {
                            model.openLoginItemsSettings()
                        }
                    }
                }
                if let error = model.launchAtLoginError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section(L(ko: "권한", en: "Permissions", ja: "許可", zh: "权限")) {
                HStack {
                    Image(systemName: model.hasPermission ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(model.hasPermission ? .green : .red)
                        .accessibilityHidden(true)
                    Text(model.hasPermission ? L(ko: "화면 녹화 권한 허용됨", en: "Screen Recording allowed", ja: "画面収録を許可済み", zh: "已允许录屏") : L(ko: "화면 녹화 권한 없음", en: "No Screen Recording permission", ja: "画面収録の許可なし", zh: "没有录屏权限"))
                    Spacer()
                    Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) { model.permission.openSystemSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.probePermission()
            model.refreshLaunchAtLogin()
        }
    }
}

private struct HotkeySettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                ShortcutRow(model: model, action: .toggleRecording)
            }
            Section {
                ShortcutRow(model: model, action: .openFolder)
                ShortcutRow(model: model, action: .copyLast)
            }
            PenSettingsSection(model: model)
            Section {
                Text(L(ko: "어느 앱을 사용하는 중에도 동작하며, 손쉬운 사용이나 입력 모니터링 권한은 필요하지 않습니다. 녹화 단축키는 같은 키로 녹화를 시작하고 종료합니다. 녹화 폴더 열기는 가장 최근 영상을 선택한 채 Finder를 열고, 마지막 영상 복사는 그 영상을 클립보드에 다시 복사합니다. 단축키는 ⌘ 또는 ⌃를 포함해야 하고(F1–F20은 단독 사용 가능), 서로 겹칠 수 없습니다. 변경 중 Esc를 누르면 취소됩니다.",
                       en: "They work while you use any app, without Accessibility or Input Monitoring permission. The recording shortcut starts and stops recording with the same keys. Open recordings folder opens Finder with the newest recording selected, and Copy last video copies it to the clipboard again. A shortcut must include ⌘ or ⌃ (F1–F20 work alone), and no two can be the same. Press Esc while changing to cancel.",
                       ja: "どのアプリを使用中でも動作し、アクセシビリティや入力監視の許可は不要です。録画のショートカットは同じキーで録画を開始・停止します。録画フォルダを開くは最新の録画を選択した状態でFinderを開き、最後の動画をコピーはその動画をもう一度クリップボードにコピーします。ショートカットには⌘または⌃を含める必要があり（F1〜F20は単独可）、互いに重複できません。変更中にEscを押すとキャンセルされます。",
                       zh: "使用任何应用时都有效，且无需辅助功能或输入监控权限。录制快捷键用同一组按键开始和停止录制。“打开录制文件夹”会打开访达并选中最新的录制，“复制最近的视频”会将其再次复制到剪贴板。快捷键必须包含 ⌘ 或 ⌃（F1–F20 可单独使用），且不能互相重复。更改时按 Esc 取消。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .onDisappear { if model.isCapturingHotkey { model.cancelHotkeyCapture() } }
    }
}

/// Draw on screen while recording: on/off, each tool's keys and colour, the undo
/// shortcut, the laser and numbers, width, and when drawings go away.
private struct PenSettingsSection: View {
    @ObservedObject var model: SettingsModel
    @State private var conflict: String?
    @State private var capturingUndo = false
    @State private var undoError: String?
    @State private var undoMonitor: Any?
    @State private var capturingTool: DrawTool?
    @State private var toolMonitor: Any?
    @State private var toolError: String?
    /// While capturing: every key held so far, and what is held right now.
    @State private var capturePeak: UInt32 = 0
    @State private var captureLive: UInt32 = 0

    private var s: AppSettings { model.settings }

    private func conflictText(_ tool: DrawTool, _ other: DrawTool, _ keys: String) -> String {
        L(ko: "\(keys)는 이미 ‘\(other.title)’에 쓰고 있어서 ‘\(tool.title)’에 쓸 수 없습니다.",
          en: "\(keys) is already used for ‘\(other.title)’, so it can't be used for ‘\(tool.title)’.",
          ja: "\(keys)はすでに「\(other.title)」に使われているため、「\(tool.title)」には使えません。",
          zh: "\(keys) 已用于“\(other.title)”，不能用于“\(tool.title)”。")
    }

    private func enabledBinding(_ tool: DrawTool) -> Binding<Bool> {
        Binding(
            get: { model.settings.drawTools[tool].enabled },
            set: { on in
                let keys = model.settings.drawTools
                if on, let other = keys.conflict(with: keys[tool].modifiers, except: tool) {
                    conflict = conflictText(tool, other, PenSettings.symbols(keys[tool].modifiers))
                    return
                }
                conflict = nil
                model.update { $0.drawTools[tool].enabled = on }
            }
        )
    }

    /// The tool's keys, or while capturing the keys held now (a prompt when none).
    private func toolKeyText(_ tool: DrawTool) -> String {
        guard capturingTool == tool else { return PenSettings.symbols(s.drawTools[tool].modifiers) }
        let shown = captureLive != 0 ? captureLive : capturePeak
        return shown != 0 ? PenSettings.symbols(shown)
            : L(ko: "키를 눌렀다 떼세요…", en: "Press and release…", ja: "キーを押して離す…", zh: "按下后松开…")
    }

    // MARK: Tool key capture
    // Change… then press the keys and let go: the most keys held at once become the
    // tool's keys. Only ⌃⌥⇧⌘ count, since a held letter would type into the app below.

    private static func modifiers(of flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.command) { modifiers |= KeyCombo.Modifier.command }
        if flags.contains(.shift) { modifiers |= KeyCombo.Modifier.shift }
        if flags.contains(.option) { modifiers |= KeyCombo.Modifier.option }
        if flags.contains(.control) { modifiers |= KeyCombo.Modifier.control }
        return modifiers
    }

    private func beginToolCapture(_ tool: DrawTool) {
        endUndoCapture()
        endToolCapture()
        conflict = nil
        toolError = nil
        capturePeak = 0
        captureLive = 0
        capturingTool = tool
        toolMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            let type = event.type
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            MainActor.assumeIsolated { capturedTool(type: type, keyCode: keyCode, flags: flags) }
            return nil
        }
    }

    private func endToolCapture() {
        if let toolMonitor { NSEvent.removeMonitor(toolMonitor) }
        toolMonitor = nil
        capturingTool = nil
        capturePeak = 0
        captureLive = 0
    }

    private func capturedTool(type: NSEvent.EventType, keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        guard let tool = capturingTool else { return }
        let held = Self.modifiers(of: flags)
        if type == .keyDown {
            if keyCode == UInt16(KeyCombo.Key.escape), held == 0 {
                toolError = nil
                endToolCapture()
            } else {
                toolError = L(ko: "그리기 키는 ⌃ ⌥ ⇧ ⌘ 조합만 쓸 수 있어요. 글자 키는 누르고 있으면 아래 앱에 입력되기 때문이에요.",
                              en: "Drawing keys can only be ⌃ ⌥ ⇧ ⌘. A held letter key would type into the app below.",
                              ja: "描画キーは ⌃ ⌥ ⇧ ⌘ の組み合わせだけ使えます。文字キーは押している間、下のアプリに入力されてしまうためです。",
                              zh: "绘制按键只能是 ⌃ ⌥ ⇧ ⌘ 的组合。按住字母键会输入到下方的应用中。")
            }
            return
        }
        captureLive = held
        capturePeak |= held
        guard held == 0, capturePeak != 0 else { return }
        // All keys let go: take what was held.
        let mods = capturePeak
        capturePeak = 0
        let keys = model.settings.drawTools
        if keys[tool].enabled, let other = keys.conflict(with: mods, except: tool) {
            conflict = conflictText(tool, other, PenSettings.symbols(mods))
            return // keep listening for another try
        }
        conflict = nil
        toolError = nil
        endToolCapture()
        model.update { $0.drawTools[tool].modifiers = mods }
    }

    private func colorBinding(_ tool: DrawTool) -> Binding<Color> {
        Binding(
            get: {
                let c = model.settings.drawTools.color(of: tool)
                return Color(red: c.red, green: c.green, blue: c.blue)
            },
            set: { color in
                guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return }
                let hex = RGBColor(red: Double(ns.redComponent), green: Double(ns.greenComponent), blue: Double(ns.blueComponent)).hex
                guard hex != model.settings.drawTools[tool].color else { return }
                model.update { $0.drawTools[tool].color = hex }
            }
        )
    }

    private var lineWidth: Binding<Double> {
        Binding(
            get: { Double(model.settings.penLineWidth) },
            set: { value in
                let width = Int(value.rounded())
                guard width != model.settings.penLineWidth else { return }
                model.update { $0.penLineWidth = width }
            }
        )
    }

    private var isDefault: Bool {
        s.drawTools == .defaults && s.penUndoHotkey == PenSettings.defaultUndo && s.penLaser && !s.penNumbering
            && s.penLineWidth == PenSettings.defaultLineWidth && s.penClearDelay == PenSettings.defaultClearDelay
    }

    /// Every enabled tool's keys, "⌃⌥⌘ · ⇧⌘ · …": the combinations drawing takes from
    /// clicks in other apps while recording.
    private var takenKeys: String {
        DrawTool.allCases.filter { s.drawTools[$0].enabled }
            .map { PenSettings.symbols(s.drawTools[$0].modifiers) }
            .joined(separator: " · ")
    }

    private var singleKeyTools: [DrawTool] {
        DrawTool.allCases.filter { s.drawTools[$0].enabled && s.drawTools[$0].modifiers.nonzeroBitCount == 1 }
    }

    // MARK: Undo shortcut capture

    private func beginUndoCapture() {
        endToolCapture()
        undoError = nil
        capturingUndo = true
        undoMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let keyCode = event.keyCode
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            MainActor.assumeIsolated { capturedUndo(keyCode: keyCode, flags: flags) }
            return nil
        }
    }

    private func endUndoCapture() {
        if let undoMonitor { NSEvent.removeMonitor(undoMonitor) }
        undoMonitor = nil
        capturingUndo = false
    }

    private func capturedUndo(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        if keyCode == UInt16(KeyCombo.Key.escape), flags.intersection([.command, .control, .option, .shift]).isEmpty {
            endUndoCapture()
            return
        }
        let combo = KeyCombo(keyCode: UInt32(keyCode), modifiers: Self.modifiers(of: flags))
        if let problem = combo.validate() {
            undoError = problem.userMessage
            return // keep capturing
        }
        if let other = ShortcutAction.allCases.first(where: { model.settings.combo(for: $0).normalized == combo.normalized }) {
            undoError = other.takenMessage
            return
        }
        undoError = nil
        endUndoCapture()
        model.update { $0.penUndoHotkey = combo }
    }

    var body: some View {
        Section(L(ko: "화면에 그리기 (녹화 중)", en: "Draw on screen (while recording)", ja: "画面に描く（録画中）", zh: "在屏幕上绘制（录制时）")) {
            Toggle(L(ko: "키를 누른 채 드래그해서 그리기", en: "Hold keys and drag to draw", ja: "キーを押したままドラッグして描く", zh: "按住按键拖动来绘制"), isOn: model.binding(\.penEnabled))
            if s.penEnabled {
                ForEach(DrawTool.allCases, id: \.self) { tool in
                    HStack {
                        Toggle(tool.title, isOn: enabledBinding(tool))
                        Spacer()
                        if tool.usesColor {
                            ColorPicker("", selection: colorBinding(tool), supportsOpacity: false)
                                .labelsHidden()
                                .help(L(ko: "\(tool.title) 색", en: "\(tool.title) colour", ja: "\(tool.title)の色", zh: "\(tool.title)颜色"))
                        }
                        HStack {
                            Text(toolKeyText(tool))
                                .font(.system(.body, design: .monospaced))
                                .frame(minWidth: 64)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(capturingTool == tool ? 0.3 : 0.15)))
                            if capturingTool == tool {
                                Button(L(ko: "취소", en: "Cancel", ja: "キャンセル", zh: "取消")) { toolError = nil; conflict = nil; endToolCapture() }
                            } else {
                                Button(L(ko: "변경…", en: "Change…", ja: "変更…", zh: "更改…")) { beginToolCapture(tool) }
                            }
                        }
                        .disabled(!s.drawTools[tool].enabled)
                    }
                }
                if let conflict {
                    Label(conflict, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let toolError {
                    Label(toolError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LabeledContent(L(ko: "마지막 그림 지우기", en: "Undo last drawing", ja: "最後の描画を取り消す", zh: "撤销上一个绘制")) {
                    HStack {
                        Text(capturingUndo ? L(ko: "새 단축키를 누르세요…", en: "Press the new shortcut…", ja: "新しいショートカットを押してください…", zh: "请按下新快捷键…") : s.penUndoHotkey.displayString)
                            .font(.system(.body, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                        if capturingUndo {
                            Button(L(ko: "취소", en: "Cancel", ja: "キャンセル", zh: "取消")) { endUndoCapture() }
                        } else {
                            Button(L(ko: "변경…", en: "Change…", ja: "変更…", zh: "更改…")) { beginUndoCapture() }
                        }
                    }
                }
                if let undoError {
                    Label(undoError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(L(ko: "레이저 포인터: 자유 펜 키를 누른 채 클릭 없이 움직이기", en: "Laser pointer: hold the pen's keys and move without clicking", ja: "レーザーポインター: フリーペンのキーを押したままクリックせずに動かす", zh: "激光笔：按住自由画笔的按键，不点按直接移动"), isOn: model.binding(\.penLaser))
                Toggle(L(ko: "그린 순서대로 ①②③ 번호 붙이기", en: "Number drawings ①②③ in order", ja: "描いた順に①②③と番号を付ける", zh: "按绘制顺序标注 ①②③"), isOn: model.binding(\.penNumbering))
                LabeledContent(L(ko: "굵기", en: "Width", ja: "太さ", zh: "粗细")) {
                    HStack {
                        Slider(value: lineWidth, in: Double(PenSettings.lineWidths.lowerBound)...Double(PenSettings.lineWidths.upperBound), step: 1)
                        Text("\(s.penLineWidth) pt")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                Picker(L(ko: "지우기", en: "Clear", ja: "消去", zh: "清除"), selection: model.binding(\.penClearDelay)) {
                    ForEach(PenSettings.clearDelayChoices, id: \.self) { Text(PenSettings.clearDelayTitle($0)).tag($0) }
                }
                Text(L(ko: "녹화 중에 도구의 키를 누른 채 드래그하면 그 도구로 그려집니다. 밑줄·형광펜은 누른 높이에서 가로로 곧게, 사각형·동그라미는 누른 곳부터 놓은 곳까지, 화살표는 놓은 쪽에 머리가 붙고 가로·세로·대각선 근처면 반듯하게 맞춰집니다. 스포트라이트는 그린 칸 바깥을 어둡게 하고, 여러 칸을 함께 그릴 수 있습니다. 키를 누르고 있는 동안 아래 앱은 클릭·드래그되지 않습니다(폴더가 움직이지 않음). 키 입력 표시를 켜 두었다면 그리는 키도 누르는 즉시 표시됩니다. 짧은 클릭은 그림으로 남지 않습니다. 정확히 그 키 조합일 때만 동작합니다. 그린 것은 지우기 시간이 지나면 오래된 것부터 사라지고, 스크롤하거나 다른 앱·데스크톱으로 넘어가면 바로 사라집니다. 그린 것이 남아 있는 동안 지우기 단축키는 다른 앱에 가지 않습니다. 화면 확대 키(기본 ⌃⌥)를 누른 채 휠을 위로 굴리거나 트랙패드를 벌리면 포인터를 중심으로 화면 전체가 부드럽게 커지고, 아래로 굴리면 작아지며, 클릭하면 원래 크기로 돌아옵니다. 키를 떼면 확대된 화면이 그 자리에 멈춰 그 위에 그릴 수 있고, 키를 누른 채 마우스를 움직일 때만 화면이 따라 움직입니다. 확대된 동안 키를 짧게 누르면(또는 가만히 누르고 있으면) 포인터가 가리키는 곳이 화면 가운데로 부드럽게 옮겨지고, 옮겨지는 중에 다시 누르면 그때 포인터가 있는 곳으로 끊김 없이 방향을 바꿉니다. 포인터는 그동안에도 자유롭게 움직입니다. 확대된 화면은 영상에도 그대로 찍힙니다. 확대된 동안 그냥 클릭하면 아래 앱에 가지 않고 원래 크기로 돌아갑니다. 권한은 더 필요하지 않습니다.",
                       en: "While recording, hold a tool's keys and drag to draw with it. Underline and highlighter run level from where you press, rectangle and ellipse span from the press to the release, and an arrow points where you release, snapping to level, upright or diagonal when close. Spotlight darkens everything outside its box, and several boxes can be drawn together. While the keys are held the app underneath is not clicked or dragged (folders don't move). With the key display on, the drawing keys show the moment they are pressed, like any other. A short click leaves nothing. Only the exact keys count. Drawings go oldest first after the clear delay, and at once when you scroll or switch to another app or desktop. While drawings are on screen the undo shortcut doesn't reach other apps. Hold the zoom keys (⌃⌥ by default) and roll the wheel up or spread two fingers to zoom the whole screen in smoothly around the pointer, roll down to zoom out, and click to go back to normal size. Let go of the keys and the zoomed view stays still so you can draw on it; it moves only while you hold the keys and move the mouse. While zoomed, a tap of the keys (or holding them still) glides what the pointer is on to the middle, and another tap on the way turns it smoothly toward wherever the pointer is then. The pointer stays free all along. The video zooms with the screen. While zoomed, a plain click doesn't reach the app underneath: it goes back to normal size. No extra permission is needed.",
                       ja: "録画中にツールのキーを押したままドラッグすると、そのツールで描けます。下線と蛍光ペンは押した高さで水平に、四角形と楕円は押した位置から離した位置まで、矢印は離した側に先端が付き、水平・垂直・斜めに近いとまっすぐ揃います。スポットライトは囲んだ外側を暗くし、複数の枠を同時に描けます。キーを押している間、下のアプリはクリック・ドラッグされません（フォルダは動きません）。キー入力表示がオンなら、描画用のキーも押した瞬間に表示されます。短いクリックは描画に残りません。キーの組み合わせが完全に一致したときだけ動作します。描いたものは消去時間が過ぎると古い順に消え、スクロールしたり別のアプリやデスクトップに移ったりするとすぐ消えます。描いたものが残っている間、取り消しのショートカットは他のアプリに送られません。画面拡大のキー（デフォルトは⌃⌥）を押したままホイールを上に回すかトラックパッドを広げると、ポインタを中心に画面全体がなめらかに拡大し、下に回すと縮小、クリックすると元の大きさに戻ります。キーを離すと拡大した画面はその場で止まり、その上に描けます。キーを押したままマウスを動かしたときだけ画面が動きます。拡大中にキーを短く押す（または動かさずに押し続ける）と、ポインタが指している所が画面の中央へなめらかに移動し、移動中にもう一度押すと、そのときポインタがある所へ途切れずに向きを変えます。ポインタはその間も自由に動かせます。拡大した画面はそのまま録画されます。拡大中に普通にクリックすると、下のアプリには届かず元の大きさに戻ります。追加の許可は不要です。",
                       zh: "录制时按住某工具的按键并拖动，即用该工具绘制。下划线和荧光笔从按下的高度水平延伸，矩形和椭圆从按下处到松开处，箭头的头部在松开的一端，接近水平、垂直或对角线时会自动对齐。聚光灯会让框外区域变暗，可以同时画多个框。按住按键期间，下方的应用不会被点击或拖动（文件夹不会移动）。如果开启了按键显示，绘制用的按键也会在按下的瞬间显示。短暂点按不会留下绘制。仅在按键组合完全一致时生效。绘制内容会在清除时间后从最早的开始消失，滚动或切换到其他应用、桌面时立即消失。绘制内容仍在屏幕上时，撤销快捷键不会传给其他应用。按住屏幕放大的按键（默认 ⌃⌥）向上滚动滚轮或在触控板上张开双指，整个屏幕会以指针为中心平滑放大，向下滚动则缩小，点按即恢复原始大小。松开按键后放大的画面会停在原处，可以在上面绘制；只有按住按键移动鼠标时画面才会移动。放大时轻按一下按键（或按住不动），指针所指之处会平滑地移到屏幕中央；移动途中再按一下，会不间断地转向当时指针所在之处。其间指针可以自由移动。放大的画面会照样录进视频。放大时直接点按不会传到下面的应用，而是恢复原始大小。无需额外权限。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !takenKeys.isEmpty {
                    Label(L(ko: "녹화 중에는 \(takenKeys)를 누른 채 하는 클릭·드래그가 아래 앱에 가지 않고 그리기(또는 확대)로 바뀝니다. 브라우저에서 ⇧⌘-클릭으로 링크를 새 탭에 열거나 Finder에서 ⌥⌘-드래그로 별칭을 만드는 것처럼 평소 쓰는 조합이 있다면 그 도구의 키를 바꾸거나 끄세요.",
                            en: "While recording, clicks and drags with \(takenKeys) held don't reach the app underneath: they draw (or zoom). If you use one of these for something else, such as ⇧⌘-click to open a link in a new tab or ⌥⌘-drag to make an alias in Finder, change that tool's keys or turn it off.",
                            ja: "録画中は \(takenKeys) を押したままのクリック・ドラッグが下のアプリに届かず、描画（または拡大）になります。ブラウザで⇧⌘クリックでリンクを新しいタブで開く、Finderで⌥⌘ドラッグでエイリアスを作るなど、普段使う組み合わせがあれば、そのツールのキーを変えるかオフにしてください。",
                            zh: "录制时按住 \(takenKeys) 进行的点按和拖动不会传给下方的应用，而是变成绘制（或放大）。如果你平时会用这些组合（例如在浏览器中 ⇧⌘-点按在新标签页打开链接，或在访达中 ⌥⌘-拖动制作替身），请更改该工具的按键或将其关闭。"),
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !singleKeyTools.isEmpty {
                    let names = singleKeyTools.map { "\($0.title)(\(PenSettings.symbols(s.drawTools[$0].modifiers)))" }.joined(separator: ", ")
                    Label(L(ko: "\(names)은 키가 하나라서, 녹화 중에는 그 키를 누른 채 하는 평소 클릭(⇧-클릭, ⌘-클릭 등)도 그리기로 바뀝니다. 필요하면 키를 더하거나 끄세요.",
                            en: "\(names) use a single key, so while recording ordinary clicks with that key held (⇧-click, ⌘-click…) draw too. Add a key or turn the tool off if that gets in the way.",
                            ja: "\(names)はキーが1つなので、録画中はそのキーを押したままの普段のクリック（⇧クリック、⌘クリックなど）も描画になります。必要ならキーを追加するかオフにしてください。",
                            zh: "\(names) 只用一个按键，录制时按住该键的普通点按（⇧-点按、⌘-点按等）也会变成绘制。如有影响，请添加按键或关闭该工具。"),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(L(ko: "기본값으로 되돌리기", en: "Reset to defaults", ja: "デフォルトに戻す", zh: "恢复默认")) {
                    conflict = nil
                    undoError = nil
                    model.update {
                        $0.drawTools = .defaults
                        $0.penUndoHotkey = PenSettings.defaultUndo
                        $0.penLaser = true
                        $0.penNumbering = false
                        $0.penLineWidth = PenSettings.defaultLineWidth
                        $0.penClearDelay = PenSettings.defaultClearDelay
                    }
                }
                .disabled(isDefault)
            }
        }
        .onDisappear { endUndoCapture(); endToolCapture() }
    }
}

/// One shortcut: its keys, Change…, Reset to default, and for the optional ones an on/off
/// switch.
private struct ShortcutRow: View {
    @ObservedObject var model: SettingsModel
    let action: ShortcutAction

    private var combo: KeyCombo { model.settings.combo(for: action) }
    private var isOn: Bool { model.settings.isEnabled(action) }
    private var isCapturing: Bool { model.capturingAction == action }

    var body: some View {
        if action.canBeTurnedOff {
            Toggle(action.title, isOn: Binding(
                get: { isOn },
                set: { model.setHotkeyEnabled($0, for: action) }
            ))
            .disabled(model.isCapturingHotkey)
        }
        LabeledContent(action.canBeTurnedOff ? L(ko: "단축키", en: "Shortcut", ja: "ショートカット", zh: "快捷键") : action.title) {
            HStack {
                Text(isCapturing ? L(ko: "새 단축키를 누르세요…", en: "Press the new shortcut…", ja: "新しいショートカットを押してください…", zh: "请按下新快捷键…") : combo.displayString)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(isOn ? HierarchicalShapeStyle.primary : HierarchicalShapeStyle.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                    .accessibilityLabel(L(ko: "\(action.title) 단축키 \(combo.displayString)", en: "\(action.title) shortcut \(combo.displayString)", ja: "\(action.title)のショートカット \(combo.displayString)", zh: "\(action.title)快捷键 \(combo.displayString)"))
                if isCapturing {
                    Button(L(ko: "취소", en: "Cancel", ja: "キャンセル", zh: "取消")) { model.cancelHotkeyCapture() }
                } else {
                    Button(L(ko: "변경…", en: "Change…", ja: "変更…", zh: "更改…")) { model.beginHotkeyCapture(for: action) }
                        .disabled(model.isCapturingHotkey)
                }
            }
        }
        if let error = model.hotkeyErrors[action] {
            Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        Button(L(ko: "기본값(\(action.defaultCombo.displayString))으로 되돌리기", en: "Reset to default (\(action.defaultCombo.displayString))", ja: "デフォルト（\(action.defaultCombo.displayString)）に戻す", zh: "恢复默认（\(action.defaultCombo.displayString)）")) {
            model.setHotkey(action.defaultCombo, for: action)
        }
        .disabled(combo == action.defaultCombo || model.isCapturingHotkey)
    }
}

private struct RecordingSettings: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section {
                Picker(L(ko: "해상도", en: "Resolution", ja: "解像度", zh: "分辨率"), selection: model.binding(\.resolution)) {
                    ForEach(ResolutionPreset.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(L(ko: "화면 비율을 유지한 채 선택한 크기 안에 맞춥니다. 세로 모니터는 상자를 세로로 돌려 적용하며, 원본보다 크게 늘리지 않습니다. H.264를 쓸 때는 ‘원본’도 4096×2304를 넘지 않습니다.", en: "Fits the chosen size while keeping the screen's aspect ratio. Portrait displays use the size turned upright, and nothing is scaled up beyond the original. With H.264, ‘Original’ also stays within 4096×2304.", ja: "画面の縦横比を保ったまま、選択したサイズに収めます。縦向きのディスプレイではサイズを縦にして適用し、元より大きくは拡大しません。H.264では「オリジナル」も4096×2304を超えません。", zh: "保持屏幕宽高比，缩放到所选尺寸以内。竖屏显示器会按竖向尺寸处理，且不会放大到超过原始尺寸。使用 H.264 时，“原始尺寸”也不超过 4096×2304。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(L(ko: "코덱", en: "Codec", ja: "コーデック", zh: "编码"), selection: model.binding(\.videoCodec)) {
                    ForEach(VideoCodec.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Text(L(ko: "H.264는 거의 모든 곳에서 재생됩니다. HEVC는 일부 앱·브라우저·Windows에서 재생되지 않을 수 있고, 녹화 방식상 macOS가 화질을 정하기 때문에 파일이 더 작아지지도 않습니다. HEVC는 원본 해상도가 4096×2304보다 클 때 그대로 녹화하려는 경우에 고르세요.",
                       en: "H.264 plays almost everywhere. HEVC may not play in some apps, browsers or on Windows, and because macOS sets the quality when recording, its files are not smaller either. Choose HEVC to record an original resolution above 4096×2304 as it is.",
                       ja: "H.264はほぼどこでも再生できます。HEVCは一部のアプリ・ブラウザ・Windowsで再生できない場合があり、録画の仕組み上macOSが画質を決めるため、ファイルが小さくなるわけでもありません。4096×2304を超える元の解像度のまま録画したい場合にHEVCを選んでください。",
                       zh: "H.264 几乎在任何地方都能播放。HEVC 在部分应用、浏览器或 Windows 上可能无法播放，而且由于录制时由 macOS 决定画质，文件也不会更小。如需按原始分辨率录制超过 4096×2304 的画面，请选择 HEVC。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(L(ko: "프레임 레이트", en: "Frame rate", ja: "フレームレート", zh: "帧率"), selection: model.binding(\.framesPerSecond)) {
                    ForEach(AppSettings.supportedFrameRates, id: \.self) { Text("\($0) fps").tag($0) }
                }
                Toggle(L(ko: "마우스 커서 표시", en: "Show the mouse pointer", ja: "マウスポインタを表示", zh: "显示鼠标指针"), isOn: model.binding(\.showsCursor))
                Toggle(L(ko: "마우스·트랙패드 동작 표시", en: "Show mouse and trackpad gestures", ja: "マウスとトラックパッドの操作を表示", zh: "显示鼠标和触控板操作"), isOn: model.binding(\.showsMouseClicks))
                    .disabled(!model.settings.showsCursor)
                Text(L(ko: "녹화 중 마우스와 트랙패드 동작을 영상에 표시합니다. 누르면 원이 탄력 있게 줄어들며 파문이 퍼지고(더블·트리플 클릭은 2·3겹), 드래그하면 커서 쪽이 굵은 꼬리와 지나온 경로가 남으며, 놓은 곳에는 초록 링과 방향 화살표가 나타납니다. 스크롤, 확대·축소, 회전, 스마트 줌, 스와이프, 포스 클릭도 커서 아래에 표시됩니다. 누를 때는 노란색, 드래그는 파란색, 놓은 곳은 초록색, 그 밖의 동작은 보라색이며, 옆에 Click · Drag · Drop · Scroll ↓처럼 글자로 무엇을 했는지 표시됩니다. 커서 표시가 켜져 있을 때만 적용됩니다.", en: "Shows what the mouse and trackpad do while recording. A press springs a circle in and sends out a ripple (two or three for a double or triple click); a drag leaves a tail, thick at the cursor, over the path taken; a drop shows a green ring and an arrow pointing the way it went. Scrolling, zooming, rotating, smart zoom, swiping and force clicks show under the pointer too. Pressing is yellow, dragging blue, dropping green and other gestures purple, with a word such as Click, Drag, Drop or Scroll ↓ next to the pointer. Applies only when the pointer is shown.", ja: "録画中のマウスとトラックパッドの操作を表示します。押すと円が弾むように縮んで波紋が広がり（ダブル・トリプルクリックは2重・3重）、ドラッグするとカーソル側が太い尾と通った経路が残り、離した位置には緑の輪と方向を示す矢印が出ます。スクロール、拡大・縮小、回転、スマートズーム、スワイプ、強めのクリックもポインタの下に表示されます。押したときは黄色、ドラッグは青、離した位置は緑、その他の操作は紫で、横に Click · Drag · Drop · Scroll ↓ のように文字で表示されます。ポインタ表示がオンのときのみ有効です。", zh: "录制时显示鼠标和触控板的操作。按下时圆圈带弹性地收缩并扩散波纹（双击、三击为两圈、三圈）；拖动时留下靠近指针一侧较粗的尾迹和经过的路径；松开处出现绿色圆环和指示方向的箭头。滚动、缩放、旋转、智能缩放、轻扫和用力点按也会显示在指针下方。按下为黄色，拖动为蓝色，松开处为绿色，其他操作为紫色，旁边以 Click、Drag、Drop、Scroll ↓ 等文字标注。仅在显示鼠标指针时生效。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L(ko: "소리", en: "Sound", ja: "サウンド", zh: "声音")) {
                Toggle(L(ko: "시스템 소리 녹음", en: "Record system sound", ja: "システムの音を録音", zh: "录制系统声音"), isOn: model.binding(\.recordsSystemAudio))
                Toggle(L(ko: "마이크 녹음", en: "Record the microphone", ja: "マイクを録音", zh: "录制麦克风"), isOn: Binding(
                    get: { model.settings.recordsMicrophone },
                    set: { model.setRecordsMicrophone($0) }
                ))
                Text(L(ko: "시스템 소리는 Mac에서 재생되는 앱·브라우저 소리입니다. 마이크를 켜면 목소리와 주변 소리도 함께 녹음됩니다. CokacRecorder 자신의 효과음은 녹음하지 않습니다.",
                       en: "System sound is what apps and the browser play on the Mac. With the microphone on, your voice and the room are recorded too. CokacRecorder's own sounds are not recorded.",
                       ja: "システムの音はMacで再生されるアプリやブラウザの音です。マイクをオンにすると声や周囲の音も録音されます。CokacRecorder自身の効果音は録音しません。",
                       zh: "系统声音是 Mac 上应用和浏览器播放的声音。开启麦克风后，你的声音和周围的声音也会被录制。CokacRecorder 自身的音效不会被录制。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.settings.recordsMicrophone && model.microphoneStatus != .authorized {
                    HStack {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        Text(L(ko: "마이크 권한이 필요합니다", en: "Microphone permission is needed", ja: "マイクの許可が必要です", zh: "需要麦克风权限"))
                        Spacer()
                        Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) {
                            NSWorkspace.shared.open(SettingsModel.microphoneSettingsURL)
                        }
                    }
                }
            }
            Section(L(ko: "키 입력", en: "Keystrokes", ja: "キー入力", zh: "按键")) {
                Toggle(L(ko: "키 입력 표시", en: "Show keystrokes", ja: "キー入力を表示", zh: "显示按键"), isOn: Binding(
                    get: { model.settings.showsKeystrokes },
                    set: { model.setShowsKeystrokes($0) }
                ))
                if model.settings.showsKeystrokes {
                    KeystrokeDisplaySettings(model: model)
                }
                if model.settings.showsKeystrokes {
                    HStack {
                        Image(systemName: model.hasInputMonitoring ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(model.hasInputMonitoring ? .green : .orange)
                            .accessibilityHidden(true)
                        Text(model.hasInputMonitoring ? L(ko: "입력 모니터링 권한 허용됨", en: "Input Monitoring allowed", ja: "入力監視を許可済み", zh: "已允许输入监控") : L(ko: "입력 모니터링 권한이 필요합니다", en: "Input Monitoring permission is needed", ja: "入力監視の許可が必要です", zh: "需要输入监控权限"))
                        Spacer()
                        Button(L(ko: "시스템 설정 열기", en: "Open System Settings", ja: "システム設定を開く", zh: "打开系统设置")) { NSWorkspace.shared.open(SettingsModel.inputMonitoringSettingsURL) }
                    }
                }
            }
            Section {
                LabeledContent(L(ko: "녹화 대상", en: "Records", ja: "録画対象", zh: "录制对象"), value: L(ko: "마우스 커서가 있는 모니터", en: "The display under the mouse pointer", ja: "マウスポインタのあるディスプレイ", zh: "鼠标指针所在的显示器"))
                LabeledContent(L(ko: "형식", en: "Format", ja: "形式", zh: "格式"), value: "MP4 (\(model.settings.videoCodec.shortName), AAC)")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.refreshInputMonitoring()
            model.refreshMicrophone()
        }
    }
}

/// Two sliders, one step per position (0...KeystrokePosition.steps on each axis), and
/// one for the text size.
private struct KeystrokeDisplaySettings: View {
    @ObservedObject var model: SettingsModel

    private var position: KeystrokePosition { model.settings.keystrokePosition }

    private func step(_ keyPath: WritableKeyPath<KeystrokePosition, Int>) -> Binding<Double> {
        Binding(
            get: { Double(model.settings.keystrokePosition[keyPath: keyPath]) },
            set: { value in
                let step = Int(value.rounded())
                guard step != model.settings.keystrokePosition[keyPath: keyPath] else { return }
                model.update { $0.keystrokePosition[keyPath: keyPath] = step }
            }
        )
    }

    private let sizes = AppSettings.keystrokeFontSizes

    private var fontSize: Binding<Double> {
        Binding(
            get: { Double(model.settings.keystrokeFontSize) },
            set: { value in
                let size = Int(value.rounded())
                guard size != model.settings.keystrokeFontSize else { return }
                model.update { $0.keystrokeFontSize = size }
            }
        )
    }

    var body: some View {
        let range = 0...Double(KeystrokePosition.steps)
        LabeledContent(L(ko: "가로 위치", en: "Horizontal position", ja: "横の位置", zh: "水平位置")) {
            HStack {
                Slider(value: step(\.horizontal), in: range, step: 1) {
                    EmptyView()
                } minimumValueLabel: {
                    Text(L(ko: "왼쪽", en: "Left", ja: "左", zh: "左"))
                } maximumValueLabel: {
                    Text(L(ko: "오른쪽", en: "Right", ja: "右", zh: "右"))
                }
                Text("\(position.horizontal)/\(KeystrokePosition.steps)")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
        LabeledContent(L(ko: "세로 위치", en: "Vertical position", ja: "縦の位置", zh: "垂直位置")) {
            HStack {
                Slider(value: step(\.vertical), in: range, step: 1) {
                    EmptyView()
                } minimumValueLabel: {
                    Text(L(ko: "아래", en: "Bottom", ja: "下", zh: "下"))
                } maximumValueLabel: {
                    Text(L(ko: "위", en: "Top", ja: "上", zh: "上"))
                }
                Text("\(position.vertical)/\(KeystrokePosition.steps)")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
        }
        LabeledContent(L(ko: "글자 크기", en: "Text size", ja: "文字サイズ", zh: "文字大小")) {
            HStack {
                Slider(value: fontSize, in: Double(sizes.lowerBound)...Double(sizes.upperBound), step: 2) {
                    EmptyView()
                } minimumValueLabel: {
                    Text("A").font(.caption)
                } maximumValueLabel: {
                    Text("A").font(.title3)
                }
                Text("\(model.settings.keystrokeFontSize) pt")
                    .monospacedDigit()
                    .frame(width: 52, alignment: .trailing)
            }
        }
        HStack {
            Spacer()
            Button(L(ko: "기본 크기로", en: "Default size", ja: "標準サイズに戻す", zh: "恢复默认大小")) {
                model.update { $0.keystrokeFontSize = AppSettings().keystrokeFontSize }
            }
            .disabled(model.settings.keystrokeFontSize == AppSettings().keystrokeFontSize)
            Button(L(ko: "아래 가운데로 되돌리기", en: "Reset to bottom centre", ja: "下中央に戻す", zh: "恢复到底部居中")) {
                model.update { $0.keystrokePosition = .bottomCenter }
            }
            .disabled(position == .bottomCenter)
        }
    }
}

private struct StorageSettings: View {
    @ObservedObject var model: SettingsModel
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                LabeledContent(L(ko: "저장 위치", en: "Location", ja: "保存場所", zh: "存储位置")) {
                    HStack {
                        Button(L(ko: "변경…", en: "Change…", ja: "変更…", zh: "更改…")) {
                            model.chooseRecordingsFolder()
                        }
                        Button(L(ko: "Finder에서 열기", en: "Open in Finder", ja: "Finderで開く", zh: "在访达中打开")) {
                            NSWorkspace.shared.open(model.recordingsFolder)
                        }
                    }
                }
                Text(model.recordingsFolder.path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if model.settings.recordingsFolderPath != nil {
                    HStack {
                        Spacer()
                        Button(L(ko: "기본 폴더로 되돌리기", en: "Use the Default Folder", ja: "標準フォルダに戻す", zh: "恢复默认文件夹")) {
                            model.useDefaultRecordingsFolder()
                        }
                    }
                }
                if model.isRecordingsFolderUnavailable, let path = model.settings.recordingsFolderPath {
                    Label(L(ko: "고른 폴더를 쓸 수 없어 기본 폴더에 저장하고 있습니다: \(path)",
                            en: "The chosen folder can't be used, so recordings go to the default folder: \(path)",
                            ja: "選んだフォルダを使えないため、標準フォルダに保存しています: \(path)",
                            zh: "无法使用所选文件夹，正在保存到默认文件夹：\(path)"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = model.recordingsFolderError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L(ko: "폴더를 바꾸면 새 녹화부터 그 폴더에 저장되고, 이전 녹화는 원래 폴더에 남습니다. 고른 폴더에서는 CokacRecorder_로 시작하는 MP4만 녹화로 다루며, 자동 정리도 그 파일만 지웁니다.",
                       en: "After a change, new recordings go to the new folder; earlier ones stay where they are. In a folder you choose, only MP4 files whose names start with CokacRecorder_ count as recordings, and automatic cleanup deletes only those.",
                       ja: "フォルダを変更すると新しい録画からそのフォルダに保存され、以前の録画は元のフォルダに残ります。選んだフォルダでは CokacRecorder_ で始まるMP4だけを録画として扱い、自動整理もそのファイルだけを削除します。",
                       zh: "更改文件夹后，新录制会保存到新文件夹，之前的录制留在原文件夹。在所选文件夹中，只有以 CokacRecorder_ 开头的 MP4 才算作录制，自动清理也只删除这些文件。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LabeledContent(L(ko: "사용 중", en: "In use", ja: "使用中", zh: "已用"), value: L(ko: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount)개", en: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount) recordings", ja: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount)件", zh: "\(ByteFormat.string(model.usedBytes)) · \(model.recordingCount) 个"))
            }
            Section(L(ko: "디스크 여유 공간", en: "Free disk space", ja: "ディスクの空き容量", zh: "磁盘可用空间")) {
                Picker(L(ko: "녹화를 멈추는 여유 공간", en: "Stop recording below", ja: "録画を止める空き容量", zh: "低于此空间时停止录制"), selection: model.binding(\.minimumFreeBytes)) {
                    ForEach(AppSettings.minimumFreeBytesChoices, id: \.self) { Text(ByteFormat.string($0)).tag($0) }
                }
                Text(L(ko: "녹화 중 디스크 여유 공간이 이 값 아래로 떨어지면 녹화를 끝내고, 그때까지의 영상을 저장한 뒤 알림 창을 띄웁니다. 녹화를 시작하려면 이 값보다 \(ByteFormat.string(CoordinatorTiming().startHeadroomBytes)) 더 비어 있어야 합니다. 저장 폴더가 다른 디스크에 있으면 두 디스크 중 더 적은 쪽을 봅니다.",
                       en: "If free disk space falls below this while recording, the recording stops, what was recorded is saved, and a window tells you. Starting a recording needs \(ByteFormat.string(CoordinatorTiming().startHeadroomBytes)) more than this. With the recordings folder on another disk, the fuller disk counts.",
                       ja: "録画中にディスクの空き容量がこの値を下回ると録画を終了し、それまでの映像を保存してからお知らせウインドウを表示します。録画を始めるには、この値より \(ByteFormat.string(CoordinatorTiming().startHeadroomBytes)) 多く空いている必要があります。保存フォルダが別のディスクにある場合は、空きの少ない方を見ます。",
                       zh: "录制时磁盘可用空间低于此值，会停止录制、保存已录内容并弹出提示窗口。开始录制需要比此值多 \(ByteFormat.string(CoordinatorTiming().startHeadroomBytes)) 的空间。保存文件夹在另一块磁盘上时，以空间较少的磁盘为准。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section(L(ko: "자동 정리", en: "Automatic cleanup", ja: "自動整理", zh: "自动清理")) {
                Toggle(L(ko: "자동 정리 사용", en: "Clean up automatically", ja: "自動整理を使う", zh: "自动清理"), isOn: model.binding(\.autoCleanup))
                if !model.settings.autoCleanup {
                    Text(L(ko: "꺼 두면 영상을 자동으로 삭제하지 않고, 최대 용량을 넘어도 녹화를 막지 않습니다. 필요할 때 ‘지금 정리’로 직접 정리할 수 있습니다.",
                           en: "When off, no recording is deleted automatically and the maximum size never blocks recording. Use ‘Clean Up Now’ whenever you want to tidy up.",
                           ja: "オフにすると録画を自動で削除せず、最大容量を超えても録画を止めません。必要なときに「今すぐ整理」で手動整理できます。",
                           zh: "关闭后不会自动删除录制，超过最大容量也不会阻止录制。需要时可用“立即清理”手动清理。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker(L(ko: "보관 기간", en: "Keep for", ja: "保存期間", zh: "保留时间"), selection: model.binding(\.retentionDays)) {
                    ForEach([1, 3, 7, 14, 30, 90], id: \.self) { Text(L(ko: "\($0)일", en: "\($0) days", ja: "\($0)日", zh: "\($0) 天")).tag($0) }
                }
                .disabled(!model.settings.autoCleanup)
                Picker(L(ko: "최대 용량", en: "Maximum size", ja: "最大容量", zh: "最大容量"), selection: model.binding(\.maxStorageBytes)) {
                    ForEach([1, 2, 5, 10, 20, 50] as [Int64], id: \.self) { gb in
                        Text("\(gb) GB").tag(gb * AppSettings.gigabyte)
                    }
                }
                .disabled(!model.settings.autoCleanup)
                Text(L(ko: "기간이 지나거나 용량을 넘으면 오래된 영상부터 삭제합니다. 고정한 영상, 지금 클립보드에 있는 영상, 1시간 안에 복사한 영상은 자동 정리 대상에서 빠집니다.", en: "Recordings past the period or over the size limit are deleted, oldest first. Pinned recordings, the one on the clipboard and any copied within the last hour are skipped.", ja: "期間を過ぎたり容量を超えたりすると、古い録画から削除します。固定した録画、現在クリップボードにある録画、1時間以内にコピーした録画は自動整理の対象外です。", zh: "超过保留时间或容量上限时，从最旧的录制开始删除。已固定的录制、当前在剪贴板中的录制以及一小时内复制过的录制不在自动清理范围内。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L(ko: "지금 정리", en: "Clean Up Now", ja: "今すぐ整理", zh: "立即清理")) { model.applyRetentionNow() }
                    Spacer()
                    Button(L(ko: "고정하지 않은 영상 모두 삭제…", en: "Delete All Unpinned Recordings…", ja: "固定していない録画をすべて削除…", zh: "删除所有未固定的录制…"), role: .destructive) { confirmDelete = true }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshStorage() }
        .confirmationDialog(L(ko: "고정하지 않은 영상을 모두 삭제할까요?", en: "Delete all unpinned recordings?", ja: "固定していない録画をすべて削除しますか？", zh: "要删除所有未固定的录制吗？"), isPresented: $confirmDelete) {
            Button(L(ko: "삭제", en: "Delete", ja: "削除", zh: "删除"), role: .destructive) { model.deleteUnpinned() }
        } message: {
            Text(L(ko: "지금 클립보드에 있는 영상은 남겨 둡니다. 삭제한 파일은 되돌릴 수 없습니다.", en: "The recording on the clipboard is kept. Deleted files can't be recovered.", ja: "現在クリップボードにある録画は残します。削除したファイルは元に戻せません。", zh: "当前在剪贴板中的录制会保留。删除的文件无法恢复。"))
        }
    }
}
