import Cocoa

/// 固定图片右键菜单：自绘面板（头部状态 + 分组 + 勾选项 + 危险项）
enum PinContextMenu {
    private static var current: (panel: NSPanel, view: ContextMenuView)?
    private static var contextMenuMonitor: Any?
    private static var globalClickMonitor: Any?

    /// 弹出菜单并定位到光标处，靠近屏幕边缘时自动翻转
    static func show(for pin: ImagePinPanel, at point: NSPoint, palette: ThemePalette) {
        close()
        let view = ContextMenuView(palette: palette, zoom: pin.zoomFactor, opacity: pin.opacityLevel)
        let menuPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: view.frame.width, height: view.frame.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        menuPanel.isOpaque = false
        menuPanel.backgroundColor = .clear
        menuPanel.hasShadow = true
        menuPanel.level = .floating + 1
        menuPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        menuPanel.contentView = view

        var origin = point
        // 用光标所在的屏幕（多显示器时与主屏可见区域不同）
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        if let screen {
            let vf = screen.visibleFrame
            let w = view.frame.width
            let h = view.frame.height
            // 默认菜单左上角贴着光标（右下方展开）；右侧放不下则移到光标左侧
            var x = point.x + 2
            if x + w > vf.maxX - 8 { x = point.x - w - 6 }
            x = max(x, vf.minX + 8)
            // Cocoa 坐标 origin 为左下角：菜单顶部贴光标；下方放不下则翻转到光标上方
            var y = point.y - h - 4
            if y < vf.minY + 8 { y = point.y + 6 }
            y = min(y, vf.maxY - h - 8)
            origin = NSPoint(x: x, y: y)
        }
        menuPanel.setFrameOrigin(origin)
        menuPanel.makeKeyAndOrderFront(nil)
        current = (menuPanel, view)

        view.onAction = { [weak menuPanel, weak pin] action in
            switch action {
            case .scale100: pin?.setZoom(1)
            case .scale50: pin?.setZoom(0.5)
            case .opacity100: pin?.setOpacity(1)
            case .opacity60: pin?.setOpacity(0.6)
            case .close:
                menuPanel?.orderOut(nil)
                pin?.dismissPin()
            }
            close()
        }
        installCloseMonitor()
    }

