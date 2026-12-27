import Cocoa

extension Launcher {
    var selectedOriginalImage: NSImage? {
        guard clipboardResults.indices.contains(table.selectedRow) else { return nil }
        let item = clipboardResults[table.selectedRow]
        return item.missingImage ? nil : item.image
    }

    func loadSelectedThumbnail() {
        guard clipboardResults.indices.contains(table.selectedRow) else { return }
        let item = clipboardResults[table.selectedRow]
        guard item.kind == .image else { return }
        clipboard.prioritizeOCR(item)
        let size = previewImage.bounds.size
        // 同一档尺寸复用预览，拖动窗口时不为每个像素重建缩略图。
        let required = max(size.width, size.height) * panel.backingScaleFactor
        let pixels = previewImage.inLiveResize ? max(128, Int(ceil(required / 128)) * 128) : Int(ceil(required))
        if let request = thumbnailRequest, request.id == item.fingerprint, request.pixels == pixels { return }
        thumbnailRequest = (item.fingerprint, pixels)
        imageLoader.load(item, pixels: pixels) { [weak self] image in
            guard let self else { return }
            self.previewImage.image = image
            if image == nil {
                self.thumbnailRequest = nil
                self.previewImage.isHidden = true
                self.previewScroll.isHidden = false
                self.screenPinBtn.isHidden = true
                self.preview.string = item.missingImage ? "原图缺失或损坏，其他记录仍可使用。\n" + item.text : "无法读取图片"
            }
        }
    }

    /// 贴屏开关：未贴屏则把选中的图片贴到屏幕（可拖动、右键菜单控制），已贴屏则取消贴屏
    func pinSelectedImage() {
        guard clipboardResults.indices.contains(table.selectedRow),
              clipboardResults[table.selectedRow].kind == .image,
              let image = selectedOriginalImage else {
            flashFooter("仅图片记录可贴屏")
            return
        }
        let key = clipboardResults[table.selectedRow].fingerprint
        if let pin = pinnedImagePanels[key] {
            pin.dismissPin()
            return
        }
        let pin = ImagePinPanel(image: image, palette: themeStore.palette)
        pinnedImagePanels[key] = pin
        pin.onClose = { [weak self] in
            self?.pinnedImagePanels.removeValue(forKey: key)
            self?.updatePreview()
        }
        panel.orderOut(nil)
        pin.makeKeyAndOrderFront(nil)
        updatePreview()
    }

    /// 同步贴屏按钮的激活态与 tooltip（无选中记录时按未贴屏默认态）
    func refreshScreenPinButton() {
        let p = themeStore.palette
        var pinned = false
        if clipboardResults.indices.contains(table.selectedRow) {
            let item = clipboardResults[table.selectedRow]
            pinned = item.kind == .image && pinnedImagePanels[item.fingerprint] != nil
        }
        // 未贴屏时与其它图标按钮同款，贴屏后换成朱砂底与边框
        screenPinBtn.normalFill = pinned ? p.vermilionSoft : p.pillFill
        screenPinBtn.hoverFill = pinned ? p.vermilionSoft : p.pillHoverFill
        screenPinBtn.normalBorder = pinned ? p.vermilionBorder : p.pillBorder
        screenPinBtn.hoverBorder = pinned ? p.vermilionBorder : p.borderStrong
        screenPinBtn.normalTint = pinned ? p.vermilion : p.textSecondary
        screenPinBtn.hoverTint = p.textPrimary
        screenPinBtn.toolTip = pinned ? "取消贴屏" : "贴到屏幕"
        screenPinBtn.applyVisualState()
    }

    func layoutDetailHeader() {
        let detailW = detailPane.bounds.width
        let hasSelection = clipboardResults.indices.contains(table.selectedRow)
        let isImage = hasSelection && clipboardResults[table.selectedRow].kind == .image
        let actions = isImage ? [pinBtn, quickCopyBtn, screenPinBtn] : [pinBtn, quickCopyBtn]
        let right = PanelLayout.placeActions(actions, width: detailW)
        let headerContentW = max(0, right - 14)
        detailBadgesWrap.frame = NSRect(x: 14, y: 9, width: headerContentW, height: 18)
        detailTitle.frame = NSRect(x: 14, y: hasSelection ? 31 : 10, width: headerContentW, height: 20)
        detailHeaderLine.frame = NSRect(x: 14, y: hasSelection ? 57.5 : 38.5, width: max(0, detailW - 28), height: 0.5)
        for badge in detailBadgesWrap.subviews {
            badge.isHidden = badge.frame.maxX > headerContentW
        }
    }

