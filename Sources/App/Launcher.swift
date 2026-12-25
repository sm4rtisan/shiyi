import Cocoa
import Carbon

/// 应用主控制器：持有面板、列表、详情与设置窗口，负责剪贴板轮询、快捷键和全部交互调度。面板内容视图是翻转坐标系（y 轴向下）
final class Launcher: NSObject, NSApplicationDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, SettingsWindowDelegate {
    let defaults = CommandLine.arguments.contains("--render-preview") ? UserDefaults(suiteName: "shiyi.design-preview")! : .standard
    lazy var clipboard = ClipboardStore(defaults: defaults)
    lazy var hotKeyStore = HotKeyStore(defaults: defaults)
    lazy var deleteHotKeyStore = HotKeyStore(defaults: defaults, storageKey: "deleteHotKey", fallback: .deleteDefault)
    lazy var themeStore = ThemeStore(defaults: defaults)

    private var timestamps: [Date: ClipTimestamp] = [:]
    private(set) var clipboardResults: [ClipItem] = []
    private var refreshingList = false

    func timestamp(for date: Date) -> ClipTimestamp {
        if let cached = timestamps[date] { return cached }
        if timestamps.count >= 512 { timestamps.removeAll(keepingCapacity: true) }
        let value = ClipTimestamp(date)
        timestamps[date] = value
        return value
    }
    var deletedItems: [ClipItem] = []
    var pinnedImagePanels: [String: ImagePinPanel] = [:]

    var activeKind: ClipKind? = nil
    var clipboardTimer: Timer?
    var lastChange = NSPasteboard.general.changeCount
    var settingsController: SettingsWindowController?
    var settingsWindow: NSWindow? { settingsController?.window }

