import Cocoa

extension SettingsWindowController {
    func setupStorageCard() {
        storageCard.cornerRadius = 12
        storageCard.borderWidth = 0.75
        storageTitle.frame = NSRect(x: 14, y: 14, width: 352, height: 19)
        storageDetails.frame = NSRect(x: 14, y: 43, width: 456, height: 17)
        storageRule.frame = NSRect(x: 14, y: 75, width: 342, height: 17)
        cacheButton.cornerRadius = 13
        cacheButton.borderWidth = 0.75
        cacheButton.label.stringValue = "清理缓存"
        cacheButton.label.font = .systemFont(ofSize: 12, weight: .medium)
        cacheButton.onClick = { [weak self] in self?.confirmCacheClear() }
        for mb in [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000] {
            limitMenu.addItem(withTitle: "\(mb) MB")
            limitMenu.lastItem?.tag = mb
        }
        limitMenu.setAccessibilityLabel("未置顶历史容量上限")
        limitMenu.target = self
        limitMenu.action = #selector(changeStorageLimit)
        for view: NSView in [storageTitle, storageDetails, storageRule, limitMenu, cacheButton] {
            storageCard.addSubview(view)
        }
    }

    private func amount(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        if bytes < 1_000_000 { return String(format: "%.1f KB", Double(bytes) / 1000) }
        if bytes < 1_000_000_000 { return String(format: "%.1f MB", Double(bytes) / 1_000_000) }
        return String(format: "%.2f GB", Double(bytes) / 1_000_000_000)
    }

    func refreshStorage() {
        let usage = delegate.clipboardStore.usage
        displayedUsage = usage
        renderStorage(usage)
    }

    func renderStorage(_ usage: StorageUsage) {
        let p = themeStore.palette
        let history = delegate.clipboardStore
        storageTitle.textColor = p.textPrimary
        storageDetails.textColor = p.textMuted
        storageRule.textColor = p.textSecondary
        storageTitle.stringValue = "本地存储   \(amount(usage.total))"
        storageDetails.stringValue =
            "图片 \(amount(usage.images))    其他历史 \(amount(usage.other))    缓存 \(amount(usage.cache))"
        storageRule.stringValue = "已置顶 \(amount(usage.pinned))，不计入右侧未置顶上限"
        storageRule.toolTip = "上限按每条原始内容大小计算，共享图片在磁盘上仅保存一份。置顶项不会自动删除。"
        if let error = history.storageError {
            storageRule.stringValue = error
            storageRule.textColor = p.warning
        } else if usage.total > history.historyLimit {
            storageTitle.stringValue += "   ·   总占用超过未置顶上限"
            storageTitle.textColor = p.warning
        }
        limitMenu.selectItem(withTag: history.historyLimit / 1_000_000)
        limitMenu.isEnabled = history.storageError == nil
        cacheButton.isEnabled = usage.cache > 0
        cacheButton.normalFill = p.pillFill
        cacheButton.hoverFill = p.pillHoverFill
        cacheButton.normalBorder = p.pillBorder
        cacheButton.hoverBorder = p.borderStrong
        cacheButton.normalTextColor = p.textSecondary
        cacheButton.hoverTextColor = p.textPrimary
        cacheButton.applyVisualState()
    }

    private func confirmCacheClear() {
        let history = delegate.clipboardStore
        let alert = NSAlert()
        alert.messageText = "清理图片缓存？"
        alert.informativeText = "预计释放 \(amount(history.cacheBytes))。原图和历史记录都会保留，缩略图会在查看时重新生成。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清理缓存")
        alert.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn else { return }
            let success = history.clearCache()
            self.refreshStorage()
            if !success { self.storageRule.stringValue = "部分缓存无法清理，请检查文件权限" }
        }
    }

    @objc func changeStorageLimit() {
        let history = delegate.clipboardStore
        let plan = history.plan(limitMB: limitMenu.selectedTag())
        let old = history.historyLimit / 1_000_000
        limitMenu.selectItem(withTag: old)
        guard plan.mb != old else { return }
        if plan.mb > old {
            applyStorageLimit(plan)
            return
        }
        let alert = NSAlert()
        alert.messageText = "将未置顶上限调低至 \(plan.mb) MB？"
        alert.informativeText =
            "先清理缩略图缓存，再删除 \(plan.keys.count) 条过期或最早的未置顶记录，预计释放 \(amount(plan.estimated))。置顶项不受影响。删除后无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "确认调整")
        alert.beginSheetModal(for: window) { [weak self] result in
            if result == .alertSecondButtonReturn { self?.applyStorageLimit(plan) } else { self?.refreshStorage() }
        }
    }

    private func applyStorageLimit(_ plan: ClipboardStore.LimitPlan) {
        let history = delegate.clipboardStore
        let success = history.applyLimit(plan)
        if success { delegate.settingsDidUpdateClipboardOptions() }
        refreshStorage()
        if !success && history.storageError == nil {
            storageRule.stringValue = "历史已变化或缓存无法清理，请重新调整"
        }
    }
}