    /// 刷新右侧详情：徽章、操作按钮、预览内容（图片、颜色、文本）与搜索高亮
    func updatePreview() {
        let p = themeStore.palette
        thumbnailRequest = nil
        imageLoader.cancel()
        detailBadgesWrap.subviews.forEach { $0.removeFromSuperview() }

        guard clipboardResults.indices.contains(table.selectedRow) else {
            detailTitle.stringValue = "内容预览"
            previewTagLabel.stringValue = "空"
            layoutPreviewTag()
            preview.textStorage?.setAttributedString(NSAttributedString(string: "选择一条记录以查看内容", attributes: [
                .font: NSFont.systemFont(ofSize: PanelFontSize.body, weight: .regular),
                .foregroundColor: p.textMuted
            ]))
            previewImage.image = nil
            previewImage.isHidden = true
            colorSwatch.isHidden = true
            previewScroll.isHidden = false
            layoutDetailHeader()
            // 无选中项时不保留操作按钮（置灰也不留）
            pinBtn.isHidden = true
            quickCopyBtn.isHidden = true
            screenPinBtn.isHidden = true
            refreshScreenPinButton()
            pinBtn.normalTint = p.textSecondary
            pinBtn.icon = .pin
            return
        }

        let item = clipboardResults[table.selectedRow]
        var body = item.text
        let sizeStr = formatByteCount(item.size)

        let kind = item.kind
        var badges = [kind.rawValue, timestamp(for: item.date).full]
        if kind == .text {
            let count: Int
            if let cached = lastTextCount, cached.id == item.fingerprint, cached.date == item.date {
                count = cached.count
            } else {
                count = body.count
                lastTextCount = (item.fingerprint, item.date, count)
            }
            badges.append("\(count) 字")
        }
        badges += [item.source, sizeStr]
        let kindColors = p.typeColors(for: kind)
        var bx: CGFloat = 0
        for (index, text) in badges.enumerated() {
            // 类型徽章与列表图标同色系，其余徽章用中性样式
            let useKindColor = index == 0
            let lbl = makeLabel(text, size: PanelFontSize.badge, weight: .medium, color: useKindColor ? kindColors.fg : p.textSecondary)
            lbl.sizeToFit()
            let textW = ceil(lbl.frame.width)
            let w = textW + 12
            let pill = StyledView(frame: NSRect(x: bx, y: 0, width: w, height: 17))
            // 仿系统的小标签：小圆角、无边框
            pill.cornerRadius = 4
            pill.fillColor = useKindColor ? kindColors.bg : p.hover
            lbl.frame = NSRect(x: 6, y: 2, width: textW, height: 13)
            pill.addSubview(lbl)
            detailBadgesWrap.addSubview(pill)
            bx += w + 5
        }

        // 状态徽章（已置顶 / 已贴屏）：单色图标 + 文字，垂直居中（不用 emoji，基线不稳）；
        // 放不下时整枚省略，不挤到下一行
        var statusBadges: [(String, VectorIcon)] = []
        if item.isPinned { statusBadges.append(("已置顶", .pinFilled)) }
        if item.kind == .image && pinnedImagePanels[item.fingerprint] != nil { statusBadges.append(("已贴屏", .monitor)) }
        for (text, iconKind) in statusBadges {
            let icon = NSImageView(frame: NSRect(x: 6, y: 3.5, width: 10, height: 10))
            icon.image = iconKind.image(size: 10, tint: p.vermilion)
            let lbl = makeLabel(text, size: PanelFontSize.badge, weight: .semibold, color: p.vermilion)
            lbl.sizeToFit()
            let textW = ceil(lbl.frame.width)
            let w = 6 + 10 + 0 + textW + 6
            let pill = StyledView(frame: NSRect(x: bx, y: 0, width: w, height: 17))
            pill.cornerRadius = 4
            pill.borderWidth = 0.75
            pill.fillColor = p.vermilionSoft
            pill.borderColor = p.vermilionBorder
            lbl.frame = NSRect(x: 16, y: 2, width: textW, height: 13)
            pill.addSubview(icon)
            pill.addSubview(lbl)
            detailBadgesWrap.addSubview(pill)
            bx += w + 5
        }

        if kind == .image, let snippet = matchedSnippet(for: item, query: input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
            detailTitle.attributedStringValue = highlightedString(snippet, base: [
                .font: detailTitle.font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: p.textPrimary
            ], highlight: p.accent)
        } else {
            detailTitle.attributedStringValue = NSAttributedString(string: item.title(body: body), attributes: [
                .font: detailTitle.font ?? NSFont.systemFont(ofSize: 13),
                .foregroundColor: p.textPrimary
            ])
        }
        pinBtn.icon = item.isPinned ? .pinFilled : .pin
        pinBtn.normalTint = item.isPinned ? p.vermilion : p.textSecondary
        pinBtn.hoverTint = item.isPinned ? p.warning : p.textPrimary
        pinBtn.applyVisualState()

        previewTagLabel.stringValue = item.previewTag
        layoutPreviewTag()

        let isImage = kind == .image
        previewImage.image = nil
        previewImage.isHidden = !isImage
        previewScroll.isHidden = isImage
        if isImage { loadSelectedThumbnail() }

        if item.kind == .color, let color = parseHexColor(body) {
            colorSwatch.fillColor = color
            colorSwatch.borderColor = p.borderStrong
            colorSwatch.isHidden = false
        } else {
            colorSwatch.isHidden = true
        }

        if item.kind == .file {
            body = item.files.map { $0.path + (FileManager.default.fileExists(atPath: $0.path) ? "" : "（文件已移动或删除）") }.joined(separator: "\n")
        }
        if !isImage && item.missingImage { body = "原图缺失或损坏，其他记录仍可使用。\n" + body }
        if body.isEmpty && !isImage {
            body = "保留原始格式，回车可直接粘贴。⌥↵ 可粘贴为纯文本。"
        }
        // 整体替换文字和样式，避免沿用上一次搜索的首字符背景色。
        let query = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let initials = query.isEmpty ? nil : clipboard.preparedInitials(for: item, text: body)
        let display = isImage ? "" : SearchHighlight.preview(body, query: query, prepared: initials)
        let ranges: [NSRange]?
        if kind == .file {
            ranges = fileRanges(item, display: display, paths: true)
        } else if let initials, display == body {
            ranges = SearchHighlight.match(in: display, query: query, prepared: initials)?.ranges ?? []
        } else {
            ranges = nil
        }
        preview.textStorage?.setAttributedString(highlightedString(display, base: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: p.textPrimary
        ], highlight: p.accent, ranges: ranges))
        preview.scrollToBeginningOfDocument(nil)
        preview.frame = NSRect(x: 0, y: 0, width: previewScroll.bounds.width, height: previewScroll.bounds.height)
        layoutDetailHeader()
        pinBtn.isHidden = false
        quickCopyBtn.isHidden = false
        screenPinBtn.isHidden = !isImage
        refreshScreenPinButton()
    }

    /// 预览卡右上角格式标签的定位
    func layoutPreviewTag() {
        previewTagLabel.sizeToFit()
        let textW = ceil(previewTagLabel.frame.width)
        let w = textW + 10
        previewTagPill.frame = NSRect(x: previewCard.bounds.width - w - 8, y: 7, width: w, height: 16)
        previewTagLabel.frame = NSRect(x: 5, y: 1.5, width: textW, height: 13)
    }


    /// 把 #rgb 或 #rrggbb 解析为颜色
    private func parseHexColor(_ raw: String) -> NSColor? {
        let hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.hasPrefix("#") else { return nil }
        let body = String(hex.dropFirst())
        guard body.count == 6 || body.count == 3, let val = UInt32(body, radix: 16) else { return nil }
        if body.count == 6 { return NSColor(hex: val) }
        let r = CGFloat((val >> 8) & 0xF) / 15.0
        let g = CGFloat((val >> 4) & 0xF) / 15.0
        let b = CGFloat(val & 0xF) / 15.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}
