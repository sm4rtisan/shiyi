import Cocoa

/// 快捷键速查弹层：按分组列出全部面板内快捷键
final class ShortcutPopoverView: StyledView {
    /// 一条快捷键：说明与键帽
    private struct Row {
        let title: String
        let keys: [String]
    }
    /// 一个分组：标题与若干条快捷键
    private struct Group {
        let title: String
        let rows: [Row]
    }

    private let header = makeLabel("快捷键", size: 12, weight: .semibold)
    private let palette: ThemePalette

    /// 构建分组数据；删除快捷键为自定义项，传入当前显示串
    init(palette: ThemePalette, deleteKeyDisplay: String) {
        self.palette = palette
        func row(_ shortcut: PanelShortcut) -> Row {
            Row(title: shortcut.title, keys: shortcut.keys)
        }
        let navigation = PanelShortcut.navigation.filter { $0.action != .next }.map {
            $0.action == .previous ? Row(title: $0.title, keys: $0.keys + PanelShortcut.next.keys) : row($0)
        }
        let management = PanelShortcut.pins.map(row) + [
            Row(title: "删除选中记录", keys: [deleteKeyDisplay]),
            row(PanelShortcut.undo)
        ]
        let groups = [
            Group(title: "导航", rows: navigation),
            Group(title: "粘贴", rows: PanelShortcut.paste.map(row)),
            Group(title: "管理", rows: management),
        ]
        // 最小窗口高度下也要在底栏上方完整显示。
        let headerHeight: CGFloat = 34
        let titleHeight: CGFloat = 22
        let rowHeight: CGFloat = 26
        let groupGap: CGFloat = 4
        let height = groups.reduce(headerHeight + 8) {
            $0 + titleHeight + CGFloat($1.rows.count) * rowHeight + groupGap
        }
        super.init(frame: NSRect(x: 0, y: 0, width: 292, height: height))

        cornerRadius = 14
        borderWidth = 1
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = NSSize(width: 0, height: -8)
        layer?.shadowRadius = 18
        layer?.shadowOpacity = palette.effective == .dark ? 0.5 : 0.16
        apply(palette)

        // StyledView 为翻转坐标系：y 从顶部向下增长
        header.frame = NSRect(x: 14, y: 10, width: 120, height: 16)
        addSubview(header)

        var y = headerHeight
        for group in groups {
            let title = makeLabel(group.title, size: PanelFontSize.caption, weight: .semibold, color: palette.textMuted)
            title.frame = NSRect(x: 14, y: y, width: 200, height: 14)
            addSubview(title)
            y += titleHeight
            for row in group.rows {
                let rowView = buildRow(row, palette: palette)
                rowView.frame = NSRect(x: 10, y: y, width: 272, height: rowHeight)
                addSubview(rowView)
                y += rowHeight
            }
            y += groupGap
        }
    }

    required init?(coder: NSCoder) { nil }

    /// 支持悬停高亮的行
    private final class HoverRowView: StyledView {
        private var trackingArea: NSTrackingArea?
        var normalFill: NSColor = .clear
        var hoverFill: NSColor = .clear {
            didSet { if !isHovered { fillColor = normalFill } }
        }
        private var isHovered = false

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
            addTrackingArea(area)
            trackingArea = area
        }
        override func mouseEntered(with event: NSEvent) { isHovered = true; fillColor = hoverFill }
        override func mouseExited(with event: NSEvent) { isHovered = false; fillColor = normalFill }
    }

    /// 构建一行：左侧说明文字，右侧键帽
    private func buildRow(_ row: Row, palette: ThemePalette) -> StyledView {
        let view = HoverRowView()
        view.cornerRadius = 6
        view.normalFill = palette.hover
        view.hoverFill = palette.elevated
        view.fillColor = palette.hover
        let label = makeLabel(row.title, size: PanelFontSize.caption, weight: .regular, color: palette.textPrimary)
        label.sizeToFit()
        let textW = ceil(label.frame.width)
        label.frame = NSRect(x: 10, y: 6, width: textW, height: 14)
        view.addSubview(label)

        // 每个按键一枚带边框的键帽，从右往左排
        var x: CGFloat = 262
        for key in row.keys.reversed() {
            let chip = KeycapView(key, palette: palette)
            x -= chip.frame.width
            chip.frame.origin = NSPoint(x: x, y: 4)
            x -= 4
            view.addSubview(chip)
        }
        return view
    }

    /// 菜单底色与标题颜色
    private func apply(_ p: ThemePalette) {
        fillColor = p.elevated
        borderColor = p.borderStrong
        header.textColor = p.textPrimary
    }
}
