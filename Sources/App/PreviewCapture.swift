import Cocoa

// 开发辅助：--render-preview 参数下渲染各状态并导出截图（不参与正常启动流程）
extension Launcher {
    func runPreviewCapture() {
        clipboard.clear()
        let samples = [
            "https://www.example.com/design",
            "hello@example.com",
            "#5B7CFA",
            "项目会议记录\n把想法整理清楚，让每一次复制都有迹可循。\n\n本周计划\n1. 整理设计参考\n2. 确认交互细节\n3. 完成体验检查",
            "拾遗"
        ]
        for (index, text) in samples.enumerated() {
            clipboard.record(ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]], date: Date(), source: "Safari浏览器", isPinned: index == 3))
        }
        filter()
        show()
        panel.contentView!.layoutSubtreeIfNeeded()
        flashFooter("短提示", after: 0.05)
        showFooterWarning("持续警告")
        // 启动后焦点可能仍在切换，等面板可接收键鼠事件再开始模拟操作。
        func whenReady(_ remaining: Int, run: @escaping () -> Void) {
            if panel.isVisible && panel.isKeyWindow {
                run()
                return
            }
            guard remaining > 0 else { fatalError("预览面板未获得焦点") }
            show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { whenReady(remaining - 1, run: run) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            whenReady(30) { self.capturePreviewStates() }
        }
    }

    private func capturePreviewStates() {
        /// 把视图渲染成 PNG 写到 /tmp
        func export(_ view: NSView, _ name: String) {
            view.layoutSubtreeIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/" + name + ".png"))
        }
        precondition(!self.warningLabel.isHidden && self.warningLabel.stringValue == "持续警告")
        self.clearFooterWarning()
        self.verifyPreviewInteractions()
        self.themeStore.mode = .dark
        self.applyTheme()
        export(self.panel.contentView!, "shiyi-clipboard-preview")
        let initialSize = self.panel.frame.size
        self.panel.setContentSize(self.panel.minSize)
        export(self.panel.contentView!, "shiyi-clipboard-narrow")
        self.panel.setContentSize(self.panel.maxSize)
        export(self.panel.contentView!, "shiyi-clipboard-wide")
        self.panel.setContentSize(initialSize)
        self.themeStore.mode = .light
        self.applyTheme()
        export(self.panel.contentView!, "shiyi-clipboard-preview-light")
        self.themeStore.mode = .dark
        self.applyTheme()
        self.selectFilterKind(.email)
        precondition(self.clipboardResults.count == 1 && self.clipboardResults[0].kind == .email)
        self.input.stringValue = "不存在的内容"
        self.filter()
        precondition(self.clipboardResults.isEmpty && !self.copyButton.isEnabled)
        export(self.panel.contentView!, "shiyi-clipboard-empty")
        self.flashFooter("短提示", after: 0.03)
        self.flashFooter("长提示", after: 0.15)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            precondition(!self.warningLabel.isHidden && self.warningLabel.stringValue == "长提示")
        }
        self.openSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            precondition(self.warningLabel.isHidden)
            export(self.settingsWindow!.contentView!, "shiyi-clipboard-settings")
            self.themeStore.mode = .light
            self.settingsController?.applyTheme()
            export(self.settingsWindow!.contentView!, "shiyi-clipboard-settings-light")
            self.themeStore.mode = .system
            self.checkStorageSettings()
        }
    }


    private func checkStorageSettings() {
        let settings = settingsController!
        let menu = settings.limitMenu
        let store = clipboard
        precondition(store.storageError == nil && settings.storageTitle.stringValue.contains("本地存储"))
        func choose(_ mb: Int) {
            menu.selectItem(withTag: mb)
            let sent = menu.sendAction(menu.action, to: menu.target)
            precondition(sent)
        }
        func waitUntil(_ label: String, _ ready: @escaping () -> Bool,
                       attempts: Int = 200, next: @escaping () -> Void) {
            if ready() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: next)
                return
            }
            guard attempts > 0 else { fatalError("预览超时：\(label)") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                waitUntil(label, ready, attempts: attempts - 1, next: next)
            }
        }
        func respond(_ label: String, _ result: NSApplication.ModalResponse, next: @escaping () -> Void) {
            waitUntil(label, { settings.window.attachedSheet?.isVisible == true }) {
                guard let sheet = settings.window.attachedSheet else { fatalError("确认框已关闭：\(label)") }
                settings.window.endSheet(sheet, returnCode: result)
                waitUntil("等待关闭" + label, { settings.window.sheets.isEmpty && !sheet.isVisible }, next: next)
            }
        }
        choose(200)
        precondition(store.historyLimit == 200_000_000)
        choose(100)
        respond("取消调低", .alertFirstButtonReturn) {
            precondition(store.historyLimit == 200_000_000 && store.items.count == 5)
            choose(100)
            respond("确认调低", .alertSecondButtonReturn) {
                precondition(store.historyLimit == 100_000_000 && store.items.count == 5)
                let directory = store.location.cache
                try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let sample = store.items[0].fingerprint + "-40.png"
                try! Data(repeating: 1, count: 4096).write(to: directory.appendingPathComponent(sample))
                settings.refreshStorage()
                precondition(settings.cacheButton.isEnabled)
                settings.cacheButton.onClick?()
                respond("清理缓存", .alertSecondButtonReturn) {
                    precondition(store.usage.cache == 0 && store.items.count == 5)
                    let cleared = self.settingsDidClearHistory()
                    precondition(cleared)
                    precondition(store.items.isEmpty && self.deletedItems.isEmpty && self.pinnedImagePanels.isEmpty)
                    let backup = self.clipboard
                    let damaged = HistoryLocation.isolated(self.historyLocation.directory.deletingLastPathComponent().appendingPathComponent("broken"))
                    try! FileManager.default.createDirectory(at: damaged.directory, withIntermediateDirectories: true)
                    try! Data("sample".utf8).write(to: damaged.database)
                    self.clipboard = ClipboardStore(defaults: self.defaults, location: damaged)
                    self.show()
                    precondition(self.clipboard.storageError != nil && !self.warningLabel.isHidden)
                    precondition(self.warningLabel.stringValue.contains("暂停写入"))
                    self.clipboard = backup
                    print("PASS: 窗口渲染、设置容量调整、取消、确认、清理缓存、清空及读取失败提示")
                    NSApp.terminate(nil)
                }
            }
        }
    }

    private func verifyPreviewInteractions() {
        func click(_ window: NSWindow, _ point: NSPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
        }
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) {
            NSApp.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
        }
        key(48, "\t", .shift)
        precondition(activeKind == ClipKind.nextFilter(after: nil))
        selectFilterKind(nil)
        let sample = ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("追加样本".utf8)]],
                              date: Date(), source: "Test")
        let selected = clipboardResults[table.selectedRow].fingerprint
        clipboard.record(sample)
        filter()
        precondition(clipboardResults[table.selectedRow].fingerprint == selected)
        table.selectRowIndexes(IndexSet(integer: clipboardResults.firstIndex { $0.fingerprint == sample.fingerprint }!), byExtendingSelection: false)
        toggleCurrentPin()
        precondition(clipboardResults[table.selectedRow].isPinned && preview.string == sample.text)
        deleteSelected()
        precondition(table.numberOfRows == clipboardResults.count)
        undoDelete()
        precondition(table.numberOfRows == clipboardResults.count && clipboardResults.first?.fingerprint == sample.fingerprint)
        clipboard.remove(fingerprint: sample.fingerprint)
        filter()
        clearFooterWarning()
        let original = panel.frame
        for size in [panel.minSize, panel.maxSize] {
            panel.setContentSize(size)
            panel.contentView!.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            let button = shortcutBtn.convert(NSPoint(x: 40, y: 12), to: nil)
            precondition(panel.contentView!.hitTest(button) === shortcutBtn)
            click(panel, button)
            precondition(shortcutPopover != nil)
            click(panel, shortcutPopover!.convert(NSPoint(x: 12, y: 12), to: nil))
            precondition(shortcutPopover != nil)
            click(panel, button)
            precondition(shortcutPopover == nil)
            click(panel, button)
            click(panel, NSPoint(x: 10, y: 10))
            precondition(shortcutPopover == nil)
            key(44, "/", .command)
            precondition(shortcutPopover != nil)
            key(53, "\u{1b}", [])
            precondition(shortcutPopover == nil && panel.isVisible)
        }
        panel.setFrame(original, display: true)
        for query in ["xm", "hyjl", "不存在", ""] {
            input.stringValue = query
            filter()
            let storage = preview.textStorage!
            var count = 0
            storage.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: storage.length)) {
                value, range, _ in
                if value != nil { count += range.length }
            }
            precondition(count == (query == "xm" ? 2 : query == "hyjl" ? 4 : 0))
        }
        let pin = ImagePinPanel(image: NSImage(size: NSSize(width: 300, height: 300)), palette: .dark)
        for screen in NSScreen.screens {
            let edge = NSPoint(x: screen.visibleFrame.maxX - 1, y: screen.visibleFrame.minY + 1)
            PinContextMenu.show(for: pin, at: edge, palette: .dark)
            let menu = NSApp.windows.first { $0.isVisible && $0.contentView is PinContextMenu.ContextMenuView }!
            precondition(screen.visibleFrame.contains(menu.frame))
            click(menu, NSPoint(x: 12, y: 245))
            precondition(menu.isVisible)
            click(panel, NSPoint(x: 12, y: 245))
            precondition(!menu.isVisible)
            for y: CGFloat in [108, 78, 200, 170, 244] {
                PinContextMenu.show(for: pin, at: edge, palette: .dark)
                let window = NSApp.windows.first { $0.isVisible && $0.contentView is PinContextMenu.ContextMenuView }!
                let view = window.contentView as! PinContextMenu.ContextMenuView
                let action = view.onAction
                var actions = 0
                view.onAction = { actions += 1; action?($0) }
                click(window, view.convert(NSPoint(x: 50, y: y), to: nil))
                precondition(!window.isVisible && actions == 1)
            }
        }
        print("PASS: 快捷键面板点击、⌘/、Esc、搜索切换与清空、贴屏菜单，屏幕数 \(NSScreen.screens.count)")
    }
}
