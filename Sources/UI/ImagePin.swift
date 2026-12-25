import Cocoa

/// 把剪贴板图片固定在屏幕上的悬浮小窗：可拖动、右键菜单控制大小与透明度
final class ImagePinPanel: NSWindow {
    override var canBecomeKey: Bool { true }

    fileprivate let canvas: ImageCanvas
    private let originalSize: NSSize
    var zoomFactor: CGFloat { canvas.zoom }
    private(set) var opacityLevel: CGFloat = 1
    /// 关闭窗口时回调（供调用方清理引用）
    var onClose: (() -> Void)?

    /// 创建贴屏窗口：不超过 600px 并保持宽高比，出现在屏幕右上
    init(image: NSImage, palette: ThemePalette) {
        // 初始尺寸不超过 600px，保持宽高比
        let maxSide: CGFloat = 600
        let size = image.size
        var w = size.width
        var h = size.height
        let scale = min(1, maxSide / max(w, h))
        w *= scale
        h *= scale
        originalSize = NSSize(width: max(w, 60), height: max(h, 60))

        canvas = ImageCanvas(image: image, frame: NSRect(origin: .zero, size: originalSize))
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: originalSize.width, height: originalSize.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        contentMinSize = NSSize(width: originalSize.width / 4, height: originalSize.height / 4)
        contentAspectRatio = originalSize
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isMovableByWindowBackground = true // 系统级背景拖动，比手动 setFrameOrigin 流畅

        let content = PinContentView(frame: NSRect(x: 0, y: 0, width: originalSize.width, height: originalSize.height))
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.masksToBounds = true
        content.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.9).cgColor
        content.panel = self
        content.palette = palette
        canvas.autoresizingMask = [.width, .height]
        canvas.onZoom = { [weak content] in content?.showZoom($0) }
        canvas.onWindowZoom = { [weak self] factor, anchor in
            self?.resize(factor, anchor: anchor.fraction, at: anchor.point)
        }
        content.addSubview(canvas)
        content.setupFeedback()
        canvas.install(in: self, content: content)

        // 出现在屏幕右上区域，多张依次错开
        if let screen = NSScreen.main {
            let index = ScreenPinCounter.next()
            let origin = NSPoint(
                x: screen.visibleFrame.maxX - frame.width - 40 - CGFloat(index % 5) * 30,
                y: screen.visibleFrame.maxY - frame.height - 40 - CGFloat(index % 5) * 30
            )
            setFrameOrigin(origin)
        }
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        guard inLiveResize else { return }
        canvas.reportZoom(frame.width / originalSize.width)
    }

    override func becomeKey() {
        super.becomeKey()
        (contentView as? PinContentView)?.updateOutline(focused: true)
    }

    override func resignKey() {
        super.resignKey()
        (contentView as? PinContentView)?.updateOutline(focused: false)
    }

    override func cancelOperation(_ sender: Any?) {
        guard isKeyWindow else { return }
        PinContextMenu.close()
        dismissPin()
    }

    func dismissPin() {
        orderOut(nil)
        let handler = onClose
        onClose = nil
        handler?()
    }

    /// 设置透明度并记录当前档位
    func setOpacity(_ value: CGFloat) {
        opacityLevel = value
        alphaValue = value
    }

    func setZoom(_ factor: CGFloat) {
        resize(factor, anchor: NSPoint(x: 0.5, y: 0.5), at: NSPoint(x: frame.midX, y: frame.midY))
    }

    private func resize(_ factor: CGFloat, anchor: NSPoint, at point: NSPoint) {
        let area = screen?.visibleFrame
        let limit = area.map { min($0.width / originalSize.width, $0.height / originalSize.height) } ?? 16
        let zoom = min(limit, max(0.25, factor))
        let size = NSSize(width: originalSize.width * zoom, height: originalSize.height * zoom)
        var origin = NSPoint(x: point.x - size.width * anchor.x, y: point.y - size.height * anchor.y)
        if let area {
            origin.x = max(area.minX, min(origin.x, area.maxX - size.width))
            origin.y = max(area.minY, min(origin.y, area.maxY - size.height))
        }
        setFrame(NSRect(origin: origin, size: size), display: true)
        canvas.reportZoom(zoom)
    }
}

/// 固定窗口计数，用于多张图错开摆放
private enum ScreenPinCounter {
    private static var count = 0
    static func next() -> Int { count += 1; return count }
}

/// 贴屏窗口的内容视图：按下拖动，右键弹出菜单
private final class PinContentView: NSView {
    weak var panel: ImagePinPanel?
    var palette: ThemePalette = .dark
    private let outline = StyledView(frame: .zero)
    private let badge = StyledView(frame: .zero)
    private let percent = NSTextField(labelWithString: "")
    private var hovered = false
    private var hideBadge: Timer?

    func setupFeedback() {
        outline.frame = bounds
        outline.autoresizingMask = [.width, .height]
        outline.cornerRadius = 10
        outline.borderColor = palette.accent
        outline.alphaValue = 0
        addSubview(outline)

        badge.fillColor = NSColor.black.withAlphaComponent(0.75)
        badge.cornerRadius = 8
        badge.alphaValue = 0
        percent.textColor = .white
        percent.alignment = .center
        badge.addSubview(percent)
        addSubview(badge)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited,
            .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.openHand.set() }
    override func mouseEntered(with event: NSEvent) {
        hovered = true
        updateOutline(focused: window?.isKeyWindow == true)
    }
    override func mouseExited(with event: NSEvent) {
        hovered = false
        updateOutline(focused: window?.isKeyWindow == true)
    }

    func updateOutline(focused: Bool) {
        outline.borderWidth = focused ? 2 : 1
        outline.glowColor = focused ? palette.accent.withAlphaComponent(0.7) : nil
        outline.glowWidth = focused ? 5 : 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            outline.animator().alphaValue = focused ? 1 : (hovered ? 0.48 : 0)
        }
    }

    func showZoom(_ value: String) {
        hideBadge?.invalidate()
        let width = min(76, bounds.width - 4)
        let height = min(32, bounds.height - 4)
        percent.stringValue = value
        percent.font = .monospacedDigitSystemFont(ofSize: min(15, width / 4, height * 0.6), weight: .semibold)
        percent.sizeToFit()
        badge.frame = NSRect(x: (bounds.width - width) / 2, y: (bounds.height - height) / 2,
                             width: width, height: height)
        percent.frame = NSRect(x: 0, y: (height - percent.frame.height) / 2,
                               width: width, height: percent.frame.height)
        badge.alphaValue = 1
        hideBadge = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                self?.badge.animator().alphaValue = 0
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        panel?.canvas.mouseDown(with: event)
    }

    /// 右键：弹出设计稿样式的上下文菜单
    override func rightMouseDown(with event: NSEvent) {
        guard let panel else { return }
        var point = NSEvent.mouseLocation
        if let window {
            point = window.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
        }
        PinContextMenu.show(for: panel, at: point, palette: palette)
    }
}
