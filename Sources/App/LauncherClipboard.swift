import Cocoa

extension Launcher {
    /// 删除选中记录：进入撤销栈（最多保留 10 条）并给出提示
    func deleteSelected() {
        guard clipboardResults.indices.contains(table.selectedRow) else { return }
        let item = clipboardResults[table.selectedRow]
        guard clipboard.remove(fingerprint: item.fingerprint) else { return }
        deletedItems.append(item)
        if deletedItems.count > 10 { deletedItems.removeFirst(deletedItems.count - 10) }
        filter()
        flashFooter("已删除，⌘Z 可撤销", isInfo: true)
    }

    /// 恢复最近一次删除的记录（⌘Z）
    func undoDelete() {
        guard let item = deletedItems.popLast() else { return }
        switch clipboard.restoreDeleted(item) {
        case .restored:
            filter()
            flashFooter("已恢复删除的记录 ✓", isInfo: true)
        case .alreadyPresent:
            flashFooter("相同内容已重新复制，已保留新记录", isInfo: true)
        case .expired:
            flashFooter("记录已过期，无法恢复")
        case .unavailable:
            deletedItems.append(item)
            flashFooter("无法恢复，请检查历史文件")
        case .full:
            deletedItems.append(item)
            flashFooter("历史记录空间不足，清理后可重试")
        }
    }

    /// 置顶或取消置顶当前选中的记录（⌘P）
    func toggleCurrentPin() {
        guard clipboardResults.indices.contains(table.selectedRow) else { return }
        let item = clipboardResults[table.selectedRow]
        clipboard.togglePin(fingerprint: item.fingerprint)
        filter()
    }

    /// 只写回剪贴板，不自动粘贴
    func copyCurrentOnly() {
        guard writeSelection(plainText: false) else { return }
        flashFooter("已复制到剪贴板 ✓", isInfo: true, after: 1.5)
    }

    /// 回车：粘贴选中内容
    @objc func launch() { pasteSelected(plainText: false) }

    private func writeSelection(plainText: Bool) -> Bool {
        guard clipboardResults.indices.contains(table.selectedRow) else { return false }
        let item = clipboardResults[table.selectedRow]
        guard !item.missingImage || plainText else {
            showFooterWarning("原图缺失，无法复制原始内容")
            return false
        }
        let restored = plainText ? item.restorePlainText(to: .general) : item.restore(to: .general)
        guard restored else {
            showFooterWarning("复制失败，请重试")
            return false
        }
        lastChange = NSPasteboard.general.changeCount
        if clipboard.enabled && !item.missingImage {
            saveCapture(ClipItem(payloads: item.payloads, date: Date(), source: item.source, isPinned: item.isPinned,
                                 storedID: item.fingerprint, storedSize: item.size, storedKind: item.kind))
        }
        return true
    }

    func pasteSelected(plainText: Bool) {
        AutoPaster.cancelPending()
        let destination = previousApp
        guard writeSelection(plainText: plainText) else { return }
        closeShortcutPopover()
        // 目标应用已退出时不再静默粘贴，面板留在原处给出明确提示
        if let target = destination, !target.isTerminated {
            panel.orderOut(nil)
            if AutoPaster.isAccessibilityGranted {
                AutoPaster.activateAndPaste(to: target, changeCount: lastChange)
            } else {
                AutoPaster.activate(target)
                if !hasPromptedAccessibility {
                    hasPromptedAccessibility = true
                    AutoPaster.promptAccessibilityPermission()
                }
            }
        } else {
            showFooterWarning("未能自动粘贴：原应用已关闭，内容已复制 ✓", isInfo: true)
        }
    }

    /// 定时轮询系统剪贴板（0.2 秒），有变化且允许记录时入库
    func pollClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        guard clipboard.storageError == nil, clipboard.enabled else { return }
        let source = NSWorkspace.shared.frontmostApplication?.localizedName ?? "未知应用"
        clipboard.captureInBackground(board, source: source) { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.filter()
        }
    }

    private func saveCapture(_ item: ClipItem) {
        clipboard.recordInBackground(item) { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.filter()
        }
    }

    /// 设置变更后同步剪贴板计数并刷新列表
    func settingsDidUpdateClipboardOptions() {
        lastChange = NSPasteboard.general.changeCount
        if panel.isVisible { filter() }
    }

    /// 设置页清空历史后的回调
    @discardableResult func settingsDidClearHistory() -> Bool {
        let cleared = clipboard.clear()
        guard clipboard.storageError == nil else { return false }
        deletedItems.removeAll()
        PinContextMenu.close()
        for pin in pinnedImagePanels.values { pin.orderOut(nil) }
        pinnedImagePanels.removeAll()
        filter()
        return cleared
    }
}
