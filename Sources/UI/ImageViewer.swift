import Cocoa
#if canImport(VisionKit)
import VisionKit
#endif

/// 直接使用原图，缩放和触控板滚动交给 AppKit；macOS 13+ 支持实况文本识别与框选复制。
final class ImageViewerPanel: NSWindow {
    private var liveTextController: ImageTextActions?
    private let actionBar = OCRFloatingBar()

    init(image: NSImage, area: NSRect) {
        let size = image.size
        let scale = min(1, area.width * 0.86 / size.width, area.height * 0.8 / size.height)
        let bounds = NSRect(x: 0, y: 0, width: max(320, ceil(size.width * scale)),
                            height: max(220, ceil(size.height * scale)))
        super.init(contentRect: bounds, styleMask: [.titled, .closable],
                   backing: .buffered, defer: false)
        contentMinSize = NSSize(width: 200, height: 120)
        title = "图片预览"
        animationBehavior = .none
        setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2))

        let scroll = ImageScrollView(frame: bounds)
        scroll.contentView = CenteredClipView(frame: bounds)
        scroll.backgroundColor = .windowBackgroundColor
        // 由同一个识别器处理整次手势，避免与滚动视图的自动缩放重复。
        scroll.allowsMagnification = false
        scroll.minMagnification = scale / 4
        scroll.maxMagnification = 16
        let canvas = ImageCanvas(image: image, frame: NSRect(origin: .zero, size: size))
        canvas.fitScale = scale
        canvas.toolTip = "拖选图片文字可复制 · 双指缩放 · 拖动查看 · 双击放大或还原"
        scroll.documentView = canvas
        canvas.install(in: self, content: scroll)
        canvas.onZoom = { [weak self] zoom in
            self?.title = "图片预览 · \(zoom)"
        }
        scroll.magnification = scale
        canvas.reportZoom(scale)
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds).origin)

        actionBar.isHidden = true
        scroll.floatingBar = actionBar
        scroll.addSubview(actionBar)
        setupLiveText(image: image, canvas: canvas)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == [.command], let key = event.charactersIgnoringModifiers?.lowercased() {
            if key == "c" {
                if liveTextController?.copySelection() == true { return true }
            } else if key == "a" {
                if liveTextController?.selectAll() == true { return true }
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func setupLiveText(image: NSImage, canvas: ImageCanvas) {
        #if canImport(VisionKit)
        guard #available(macOS 13.0, *) else { return }
        guard ImageAnalyzer.isSupported,
              image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil else { return }
        let controller = LiveTextOverlayController(image: image, canvas: canvas)
        controller.onSelectionStateChanged = { [weak self] hasSelection, hasAnyText in
            guard let self else { return }
            self.actionBar.update(hasSelection: hasSelection, hasAnyText: hasAnyText)
            (self.contentView as? ImageScrollView)?.layoutFloatingBar()
        }
        actionBar.onCopySelected = { [weak self] in
            if self?.liveTextController?.copySelection() == true {
                self?.actionBar.flashCopied("已复制选中 ✓")
            }
        }
        actionBar.onCopyAll = { [weak self] in
            if self?.liveTextController?.copyAllText() == true {
                self?.actionBar.flashCopied("已复制全部文字 ✓")
            }
        }
        liveTextController = controller
        controller.start()
        #endif
    }

    override func close() {
        liveTextController?.cancel()
        liveTextController = nil
        super.close()
    }
}

/// 默认随窗口适配，手动缩放后保持用户选择的比例和视野中心。
final class ImageScrollView: NSScrollView {
    weak var floatingBar: OCRFloatingBar?

    override func layout() {
        super.layout()
        layoutFloatingBar()
    }

    func layoutFloatingBar() {
        guard let bar = floatingBar, !bar.isHidden else { return }
        let x = (bounds.width - bar.frame.width) / 2
        let y = isFlipped ? max(14, bounds.height - bar.frame.height - 14) : 14
        bar.frame.origin = NSPoint(x: x, y: y)
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard let canvas = documentView as? ImageCanvas, frame.size != newSize,
              newSize.width > 0, newSize.height > 0 else {
            super.setFrameSize(newSize)
            return
        }
        let fit = abs(magnification - canvas.fitScale) < 0.001
        let center = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        super.setFrameSize(newSize)
        let size = canvas.frame.size
        // 小图初始按原尺寸居中，保留初始留白，避免拖动一个像素就突然放大。
        let reference = size.width < 320 && size.height < 220 ? NSSize(width: 320, height: 220) : size
        canvas.fitScale = min(maxMagnification, newSize.width / reference.width, newSize.height / reference.height)
        minMagnification = min(canvas.fitScale / 4, magnification)
        if fit {
            magnification = canvas.fitScale
        }
        let clip = contentView
        var rect = clip.bounds
        rect.origin = NSPoint(x: center.x - rect.width / 2, y: center.y - rect.height / 2)
        clip.scroll(to: clip.constrainBoundsRect(rect).origin)
        reflectScrolledClipView(clip)
        canvas.reportZoom(magnification)
        layoutFloatingBar()
    }
}

/// 图片小于可见区域时沿对应方向居中。
private final class CenteredClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var result = super.constrainBoundsRect(proposedBounds)
        guard let documentView else { return result }
        let size = documentView.frame.size
        if result.width > size.width { result.origin.x = (size.width - result.width) / 2 }
        if result.height > size.height { result.origin.y = (size.height - result.height) / 2 }
        return result
    }
}
