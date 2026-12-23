import Cocoa
import Carbon
import ServiceManagement

/// 设置窗口与主控制器之间的回调
protocol SettingsWindowDelegate: AnyObject {
    var clipboardStore: ClipboardStore { get }
    var hotKeyStore: HotKeyStore { get }
    var deleteHotKeyStore: HotKeyStore { get }
    var isHotKeyRegistrationFailed: Bool { get }
    /// 设置变更后同步列表
    func settingsDidUpdateClipboardOptions()
    /// 用户在设置页确认清空历史
    func settingsDidClearHistory()
    /// 录制快捷键期间暂停呼出热键
    func settingsDidPauseHotKey()
    /// 试探注册新组合，返回是否可用
    @discardableResult func settingsDidRequestHotKey(_ shortcut: HotKeyShortcut) -> Bool
    /// 快捷键保存成功后的通知
    func settingsDidUpdateHotKey(_ shortcut: HotKeyShortcut)
}

/// 设置窗口控制器
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private unowned let delegate: SettingsWindowDelegate
    private let themeStore: ThemeStore
    let window: NSWindow
    private let glassView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 516, height: 514))
    private let rootView = StyledView(frame: NSRect(x: 0, y: 0, width: 516, height: 514))

    // Titlebar
    private let titlebar = StyledView(frame: NSRect(x: 0, y: 0, width: 516, height: 38))
    private let titlebarLine = StyledView(frame: NSRect(x: 16, y: 37.5, width: 484, height: 0.5))
    private let titleLogo = StyledView(frame: NSRect(x: 205, y: 11, width: 16, height: 16))
    private let titleLabel = makeLabel("拾遗 · 设置", size: 12, weight: .semibold)

    // Page header
    private let pageTitle = makeLabel("通用设置", size: PanelFontSize.title, weight: .semibold)
    private let pageSub = makeLabel("仅保存在本机 Mac", size: PanelFontSize.caption, weight: .regular)

    private var dividers: [StyledView] = []

    // Section 1
    private let section1 = StyledView(frame: NSRect(x: 16, y: 84, width: 484, height: 200))
    private let themeRowTitle = makeLabel("外观主题", size: PanelFontSize.body, weight: .medium)
    private let themeDesc = makeLabel("", size: PanelFontSize.caption, weight: .regular)
    private let themeSegmented = SegmentedThemeControl(frame: NSRect(x: 312, y: 0, width: 160, height: 28))

    private let loginTitle = makeLabel("开机自启动", size: PanelFontSize.body, weight: .medium)
    private let loginDesc = makeLabel("", size: PanelFontSize.caption, weight: .regular)
    private let loginSwitch = ToggleSwitch(frame: NSRect(x: 440, y: 0, width: 32, height: 18))

    private let recordRowTitle = makeLabel("记录剪贴板内容", size: PanelFontSize.body, weight: .medium)
    private let recordRowDesc = makeLabel("自动捕获文字、图片、文件等复制项", size: PanelFontSize.caption, weight: .regular)
    private let recordSwitch = ToggleSwitch(frame: NSRect(x: 440, y: 0, width: 32, height: 18))

    private let retentionRowTitle = makeLabel("保留天数", size: PanelFontSize.body, weight: .medium)
    private let retentionRowDesc = makeLabel("超期记录自动清理", size: PanelFontSize.caption, weight: .regular)
    private let retentionMenu = NSPopUpButton(frame: NSRect(x: 372, y: 0, width: 104, height: 26), pullsDown: false)

    // Section 2
    private let section2 = StyledView(frame: NSRect(x: 16, y: 296, width: 484, height: 150))
    private let hotKeyRowTitle = makeLabel("呼出快捷键", size: PanelFontSize.body, weight: .medium)
    private let hotKeyHint = makeLabel("点击键帽录制新快捷键，Esc 取消", size: PanelFontSize.caption, weight: .regular)
    private let hotKeyBtn = PillButton(frame: NSRect(x: 316, y: 0, width: 84, height: 26))
    private let resetHotKeyBtn = PillButton(frame: NSRect(x: 406, y: 0, width: 66, height: 26))

    private let deleteHotKeyRowTitle = makeLabel("删除快捷键", size: PanelFontSize.body, weight: .medium)
    private let deleteHotKeyHint = makeLabel("在历史面板中删除选中的记录", size: PanelFontSize.caption, weight: .regular)
    private let deleteHotKeyBtn = PillButton(frame: NSRect(x: 316, y: 0, width: 84, height: 26))
    private let resetDeleteHotKeyBtn = PillButton(frame: NSRect(x: 406, y: 0, width: 66, height: 26))

    private let pasteRowTitle = makeLabel("自动粘贴", size: PanelFontSize.body, weight: .medium)
    private let pasteRowDesc = makeLabel("回车或双击后粘贴到原应用", size: PanelFontSize.caption, weight: .regular)
    private let accessibilityPill = PillButton(frame: NSRect(x: 344, y: 0, width: 128, height: 22))

    // Footer
    private let footer = StyledView(frame: NSRect(x: 0, y: 460, width: 516, height: 54))
    private let footerLine = StyledView(frame: NSRect(x: 16, y: 0, width: 484, height: 0.5))
    private let privacyNote = NSTextField(wrappingLabelWithString: "记录仅保存在本机。默认跳过标记为敏感的内容；需在系统设置中开启辅助功能权限方可自动粘贴。")
    private let clearBtn = PillButton(frame: NSRect(x: 390, y: 13, width: 110, height: 28))

    /// 当前正在录制的快捷键字段
    private enum HotKeyField { case toggle, deleteItem }
    private var recordingField: HotKeyField?
    private var hotKeyMonitor: Any?
    private var clearConfirming = false
    private var clearTimer: Timer?

    init(delegate: SettingsWindowDelegate, themeStore: ThemeStore) {
        self.delegate = delegate
        self.themeStore = themeStore
        self.window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 514),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init()
        setupUI()
        applyTheme()
    }

    /// 按传入顺序等高排列，控件随所在行垂直居中。
    private func layoutRows(in section: StyledView, rows: [(NSTextField, NSTextField, [NSView])]) {
        section.cornerRadius = 14
        section.borderWidth = 0.75
        rootView.addSubview(section)
        let height = section.bounds.height / CGFloat(rows.count)
        for (index, (title, hint, controls)) in rows.enumerated() {
            let y = CGFloat(index) * height
            if index > 0 {
                let line = StyledView(frame: NSRect(x: 12, y: y - 0.5, width: section.bounds.width - 24, height: 0.5))
                section.addSubview(line)
                dividers.append(line)
            }
            let row = FlippedView(frame: .zero)
            row.frame = NSRect(x: 0, y: y, width: section.bounds.width, height: height)
            section.addSubview(row)
            let width = (controls.first?.frame.minX ?? row.bounds.width) - 20
            title.frame = NSRect(x: 12, y: 9, width: width, height: 16)
            hint.frame = NSRect(x: 12, y: 27, width: width, height: 14)
            row.addSubview(title)
            row.addSubview(hint)
            for control in controls {
                control.frame.origin.y = (height - control.frame.height) / 2
                row.addSubview(control)
            }
        }
    }

    private func setupUI() {
        window.title = "拾遗 · 设置"
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self

        glassView.blendingMode = .behindWindow
        glassView.state = .active
        glassView.autoresizingMask = [.width, .height]

        rootView.autoresizingMask = [.width, .height]
        rootView.cornerRadius = 0
        rootView.borderWidth = 0
        glassView.addSubview(rootView)
        window.contentView = glassView

        // Titlebar
        rootView.addSubview(titlebar)
        titlebar.addSubview(titlebarLine)
        titleLogo.cornerRadius = 4
        if let logoURL = Bundle.main.url(forResource: "AppLogo", withExtension: "png") ?? Bundle.main.url(forResource: "logo", withExtension: "svg"),
           let logoImg = NSImage(contentsOf: logoURL) {
            let iv = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
            iv.image = logoImg
            titleLogo.addSubview(iv)
        } else {
            titleLogo.fillColor = NSColor(hex: 0xc92a2a)
            let lbl = makeLabel("拾", size: 9, weight: .bold, color: .white)
            lbl.alignment = .center
            lbl.frame = NSRect(x: 0, y: 2, width: 16, height: 12)
            titleLogo.addSubview(lbl)
        }
        titlebar.addSubview(titleLogo)
        titleLabel.frame = NSRect(x: 227, y: 11, width: 100, height: 16)
        titlebar.addSubview(titleLabel)

        // Page header
        pageTitle.frame = NSRect(x: 16, y: 52, width: 200, height: 20)
        rootView.addSubview(pageTitle)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        pageSub.stringValue = "仅保存在本机 Mac · v\(version)"
        pageSub.frame = NSRect(x: 296, y: 55, width: 204, height: 16)
        pageSub.alignment = .right
        rootView.addSubview(pageSub)

        layoutRows(in: section1, rows: [
            (themeRowTitle, themeDesc, [themeSegmented]),
            (loginTitle, loginDesc, [loginSwitch]),
            (recordRowTitle, recordRowDesc, [recordSwitch]),
            (retentionRowTitle, retentionRowDesc, [retentionMenu])
        ])
        layoutRows(in: section2, rows: [
            (hotKeyRowTitle, hotKeyHint, [hotKeyBtn, resetHotKeyBtn]),
            (deleteHotKeyRowTitle, deleteHotKeyHint, [deleteHotKeyBtn, resetDeleteHotKeyBtn]),
            (pasteRowTitle, pasteRowDesc, [accessibilityPill])
        ])

        themeSegmented.onSelect = { [weak self] mode in
            self?.themeStore.mode = mode
        }

        if #available(macOS 13, *) {
            loginSwitch.onToggle = { [weak self] enabled in
                self?.setLaunchAtLogin(enabled)
            }
        } else {
            loginSwitch.isHidden = true
            loginDesc.stringValue = "需要 macOS 13 或更高版本"
        }

        recordSwitch.onToggle = { [weak self] isOn in
            guard let self else { return }
            if self.recordingField != nil { self.cancelHotKeyRecording() }
            self.delegate.clipboardStore.enabled = isOn
            self.updateRetentionRowState(enabled: isOn)
            self.delegate.settingsDidUpdateClipboardOptions()
        }

        retentionMenu.setAccessibilityLabel("保留天数")
        for option in ClipboardStore.retentionOptions {
            retentionMenu.addItem(withTitle: option.title)
            retentionMenu.lastItem?.tag = option.days
        }
        retentionMenu.target = self
        retentionMenu.action = #selector(changeRetention)

        hotKeyBtn.cornerRadius = 13
        hotKeyBtn.borderWidth = 0.75
        hotKeyBtn.label.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        hotKeyBtn.onClick = { [weak self] in self?.toggleHotKeyRecording(.toggle) }

        resetHotKeyBtn.cornerRadius = 13
        resetHotKeyBtn.borderWidth = 0.75
        resetHotKeyBtn.label.stringValue = "恢复默认"
        resetHotKeyBtn.label.font = .systemFont(ofSize: PanelFontSize.caption, weight: .medium)
        resetHotKeyBtn.onClick = { [weak self] in self?.resetHotKey() }

        deleteHotKeyBtn.cornerRadius = 13
        deleteHotKeyBtn.borderWidth = 0.75
        deleteHotKeyBtn.label.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        deleteHotKeyBtn.onClick = { [weak self] in self?.toggleHotKeyRecording(.deleteItem) }

        resetDeleteHotKeyBtn.cornerRadius = 13
        resetDeleteHotKeyBtn.borderWidth = 0.75
        resetDeleteHotKeyBtn.label.stringValue = "恢复默认"
        resetDeleteHotKeyBtn.label.font = .systemFont(ofSize: PanelFontSize.caption, weight: .medium)
        resetDeleteHotKeyBtn.onClick = { [weak self] in self?.resetDeleteHotKey() }

        accessibilityPill.cornerRadius = 11
        accessibilityPill.borderWidth = 0.75
        accessibilityPill.iconSize = 10
        accessibilityPill.label.font = .systemFont(ofSize: PanelFontSize.caption, weight: .semibold)
        accessibilityPill.onClick = { [weak self] in
            guard let self, !AutoPaster.isAccessibilityGranted else { return }
            AutoPaster.openAccessibilitySettings()
            self.refreshAccessibilityUI()
        }

        // Footer
        rootView.addSubview(footer)
        footer.addSubview(footerLine)
        privacyNote.frame = NSRect(x: 16, y: 10, width: 356, height: 34)
        privacyNote.font = .systemFont(ofSize: 10.5)
        footer.addSubview(privacyNote)

        clearBtn.cornerRadius = 14
        clearBtn.borderWidth = 0.75
        clearBtn.icon = .trash
        clearBtn.iconSize = 12
        clearBtn.label.stringValue = "清空历史..."
        clearBtn.label.font = .systemFont(ofSize: 12, weight: .medium)
        clearBtn.onClick = { [weak self] in self?.handleClearClick() }
        footer.addSubview(clearBtn)
    }

    /// 刷新各项状态后显示并前置窗口
    func show() {
        if recordingField != nil { cancelHotKeyRecording() } else { refreshHotKeyUI(); refreshDeleteHotKeyUI() }
        refreshAccessibilityUI()
        refreshLaunchAtLogin()
        recordSwitch.isOn = delegate.clipboardStore.enabled
        updateRetentionRowState(enabled: recordSwitch.isOn)
        retentionMenu.selectItem(withTag: delegate.clipboardStore.retentionDays)
        applyTheme()
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 按调色板着色并同步文案
    func applyTheme() {
        let p = themeStore.palette
        glassView.appearance = NSAppearance(named: p.effective == .dark ? .darkAqua : .aqua)
        glassView.material = .hudWindow
        window.backgroundColor = .clear
        rootView.fillColor = p.glassOverlay
        rootView.borderColor = .clear

        titlebar.fillColor = .clear
        titlebarLine.fillColor = p.separator
        titleLabel.textColor = p.textSecondary

        switch themeStore.mode {
        case .system:
            themeDesc.stringValue = "当前跟随系统自动切换（系统为\(themeStore.systemIsDark ? "暗" : "明")色）"
        case .dark:
            themeDesc.stringValue = "固定使用暗色外观"
        case .light:
            themeDesc.stringValue = "固定使用明亮外观"
        }

        pageTitle.textColor = p.textPrimary
        pageSub.textColor = p.textMuted

        for section in [section1, section2] {
            section.fillColor = p.cardGlassFill
            section.borderColor = p.borderSubtle
        }
        for div in dividers {
            div.fillColor = p.separator
        }
        for lbl in [loginTitle, themeRowTitle, recordRowTitle, retentionRowTitle, hotKeyRowTitle, deleteHotKeyRowTitle, pasteRowTitle] {
            lbl.textColor = p.textPrimary
        }
        for lbl in [loginDesc, themeDesc, recordRowDesc, retentionRowDesc, deleteHotKeyHint, pasteRowDesc] {
            lbl.textColor = p.textMuted
        }

        themeSegmented.selectedMode = themeStore.mode
        themeSegmented.applyTheme(p)
        recordSwitch.applyTheme(p)
        loginSwitch.applyTheme(p)

        resetHotKeyBtn.normalFill = p.pillFill
        resetHotKeyBtn.hoverFill = p.pillHoverFill
        resetHotKeyBtn.normalBorder = p.pillBorder
        resetHotKeyBtn.hoverBorder = p.borderStrong
        resetHotKeyBtn.normalTextColor = p.textSecondary
        resetHotKeyBtn.hoverTextColor = p.textPrimary
        resetDeleteHotKeyBtn.normalFill = p.pillFill
        resetDeleteHotKeyBtn.hoverFill = p.pillHoverFill
        resetDeleteHotKeyBtn.normalBorder = p.pillBorder
        resetDeleteHotKeyBtn.hoverBorder = p.borderStrong
        resetDeleteHotKeyBtn.normalTextColor = p.textSecondary
        resetDeleteHotKeyBtn.hoverTextColor = p.textPrimary

        footer.fillColor = .clear
        footerLine.fillColor = p.separator
        privacyNote.textColor = p.textMuted

        clearBtn.normalFill = p.pillFill
        clearBtn.hoverFill = p.dangerSoft
        clearBtn.normalBorder = p.dangerBorder
        clearBtn.hoverBorder = p.dangerBorder
        clearBtn.normalTextColor = p.danger
        clearBtn.hoverTextColor = p.danger

        refreshHotKeyUI()
        refreshDeleteHotKeyUI()
        refreshAccessibilityUI()
    }

    /// 关闭记录时把保留天数一行置灰
    private func updateRetentionRowState(enabled: Bool) {
        retentionMenu.superview?.alphaValue = enabled ? 1.0 : 0.45
        retentionMenu.isEnabled = enabled
    }

    @objc private func changeRetention() {
        guard delegate.clipboardStore.enabled, let item = retentionMenu.selectedItem else { return }
        if recordingField != nil { cancelHotKeyRecording() }
        delegate.clipboardStore.retentionDays = item.tag
        delegate.settingsDidUpdateClipboardOptions()
    }

    private func refreshLaunchAtLogin() {
        guard #available(macOS 13, *) else { return }
        let status = SMAppService.mainApp.status
        loginSwitch.isOn = status == .enabled
        loginDesc.stringValue = status == .requiresApproval
            ? "点击开关前往系统设置，在「登录项」中允许拾遗启动"
            : "登录 Mac 后在后台启动拾遗"
    }

    @available(macOS 13, *)
    private func setLaunchAtLogin(_ enabled: Bool) {
        if recordingField != nil { cancelHotKeyRecording() }
        let service = SMAppService.mainApp
        do {
            if enabled && service.status != .enabled && service.status != .requiresApproval {
                try service.register()
            } else if !enabled && service.status == .enabled {
                try service.unregister()
            }
        } catch {
            NSLog("更新登录项失败：%@", error.localizedDescription)
        }
        refreshLaunchAtLogin()
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        } else if loginSwitch.isOn != enabled {
            loginDesc.stringValue = "更改失败，请在「系统设置 → 通用 → 登录项」中检查拾遗"
        }
    }

    /// 按授权状态更新自动粘贴按钮
    private func refreshAccessibilityUI() {
        let p = themeStore.palette
        let granted = AutoPaster.isAccessibilityGranted
        accessibilityPill.frame.size.width = granted ? 128 : 116
        accessibilityPill.frame.origin.x = section2.bounds.width - 12 - accessibilityPill.frame.width
        if granted {
            accessibilityPill.icon = .check
            accessibilityPill.label.stringValue = "已授权 · 辅助功能"
            accessibilityPill.normalFill = p.successSoft
            accessibilityPill.hoverFill = p.successSoft
            accessibilityPill.normalBorder = p.successBorder
            accessibilityPill.hoverBorder = p.successBorder
            accessibilityPill.normalTextColor = p.success
            accessibilityPill.hoverTextColor = p.success
        } else {
            accessibilityPill.icon = nil
            accessibilityPill.label.stringValue = "未授权 · 点击授权"
            accessibilityPill.normalFill = p.warningSoft
            accessibilityPill.hoverFill = p.warningSoft
            accessibilityPill.normalBorder = p.warningBorder
            accessibilityPill.hoverBorder = p.warning
            accessibilityPill.normalTextColor = p.warning
            accessibilityPill.hoverTextColor = p.warning
        }
    }

    /// 呼出快捷键的键帽与提示文字，可带一条状态消息
    private func refreshHotKeyUI(statusMessage: String? = nil, statusColor: NSColor? = nil) {
        let p = themeStore.palette
        let current = delegate.hotKeyStore.shortcut
        resetHotKeyBtn.isEnabled = current != .default

        if recordingField == .toggle {
            styleRecordingButton(hotKeyBtn, palette: p)
            hotKeyHint.textColor = statusColor ?? p.textMuted
            hotKeyHint.stringValue = statusMessage ?? "正在录制，需包含 ⌘ / ⌥ / ⌃，按 Esc 取消"
        } else {
            styleIdleButton(hotKeyBtn, shortcut: current, palette: p)
            if let statusMessage {
                hotKeyHint.textColor = statusColor ?? p.textMuted
                hotKeyHint.stringValue = statusMessage
            } else if delegate.isHotKeyRegistrationFailed {
                hotKeyHint.textColor = p.warning
                hotKeyHint.stringValue = "当前快捷键 \(current.displayString) 已被占用，请更换或恢复默认"
            } else {
                hotKeyHint.textColor = p.textMuted
                hotKeyHint.stringValue = "点击键帽录制新快捷键，Esc 取消"
            }
        }
    }

    /// 删除快捷键的键帽与提示文字，可带一条状态消息
    private func refreshDeleteHotKeyUI(statusMessage: String? = nil, statusColor: NSColor? = nil) {
        let p = themeStore.palette
        let current = delegate.deleteHotKeyStore.shortcut
        resetDeleteHotKeyBtn.isEnabled = current != .deleteDefault

        if recordingField == .deleteItem {
            styleRecordingButton(deleteHotKeyBtn, palette: p)
            deleteHotKeyHint.textColor = statusColor ?? p.textMuted
            deleteHotKeyHint.stringValue = statusMessage ?? "正在录制，需包含 ⌘ / ⌥ / ⌃，按 Esc 取消"
        } else {
            styleIdleButton(deleteHotKeyBtn, shortcut: current, palette: p)
            if let statusMessage {
                deleteHotKeyHint.textColor = statusColor ?? p.textMuted
                deleteHotKeyHint.stringValue = statusMessage
            } else if let conflict = PanelShortcut.conflict(for: current, other: delegate.hotKeyStore.shortcut) {
                deleteHotKeyHint.textColor = p.warning
                deleteHotKeyHint.stringValue = conflict
            } else {
                deleteHotKeyHint.textColor = p.textMuted
                deleteHotKeyHint.stringValue = "在历史面板中按此快捷键删除选中记录"
            }
        }
    }

    /// 录制中的键帽样式
    private func styleRecordingButton(_ btn: PillButton, palette p: ThemePalette) {
        btn.normalFill = p.input
        btn.hoverFill = p.input
        btn.normalBorder = p.accent
        btn.hoverBorder = p.accent
        btn.glowColor = p.accentSoft
        btn.glowWidth = 2
        btn.normalTextColor = p.accent
        btn.hoverTextColor = p.accent
    }

    /// 未录制时的键帽样式
    private func styleIdleButton(_ btn: PillButton, shortcut: HotKeyShortcut, palette p: ThemePalette) {
        btn.label.stringValue = shortcut.displayString
        btn.normalFill = p.input
        btn.hoverFill = p.input
        btn.normalBorder = p.borderStrong
        btn.hoverBorder = p.accentBorder
        btn.glowColor = nil
        btn.glowWidth = 0
        btn.normalTextColor = p.textPrimary
        btn.hoverTextColor = p.textPrimary
    }

    /// 点击键帽：录制中则取消，否则开始录制
    private func toggleHotKeyRecording(_ field: HotKeyField) {
        if recordingField == field { cancelHotKeyRecording(); return }
        if recordingField != nil { cancelHotKeyRecording() }
        startHotKeyRecording(field)
    }

    private func validateShortcut(_ shortcut: HotKeyShortcut, for field: HotKeyField) -> Bool {
        let other = field == .toggle ? delegate.deleteHotKeyStore.shortcut : delegate.hotKeyStore.shortcut
        guard let message = PanelShortcut.conflict(for: shortcut, other: other) else { return true }
        if field == .toggle {
            refreshHotKeyUI(statusMessage: message, statusColor: themeStore.palette.warning)
        } else {
            refreshDeleteHotKeyUI(statusMessage: message, statusColor: themeStore.palette.warning)
        }
        return false
    }

    /// 开始录制：监听按键，校验修饰键与冲突后保存
    private func startHotKeyRecording(_ field: HotKeyField) {
        recordingField = field
        delegate.settingsDidPauseHotKey()
        let btn = field == .toggle ? hotKeyBtn : deleteHotKeyBtn
        btn.label.stringValue = "按下按键..."
        refreshHotKeyUI()
        refreshDeleteHotKeyUI()
        hotKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, let field = self.recordingField else { return event }
            if event.type == .flagsChanged {
                let mods = HotKeyShortcut.carbonModifiers(from: event.modifierFlags)
                let modText = HotKeyShortcut.modifierString(for: mods)
                btn.label.stringValue = modText.isEmpty ? "按下按键..." : "\(modText) …"
                return event
            }
            if event.keyCode == UInt16(kVK_Escape), HotKeyShortcut.carbonModifiers(from: event.modifierFlags) == 0 {
                self.cancelHotKeyRecording()
                return nil
            }
            let candidate = HotKeyShortcut.from(event: event)
            let p = self.themeStore.palette
            guard candidate.isValid else {
                self.refreshHotKeyUI(statusMessage: field == .deleteItem ? nil : "请至少搭配 ⌘、⌥ 或 ⌃ 修饰键", statusColor: p.warning)
                self.refreshDeleteHotKeyUI(statusMessage: field == .deleteItem ? "请至少搭配 ⌘、⌥ 或 ⌃ 修饰键" : nil, statusColor: p.warning)
                return nil
            }
            guard self.validateShortcut(candidate, for: field) else { return nil }
            if field == .toggle {
                if self.delegate.settingsDidRequestHotKey(candidate) {
                    self.delegate.hotKeyStore.shortcut = candidate
                    self.stopHotKeyRecording(resume: false)
                    self.refreshHotKeyUI(statusMessage: "已更新快捷键：\(candidate.displayString)", statusColor: p.success)
                    self.delegate.settingsDidUpdateHotKey(candidate)
                } else {
                    btn.label.stringValue = "按下按键..."
                    self.refreshHotKeyUI(statusMessage: "\(candidate.displayString) 已被占用，请重试或按 Esc 取消", statusColor: p.warning)
                }
            } else {
                self.delegate.deleteHotKeyStore.shortcut = candidate
                self.stopHotKeyRecording()
                self.refreshDeleteHotKeyUI(statusMessage: "已更新快捷键：\(candidate.displayString)", statusColor: p.success)
            }
            return nil
        }
    }

    /// 结束录制并移除按键监听
    private func stopHotKeyRecording(resume: Bool = true) {
        recordingField = nil
        if let hotKeyMonitor {
            NSEvent.removeMonitor(hotKeyMonitor)
            self.hotKeyMonitor = nil
        }
        if resume {
            delegate.settingsDidRequestHotKey(delegate.hotKeyStore.shortcut)
            refreshHotKeyUI()
        }
    }

    /// 取消录制：恢复原呼出热键并刷新界面
    private func cancelHotKeyRecording() {
        stopHotKeyRecording()
        refreshDeleteHotKeyUI()
    }

    /// 恢复默认呼出快捷键，默认组合被占用时给出提示
    private func resetHotKey() {
        if recordingField != nil { cancelHotKeyRecording() }
        guard validateShortcut(.default, for: .toggle) else { return }
        let p = themeStore.palette
        if delegate.settingsDidRequestHotKey(.default) {
            delegate.hotKeyStore.reset()
            refreshHotKeyUI(statusMessage: "已恢复默认：\(HotKeyShortcut.default.displayString)", statusColor: p.success)
            delegate.settingsDidUpdateHotKey(.default)
            refreshDeleteHotKeyUI()
        } else {
            delegate.settingsDidRequestHotKey(delegate.hotKeyStore.shortcut)
            refreshHotKeyUI(statusMessage: "默认快捷键已被占用，请自定义其他组合", statusColor: p.warning)
        }
    }

    /// 恢复默认删除快捷键
    private func resetDeleteHotKey() {
        if recordingField != nil { cancelHotKeyRecording() }
        guard validateShortcut(.deleteDefault, for: .deleteItem) else { return }
        let p = themeStore.palette
        delegate.deleteHotKeyStore.reset()
        refreshDeleteHotKeyUI(statusMessage: "已恢复默认：\(HotKeyShortcut.deleteDefault.displayString)", statusColor: p.success)
    }

    /// 清空历史需在 2.5 秒内点两次确认
    private func handleClearClick() {
        if recordingField != nil { cancelHotKeyRecording() }
        clearTimer?.invalidate()
        if !clearConfirming {
            clearConfirming = true
            clearBtn.label.stringValue = "再点一次确认"
            clearTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
                self?.clearConfirming = false
                self?.clearBtn.label.stringValue = "清空历史..."
            }
        } else {
            clearConfirming = false
            delegate.settingsDidClearHistory()
            clearBtn.label.stringValue = "已清空 ✓"
            clearTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
                self?.clearBtn.label.stringValue = "清空历史..."
            }
        }
    }

    /// 窗口关闭时取消未完成的录制
    func windowWillClose(_ notification: Notification) {
        if recordingField != nil { cancelHotKeyRecording() }
    }

    /// 失去焦点时取消录制
    func windowDidResignKey(_ notification: Notification) {
        if recordingField != nil { cancelHotKeyRecording() }
    }

    /// 重新获得焦点时刷新授权状态
    func windowDidBecomeKey(_ notification: Notification) {
        refreshLaunchAtLogin()
        refreshAccessibilityUI()
    }
}
