import Cocoa

/// 翻转坐标系的空容器（y 轴向下）
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 通用容器：可设底色、边框、圆角与光晕，界面里的卡片、胶囊、键帽都基于它
class StyledView: NSView {
    override var isFlipped: Bool { true }
    var fillColor: NSColor = .clear { didSet { needsDisplay = true } }
    var borderColor: NSColor = .clear { didSet { needsDisplay = true } }
    var borderWidth: CGFloat = 0 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var glowColor: NSColor? { didSet { needsDisplay = true } }
    var glowWidth: CGFloat = 0 { didSet { needsDisplay = true } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        layer?.backgroundColor = fillColor.cgColor
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.borderColor = borderColor.cgColor
        layer?.borderWidth = borderWidth
        if let glowColor, glowWidth > 0 {
            layer?.shadowColor = glowColor.cgColor
            layer?.shadowOpacity = 1
            layer?.shadowRadius = glowWidth
            layer?.shadowOffset = .zero
        } else {
            layer?.shadowOpacity = 0
        }
    }

    override var wantsUpdateLayer: Bool { true }
}

enum PanelFontSize {
    static let title: CGFloat = 15
    static let body: CGFloat = 13
    static let caption: CGFloat = 11
    static let badge: CGFloat = 10
}

final class KeycapView: StyledView {
    private let label: NSTextField

    init(_ text: String, palette: ThemePalette) {
        label = makeLabel(text, size: PanelFontSize.caption)
        label.sizeToFit()
        let width = ceil(label.frame.width) + 12
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 18))
        cornerRadius = 5
        borderWidth = 1
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 2, width: width, height: 14)
        addSubview(label)
        applyTheme(palette)
    }

    required init?(coder: NSCoder) { nil }

    func applyTheme(_ palette: ThemePalette) {
        fillColor = palette.pillFill
        borderColor = palette.pillBorder
        label.textColor = palette.textSecondary
    }
}

enum PanelLayout {
    /// 从右侧逐个摆放操作按钮，返回左侧文字可用的右边界。
    static func placeActions(_ buttons: [NSView], width: CGFloat) -> CGFloat {
        var right = width - 16
        for button in buttons.reversed() {
            right -= button.frame.width
            button.frame.origin = NSPoint(x: right, y: 12)
            right -= 8
        }
        return right
    }

    /// 对分段边界取整，余量由各段分摊。
    static func placeSegments(_ buttons: [NSView], in track: NSRect) {
        guard !buttons.isEmpty else { return }
        let inner = track.insetBy(dx: 2, dy: 2)
        let gap: CGFloat = 2
        let step = (inner.width + gap) / CGFloat(buttons.count)
        var left = inner.minX
        for (index, button) in buttons.enumerated() {
            let right = index == buttons.count - 1 ? inner.maxX : inner.minX + (CGFloat(index + 1) * step).rounded() - gap
            button.frame = NSRect(x: left, y: inner.minY, width: right - left, height: inner.height)
            left = right + gap
        }
    }
}

/// 图标按钮：悬停时变化底色与边框
final class HoverIconButton: StyledView {
    private let imageView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var onClick: (() -> Void)?
    var normalFill: NSColor = .clear { didSet { applyVisualState() } }
    var hoverFill: NSColor = .clear { didSet { applyVisualState() } }
    var normalBorder: NSColor = .clear { didSet { applyVisualState() } }
    var hoverBorder: NSColor = .clear { didSet { applyVisualState() } }
    var normalTint: NSColor = .labelColor { didSet { applyVisualState() } }
    var hoverTint: NSColor = .labelColor { didSet { applyVisualState() } }
    var icon: VectorIcon = .settings { didSet { applyVisualState() } }
    var iconSize: CGFloat = 13 { didSet { layoutIcon() } }
    var isEnabled: Bool = true { didSet { alphaValue = isEnabled ? 1.0 : 0.45 } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cornerRadius = 13
        borderWidth = 0.75
        addSubview(imageView)
        layoutIcon()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        layoutIcon()
    }

