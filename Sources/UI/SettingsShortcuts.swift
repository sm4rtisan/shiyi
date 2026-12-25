import Cocoa
import Carbon

extension SettingsWindowController {
    /// 呼出快捷键的键帽与提示文字，可带一条状态消息
    func refreshHotKeyUI(statusMessage: String? = nil, statusColor: NSColor? = nil) {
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
    func refreshDeleteHotKeyUI(statusMessage: String? = nil, statusColor: NSColor? = nil) {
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
    func toggleHotKeyRecording(_ field: HotKeyField) {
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
    func cancelHotKeyRecording() {
        stopHotKeyRecording()
        refreshDeleteHotKeyUI()
    }

    /// 恢复默认呼出快捷键，默认组合被占用时给出提示
    func resetHotKey() {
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
    func resetDeleteHotKey() {
        if recordingField != nil { cancelHotKeyRecording() }
        guard validateShortcut(.deleteDefault, for: .deleteItem) else { return }
        let p = themeStore.palette
        delegate.deleteHotKeyStore.reset()
        refreshDeleteHotKeyUI(statusMessage: "已恢复默认：\(HotKeyShortcut.deleteDefault.displayString)", statusColor: p.success)
    }
}
