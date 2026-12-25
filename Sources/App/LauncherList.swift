import Cocoa

extension Launcher {
    func prioritizeVisibleImages() {
        let range = table.rows(in: table.visibleRect)
        guard range.location != NSNotFound else { return }
        for row in range.location..<NSMaxRange(range) where clipboardResults.indices.contains(row) {
            clipboard.prioritizeOCR(clipboardResults[row])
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
        let previous = clipboardResults
        let top = table.row(at: table.visibleRect.origin)
        let anchor = previous.indices.contains(top) ? previous[top].fingerprint : nil
        let delta = top >= 0 ? table.visibleRect.minY - table.rect(ofRow: top).minY : 0
        let categoryChanged = lastFilter?.1 != activeKind
        let sameFilter = lastFilter?.0 == query && lastFilter?.1 == activeKind
        defer {
            if sameFilter, top > 0, let anchor,
               let row = clipboardResults.firstIndex(where: { $0.fingerprint == anchor }), row != top {
                table.scroll(NSPoint(x: 0, y: table.rect(ofRow: row).minY + delta))
            }
        }
        lastFilter = (query, activeKind)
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
        refreshCategoryPills(updateStyle: categoryChanged)
        if sameFilter && abs(previous.count - clipboardResults.count) == 1 {
            let longer = previous.count > clipboardResults.count ? previous : clipboardResults
            let shorter = previous.count > clipboardResults.count ? clipboardResults : previous
            let index = shorter.indices.first { shorter[$0].fingerprint != longer[$0].fingerprint } ?? shorter.count
            if shorter.indices.allSatisfy({ shorter[$0].fingerprint == longer[$0 < index ? $0 : $0+1].fingerprint }) {
                refreshingList = true
                let rows = IndexSet(integer:index)
                if previous.count > clipboardResults.count { table.removeRows(at: rows, withAnimation: []) }
                else { table.insertRows(at: rows, withAnimation: []) }
                if !isEmpty { table.selectRowIndexes(IndexSet(integer:selection), byExtendingSelection:false) }
                refreshingList = false
                updatePreview()
                return
            }
        }
        reloadList(selecting: selection)
        if !isEmpty && !sameFilter { table.scrollRowToVisible(selection) }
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
        if clip.kind == .image { clipboard.prioritizeOCR(clip) }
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
        return SearchHighlight.snippet(in: text, query: query, prepared: clipboard.preparedInitials(for: item, text: text))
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
    func updateEmptyIcon() {
        emptyIcon.image = emptyIconKind.image(size: 30, tint: themeStore.palette.textMuted.withAlphaComponent(0.45))
    }
}
