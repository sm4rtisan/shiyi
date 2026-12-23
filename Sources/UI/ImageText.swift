import Cocoa

@MainActor
protocol ImageTextActions: AnyObject {
    func cancel()
    func copySelection() -> Bool
    func copyAllText() -> Bool
    func selectAll() -> Bool
}

func copyImageText(_ text: String, to board: NSPasteboard = .general) -> Bool {
    guard !text.isEmpty else { return false }
    board.clearContents()
    return board.setString(text, forType: .string)
}

#if canImport(VisionKit)
import VisionKit
/// macOS 13+ 原生 VisionKit 实况文本叠加层：离线识别图片文字并支持直接框选、右键与 ⌘C 复制。
@available(macOS 13.0, *)
final class LiveTextOverlayController: NSObject, ImageAnalysisOverlayViewDelegate, ImageTextActions {
    private let image: NSImage
    private let overlay = ImageAnalysisOverlayView()
    private let analyzer = ImageAnalyzer()
    private var analysisTask: Task<Void, Never>?
    var onSelectionStateChanged: ((_ hasSelection: Bool, _ hasAnyText: Bool) -> Void)?

    init(image: NSImage, canvas: ImageCanvas) {
        self.image = image
        super.init()
        overlay.frame = canvas.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.trackingImageView = canvas
        overlay.preferredInteractionTypes = [.textSelection, .dataDetectors]
        overlay.isSupplementaryInterfaceHidden = true
        overlay.delegate = self
        canvas.addSubview(overlay)
    }

    deinit {
        analysisTask?.cancel()
    }

    private var recognizedText: String {
        (overlay.analysis?.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        analysisTask?.cancel()
        analysisTask = nil
        onSelectionStateChanged = nil
    }

    func start() {
        analysisTask = Task { @MainActor [weak self, analyzer, image] in
            guard !Task.isCancelled else { return }
            let config = ImageAnalyzer.Configuration([.text])
            guard let analysis = try? await analyzer.analyze(image, orientation: .up, configuration: config),
                  !Task.isCancelled, let self else { return }
            self.overlay.analysis = analysis
            self.notifySelection()
        }
    }

    private func notifySelection() {
        // macOS 13 由系统处理选区复制，自定义按钮只提供复制全部。
        if #available(macOS 14.0, *) {
            onSelectionStateChanged?(overlay.hasActiveTextSelection, !recognizedText.isEmpty)
        } else {
            onSelectionStateChanged?(false, !recognizedText.isEmpty)
        }
    }

    func textSelectionDidChange(_ overlayView: ImageAnalysisOverlayView) {
        notifySelection()
    }

    func copySelection() -> Bool {
        guard #available(macOS 14.0, *) else { return false }
        return copyImageText(overlay.selectedText)
    }

    func copyAllText() -> Bool {
        copyImageText(recognizedText)
    }

    func selectAll() -> Bool {
        guard #available(macOS 14.0, *) else { return false }
        let full = overlay.text
        guard !full.isEmpty else { return false }
        overlay.selectedRanges = [full.startIndex..<full.endIndex]
        return true
    }
}
#endif

/// 图片预览底部悬浮文字操作条：识别到文字或框选文字时出现，支持一键复制选中/全部文字。
final class OCRFloatingBar: NSView {
    override var isFlipped: Bool { true }
    private let glass = NSVisualEffectView()
    private let copySelBtn = PillButton(frame: .zero)
    private let divider = StyledView(frame: .zero)
    private let copyAllBtn = PillButton(frame: .zero)
    private let toastLabel = makeLabel("", size: 12, weight: .medium, color: .labelColor)
    private var hasSelection = false
    private var isFlashing = false
    private var toastTimer: Timer?
    var onCopySelected: (() -> Void)?
    var onCopyAll: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 12
        layer?.shadowOffset = NSSize(width: 0, height: -4)

        glass.material = .hudWindow
        glass.blendingMode = .withinWindow
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 17
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        glass.layer?.borderWidth = 0.75
        addSubview(glass)

        copySelBtn.cornerRadius = 13
        copySelBtn.icon = .copy
        copySelBtn.iconSize = 11.5
        copySelBtn.label.stringValue = "复制"
        copySelBtn.label.font = .systemFont(ofSize: 12, weight: .semibold)
        copySelBtn.onClick = { [weak self] in self?.onCopySelected?() }
        glass.addSubview(copySelBtn)

        glass.addSubview(divider)

        copyAllBtn.cornerRadius = 13
        copyAllBtn.icon = .text
        copyAllBtn.iconSize = 11.5
        copyAllBtn.label.stringValue = "复制全部文字"
        copyAllBtn.label.font = .systemFont(ofSize: 12, weight: .medium)
        copyAllBtn.onClick = { [weak self] in self?.onCopyAll?() }
        glass.addSubview(copyAllBtn)

        toastLabel.alignment = .center
        toastLabel.isHidden = true
        glass.addSubview(toastLabel)
        applyColors()
    }

    required init?(coder: NSCoder) { nil }

    func update(hasSelection: Bool, hasAnyText: Bool) {
        self.hasSelection = hasSelection
        isHidden = !hasAnyText
        if !isFlashing {
            refreshLayout()
        }
    }

    func flashCopied(_ message: String) {
        toastTimer?.invalidate()
        isFlashing = true
        toastLabel.stringValue = message
        toastLabel.isHidden = false
        copySelBtn.isHidden = true
        divider.isHidden = true
        copyAllBtn.isHidden = true
        refreshLayout()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.4, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.isFlashing = false
            self.toastLabel.isHidden = true
            self.refreshLayout()
            (self.superview as? ImageScrollView)?.layoutFloatingBar()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let p = dark ? ThemePalette.dark : ThemePalette.light
        glass.layer?.borderColor = p.borderStrong.cgColor
        divider.fillColor = p.borderSubtle

        copySelBtn.normalFill = p.accent
        copySelBtn.hoverFill = p.accent.blended(withFraction: 0.12, of: .white) ?? p.accent
        copySelBtn.normalTextColor = .white
        copySelBtn.hoverTextColor = .white

        copyAllBtn.normalFill = .clear
        copyAllBtn.hoverFill = p.hover
        copyAllBtn.normalTextColor = p.textPrimary
        copyAllBtn.hoverTextColor = p.textPrimary

        toastLabel.textColor = p.success
    }

    func refreshLayout() {
        applyColors()
        let h: CGFloat = 34
        if isFlashing {
            toastLabel.sizeToFit()
            let w = max(112, ceil(toastLabel.frame.width) + 28)
            frame.size = NSSize(width: w, height: h)
            glass.frame = bounds
            toastLabel.frame = NSRect(x: 10, y: 9, width: w - 20, height: 16)
            return
        }
        if hasSelection {
            copySelBtn.isHidden = false
            divider.isHidden = false
            copyAllBtn.isHidden = false
            copySelBtn.frame = NSRect(x: 4, y: 4, width: 64, height: 26)
            divider.frame = NSRect(x: 73, y: 8, width: 0.5, height: 18)
            copyAllBtn.frame = NSRect(x: 78, y: 4, width: 106, height: 26)
            frame.size = NSSize(width: 188, height: h)
        } else {
            copySelBtn.isHidden = true
            divider.isHidden = true
            copyAllBtn.isHidden = false
            copyAllBtn.frame = NSRect(x: 4, y: 4, width: 108, height: 26)
            frame.size = NSSize(width: 116, height: h)
        }
        glass.frame = bounds
    }
}