    /// 关闭菜单并移除点击监听
    static func close() {
        current?.panel.orderOut(nil)
        current = nil
        if let monitor = contextMenuMonitor {
            NSEvent.removeMonitor(monitor)
            contextMenuMonitor = nil
        }
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    /// 点击菜单外关闭：本应用内的点击用 local 监视器，点击其他应用/桌面用 global 监视器
    /// （非激活面板下，点其他应用的事件不会经过本应用的 local 事件流）
    private static func installCloseMonitor() {
        if let contextMenuMonitor { NSEvent.removeMonitor(contextMenuMonitor) }
        contextMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            guard current != nil else { return event }
            if let view = current?.view {
                guard event.window === view.window else { close(); return event }
                let pt = view.convert(event.locationInWindow, from: nil)
                if !view.bounds.contains(pt) { close() }
            }
            return event
        }
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            if current != nil { close() }
        }
    }

    /// 菜单内容：头部状态、分组、带勾选的选项与危险项
    final class ContextMenuView: StyledView {
        enum Action { case scale100, scale50, opacity100, opacity60, close }
        var onAction: ((Action) -> Void)?
        private let palette: ThemePalette
        private let zoom: CGFloat
        private let opacity: CGFloat

        init(palette: ThemePalette, zoom: CGFloat, opacity: CGFloat) {
            self.palette = palette
            self.zoom = zoom
            self.opacity = opacity
            // 头部 38 + 大小组 20+60 + 分隔 12 + 透明组 20+60 + 分隔 12 + 关闭 30 + 底部 8
            let height: CGFloat = 260
            super.init(frame: NSRect(x: 0, y: 0, width: 228, height: height))

            cornerRadius = 12
            borderWidth = 1
            fillColor = palette.elevated
            borderColor = palette.borderSubtle

            // 头部：圆点 + 标题 + 状态胶囊
            let dot = StyledView(frame: NSRect(x: 14, y: 17, width: 7, height: 7))
            dot.cornerRadius = 3.5
            dot.fillColor = palette.accent
            addSubview(dot)
            let title = makeLabel("贴屏图片", size: PanelFontSize.caption, weight: .semibold, color: palette.textPrimary)
            title.frame = NSRect(x: 27, y: 13, width: 90, height: 15)
            addSubview(title)
            let state = makeLabel("\(Int((zoom * 100).rounded()))% · \(opacity == 1 ? "不透明" : "60% 半透明")", size: PanelFontSize.badge, weight: .semibold, color: palette.accent)
            state.sizeToFit()
            let stateW = ceil(state.frame.width) + 12
            let statePill = StyledView(frame: NSRect(x: 228 - stateW - 10, y: 11, width: stateW, height: 19))
            statePill.cornerRadius = 5
            statePill.fillColor = palette.accentSoft
            statePill.borderWidth = 1
            statePill.borderColor = palette.accentBorder
            state.frame = NSRect(x: 6, y: 2.5, width: state.frame.width, height: 14)
            statePill.addSubview(state)
            addSubview(statePill)
            let line = StyledView(frame: NSRect(x: 0, y: 38, width: 228, height: 1))
            line.fillColor = palette.borderSubtle
            addSubview(line)

            var y: CGFloat = 44
            addGroupLabel("显示大小", y: &y)
            addItem("恢复 100% 大小", checked: zoom == 1, y: &y) { .scale100 }
            addItem("缩至 50%", checked: zoom == 0.5, y: &y) { .scale50 }
            addSeparator(y: &y)
            addGroupLabel("背景透明度", y: &y)
            addItem("恢复不透明", checked: opacity == 1, y: &y) { .opacity100 }
            addItem("半透明 60%", checked: opacity == 0.6, y: &y) { .opacity60 }
            addSeparator(y: &y)
            addItem("关闭此图", checked: false, y: &y, danger: true) { .close }
        }

        required init?(coder: NSCoder) { nil }

        private func addGroupLabel(_ text: String, y: inout CGFloat) {
            let label = makeLabel(text, size: 9, weight: .semibold, color: palette.textMuted)
            label.frame = NSRect(x: 14, y: y + 4, width: 150, height: 12)
            addSubview(label)
            y += 20
        }

        private func addSeparator(y: inout CGFloat) {
            let sep = StyledView(frame: NSRect(x: 6, y: y + 4, width: 216, height: 1))
            sep.fillColor = palette.borderSubtle
            addSubview(sep)
            y += 12
        }

        private func addItem(_ title: String, checked: Bool, y: inout CGFloat, danger: Bool = false, action: @escaping () -> Action) {
            let row = ContextRowView(palette: palette, title: title, checked: checked, danger: danger)
            row.frame = NSRect(x: 6, y: y, width: 216, height: 28)
            row.onClick = { [weak self] in
                self?.onAction?(action())
            }
            addSubview(row)
            y += 30
        }
    }

    /// 菜单中的一行：悬停高亮，点击回调
    private final class ContextRowView: StyledView {
        private var trackingArea: NSTrackingArea?
        private let palette: ThemePalette
        private let danger: Bool
        private let checkView: NSImageView
        private let label: NSTextField
        var onClick: (() -> Void)?

        init(palette: ThemePalette, title: String, checked: Bool, danger: Bool) {
            self.palette = palette
            self.danger = danger
            let tint = danger ? palette.danger : (checked ? palette.accent : palette.textMuted)
            checkView = NSImageView(frame: NSRect(x: 8, y: 8, width: 12, height: 12))
            checkView.image = checked ? VectorIcon.check.image(size: 11, tint: tint) : nil
            label = makeLabel(title, size: 12, weight: checked ? .semibold : .regular, color: danger ? palette.danger : palette.textSecondary)
            label.frame = NSRect(x: 26, y: 7, width: 170, height: 14)
            super.init(frame: .zero)
            fillColor = .clear
            cornerRadius = 7
            addSubview(checkView)
            addSubview(label)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            super.hitTest(point) == nil ? nil : self
        }
        override func mouseDown(with event: NSEvent) {}

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) { fillColor = danger ? palette.dangerSoft : palette.hover }
        override func mouseExited(with event: NSEvent) { fillColor = .clear }
        override func mouseUp(with event: NSEvent) { onClick?() }
    }
}