    var panel: ClipboardPanel!
    private var hasPositionedPanel = false
    private let glassView = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 800, height: 548))
    private let rootView = StyledView(frame: NSRect(x: 0, y: 0, width: 800, height: 548))

    // Topbar (macOS Spotlight 风格开放式搜索栏)
    private let topbar = StyledView(frame: NSRect(x: 0, y: 0, width: 800, height: 56))
    private let topbarLine = StyledView(frame: NSRect(x: 16, y: 55.5, width: 768, height: 0.5))
    private let searchIconView = NSImageView(frame: NSRect(x: 20, y: 19, width: 18, height: 18))
    let input = NSTextField(frame: NSRect(x: 48, y: 15, width: 616, height: 26))
    private let searchKbd = StyledView(frame: NSRect(x: 672, y: 18, width: 38, height: 20))
    private let clearSearchX = HoverIconButton(frame: NSRect(x: 682, y: 16, width: 24, height: 24))
    private let searchKbdLabel = makeLabel(PanelShortcut.search.keys.joined(separator: " "), size: PanelFontSize.caption, weight: .medium)
    private let themeBtn = HoverIconButton(frame: NSRect(x: 720, y: 14, width: 28, height: 28))
    private let settingsBtn = HoverIconButton(frame: NSRect(x: 756, y: 14, width: 28, height: 28))
    private var popoverClickMonitor: Any?

    // 分类筛选栏
    private let categoryBar = FlippedView(frame: NSRect(x: 0, y: 56, width: 800, height: 42))
    private let categoryLine = StyledView(frame: NSRect(x: 16, y: 41.5, width: 768, height: 0.5))
    private let categoryTrack = StyledView(frame: .zero)
    private var categoryPills: [(kind: ClipKind?, title: String, button: PillButton)] = []

    // Main Split
    private let sidebar = StyledView(frame: NSRect(x: 0, y: 98, width: 268, height: 410))
    private let sidebarDivider = StyledView(frame: NSRect(x: 267.5, y: 8, width: 0.5, height: 394))
    private let listHeaderTitle = makeLabel("全部记录", size: PanelFontSize.caption, weight: .semibold)
    private let countLabel = makeLabel("0 条", size: PanelFontSize.caption, weight: .medium)
    private let listScroll = NSScrollView(frame: NSRect(x: 8, y: 30, width: 252, height: 374))
    let table = NSTableView()
    // 列表空状态：图标 + 主文案 + 副文案 + 清空搜索，成一组居中
    private let emptyIcon = NSImageView(frame: NSRect(x: 119, y: 132, width: 30, height: 30))
    private var emptyIconKind: VectorIcon = .search
    private let emptyMain = makeLabel("", size: PanelFontSize.body, weight: .medium)
    private let emptySub = makeLabel("", size: PanelFontSize.caption, weight: .regular)
    private let clearSearchBtn = PillButton(frame: NSRect(x: 84, y: 218, width: 100, height: 26))

    // Detail Pane
    let detailPane = StyledView(frame: NSRect(x: 268, y: 98, width: 532, height: 410))
    let detailHeader = StyledView(frame: NSRect(x: 0, y: 0, width: 532, height: 58))
    let detailHeaderLine = StyledView(frame: NSRect(x: 14, y: 57.5, width: 504, height: 0.5))
    let detailBadgesWrap = FlippedView(frame: NSRect(x: 14, y: 9, width: 410, height: 18))
    let detailTitle = makeLabel("", size: PanelFontSize.title, weight: .semibold)
    let pinBtn = HoverIconButton(frame: NSRect(x: 422, y: 12, width: 28, height: 28))
    let quickCopyBtn = HoverIconButton(frame: NSRect(x: 456, y: 12, width: 28, height: 28))
    let screenPinBtn = HoverIconButton(frame: NSRect(x: 490, y: 12, width: 28, height: 28))

    let previewCard = StyledView(frame: NSRect(x: 14, y: 66, width: 504, height: 336))
    let previewScroll = NSScrollView(frame: NSRect(x: 1, y: 1, width: 502, height: 334))
    let preview = NSTextView()
    let previewImage = ClickableImageView(frame: NSRect(x: 14, y: 14, width: 476, height: 308))
    let colorSwatch = StyledView(frame: NSRect(x: 14, y: 294, width: 28, height: 28))
    let previewTagPill = StyledView(frame: .zero)
    let previewTagLabel = makeLabel("纯文本", size: PanelFontSize.badge, weight: .medium)

    // Footer
    private let footer = StyledView(frame: NSRect(x: 0, y: 508, width: 800, height: 40))
    private let footerLine = StyledView(frame: NSRect(x: 16, y: 0, width: 768, height: 0.5))
    private let brandLogo = StyledView(frame: NSRect(x: 16, y: 10.5, width: 19, height: 19))
    private let brandText = makeLabel("拾遗", size: 12, weight: .semibold)
    private let shortcutsWrap = FlippedView(frame: NSRect(x: 140, y: 10, width: 420, height: 20))
    private var kbdChips: [KeycapView] = []
    private var shortcutTexts: [NSTextField] = []
    let warningLabel = makeLabel("", size: PanelFontSize.caption, weight: .medium)
    let copyButton = PillButton(frame: NSRect(x: 688, y: 7, width: 96, height: 26))
    let shortcutBtn = PillButton(frame: NSRect(x: 576, y: 7, width: 102, height: 26))
    var shortcutPopover: ShortcutPopoverView?

    var hotKey: EventHotKeyRef?
    var hotKeyRegistrationFailed = false
    // 强引用保住 NSRunningApplication 实例（NSWorkspace 可能提前释放后台应用的实例，weak 会被意外置 nil）
    var previousApp: NSRunningApplication?
    var workspaceObserver: Any?
    var keyMonitor: Any?
    var hasPromptedAccessibility = false
    var menuItem: NSStatusItem!
    var openMenuItem: NSMenuItem!

    var clipboardStore: ClipboardStore { clipboard }
    var isHotKeyRegistrationFailed: Bool { hotKeyRegistrationFailed }

    /// 启动入口：构建面板与状态栏、注册热键、开始轮询，然后显示面板
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        themeStore.onChange = { [weak self] in
            self?.applyTheme()
            self?.settingsController?.applyTheme()
        }
        themeStore.startObservingSystem()

        setupPanel()
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.timestamps.removeAll()
                self?.reloadList()
            }
        }
        setupStatusBar()
        installHotKeyHandler()
        installPanelKeyMonitor()
        applyTheme()

        if CommandLine.arguments.contains("--render-preview") {
            runPreviewCapture()
            return
        }

        let registered = registerHotKey(hotKeyStore.shortcut)
        clipboard.onOCRUpdated = { [weak self] in
            guard let self, self.panel.isVisible,
                  !self.input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            self.filter()
        }
        clipboard.prewarmPinyin()
        clipboard.prewarmImageOCR()
        observeWorkspaceActivation()
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.pollClipboard() }
        filter()
        let launchSource = NSAppleEventManager.shared().currentAppleEvent?
            .paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        if launchSource != keyAELaunchedAsLogInItem {
            show()
        }
        if !registered {
            showFooterWarning("快捷键 \(hotKeyStore.shortcut.displayString) 被占用，可在设置中修改")
        }
    }

    /// 构建悬浮面板，以及顶栏、分类胶囊栏、列表与详情、底栏；支持拖拽移动、边缘缩放，并在失去焦点时自动收起
    private func setupPanel() {
        // nonactivatingPanel：呼出面板时不激活本应用——不抢焦点、不进 ⌘Tab 列表、无激活节流
        panel = ClipboardPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: 548), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.minSize = NSSize(width: 680, height: 440)
        panel.maxSize = NSSize(width: 1400, height: 960)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.title = "拾遗"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.onCancel = { [weak self] in self?.handleEscape() }
        // 点击面板外（焦点转移到其他应用/窗口）时自动收起，与 Esc 行为一致
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.panel.isVisible, !self.panel.isViewingImage else { return }
            self.closeShortcutPopover()
            self.panel.orderOut(nil)
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            self?.layoutPanelContent()
        }

        // macOS 原生毛玻璃弹框底座：用 maskImage 精准裁切四角，避免无边框窗口四角露白
        glassView.blendingMode = .behindWindow
        glassView.state = .active
        glassView.autoresizingMask = [.width, .height]
        glassView.maskImage = makeRoundedGlassMask(cornerRadius: 24)
        glassView.wantsLayer = true
        glassView.layer?.cornerRadius = 24
        glassView.layer?.cornerCurve = .continuous
        glassView.layer?.masksToBounds = true

        rootView.autoresizingMask = [.width, .height]
        rootView.cornerRadius = 24
        rootView.borderWidth = 1
        rootView.wantsLayer = true
        rootView.layer?.masksToBounds = true
        glassView.addSubview(rootView)
        panel.contentView = glassView

        setupTopbar()
        setupCategoryBar()
        setupMainSplit()
        setupFooter()
        layoutPanelContent()
    }

    /// 响应窗口缩放，重新布局顶栏、分类胶囊栏、侧栏、详情区与底栏
    private func layoutPanelContent() {
        let w = max(680, glassView.bounds.width)
        let h = max(440, glassView.bounds.height)
        rootView.frame = NSRect(x: 0, y: 0, width: w, height: h)

        // Topbar
        topbar.frame = NSRect(x: 0, y: 0, width: w, height: 56)
        topbarLine.frame = NSRect(x: 16, y: 55.5, width: w - 32, height: 0.5)
        settingsBtn.frame = NSRect(x: w - 44, y: 14, width: 28, height: 28)
        themeBtn.frame = NSRect(x: w - 80, y: 14, width: 28, height: 28)
        searchKbd.frame = NSRect(x: w - 128, y: 18, width: 38, height: 20)
        clearSearchX.frame = NSRect(x: w - 118, y: 16, width: 24, height: 24)
        input.frame = NSRect(x: 48, y: 15, width: max(120, w - 184), height: 26)

        // Category Bar
        categoryBar.frame = NSRect(x: 0, y: 56, width: w, height: 42)
        categoryLine.frame = NSRect(x: 16, y: 41.5, width: w - 32, height: 0.5)
        categoryTrack.frame = NSRect(x: 16, y: 9, width: w - 32, height: 24)
        PanelLayout.placeSegments(categoryPills.map(\.button), in: categoryTrack.frame)

        // Main Split
        let splitH = max(200, h - 98 - 40)
        let sidebarW = min(320, max(240, floor(w * 0.335)))
        let detailW = w - sidebarW

        sidebar.frame = NSRect(x: 0, y: 98, width: sidebarW, height: splitH)
        sidebarDivider.frame = NSRect(x: sidebarW - 0.5, y: 8, width: 0.5, height: max(0, splitH - 16))
        listHeaderTitle.frame = NSRect(x: 16, y: 10, width: 120, height: 14)
        countLabel.frame = NSRect(x: sidebarW - 94, y: 10, width: 80, height: 14)
        listScroll.frame = NSRect(x: 8, y: 30, width: sidebarW - 16, height: max(0, splitH - 36))
        if let col = table.tableColumns.first {
            col.width = max(200, listScroll.bounds.width - 2)
        }
        table.sizeLastColumnToFit()

        let emptyCenterY = max(80, (splitH - 110) / 2)
        emptyIcon.frame = NSRect(x: (sidebarW - 30) / 2, y: emptyCenterY, width: 30, height: 30)
        emptyMain.frame = NSRect(x: 16, y: emptyCenterY + 38, width: sidebarW - 32, height: 17)
        emptySub.frame = NSRect(x: 18, y: emptyCenterY + 58, width: sidebarW - 36, height: 16)
        let clearW = clearSearchBtn.frame.width
        clearSearchBtn.frame = NSRect(x: (sidebarW - clearW) / 2, y: emptyCenterY + 86, width: clearW, height: 26)

        detailPane.frame = NSRect(x: sidebarW, y: 98, width: detailW, height: splitH)
        detailHeader.frame = NSRect(x: 0, y: 0, width: detailW, height: 58)
        layoutDetailHeader()

        let cardW = max(200, detailW - 28)
        let cardH = max(120, splitH - 74)
        previewCard.frame = NSRect(x: 14, y: 66, width: cardW, height: cardH)
        previewScroll.frame = NSRect(x: 1, y: 1, width: cardW - 2, height: cardH - 2)
        preview.frame = NSRect(x: 0, y: 0, width: cardW - 2, height: max(cardH - 2, preview.frame.height))
        previewImage.frame = NSRect(x: 14, y: 14, width: max(40, cardW - 28), height: max(40, cardH - 28))
        colorSwatch.frame = NSRect(x: 14, y: max(14, cardH - 42), width: 28, height: 28)
        layoutPreviewTag()

        // Footer
        footer.frame = NSRect(x: 0, y: h - 40, width: w, height: 40)
        footerLine.frame = NSRect(x: 16, y: 0, width: w - 32, height: 0.5)
        copyButton.frame = NSRect(x: w - 112, y: 7, width: 96, height: 26)
        shortcutBtn.frame = NSRect(x: w - 224, y: 7, width: 102, height: 26)
        warningLabel.frame = NSRect(x: 90, y: 12, width: max(160, w - 330), height: 16)

        if let popover = shortcutPopover {
            popover.frame.origin = NSPoint(x: w - popover.frame.width - 16, y: h - 46 - popover.frame.height)
        }
        panel.invalidateShadow()
    }

    /// 顶栏：macOS 开放式搜索栏（大字号无框输入）+ 右侧圆形主题与设置按钮
    private func setupTopbar() {
        rootView.addSubview(topbar)
        topbar.addSubview(topbarLine)
        topbar.addSubview(searchIconView)

        input.font = .systemFont(ofSize: 17, weight: .regular)
        input.isBordered = false
        input.focusRingType = .none
        input.drawsBackground = false
        input.delegate = self
        topbar.addSubview(input)

        searchKbd.cornerRadius = 5
        searchKbd.borderWidth = 1
        searchKbdLabel.frame = NSRect(x: 0, y: 3, width: 38, height: 14)
        searchKbdLabel.alignment = .center
        searchKbd.addSubview(searchKbdLabel)
        topbar.addSubview(searchKbd)

        clearSearchX.cornerRadius = 12
        clearSearchX.borderWidth = 0
        clearSearchX.icon = .close
        clearSearchX.iconSize = 10
        clearSearchX.toolTip = "清空搜索"
        clearSearchX.isHidden = true
        clearSearchX.onClick = { [weak self] in
            _ = self?.input.abortEditing()   // 废弃字段编辑器中的编辑副本，显示立即清空
            self?.input.stringValue = ""
            self?.filter()
            self?.panel.makeFirstResponder(self?.input)
        }
        topbar.addSubview(clearSearchX)

        themeBtn.cornerRadius = 14
        themeBtn.borderWidth = 0.75
        themeBtn.iconSize = 13
        themeBtn.onClick = { [weak self] in self?.themeStore.cycleMode() }
        topbar.addSubview(themeBtn)

        settingsBtn.cornerRadius = 14
        settingsBtn.borderWidth = 0.75
        settingsBtn.icon = .settings
        settingsBtn.iconSize = 13
        settingsBtn.toolTip = "设置"
        settingsBtn.onClick = { [weak self] in self?.openSettings() }
        topbar.addSubview(settingsBtn)
    }

    /// 分类筛选栏：仿系统分段控件，轨道内排布等宽的段
    private func setupCategoryBar() {
        rootView.addSubview(categoryBar)
        categoryTrack.cornerRadius = 7
        categoryBar.addSubview(categoryTrack)
        categoryBar.addSubview(categoryLine)

        for kind in ClipKind.filters {
            let title = kind?.rawValue ?? "全部"
            let btn = PillButton(frame: .zero)
            btn.cornerRadius = 5
            btn.label.stringValue = title
            btn.label.font = .systemFont(ofSize: PanelFontSize.body, weight: .regular)
            btn.onClick = { [weak self] in self?.selectFilterKind(kind) }
            categoryBar.addSubview(btn)
            categoryPills.append((kind: kind, title: title, button: btn))
        }
    }

    /// 刷新分类分段的选中态、主题配色与数量提示
    private func refreshCategoryPills() {
        let p = themeStore.palette
        for entry in categoryPills {
            let isSelected = entry.kind == activeKind
            let count = clipboard.count(for: entry.kind)
            entry.button.toolTip = "\(entry.title)（\(count) 条）"
            // 与系统分段控件一致：选中段整块抬起的底色 + 主文字色，不加粗、不换强调色
            entry.button.normalFill = isSelected ? p.segmentSelected : .clear
            entry.button.hoverFill = isSelected ? p.segmentSelected : p.hover
            entry.button.normalBorder = .clear
            entry.button.hoverBorder = .clear
            entry.button.normalTextColor = isSelected ? p.textPrimary : p.textSecondary
            entry.button.hoverTextColor = p.textPrimary
            entry.button.applyVisualState()
        }
    }

    /// 左侧列表与右侧详情：表头、空状态、预览卡与操作按钮
    private func setupMainSplit() {
        rootView.addSubview(sidebar)
        sidebar.addSubview(sidebarDivider)

        listHeaderTitle.frame = NSRect(x: 16, y: 10, width: 120, height: 14)
        sidebar.addSubview(listHeaderTitle)
        countLabel.frame = NSRect(x: 174, y: 10, width: 80, height: 14)
        countLabel.alignment = .right
        sidebar.addSubview(countLabel)

        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("clipboard"))
        column.width = 250
        table.addTableColumn(column)
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.rowHeight = 46
        table.focusRingType = .none
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(launch)
        listScroll.documentView = table
        table.sizeLastColumnToFit()
        sidebar.addSubview(listScroll)

        updateEmptyIcon()
        emptyMain.alignment = .center
        emptyMain.frame = NSRect(x: 20, y: 170, width: 228, height: 17)
        emptySub.alignment = .center
        emptySub.lineBreakMode = .byTruncatingTail
        emptySub.frame = NSRect(x: 22, y: 190, width: 224, height: 16)

        clearSearchBtn.cornerRadius = 6
        clearSearchBtn.icon = .close
        clearSearchBtn.iconSize = 10
        clearSearchBtn.borderWidth = 0.75
        clearSearchBtn.label.stringValue = "清空搜索"
        clearSearchBtn.label.font = .systemFont(ofSize: PanelFontSize.caption, weight: .medium)
        // 宽度随文字自适应并在侧栏居中
        let clearW = ceil(clearSearchBtn.label.fittingSize.width) + 10 + 5 + 22
        clearSearchBtn.frame = NSRect(x: (268 - clearW) / 2, y: 218, width: clearW, height: 26)
        clearSearchBtn.onClick = { [weak self] in
            _ = self?.input.abortEditing()   // 同上
            self?.input.stringValue = ""
            self?.filter()
            self?.panel.makeFirstResponder(self?.input)
        }
        for view in [emptyIcon, emptyMain, emptySub, clearSearchBtn] { sidebar.addSubview(view) }

        rootView.addSubview(detailPane)
        detailPane.addSubview(detailHeader)
        detailHeader.addSubview(detailHeaderLine)
        detailHeader.addSubview(detailBadgesWrap)
        detailTitle.frame = NSRect(x: 14, y: 31, width: 410, height: 20)
        detailHeader.addSubview(detailTitle)

        screenPinBtn.cornerRadius = 14
        screenPinBtn.borderWidth = 0.75
        screenPinBtn.icon = .monitor
        screenPinBtn.iconSize = 13
        screenPinBtn.isHidden = true
        screenPinBtn.onClick = { [weak self] in self?.pinSelectedImage() }
        detailHeader.addSubview(screenPinBtn)

        pinBtn.cornerRadius = 14
        pinBtn.borderWidth = 0.75
        pinBtn.icon = .pin
        pinBtn.iconSize = 13
        pinBtn.toolTip = "置顶（⌘P）"
        pinBtn.onClick = { [weak self] in self?.toggleCurrentPin() }
        detailHeader.addSubview(pinBtn)

        quickCopyBtn.cornerRadius = 14
        quickCopyBtn.borderWidth = 0.75
        quickCopyBtn.icon = .copy
        quickCopyBtn.iconSize = 13
        quickCopyBtn.toolTip = "仅复制"
        quickCopyBtn.onClick = { [weak self] in self?.copyCurrentOnly() }
        detailHeader.addSubview(quickCopyBtn)

        previewCard.cornerRadius = 10
        previewCard.borderWidth = 0.75
        previewScroll.hasVerticalScroller = true
        previewScroll.autohidesScrollers = true
        previewScroll.drawsBackground = false
        preview.isEditable = false
        preview.isSelectable = true
        preview.drawsBackground = false
        preview.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        preview.textContainerInset = NSSize(width: 14, height: 14)
        preview.isVerticallyResizable = true
        preview.autoresizingMask = [.width]
        preview.textContainer?.widthTracksTextView = true
        previewScroll.documentView = preview
        previewCard.addSubview(previewScroll)

        previewImage.toolTip = "点击快速查看"
        previewImage.onClick = { [weak self] in
            guard let self, let image = self.previewImage.image else { return }
            self.panel.showImage(image)
        }
        previewImage.imageScaling = .scaleProportionallyUpOrDown
        previewImage.isHidden = true
        previewImage.wantsLayer = true
        previewImage.layer?.cornerRadius = 10
        previewImage.layer?.cornerCurve = .continuous
        previewImage.layer?.masksToBounds = true
        previewCard.addSubview(previewImage)

        colorSwatch.cornerRadius = 8
        colorSwatch.borderWidth = 1
        colorSwatch.isHidden = true
        previewCard.addSubview(colorSwatch)

        previewTagPill.cornerRadius = 5
        previewTagLabel.frame = NSRect(x: 6, y: 1.5, width: 100, height: 12)
        previewTagPill.addSubview(previewTagLabel)
        previewCard.addSubview(previewTagPill)
        detailPane.addSubview(previewCard)
    }

    /// 底栏：品牌、常用键帽提示、快捷键面板按钮与粘贴按钮
    private func setupFooter() {
        rootView.addSubview(footer)
        footer.addSubview(footerLine)

        // 朱砂方印"拾"字：矢量绘制，19px 下依然清晰
        brandLogo.cornerRadius = 5.5
        brandLogo.fillColor = NSColor(hex: 0xc92a2a)
        let brandChar = makeLabel("拾", size: 12, weight: .bold, color: .white)
        brandChar.alignment = .center
        brandChar.frame = NSRect(x: 0, y: 2, width: 19, height: 15)
        brandLogo.addSubview(brandChar)
        footer.addSubview(brandLogo)

        brandText.frame = NSRect(x: 41, y: 12, width: 40, height: 16)
        footer.addSubview(brandText)

        footer.addSubview(shortcutsWrap)
        buildFooterShortcuts()

        warningLabel.frame = NSRect(x: 90, y: 12, width: 450, height: 16)
        warningLabel.alignment = .center
        warningLabel.isHidden = true
        footer.addSubview(warningLabel)

        copyButton.cornerRadius = 7
        copyButton.label.stringValue = "粘贴内容 ↵"
        copyButton.label.font = .systemFont(ofSize: PanelFontSize.body, weight: .regular)
        copyButton.onClick = { [weak self] in self?.launch() }
        footer.addSubview(copyButton)

        shortcutBtn.cornerRadius = 7
        shortcutBtn.borderWidth = 0.75
        shortcutBtn.label.stringValue = PanelShortcut.help.keys.joined() + " 快捷键"
        shortcutBtn.label.font = .systemFont(ofSize: PanelFontSize.caption, weight: .medium)
        shortcutBtn.onClick = { [weak self] in self?.toggleShortcutPopover() }
        footer.addSubview(shortcutBtn)
    }

    /// 底栏键帽只列最常用的两项，其余收进快捷键面板
    private func buildFooterShortcuts() {
        // 常用项只留两条，其余收进快捷键面板（footer 右侧 ⌘/ 或按钮）
        let items: [([String], String)] = [
            (PanelShortcut.previous.keys + PanelShortcut.next.keys, "选择"),
            (PanelShortcut.close.keys, "收起"),
        ]
        // 每个按键一枚带边框的键帽
        var x: CGFloat = 68
        for (keys, desc) in items {
            for key in keys {
                let chip = KeycapView(key, palette: themeStore.palette)
                chip.frame.origin = NSPoint(x: x, y: 1)
                shortcutsWrap.addSubview(chip)
                kbdChips.append(chip)
                x = chip.frame.maxX + 3
            }
            let textLbl = makeLabel(desc, size: PanelFontSize.caption, weight: .regular)
            textLbl.frame = NSRect(x: x, y: 2.5, width: 26, height: 14)
            shortcutsWrap.addSubview(textLbl)
            shortcutTexts.append(textLbl)
            x += 36
        }
    }

    /// 按当前调色板为全部控件着色；两套主题共用同一套布局尺寸
    func applyTheme() {
        let p = themeStore.palette
        glassView.appearance = NSAppearance(named: p.effective == .dark ? .darkAqua : .aqua)
        glassView.material = .hudWindow
        rootView.fillColor = p.glassOverlay
        rootView.borderColor = p.glassBorder

        topbar.fillColor = .clear
        topbarLine.fillColor = p.separator
        categoryLine.fillColor = p.separator
        categoryTrack.fillColor = p.segmentTrack

        searchIconView.image = VectorIcon.search.image(size: 18, tint: p.textSecondary)
        input.textColor = p.textPrimary
        input.placeholderAttributedString = NSAttributedString(
            string: "搜索剪贴板历史...",
            attributes: [.foregroundColor: p.textMuted, .font: NSFont.systemFont(ofSize: 17, weight: .regular)]
        )
        clearSearchX.normalFill = p.pillFill
        clearSearchX.hoverFill = p.pillHoverFill
        clearSearchX.normalTint = p.textSecondary
        clearSearchX.hoverTint = p.textPrimary
        searchKbdLabel.textColor = p.textMuted

        shortcutBtn.normalFill = p.pillFill
        shortcutBtn.hoverFill = p.pillHoverFill
        shortcutBtn.normalBorder = p.pillBorder
        shortcutBtn.hoverBorder = p.borderStrong
        shortcutBtn.normalTextColor = p.textSecondary
        shortcutBtn.hoverTextColor = p.textPrimary

        let mode = themeStore.mode
        themeBtn.icon = mode.presentation.icon
        themeBtn.toolTip = "当前主题为\(mode.presentation.title)，点击切换到\(mode.next.presentation.title)"
        themeBtn.normalFill = p.pillFill
        themeBtn.hoverFill = p.pillHoverFill
        themeBtn.normalBorder = p.pillBorder
        themeBtn.hoverBorder = p.borderStrong
        themeBtn.normalTint = p.textSecondary
        themeBtn.hoverTint = p.textPrimary

        sidebar.fillColor = .clear
        sidebarDivider.fillColor = p.separator
        listHeaderTitle.textColor = p.textMuted
        clearSearchBtn.normalFill = p.pillFill
        clearSearchBtn.hoverFill = p.pillHoverFill
        clearSearchBtn.normalBorder = p.pillBorder
        clearSearchBtn.hoverBorder = p.borderStrong
        clearSearchBtn.normalTextColor = p.textSecondary
        clearSearchBtn.hoverTextColor = p.textPrimary
        countLabel.textColor = p.textMuted
        updateEmptyIcon()
        emptyMain.textColor = p.textSecondary
        emptySub.textColor = p.textMuted

        detailPane.fillColor = .clear
        detailHeader.fillColor = .clear
        detailHeaderLine.fillColor = p.separator
        detailTitle.textColor = p.textPrimary

        for btn in [pinBtn, quickCopyBtn, settingsBtn] {
            btn.normalFill = p.pillFill
            btn.hoverFill = p.pillHoverFill
            btn.normalBorder = p.pillBorder
            btn.hoverBorder = p.borderStrong
            btn.normalTint = p.textSecondary
            btn.hoverTint = p.textPrimary
        }

        previewCard.fillColor = p.cardGlassFill
        previewCard.borderColor = p.borderSubtle
        // 暗色模式下给白色截图一个深色底，避免刺眼
        previewImage.layer?.backgroundColor = p.effective == .dark
            ? NSColor(calibratedWhite: 0.16, alpha: 1).cgColor
            : NSColor.clear.cgColor
        preview.textColor = p.textPrimary
        previewTagPill.fillColor = p.hover
        previewTagLabel.textColor = p.textMuted

        footer.fillColor = .clear
        footerLine.fillColor = p.separator
        brandText.textColor = p.textPrimary
        warningLabel.textColor = p.warning

        for chip in kbdChips { chip.applyTheme(p) }
        searchKbd.fillColor = p.pillFill
        searchKbd.borderColor = p.pillBorder
        for lbl in shortcutTexts { lbl.textColor = p.textMuted }

        copyButton.normalFill = p.accent
        copyButton.hoverFill = p.accent.blended(withFraction: 0.12, of: .white) ?? p.accent
        copyButton.normalTextColor = .white
        copyButton.hoverTextColor = .white

        refreshCategoryPills()
        reloadList()
    }

    /// 重载期间忽略中间的选中变化，等选中行稳定后再更新一次详情。
    private func reloadList(selecting row: Int? = nil) {
        let selection = row ?? table.selectedRow
        refreshingList = true
        table.reloadData()
        if clipboardResults.indices.contains(selection) {
            table.selectRowIndexes(IndexSet(integer: selection), byExtendingSelection: false)
        }
        refreshingList = false
        updatePreview()
    }

    /// 菜单栏图标与菜单项（打开、设置、退出）
    private func setupStatusBar() {
        menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let iconURL = Bundle.main.url(forResource: "icon", withExtension: "svg"),
           let iconImage = NSImage(contentsOf: iconURL) {
            iconImage.size = NSSize(width: 18, height: 18)
            iconImage.isTemplate = true
            menuItem.button?.image = iconImage
        } else {
            menuItem.button?.title = "拾遗"
        }
        menuItem.button?.toolTip = "拾遗"
        menuItem.button?.setAccessibilityLabel("拾遗")

        let menu = NSMenu()
        openMenuItem = NSMenuItem(title: "打开拾遗  \(hotKeyStore.shortcut.displayString)", action: #selector(toggle), keyEquivalent: "")
        openMenuItem.target = self
        menu.addItem(openMenuItem)
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(quit), keyEquivalent: "q").target = self
        menuItem.menu = menu
    }

    /// 记录最近一次的前台应用，粘贴时回到该应用
    private func observeWorkspaceActivation() {
        if let front = NSWorkspace.shared.frontmostApplication, AutoPaster.shouldTrack(processIdentifier: front.processIdentifier) {
            previousApp = front
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            AutoPaster.activated(pid: app.processIdentifier)
            guard AutoPaster.shouldTrack(processIdentifier: app.processIdentifier) else { return }
            self?.previousApp = app
        }
    }

    /// 监听点击：落在弹层和触发按钮之外时关闭弹层
    private func installPopoverMonitor() {
        if let popoverClickMonitor { NSEvent.removeMonitor(popoverClickMonitor) }
        popoverClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let popover = self.shortcutPopover else { return event }
            func inside(_ view: NSView) -> Bool {
                event.window === view.window && view.bounds.contains(view.convert(event.locationInWindow, from: nil))
            }
            if !inside(popover) && !inside(self.shortcutBtn) {
                self.closeShortcutPopover()
            }
            return event
        }
    }

    /// 打开或关闭快捷键速查面板（锚在底栏上方）
    func toggleShortcutPopover() {
        if shortcutPopover != nil {
            closeShortcutPopover()
        } else {
            let popover = ShortcutPopoverView(palette: themeStore.palette, deleteKeyDisplay: deleteHotKeyStore.shortcut.displayString)
            // 翻转坐标系：y 从顶部起算，锚在底栏上方
            popover.frame = NSRect(x: rootView.bounds.width - popover.frame.width - 16, y: rootView.bounds.height - 46 - popover.frame.height, width: popover.frame.width, height: popover.frame.height)
            rootView.addSubview(popover)
            shortcutPopover = popover
            installPopoverMonitor()
        }
    }

    /// 关闭快捷键面板并移除点击监听
    func closeShortcutPopover() {
        shortcutPopover?.removeFromSuperview()
        shortcutPopover = nil
        if let monitor = popoverClickMonitor {
            NSEvent.removeMonitor(monitor)
            popoverClickMonitor = nil
        }
    }

    /// 切换类型筛选并刷新列表
    func selectFilterKind(_ kind: ClipKind?) {
        activeKind = kind
        listHeaderTitle.stringValue = kind?.rawValue ?? "全部记录"
        filter()
    }

    /// 列表的核心刷新：按搜索词与类型筛选，尽量保持选中项，并更新计数、空状态与按钮可用性
    func filter() {
        let selectedFingerprint = clipboardResults.indices.contains(table.selectedRow) ? clipboardResults[table.selectedRow].fingerprint : nil
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        clipboardResults = clipboard.search(query, kind: activeKind)
        let selection = selectedFingerprint.flatMap { fingerprint in
            clipboardResults.firstIndex { $0.fingerprint == fingerprint }
        } ?? 0
        countLabel.stringValue = "\(clipboardResults.count) 条"
        let isEmpty = clipboardResults.isEmpty
        let noResult = isEmpty && !query.isEmpty
        for view in [emptyIcon, emptyMain, emptySub] { view.isHidden = !isEmpty }
        if noResult {
            emptyMain.stringValue = "未拾得相关片段"
            emptySub.stringValue = noResultText(for: query)
        } else if activeKind != nil {
            emptyMain.stringValue = "未拾得相关片段"
            emptySub.stringValue = "该类型暂无记录"
        } else {
            emptyMain.stringValue = "暂无剪贴板记录"
            emptySub.stringValue = "复制内容后将自动出现在这里"
        }
        // 完全无记录用收件盘，搜索/筛选无结果用放大镜
        emptyIconKind = (query.isEmpty && activeKind == nil) ? .inbox : .search
        updateEmptyIcon()
        clearSearchBtn.isHidden = !noResult
        let hasQuery = !query.isEmpty
        searchKbd.isHidden = hasQuery
        clearSearchX.isHidden = !hasQuery
        copyButton.isEnabled = !clipboardResults.isEmpty
        pinBtn.isEnabled = !clipboardResults.isEmpty
        quickCopyBtn.isEnabled = !clipboardResults.isEmpty
        refreshCategoryPills()
        reloadList(selecting: selection)
    }

    /// 搜索框聚焦时切换放大镜图标色
    func updateSearchFocusRing(focused: Bool) {
        let p = themeStore.palette
        searchIconView.image = VectorIcon.search.image(size: 18, tint: focused ? p.accent : p.textSecondary)
    }

    func controlTextDidBeginEditing(_ obj: Notification) { updateSearchFocusRing(focused: true) }
    func controlTextDidEndEditing(_ obj: Notification) { updateSearchFocusRing(focused: false) }
    func controlTextDidChange(_ obj: Notification) { filter() }

    var rowCount: Int { clipboardResults.count }
    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    /// 列表行使用自定义的选中与悬停绘制
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rv = HistoryRowView()
        rv.palette = themeStore.palette
        return rv
    }

    /// 构建列表行：类型图标、首行标题（带搜索高亮）、副信息与右对齐的时间、置顶标记
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let p = themeStore.palette
        let clip = clipboardResults[row]
        let rowWidth = tableColumn?.width ?? tableView.bounds.width
        let cell = FlippedView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: 46))

        let typeColors = p.typeColors(for: clip.kind)
        let iconBox = StyledView(frame: NSRect(x: 9, y: 11, width: 24, height: 24))
        iconBox.cornerRadius = 6
        iconBox.fillColor = typeColors.bg
        let iconView = NSImageView(frame: NSRect(x: 6, y: 6, width: 12, height: 12))
        iconView.image = VectorIcon.forKind(clip.kind).image(size: 12, tint: typeColors.fg)
        iconBox.addSubview(iconView)
        cell.addSubview(iconBox)

        let titleWidth = rowWidth - 41 - (clip.isPinned ? 26 : 10)
        let title = makeLabel("", size: PanelFontSize.body, weight: .semibold, color: p.textPrimary)
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = matchedSnippet(for: clip, query: query)
        let displayTitle = snippet ?? clip.title
        title.attributedStringValue = highlightedString(displayTitle, base: [
            .font: NSFont.systemFont(ofSize: PanelFontSize.body, weight: .semibold),
            .foregroundColor: p.textPrimary,
        ], highlight: p.accent, ranges: clip.kind == .file ? fileRanges(clip, display: displayTitle, paths: false) : (snippet == nil ? [] : nil))
        title.frame = NSRect(x: 41, y: 6, width: titleWidth, height: 16)
        title.autoresizingMask = .width
        title.cell?.truncatesLastVisibleLine = true
        title.cell?.wraps = false
        cell.addSubview(title)

        if clip.isPinned {
            let pinView = NSImageView(frame: NSRect(x: rowWidth - 20, y: 8.5, width: 11, height: 11))
            pinView.autoresizingMask = .minXMargin
            pinView.image = VectorIcon.pinFilled.image(size: 11, tint: p.vermilion)
            cell.addSubview(pinView)
        }

        // 时间固定右对齐显示，类型/大小/来源从左侧开始，放不下时优先省略中间信息
        let timestamp = timestamp(for: clip.date)
        let timeLabel = makeLabel(timestamp.short, size: PanelFontSize.caption, weight: .regular, color: p.textMuted)
        timeLabel.toolTip = timestamp.full
        timeLabel.sizeToFit()
        let timeW = ceil(timeLabel.frame.width) + 2
        let rightEdge = rowWidth - 10 - (clip.isPinned ? 16 : 0)
        timeLabel.frame = NSRect(x: rightEdge - timeW, y: 24, width: timeW, height: 14)
        timeLabel.autoresizingMask = .minXMargin
        timeLabel.cell?.truncatesLastVisibleLine = true
        timeLabel.cell?.wraps = false
        cell.addSubview(timeLabel)

        let subText = "\(clip.kind.rawValue) · \(formatByteCount(clip.size)) · \(clip.source)"
        let sub = makeLabel(subText, size: PanelFontSize.caption, weight: .regular, color: p.textMuted)
        sub.frame = NSRect(x: 41, y: 24, width: rightEdge - timeW - 51, height: 14)
        sub.autoresizingMask = .width
        sub.cell?.truncatesLastVisibleLine = true
        sub.cell?.wraps = false
        cell.addSubview(sub)
        return cell
    }

    /// 把当前搜索词在文本中的出现位置高亮：主题色实底 + 白字，类似选中态
    /// 字面未命中但拼音首字母命中的（如搜 "gj" 命中"关键词"），逐字高亮对应汉字
    func highlightedString(_ text: String, base: [NSAttributedString.Key: Any], highlight: NSColor, ranges: [NSRange]? = nil) -> NSAttributedString {
        let attr = NSMutableAttributedString(string: text, attributes: base)
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        for found in ranges ?? SearchHighlight.matchRanges(in: text, query: query) {
            attr.addAttributes([
                .backgroundColor: highlight,
                .foregroundColor: NSColor.white,
            ], range: found)
        }
        return attr
    }

    func matchedSnippet(for item: ClipItem, query: String) -> String? {
        guard !query.isEmpty, item.kind != .file else { return nil }
        let text = item.kind == .image ? clipboard.ocrText(for: item) : item.text
        return SearchHighlight.snippet(in: text, query: query)
    }

    func fileRanges(_ item: ClipItem, display: String, paths: Bool) -> [NSRange] {
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let text = display as NSString
        var offset = 0
        var result: [NSRange] = []
        for file in item.files {
            let name = file.lastPathComponent
            let part = paths ? file.path : name
            let found = text.range(of: part, range: NSRange(location: offset, length: text.length - offset))
            guard found.location != NSNotFound else { break }
            offset = NSMaxRange(found)
            let base = offset - name.utf16.count
            for hit in SearchHighlight.matchRanges(in: name, query: query) {
                result.append(NSRange(location: base + hit.location, length: hit.length))
            }
        }
        return result
    }

    /// 搜索词先截到 12 个字符，仍放不下时继续缩短，保证左右引号完整显示
    private func noResultText(for query: String) -> String {
        let head = "没有找到包含「"
        let tail = "」的记录"
        func fits(_ text: String) -> Bool {
            emptySub.stringValue = text
            return ceil(emptySub.fittingSize.width) <= emptySub.frame.width
        }
        var keyword = String(query.prefix(12))
        if fits(head + keyword + tail) { return head + keyword + tail }
        while !keyword.isEmpty, !fits(head + keyword + "…" + tail) { keyword.removeLast() }
        return head + keyword + "…" + tail
    }

    /// 按空状态的类型切换列表空态图标
    private func updateEmptyIcon() {
        emptyIcon.image = emptyIconKind.image(size: 30, tint: themeStore.palette.textMuted.withAlphaComponent(0.45))
    }

    private var footerDismissal: DispatchWorkItem?

    /// 显示提示，并在指定秒数后恢复底栏键帽
    func flashFooter(_ text: String, isInfo: Bool = false, after seconds: TimeInterval = 2.5) {
        showFooterWarning(text, isInfo: isInfo)
        let work = DispatchWorkItem { [weak self] in self?.clearFooterWarning() }
        footerDismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// 在底栏显示提示：isInfo 用成功色，否则用警示色；期间隐藏键帽
    func showFooterWarning(_ text: String, isInfo: Bool = false) {
        footerDismissal?.cancel()
        footerDismissal = nil
        let p = themeStore.palette
        warningLabel.textColor = isInfo ? p.success : p.warning
        warningLabel.stringValue = text
        warningLabel.isHidden = false
        shortcutsWrap.isHidden = true
    }

    /// 隐藏提示并恢复底栏键帽
    func clearFooterWarning() {
        footerDismissal?.cancel()
        footerDismissal = nil
        warningLabel.isHidden = true
        shortcutsWrap.isHidden = false
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !refreshingList { updatePreview() }
    }

    /// 收起面板并打开设置窗口
    @objc func openSettings() {
        closeShortcutPopover()
        if settingsController == nil {
            settingsController = SettingsWindowController(delegate: self, themeStore: themeStore)
        }
        panel.orderOut(nil)
        settingsController!.show()
    }

    /// 显示面板并聚焦搜索框；首次居中，用户拖拽后保留上次位置
    func show() {
        if let front = NSWorkspace.shared.frontmostApplication, AutoPaster.shouldTrack(processIdentifier: front.processIdentifier) {
            previousApp = front
        }
        if !hasPositionedPanel {
            panel.center()
            hasPositionedPanel = true
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(input)
        updateSearchFocusRing(focused: true)
    }

    /// 呼出或收起面板；呼出时清空搜索、清理过期记录并选中最上面一条
    @objc func toggle() {
        if panel.isVisible {
            panel.dismissImage()
            closeShortcutPopover()
            panel.orderOut(nil)
        } else {
            input.stringValue = ""
            clipboard.purgeExpired()
            table.selectRowIndexes(IndexSet(), byExtendingSelection: false)
            filter()
            if !clipboardResults.isEmpty { table.scrollRowToVisible(0) }
            show()
        }
    }

    /// 退出应用
    func applicationWillTerminate(_ notification: Notification) {
        clipboard.flushHistory()
        clipboard.flushOCRCache()
    }

    @objc func quit() { NSApp.terminate(nil) }
}

final class ClickableImageView: NSImageView {
    var onClick: (() -> Void)?

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        guard event.clickCount == 1 else { return }
        onClick?()
    }
}