    private func layoutIcon() {
        imageView.frame = NSRect(
            x: (bounds.width - iconSize) / 2,
            y: (bounds.height - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )
        applyVisualState()
    }

    func applyVisualState() {
        fillColor = isHovered ? hoverFill : normalFill
        borderColor = isHovered ? hoverBorder : normalBorder
        let tint = isHovered ? hoverTint : normalTint
        imageView.image = icon.image(size: iconSize, tint: tint)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        trackingArea = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyVisualState()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyVisualState()
    }

    /// 接管按下事件：搜索框编辑中若按下未被本视图处理，随后的松开事件不会回到这里
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

/// 胶囊按钮，可带图标
final class PillButton: StyledView {
    let label = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    var onClick: (() -> Void)?
    var normalFill: NSColor = .clear { didSet { applyVisualState() } }
    var hoverFill: NSColor = .clear { didSet { applyVisualState() } }
    var normalBorder: NSColor = .clear { didSet { applyVisualState() } }
    var hoverBorder: NSColor = .clear { didSet { applyVisualState() } }
    var normalTextColor: NSColor = .labelColor { didSet { applyVisualState() } }
    var hoverTextColor: NSColor = .labelColor { didSet { applyVisualState() } }
    var icon: VectorIcon? { didSet { needsLayout = true; applyVisualState() } }
    var iconSize: CGFloat = 12
    var isEnabled: Bool = true { didSet { alphaValue = isEnabled ? 1.0 : 0.45 } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        addSubview(iconView)
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if icon != nil {
            iconView.isHidden = false
            let textWidth = ceil(label.fittingSize.width)
            let totalWidth = iconSize + 5 + textWidth
            let startX = max(8, (bounds.width - totalWidth) / 2)
            iconView.frame = NSRect(x: startX, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
            label.alignment = .left
            label.frame = NSRect(x: startX + iconSize + 5, y: (bounds.height - 16) / 2, width: bounds.width - (startX + iconSize + 10), height: 16)
        } else {
            iconView.isHidden = true
            label.alignment = .center
            label.frame = NSRect(x: 6, y: (bounds.height - 16) / 2, width: bounds.width - 12, height: 16)
        }
    }

    func applyVisualState() {
        fillColor = isHovered && isEnabled ? hoverFill : normalFill
        borderColor = isHovered && isEnabled ? hoverBorder : normalBorder
        let color = isHovered && isEnabled ? hoverTextColor : normalTextColor
        label.textColor = color
        if let icon {
            iconView.image = icon.image(size: iconSize, tint: color)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        trackingArea = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; applyVisualState() }
    override func mouseExited(with event: NSEvent) { isHovered = false; applyVisualState() }
    /// 接管按下事件：搜索框编辑中若按下未被本视图处理，随后的松开事件不会回到这里
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }
}

/// 开关控件
final class ToggleSwitch: NSView {
    override var isFlipped: Bool { true }
    var isOn: Bool = true { didSet { updateAppearance() } }
    var onToggle: ((Bool) -> Void)?
    private let track = StyledView(frame: NSRect(x: 0, y: 0, width: 32, height: 18))
    private let knob = StyledView(frame: NSRect(x: 16, y: 2, width: 14, height: 14))
    private var palette: ThemePalette = .dark

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(x: frameRect.origin.x, y: frameRect.origin.y, width: 32, height: 18))
        track.cornerRadius = 9
        knob.cornerRadius = 7
        knob.fillColor = .white
        knob.wantsLayer = true
        knob.layer?.shadowColor = NSColor.black.cgColor
        knob.layer?.shadowOpacity = 0.25
        knob.layer?.shadowRadius = 2
        knob.layer?.shadowOffset = NSSize(width: 0, height: -1)
        addSubview(track)
        track.addSubview(knob)
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    func applyTheme(_ palette: ThemePalette) {
        self.palette = palette
        updateAppearance()
    }

    private func updateAppearance() {
        track.fillColor = isOn ? palette.accent : palette.borderStrong
        knob.frame = NSRect(x: isOn ? 16 : 2, y: 2, width: 14, height: 14)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        isOn.toggle()
        onToggle?(isOn)
    }
}

extension ThemeMode {
    var presentation: (title: String, icon: VectorIcon) {
        switch self {
        case .light: return ("明", .sun)
        case .dark: return ("暗", .moon)
        case .system: return ("跟随系统", .monitor)
        }
    }
}

/// 主题三段选择器：明 / 暗 / 跟随系统
final class SegmentedThemeControl: StyledView {
    private struct Item {
        let mode: ThemeMode
        let title: String
        let icon: VectorIcon
        let container: StyledView
        let iconView: NSImageView
        let label: NSTextField
    }

    private var items: [Item] = []
    private var palette: ThemePalette = .dark
    var selectedMode: ThemeMode = .system { didSet { refresh() } }
    var onSelect: ((ThemeMode) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cornerRadius = 14
        borderWidth = 0.75

        for mode in ThemeMode.allCases {
            let (title, icon) = mode.presentation
            let box = StyledView(frame: .zero)
            box.cornerRadius = 12
            box.borderWidth = 0.75
            let iv = NSImageView(frame: .zero)
            let lbl = NSTextField(labelWithString: title)
            lbl.font = .systemFont(ofSize: 11, weight: .medium)
            box.addSubview(iv)
            box.addSubview(lbl)
            addSubview(box)
            items.append(Item(mode: mode, title: title, icon: icon, container: box, iconView: iv, label: lbl))
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let widths: [CGFloat] = [38, 38, 76]
        var x: CGFloat = 2
        for (index, item) in items.enumerated() {
            let w = widths[index]
            item.container.frame = NSRect(x: x, y: 2, width: w, height: bounds.height - 4)
            item.iconView.frame = NSRect(x: 7, y: (item.container.bounds.height - 11.5) / 2, width: 11.5, height: 11.5)
            item.label.frame = NSRect(x: 21, y: (item.container.bounds.height - 14) / 2, width: w - 24, height: 14)
            x += w + 2
        }
    }

    func applyTheme(_ palette: ThemePalette) {
        self.palette = palette
        refresh()
    }

    private func refresh() {
        fillColor = palette.input
        borderColor = palette.borderSubtle
        for item in items {
            let active = item.mode == selectedMode
            if active {
                item.container.fillColor = palette.effective == .light ? .white : palette.elevated
                item.container.borderColor = palette.effective == .light ? palette.accentBorder : palette.borderSubtle
                let textColor: NSColor = palette.effective == .light ? palette.accent : .white
                item.label.textColor = textColor
                item.label.font = .systemFont(ofSize: 11, weight: .semibold)
                item.iconView.image = item.icon.image(size: 11.5, tint: textColor)
            } else {
                item.container.fillColor = .clear
                item.container.borderColor = .clear
                item.label.textColor = palette.textSecondary
                item.label.font = .systemFont(ofSize: 11, weight: .medium)
                item.iconView.image = item.icon.image(size: 11.5, tint: palette.textSecondary)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for item in items where item.container.frame.contains(pt) {
            selectedMode = item.mode
            onSelect?(item.mode)
            return
        }
    }
}

/// 主面板：无标题栏，可成为键盘焦点，Esc 交给 onCancel 处理
final class ClipboardPanel: NSPanel, NSWindowDelegate {
    private var viewer: ImageViewerPanel?
    var isViewingImage: Bool { viewer != nil }

    func showImage(_ image: NSImage) {
        guard viewer == nil, image.size.width > 0, image.size.height > 0 else { return }
        let popup = ImageViewerPanel(image: image, area: screen?.visibleFrame ?? frame)
        viewer = popup
        popup.delegate = self
        addChildWindow(popup, ordered: .above)
        NSApp.activate(ignoringOtherApps: true)
        popup.makeKeyAndOrderFront(nil)
    }

    func dismissImage() {
        viewer?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let viewer else { return }
        removeChildWindow(viewer)
        self.viewer = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // 等窗口切换完成，避免关闭时再次触发关闭。
        DispatchQueue.main.async { [weak self, weak viewer] in
            guard let self, let viewer, viewer === self.viewer, !viewer.isKeyWindow else { return }
            self.dismissImage()
            if !self.isKeyWindow { self.orderOut(nil) }
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) {
        if let onCancel { onCancel() } else { orderOut(nil) }
    }
}

/// 列表行：自定义选中与悬停的绘制
final class HistoryRowView: NSTableRowView {
    var palette: ThemePalette = .dark { didSet { needsDisplay = true } }
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        trackingArea = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(trackingArea!)
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }

    override func drawBackground(in dirtyRect: NSRect) {
        guard !isSelected, isHovered else { return }
        palette.hover.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 10, yRadius: 10).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 1.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        palette.active.setFill()
        path.fill()
        palette.accentBorder.withAlphaComponent(palette.effective == .light ? 0.25 : 0.35).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    // 选中底色是自绘的浅色/半透明色，不按强调态解析文字色——否则明亮模式下系统 labelColor 会变成白字
    override var isEmphasized: Bool { get { false } set {} }
}

/// 创建单行文字标签
func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    return label
}

/// 创建可拉伸的圆角遮罩图，用于裁切 NSVisualEffectView 四角（避免无边框毛玻璃窗口四角出现白底）
func makeRoundedGlassMask(cornerRadius: CGFloat) -> NSImage {
    let edge = cornerRadius * 2 + 2
    let size = NSSize(width: edge, height: edge)
    let image = NSImage(size: size, flipped: false) { rect in
        NSColor.black.setFill()
        NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
        return true
    }
    image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
    image.resizingMode = .stretch
    return image
}

/// 字节数转为易读的大小
func formatByteCount(_ bytes: Int) -> String {
    if bytes < 1024 { return "\(bytes) B" }
    if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024.0) }
    return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
}
