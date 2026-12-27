import Cocoa
import Carbon
import Vision
import SQLite3

let testRoot = FileManager.default.temporaryDirectory.appendingPathComponent("shiyi-tests-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at: testRoot) }

func isolatedLocation(_ defaults: UserDefaults) -> HistoryLocation {
    let id = defaults.string(forKey: "testPath") ?? UUID().uuidString
    defaults.set(id, forKey: "testPath")
    return .isolated(testRoot.appendingPathComponent(id))
}

extension ClipboardStore {
    convenience init(defaults: UserDefaults, recognize: @escaping (NSImage, VNRecognizeTextRequest) -> String? = ClipboardStore.recognizeText) {
        self.init(defaults: defaults, location: isolatedLocation(defaults), exclusive: false, recognize: recognize)
    }
}

func seed(_ items: [ClipItem], _ prefs: UserDefaults) {
    let db = try! HistoryDatabase(isolatedLocation(prefs))
    for item in items { try! db.commit(put: item) }
}
let suite = "shiyi.clipboard.tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
let board = NSPasteboard.withUniqueName()
defer { board.releaseGlobally() }
func capture(_ payloads: [[NSPasteboard.PasteboardType: Data]]) -> ClipItem {
    board.clearContents()
    board.writeObjects(payloads.map { payload in let item = NSPasteboardItem(); for (key, value) in payload { item.setData(value, forType: key) }; return item })
    return ClipItem.capture(board, source: "测试应用")!
}
let store = ClipboardStore(defaults: defaults)

let dateCalendar = Calendar(identifier: .gregorian)
let reference = dateCalendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23, minute: 5))!
func daysLater(_ days: Int) -> Date { dateCalendar.date(byAdding: .day, value: days, to: reference)! }
assert(ClipTimestamp(reference, now: reference).short == "今天 23:05")
assert(ClipTimestamp(reference, now: reference.addingTimeInterval(3600)).short == "昨天 23:05")
assert(ClipTimestamp(reference, now: daysLater(2)).short == "01-01 23:05")
assert(ClipTimestamp(daysLater(-1), now: daysLater(1)).short == "2025-12-31 23:05")
assert(ClipTimestamp(reference, now: reference).full == "2026-01-01 23:05")
var currentFilter: ClipKind?
for expected in ClipKind.allCases {
    currentFilter = ClipKind.nextFilter(after: currentFilter)
    assert(currentFilter == expected)
}
assert(ClipKind.nextFilter(after: currentFilter) == nil)
func panelAction(_ code: Int, _ flags: NSEvent.ModifierFlags, _ text: String) -> PanelShortcut.Action? {
    let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text,
        isARepeat: false, keyCode: UInt16(code))!
    return PanelShortcut.match(event, delete: .deleteDefault)
}
assert(panelAction(kVK_Tab, .shift, "\u{19}") == .cycle)
assert(panelAction(kVK_Tab, [], "\t") == nil)
assert(panelAction(kVK_Tab, [.command, .shift], "\t") == nil)
assert(panelAction(kVK_ANSI_P, [.command, .shift], "P") == .pinImage)
assert(panelAction(kVK_ANSI_X, .control, "x") == .delete)
assert(panelAction(kVK_Return, .option, "\r") == .plainPaste)
assert(panelAction(kVK_DownArrow, [.numericPad, .function], "\u{f701}") == .next)
let samples: [(String, ClipKind)] = [("你好", .text), ("https://example.com", .link), ("person@example.com", .email), ("#aabbcc", .color)]
for (text, kind) in samples {
    let clip = capture([[.string: Data(text.utf8)]])
    assert(clip.kind == kind)
    store.record(clip)
    assert(clip.restore(to: board))
    assert(board.string(forType: .string) == text)
}
let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
let image = capture([[.png: png]])
assert(image.kind == .image && image.image != nil)
assert(image.restore(to: board) && board.data(forType: .png) == png)
store.record(image)
let files = capture([[.fileURL: Data("file:///tmp/first.txt".utf8)], [.fileURL: Data("file:///tmp/second.csv".utf8)]])
assert(files.kind == .file && files.files.count == 2)
assert(files.restore(to: board) && board.pasteboardItems?.count == 2)
store.record(files)
let rich = capture([[.string: Data("rich".utf8), .rtf: Data("{\\rtf1 rich}".utf8)]])
assert(rich.restore(to: board) && board.data(forType: .rtf) != nil)

let archiveType = NSPasteboard.PasteboardType("com.apple.webarchive")
let webText = Data("Formula".utf8)
let webHTML = Data("<b>Formula</b>".utf8)
let webRTF = Data("{\\rtf1 Formula}".utf8)
let webClip = capture([[.string: webText, .html: webHTML, .rtf: webRTF,
                        archiveType: Data(count: 20_000_001)]])
assert(webClip.payloads[0][archiveType.rawValue] == nil)
assert(webClip.restore(to: board) && board.string(forType: .string) == "Formula")
assert(board.data(forType: .html) == webHTML && board.data(forType: .rtf) == webRTF)
assert(board.data(forType: archiveType) == nil)
// 模拟 Safari 附加的文字副本、空标记和大型网页存档。
let safariClip = capture([[
    .string: webText, .html: webHTML, .rtf: webRTF,
    .init("public.utf16-external-plain-text"): "Formula".data(using: .utf16)!,
    .init("com.apple.WebKit.custom-pasteboard-data"): Data(count: 50),
    .init("dyn.ah62d4rv4gu8y63n2nuuhg5pbsm4ca6dbsr4gnkduqf31k3pcr7u1e3basv61a3k"): Data(),
    archiveType: Data(count: 3_597_956)
]])
assert(safariClip.text == "Formula" && safariClip.size < 2048)
assert(safariClip.restore(to: board) && board.data(forType: .html) == webHTML && board.data(forType: .rtf) == webRTF)
let archive = Data([1, 2, 3])
assert(capture([[archiveType: archive]]).payloads[0][archiveType.rawValue] == archive)
for type: NSPasteboard.PasteboardType in [.png, .tiff, .fileURL, .rtfd, .init("public.jpeg"), .init("public.heic"), .init("org.example.attachment")] {
    let mixed = capture([[.string: webText, .html: webHTML, type: png, archiveType: archive]])
    assert(mixed.payloads[0][archiveType.rawValue] == archive)
}
let embedded = capture([[.string: webText, .html: Data("<IMG src='a.png'>Formula".utf8), archiveType: archive]])
assert(embedded.payloads[0][archiveType.rawValue] == archive)
print("PASS: 日期显示、类型循环、面板快捷键、网页文字精简和图文附件保留")
store.record(rich)
store.record(rich)
assert(store.items.count == 7)
assert(store.search("FIRST", kind: .file).count == 1)
assert(store.search("", kind: .image).count == 1)
assert(store.count(for: nil) == 7)
assert(store.count(for: .image) == 1)
assert(store.togglePin(fingerprint: rich.fingerprint) == true)
assert(store.items.first?.isPinned == true)
store.record(ClipItem(payloads: rich.payloads, date: Date(), source: "测试应用"))
assert(store.items.first?.isPinned == true)
// 相同文本即使附加格式不同也应去重，并更新来源与时间
let same = capture([[.string: Data("你好".utf8), .rtf: Data("{\\rtf1 你好}".utf8)]])
store.record(same)
assert(store.items.filter { $0.fingerprint == same.fingerprint }.count == 1)
assert(store.items.filter { $0.fingerprint == same.fingerprint }.first?.source == "测试应用")
assert(store.items.filter { $0.text == "你好" }.count == 1)
// 文本仅首尾空白不同也应视为同一内容
let trailing = capture([[.string: Data("你好\n".utf8)]])
store.record(trailing)
assert(store.items.filter { $0.text == "你好\n" }.count == 1)
assert(store.items.filter { $0.text.hasPrefix("你好") }.count == 1)
assert(store.togglePin(fingerprint: rich.fingerprint) == false)
store.enabled = false
store.record(image)
assert(store.items.filter { $0.text == "你好\n" }.count == 1)
store.enabled = true
let reloaded = ClipboardStore(defaults: defaults)
assert(reloaded.items.count == 7 && reloaded.items.filter { $0.text == "你好\n" }.count == 1)
// 拼音首字母搜索：中文内容可用首字母命中
store.clear()
store.record(capture([[.string: Data("会议纪要：下周三评审".utf8)]]))
assert(!store.search("hyjy", kind: nil).isEmpty)
assert(store.search("psj", kind: nil).isEmpty)
// 纯文本粘贴：富文本被丢弃，只保留 string
board.clearContents()
assert(rich.restorePlainText(to: board))
assert(board.string(forType: .string) == "rich")
assert(board.data(forType: .rtf) == nil)
board.clearContents()
let sensitive = NSPasteboardItem()
sensitive.setString("secret", forType: .string)
sensitive.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
board.writeObjects([sensitive])
assert(ClipItem.capture(board, source: "测试") == nil)
store.clear()
assert(ClipboardStore(defaults: defaults).items.isEmpty)

assert(ClipboardStore.retentionOptions.map(\.days) == [7, 15, 30, 90, 180, 365])
assert(ClipboardStore.retentionOptions.map(\.title) == ["7 天", "15 天", "30 天", "90 天", "半年", "一年"])
let retentionSuite = "shiyi.retention.tests.\(UUID().uuidString)"
let retentionDefaults = UserDefaults(suiteName: retentionSuite)!
defer { retentionDefaults.removePersistentDomain(forName: retentionSuite) }
retentionDefaults.set(500, forKey: "clipboardLimit")
let retentionStore = ClipboardStore(defaults: retentionDefaults)
assert(retentionStore.retentionDays == 30)
let now = Date()
let twoDaysAgo = Calendar.current.date(byAdding: .day, value: -2, to: now)!
let tenDaysAgo = Calendar.current.date(byAdding: .day, value: -10, to: now)!
let fortyDaysAgo = Calendar.current.date(byAdding: .day, value: -40, to: now)!
retentionStore.record(ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("40天前".utf8)]], date: fortyDaysAgo, source: "测试"))
retentionStore.record(ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("10天前".utf8)]], date: tenDaysAgo, source: "测试"))
retentionStore.record(ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("2天前".utf8)]], date: twoDaysAgo, source: "测试"))
assert(retentionStore.items.map(\.text) == ["2天前", "10天前"])
retentionStore.retentionDays = 7
assert(retentionStore.items.map(\.text) == ["2天前"])
assert(ClipboardStore(defaults: retentionDefaults).retentionDays == 7)
assert(ClipboardStore(defaults: retentionDefaults).items.map(\.text) == ["2天前"])
// 钉住的记录豁免按天清理
retentionStore.record(ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data("钉住的老记录".utf8)]], date: fortyDaysAgo, source: "测试", isPinned: true))
retentionStore.retentionDays = 7
assert(retentionStore.items.filter { $0.isPinned }.map(\.text) == ["钉住的老记录"])
let threeDaysLater = Calendar.current.date(byAdding: .day, value: 3, to: now)!
assert(!retentionStore.purgeExpired(now: threeDaysLater))
let sixDaysLater = Calendar.current.date(byAdding: .day, value: 6, to: now)!
assert(retentionStore.purgeExpired(now: sixDaysLater))
assert(retentionStore.items.map(\.text) == ["钉住的老记录"])  // 钉住豁免清理
retentionStore.clear()
retentionStore.retentionDays = 0
assert(retentionStore.retentionDays == 1)
retentionStore.retentionDays = 999
assert(retentionStore.retentionDays == 365)

let hotKeyStore = HotKeyStore(defaults: defaults)
assert(hotKeyStore.shortcut == .default)
assert(hotKeyStore.shortcut.displayString == "⌥Space")
assert(hotKeyStore.shortcut.isValid)

let deleteKeyStore = HotKeyStore(defaults: defaults, storageKey: "deleteHotKey", fallback: .deleteDefault)
assert(deleteKeyStore.shortcut == .deleteDefault)
assert(deleteKeyStore.shortcut.displayString == "⌃X")
assert(deleteKeyStore.shortcut.isValid)
deleteKeyStore.shortcut = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_D), carbonModifiers: UInt32(controlKey | shiftKey))
assert(deleteKeyStore.shortcut.displayString == "⌃⇧D")
deleteKeyStore.reset()
assert(deleteKeyStore.shortcut == .deleteDefault)

store.record(capture([[.string: Data("待删除".utf8)]]))
assert(store.search("待删除", kind: nil).count == 1)
store.remove(fingerprint: store.search("待删除", kind: nil)[0].fingerprint)
assert(store.search("待删除", kind: nil).isEmpty)
assert(ClipboardStore(defaults: defaults).search("待删除", kind: nil).isEmpty)

func testHistoryChanges() {
    let name = "shiyi.undo.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: name)!
    defer { prefs.removePersistentDomain(forName: name) }
    let history = ClipboardStore(defaults: prefs)
    let code = "    line\n\tsecond  \n"
    let original = capture([[.string: Data(code.utf8)]])
    assert(original.restorePlainText(to: board) && board.string(forType: .string) == code)
    history.record(original)
    history.remove(fingerprint: original.fingerprint)
    history.enabled = false
    assert(history.restoreDeleted(original) == .restored)
    assert(history.items.count == 1 && !history.enabled)
    history.enabled = true
    assert(!history.search("测试应用").isEmpty)
    let newer = ClipItem(payloads: original.payloads, date: Date(), source: "NewSource")
    history.record(newer)
    assert(history.search("测试应用").isEmpty && history.search("newsource").count == 1)
    assert(history.restoreDeleted(original) == .alreadyPresent)
    assert(history.items.first?.source == "NewSource")
    history.togglePin(fingerprint: newer.fingerprint)
    assert(ClipboardStore(defaults: prefs).items.first?.isPinned == true)
    for i in 0..<40 {
        history.record(ClipItem(payloads: [["public.utf8-plain-text": Data("burst-\(i)".utf8)]], date: Date(), source: "test"))
    }
    let snapshot = ClipboardStore(defaults: prefs)
    assert(snapshot.items.count == 41 && snapshot.search("burst-").count == 40)
    history.record(rich)
    history.clear()
    assert(ClipboardStore(defaults: prefs).items.isEmpty)
    let old = ClipItem(payloads: original.payloads, date: .distantPast, source: "old")
    assert(history.restoreDeleted(old) == .expired)
    assert(PanelShortcut.conflict(for: PanelShortcut.pins[0].key, other: .default) != nil)
    assert(PanelShortcut.conflict(for: .deleteDefault, other: .deleteDefault) != nil)
    assert(PanelShortcut.conflict(for: .deleteDefault, other: .default) == nil)
}
testHistoryChanges()
print("PASS: 暂停撤销、重复复制、搜索更新、保存顺序、纯文本空白和快捷键冲突")

let noModifier = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: 0)
assert(!noModifier.isValid)
let shiftOnly = HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(shiftKey))
assert(!shiftOnly.isValid)
let modifierOnlyKey = HotKeyShortcut(keyCode: UInt32(kVK_Command), carbonModifiers: UInt32(cmdKey))
assert(!modifierOnlyKey.isValid)

let customCombo = HotKeyShortcut(
    keyCode: UInt32(kVK_ANSI_V),
    carbonModifiers: HotKeyShortcut.carbonModifiers(from: [.command, .shift, .capsLock])
)
assert(customCombo.isValid)
assert(customCombo.displayString == "⇧⌘V")
assert(HotKeyShortcut(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(controlKey | optionKey)).displayString == "⌃⌥K")
assert(HotKeyShortcut(keyCode: UInt32(kVK_F5), carbonModifiers: UInt32(optionKey)).displayString == "⌥F5")

hotKeyStore.shortcut = customCombo
assert(HotKeyStore(defaults: defaults).shortcut == customCombo)
hotKeyStore.shortcut = shiftOnly
assert(HotKeyStore(defaults: defaults).shortcut == customCombo)
hotKeyStore.reset()
assert(HotKeyStore(defaults: defaults).shortcut == .default)
defaults.set(Data("invalid".utf8), forKey: "toggleHotKey")
assert(HotKeyStore(defaults: defaults).shortcut == .default)

assert(!AutoPaster.shouldTrack(processIdentifier: 0, ownProcessIdentifier: 100))
assert(!AutoPaster.shouldTrack(processIdentifier: 100, ownProcessIdentifier: 100))
assert(AutoPaster.shouldTrack(processIdentifier: 200, ownProcessIdentifier: 100))
let pasteEvents = AutoPaster.pasteKeyEvents(source: nil)
assert(pasteEvents != nil)
if let pasteEvents {
    assert(pasteEvents.keyDown.type == .keyDown)
    assert(pasteEvents.keyUp.type == .keyUp)
    assert(pasteEvents.keyDown.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V))
    assert(pasteEvents.keyUp.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_ANSI_V))
    assert(pasteEvents.keyDown.flags.contains(.maskCommand))
    assert(pasteEvents.keyUp.flags.contains(.maskCommand))
}
_ = AutoPaster.isAccessibilityGranted

let themeStore = ThemeStore(defaults: defaults)
assert(themeStore.mode == .system)
themeStore.cycleMode()
assert(themeStore.mode == .light)
themeStore.cycleMode()
assert(ThemeStore(defaults: defaults).mode == .dark)
assert(ThemeStore(defaults: defaults).effectiveTheme == .dark)
themeStore.cycleMode()
assert(ThemeStore(defaults: defaults).mode == .system)
themeStore.cycleMode()
assert(ThemeStore(defaults: defaults).mode == .light)
assert(themeStore.mode == .light)
assert(themeStore.effectiveTheme == .light)
assert(themeStore.palette.panel == ThemePalette.light.panel)

print("PASS: 文字/链接/邮箱/颜色/图片/多文件/富文本原格式恢复、去重、钉住豁免、筛选计数、暂停、保存恢复、敏感标记跳过、清空、按天保留与过期清理、自定义快捷键校验与持久化、三种主题循环切换与持久化、自动粘贴事件构造")

// 验证实际窗口的绑定，直接输入手势阶段，不要求测试机将窗口切到前台。
func sendPinch(_ window: NSWindow, changes: [CGFloat]) {
    guard let view = window.contentView else { fatalError("图片窗口没有内容") }
    let gestures = view.gestureRecognizers.compactMap { $0 as? NSMagnificationGestureRecognizer }
        .filter { $0.target is ImageCanvas }
    guard gestures.count == 1, let canvas = gestures[0].target as? ImageCanvas,
          let action = gestures[0].action, canvas.responds(to: action), canvas.window === window else {
        fatalError("图片缩放手势绑定异常：\(type(of: window))，数量 \(gestures.count)")
    }
    let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    canvas.handlePinch(.began, magnification: 0, at: point)
    for amount in changes { canvas.handlePinch(.changed, magnification: amount, at: point) }
    canvas.handlePinch(.ended, magnification: changes.last ?? 0, at: point)
}

func testImagePinch(_ size: NSSize) {
    let panel = ImageViewerPanel(image: NSImage(size: size),
                                 area: NSRect(x: 0, y: 0, width: 1200, height: 800))
    defer { panel.close() }
    let scroll = panel.contentView as! NSScrollView
    scroll.layoutSubtreeIfNeeded()
    let fit = scroll.magnification
    func pinch(_ amount: CGFloat, expected: CGFloat) {
        sendPinch(panel, changes: [amount])
        let actual = scroll.magnification
        assert(abs(actual - expected) < 0.0001,
               "预览缩放失败：图片 \(size)，初始 \(fit)，手势 \(amount)，期望 \(expected)，实际 \(actual)，范围 \(scroll.minMagnification)...\(scroll.maxMagnification)")
    }
    pinch(-0.5, expected: fit / 2)
    pinch(1, expected: fit)
    pinch(0.25, expected: fit * 1.25)
    pinch(0.6, expected: fit * 2)
    pinch(-0.5, expected: fit)
    pinch(-0.99, expected: scroll.minMagnification)
    pinch(1000, expected: scroll.maxMagnification)

    // 模拟系统重新布局后实际比例变化，下次捏合必须以当前显示比例为起点。
    scroll.magnification = fit
    pinch(0.5, expected: scroll.magnification * 1.5)
    assert(!panel.isVisible, "测试不应依赖前台窗口")
}

_ = NSApplication.shared

func testPanelLayout() {
    let segments = ClipKind.filters.map { _ in NSView(frame: .zero) }
    for width in 680...1400 {
        let track = NSRect(x: 16, y: 9, width: width - 32, height: 24)
        PanelLayout.placeSegments(segments, in: track)
        assert(segments.first!.frame.minX == track.minX + 2 && segments.last!.frame.maxX == track.maxX - 2)
        for (left, right) in zip(segments, segments.dropFirst()) {
            assert(right.frame.minX - left.frame.maxX == 2)
            assert(abs(right.frame.width - left.frame.width) <= 1)
        }
    }
    for width: CGFloat in [440, 532, 1080] {
        for count in [2, 3] {
            let header = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: 58))
            let buttons = (0..<count).map { _ in HoverIconButton(frame: NSRect(x: 0, y: 0, width: 28, height: 28)) }
            buttons.forEach { header.addSubview($0) }
            let limit = PanelLayout.placeActions(buttons, width: width)
            assert(buttons.first!.frame.minX == limit + 8 && buttons.last!.frame.maxX == width - 16)
            for (left, right) in zip(buttons, buttons.dropFirst()) {
                assert(right.frame.minX - left.frame.maxX == 8)
            }
            for button in buttons {
                let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
                assert(header.hitTest(center)?.isDescendant(of: button) == true)
            }
        }
    }
}
testPanelLayout()
print("PASS: 分类栏左右留白、详情按钮间距和点击区域")
testImagePinch(NSSize(width: 1600, height: 900))
testImagePinch(NSSize(width: 640, height: 1600))
testImagePinch(NSSize(width: 160, height: 90))
print("PASS: 横图、竖图、小图的模拟捏合缩放和上下限")

func testPinPinch() {
    let image = NSImage(size: NSSize(width: 400, height: 240))
    let pin = ImagePinPanel(image: image, palette: .dark)
    let other = ImagePinPanel(image: image, palette: .dark)
    defer { pin.close(); other.close() }
    pin.center()
    pin.setOpacity(0.6)
    let original = pin.frame
    sendPinch(pin, changes: [0.25, 0.5])
    assert(pin.zoomFactor == 1.5 && pin.frame.width == 600 && pin.frame.height == 360)
    assert(abs(pin.frame.midX - original.midX) <= 1 && abs(pin.frame.midY - original.midY) <= 1)
    sendPinch(pin, changes: [-0.5])
    assert(pin.zoomFactor == 0.75 && pin.frame.width == 300)
    sendPinch(pin, changes: [-1])
    assert(pin.zoomFactor == 0.25)
    sendPinch(pin, changes: [100])
    assert(pin.screen!.visibleFrame.insetBy(dx: -1, dy: -1).contains(pin.frame))
    pin.setZoom(0.5)
    assert(pin.frame.width == 200)
    pin.setZoom(1)
    assert(pin.frame.size == original.size && pin.opacityLevel == 0.6 && other.zoomFactor == 1)
}
testPinPinch()
print("PASS: 贴屏连续缩放、位置、屏幕边界、多图独立、透明度与菜单还原")

// 没有文本、PNG 或文件路径时，不能把不同内容当成同一条。
func tiffItem(_ pixel: [Int]) -> ClipItem {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    var components = pixel
    bitmap.setPixel(&components, atX: 0, y: 0)
    return capture([[.tiff: bitmap.tiffRepresentation!]])
}
let redImage = tiffItem([255, 0, 0, 255])
let blueImage = tiffItem([0, 0, 255, 255])
assert(redImage.fingerprint != blueImage.fingerprint)
let otherType = NSPasteboard.PasteboardType("test.other")
assert(capture([[otherType: Data([1])]]).fingerprint != capture([[otherType: Data([2])]]).fingerprint)
let roundTrip = try { () throws -> ClipItem in
    let db = try HistoryDatabase(.isolated(testRoot.appendingPathComponent("roundtrip")))
    try db.commit(put: redImage)
    return try db.read().items[0]
}()
assert(roundTrip.fingerprint == redImage.fingerprint && roundTrip.image != nil)
print("PASS: TIFF 和其他格式去重、图片保存和恢复")

func testImageResize() {
    let image = NSImage(size: NSSize(width: 400, height: 240))
    let viewer = ImageViewerPanel(image: image, area: NSRect(x: 0, y: 0, width: 1200, height: 800))
    let pin = ImagePinPanel(image: image, palette: .light)
    defer { viewer.close(); pin.close() }
    assert(viewer.styleMask.contains(.resizable) && pin.styleMask.contains(.resizable))
    let ratio = pin.contentAspectRatio
    assert(abs(ratio.width / ratio.height - 400.0 / 240) < 0.001)
    let scroll = viewer.contentView as! NSScrollView
    viewer.setContentSize(NSSize(width: 600, height: 360))
    assert(abs(scroll.magnification - 1.5) < 0.001)
    viewer.setContentSize(NSSize(width: 200, height: 240))
    assert(abs(scroll.magnification - 0.5) < 0.001)
    assert(abs(scroll.contentView.bounds.midY - 120) < 1)
    sendPinch(viewer, changes: [1, 3])
    assert(viewer.title.contains("200%") && pin.zoomFactor == 1)
    viewer.setContentSize(NSSize(width: 360, height: 180))
    assert(scroll.magnification == 2)
    let tiny = ImageViewerPanel(image: NSImage(size: NSSize(width: 80, height: 40)), area: viewer.frame)
    defer { tiny.close() }
    tiny.setContentSize(NSSize(width: 321, height: 221))
    assert(abs((tiny.contentView as! NSScrollView).magnification - 1) < 0.01)
}
testImageResize()
print("PASS: 预览窗口适配、手动缩放保持、小图调整和贴屏宽高比")

// 真实识别单独运行，搜索测试使用固定文本，不依赖系统语言模型。
func testVisionOCR() {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 140, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 480, height: 140).fill()
    NSAttributedString(
        string: "提交文件 Submit",
        attributes: [.font: NSFont.systemFont(ofSize: 44, weight: .semibold), .foregroundColor: NSColor.black]
    ).draw(at: NSPoint(x: 32, y: 42))
    NSGraphicsContext.restoreGraphicsState()

    let pngData = rep.representation(using: .png, properties: [:])!
    let imgClip = capture([[.png: pngData]])
    let text = ClipboardStore.recognizeText(in: imgClip.image!, request: VNRecognizeTextRequest())
    assert(text?.isEmpty == false, "示例图未识别出文字")
    print("PASS: 系统识别结果", text ?? "")
}

func waitForOCR(_ ready: () -> Bool) {
    let deadline = Date().addingTimeInterval(5)
    while !ready() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    assert(ready(), "等待图片识别超时")
}

func testImageOCRSearch() {
    let ocrSuite = "shiyi.ocr.tests.\(UUID().uuidString)"
    let ocrDefaults = UserDefaults(suiteName: ocrSuite)!
    defer { ocrDefaults.removePersistentDomain(forName: ocrSuite) }
    var attempts = 0
    let ocrStore = ClipboardStore(defaults: ocrDefaults) { _, _ in
        attempts += 1
        return attempts < 3 ? nil : "提交文件 Submit"
    }
    let imgClip = redImage
    ocrStore.record(imgClip)
    assert(ocrStore.search("submit").isEmpty)
    ocrStore.prewarmImageOCR()
    waitForOCR { !ocrStore.ocrText(for: imgClip).isEmpty }
    assert(attempts == 3)
    assert(ocrDefaults.data(forKey: "clipboardImageOCR") == nil)

    assert(ocrStore.search("提交文件", kind: .image).count == 1)
    assert(ocrStore.search("tjwj", kind: .image).count == 1)
    assert(ocrStore.search("submit", kind: .image).count == 1)
    assert(ocrStore.search("不存在的图内词", kind: .image).isEmpty)

    let reloadedOCR = ClipboardStore(defaults: ocrDefaults)
    assert(reloadedOCR.search("提交文件", kind: .image).count == 1)
    assert(reloadedOCR.search("tjwj", kind: .image).count == 1)

    reloadedOCR.remove(fingerprint: imgClip.fingerprint)
    assert(reloadedOCR.ocrText(for: imgClip).isEmpty)
    assert(ocrDefaults.data(forKey: "clipboardImageOCR") == nil)

    // 识别中清空，再写入同一张图，旧任务不能覆盖新内容。
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    var calls = 0
    let store = ClipboardStore(defaults: ocrDefaults) { _, _ in
        calls += 1
        if calls == 1 {
            started.signal()
            _ = resume.wait(timeout: .now() + 3)
            return "旧结果"
        }
        return "新结果"
    }
    store.record(imgClip)
    assert(started.wait(timeout: .now() + 3) == .success)
    store.record(blueImage)
    store.clear()
    store.record(imgClip)
    resume.signal()
    waitForOCR { store.ocrText(for: imgClip) == "新结果" }
    assert(calls == 2 && store.search("旧结果").isEmpty)
    store.clear()
    assert(ocrDefaults.data(forKey: "clipboardImageOCR") == nil)
}
testImageOCRSearch()
print("PASS: 图片搜索、重试、批量写入、取消和删除后重新复制")
if CommandLine.arguments.contains("--test-vision") { testVisionOCR() }

func testCategoryCounts() {
    let id = "shiyi.counts.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: id)!
    defer { prefs.removePersistentDomain(forName: id) }
    let history = ClipboardStore(defaults: prefs)
    assert(history.count(for: .image) == 0)
    history.record(redImage)
    history.record(redImage)
    assert(history.count(for: .image) == 1)
    history.record(blueImage)
    assert(history.count(for: .image) == 2)
    history.remove(fingerprint: redImage.fingerprint)
    assert(history.count(for: .image) == 1)
    history.clear()
    assert(history.count(for: .image) == 0)
}
testCategoryCounts()
assert(copyImageText("第一行\n第二行", to: board))
assert(!copyImageText("", to: board))
assert(board.string(forType: .string) == "第一行\n第二行")
print("PASS: 分类统计刷新、重复图片、复制多行文字、空内容保留剪贴板")

func testOCRWarmup() {
    let id = "shiyi.warmup.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: id)!
    defer { prefs.removePersistentDomain(forName: id) }
    seed([redImage], prefs)
    prefs.set(try! PropertyListEncoder().encode([redImage.fingerprint: ""]), forKey: "clipboardImageOCR")
    let store = ClipboardStore(defaults: prefs) { _, _ in "提交文件" }
    var ready = false
    store.prewarmImageOCR()
    store.prewarmPinyin { ready = true }
    waitForOCR { ready && !store.ocrText(for: redImage).isEmpty }
    assert(store.search("提交文件").count == 1 && store.search("tjwj").count == 1)
}
testOCRWarmup()
assert(SearchHighlight.snippet(in: "Summer\nSubmit", query: "submit") == "Submit")
assert(SearchHighlight.snippet(in: "提交\n提交文件", query: "tjwj") == "提交文件")
assert(SearchHighlight.snippet(in: "提交文件\ntjwj", query: "tjwj") == "tjwj")
assert(SearchHighlight.snippet(in: "提交", query: "tjwj") == nil)
print("PASS: 历史图片重新识别、拼音同步与完整命中高亮")

func testRelease076() {
    for value in [" ", "\t\n", "  \r\n\t "] {
        board.clearContents()
        assert(board.setString(value, forType: .string))
        assert(ClipItem.capture(board, source: "sample") == nil)
    }
    assert(capture([[.string: Data(" ".utf8), .png: png]]).kind == .image)
    assert(capture([[.string: Data(" ".utf8), otherType: Data([1])]]).kind == .other)

    let id = "shiyi.076.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: id)!
    defer { prefs.removePersistentDomain(forName: id) }
    let history = ClipboardStore(defaults: prefs)
    history.retentionDays = 7
    let now = Date()
    func sample(_ text: String, days: Int = 0, pinned: Bool = false, source: String = "") -> ClipItem {
        ClipItem(payloads: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                 date: Calendar.current.date(byAdding: .day, value: -days, to: now)!, source: source, isPinned: pinned)
    }
    for days in [10, 7, 2] { history.record(sample("day\(days)", days: days, pinned: true)) }
    for days in [10, 7, 2] {
        let key = sample("day\(days)").fingerprint
        assert(!history.togglePin(fingerprint: key, now: now))
        assert(history.items.contains { $0.fingerprint == key } == (days == 2))
        assert(history.items.allSatisfy { $0.isPinned || $0.text == "day2" })
    }
    history.clear()
    let old = sample("last", days: 10, pinned: true)
    history.record(old)
    history.togglePin(fingerprint: old.fingerprint)
    assert(history.items.isEmpty && ClipboardStore(defaults: prefs).items.isEmpty)

    for text in ["会议安排记录", "会议记录", "hyjl 说明", "记录会议"] { history.record(sample(text)) }
    history.record(sample("会议", source: "记录"))
    history.record(sample("置顶", pinned: true, source: "会议安排记录"))
    assert(history.search("HYJL").map(\.text) == ["置顶", "hyjl 说明", "会议记录", "会议安排记录"])
    assert(SearchHighlight.matchRanges(in: "会议安排记录", query: "hyjl").map(\.location) == [0,1,4,5])
    assert(SearchHighlight.matchRanges(in: "😀会安排会议记录", query: "HYJL").map(\.location) == [5,6,7,8])
    assert(SearchHighlight.matchRanges(in: "会议", query: "").isEmpty)
    assert(SearchHighlight.snippet(in: "第一行\napi2", query: "API2") == "api2")

    // 列表排序与实际高亮应一致，覆盖重复来源、空字段、文字和拼音同时命中。
    let samples = [
        sample("会议安排记录", source: "Safari"), sample("hyjl", source: "Safari"),
        sample("😀会安排会议记录", source: "会议"), sample("其他", source: "会议"),
        sample("Café"), sample("会议", source: "hyjl"), sample("", source: "Safari")
    ]
    for term in ["HYJL", "hy", "h", "会议", "safari", "😀", "café", "jlj", "不存在"] {
        var query = SearchField.Query(term)
        for item in samples {
            let fields = SearchField.prepare(for: item, ocrText: "")
            let expected = fields.compactMap { SearchHighlight.match(in: $0.text, query: term)?.rank.rawValue }.min()
            assert(query.bestRank(in: fields) == expected)
        }
    }
    for kind in ClipKind.allCases {
        assert(history.search("", kind: kind).map(\.fingerprint) ==
               history.search("").filter { $0.kind == kind }.map(\.fingerprint))
    }

    for scenario in 0...5 {
        let request = PasteRequest(target: 123, count: 4, now: 0)
        assert(request.check(front: 123, terminated: false, trusted: true, count: 4, now: 0) == .wait(0.05))
        let result = request.check(front: scenario == 1 ? 124 : 123, terminated: scenario == 2,
                                   trusted: scenario != 3, count: scenario == 4 ? 5 : 4, now: scenario == 5 ? 1 : 0.05)
        assert(result == (scenario == 0 ? .send : .cancel))
        assert(request.check(front: 123, terminated: false, trusted: true, count: 4, now: 0.1) == .cancel)
    }
}
testRelease076()
print("PASS: 0.7.6 自动粘贴取消条件、取消置顶到期边界、纯空白过滤、分字段搜索排序及高亮")

func testPasteReplacement() {
    let documents = [NSTextView(), NSTextView()]
    board.clearContents()
    assert(board.setString("sample-076", forType: .string))
    let first = AutoPaster.begin(target: 101, changeCount: board.changeCount)
    let second = AutoPaster.begin(target: 102, changeCount: board.changeCount)
    for (index, request) in [first, second].enumerated() {
        for _ in 0..<3 {
            if request.check(front: request.target, terminated: false, trusted: true, count: board.changeCount) == .send {
                assert(documents[index].readSelection(from: board, type: .string))
            }
        }
    }
    assert(documents[0].string.isEmpty && documents[1].string == "sample-076")
    let switched = AutoPaster.begin(target: 102, changeCount: board.changeCount)
    AutoPaster.activated(pid: 101)
    assert(switched.check(front: 102, terminated: false, trusted: true, count: board.changeCount) == .cancel)
    print("PASS: 两个空白编辑区仅后一个收到一次样本，辅助功能授权状态", AutoPaster.isAccessibilityGranted)
}
testPasteReplacement()

func test077() {
    let long = String(repeating: "长", count: 51000) + "会议安排记录"
    assert(SearchHighlight.preview(long, query: "hyjl").contains("会议安排记录"))
    assert(SearchHighlight.preview(long, query: "记录").contains("记录"))
    assert(SearchHighlight.preview(long, query: "").count == 50000)
    let original = redImage.image!
    let thumb = ImagePreviewLoader.thumbnail(redImage, pixels: 1)!
    assert(thumb.width <= 1 && thumb.height <= 1)
    assert(redImage.restore(to: board))
    assert(ClipItem.capture(board, source: "test")?.image?.size == original.size)
    let loader = ImagePreviewLoader()
    var loaded = false
    let tall = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 2000,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let tallItem = capture([[.png: tall.representation(using: .png, properties: [:])!]])
    let small = ImagePreviewLoader.thumbnail(tallItem, pixels: 500)!
    assert(small.width == 20 && small.height == 500 && small.alphaInfo != .none)
    assert(tallItem.restore(to: board) && board.data(forType:.png) == tallItem.payloads[0][NSPasteboard.PasteboardType.png.rawValue])
    loader.load(tallItem, pixels: 100) { _ in assertionFailure("过时图片回写") }
    loader.load(blueImage, pixels: 100) { loaded = $0 != nil }
    waitForOCR { loaded }
    var cached = false
    loader.load(blueImage, pixels: 100) { cached = $0 != nil }
    assert(cached)
    let suite = "shiyi.list.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let history = ClipboardStore(defaults:prefs)
    let a = capture([[.string: Data("会议".utf8)]])
    let b = capture([[.string: Data("记录".utf8)]])
    history.record(a)
    history.record(b)
    assert(history.search("", kind:.text).count == 2)
    history.togglePin(fingerprint:a.fingerprint)
    assert(history.search("").first?.isPinned == true)
    history.remove(fingerprint:a.fingerprint)
    assert(history.count(for:.text) == 1 && history.search("hy").isEmpty)
    assert(history.restoreDeleted(a) == .restored)
    assert(history.search("hy").first?.text == "会议")
    history.clear()
    assert(history.search("").isEmpty)
    var completed = 0
    for row in [a,b,a] { history.recordInBackground(row) { completed += 1 } }
    waitForOCR { completed == 3 }
    assert(history.search("", kind:.text).count == 2)
    history.recordInBackground(a) {}
    assert(history.togglePin(fingerprint: a.fingerprint))
    assert(history.search("", kind:.text).first?.fingerprint == a.fingerprint)
    history.recordInBackground(b) {}
    assert(history.clear())
    history.finishPendingWrites()
    assert(history.search("").isEmpty && history.count(for:.text) == 0)
    let huge = String(repeating: "会议记录👨‍👩‍👧", count: 40_000)
    let snippet = SearchHighlight.snippet(in: huge, query: "会")!
    assert(snippet.count == 300 && huge.hasPrefix(snippet))
    assert(SearchHighlight.snippet(in: huge + "末尾", query: "末尾")!.hasSuffix("末尾"))
    let folder = testRoot.appendingPathComponent("thumb-limit")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let oldest = folder.appendingPathComponent(String(repeating: "a", count: 64) + "-9.png")
    try! Data(count: 32_000_000).write(to: oldest)
    let disk = ImagePreviewLoader(directory: folder)
    for pixels in [100, 110] {
        loaded = false
        disk.load(tallItem, pixels: pixels) { loaded = $0 != nil }
        waitForOCR { loaded }
    }
    assert(!FileManager.default.fileExists(atPath: oldest.path))
    assert(try! FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
}
test077()
print("PASS: 缩略图、切换取消与复用、原图恢复、长文本及列表失效")

func testOCRPriority() {
    let suite = "shiyi.priority.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let batch = ClipboardStore.ocrBatchSize
    let samples = (1...(batch + 5)).map { tiffItem([$0, 0, 0, 255]) }
    seed(Array(samples.dropLast()), prefs)
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    var order = 0
    let history = ClipboardStore(defaults: prefs) { _, _ in
        order += 1
        if order == 1 {
            started.signal()
            _ = resume.wait(timeout: .now() + 5)
        }
        return "序号\(order)"
    }
    history.prewarmImageOCR()
    assert(started.wait(timeout: .now() + 5) == .success)
    assert(history.scheduledOCRCount == batch)
    history.prioritizeOCR(samples[1])
    history.record(samples.last!)
    history.remove(fingerprint: samples[2].fingerprint)
    resume.signal()
    waitForOCR { history.search("序号").count == samples.count - 1 }
    assert(history.ocrText(for: samples.last!) == "序号2")
    assert(history.ocrText(for: samples[1]) == "序号3")
    assert(history.ocrText(for: samples[2]).isEmpty)
    history.clear()
}
testOCRPriority()
print("PASS: 新复制和可见图片优先，删除取消待识别图片")

func testStorage080() throws {
    let suite = "shiyi.storage.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let fm = FileManager.default
    let root = testRoot.appendingPathComponent("storage")
    let loc = HistoryLocation.isolated(root)
    let old = Data("0.7.7".utf8)
    prefs.set(old, forKey: "clipboardItems")
    prefs.set(old, forKey: "clipboardImageOCR")
    prefs.set(7, forKey: "clipboardRetentionDays")
    func openHistory() -> ClipboardStore {
        ClipboardStore(defaults:prefs, location:loc) { _,_ in "" }
    }
    func sql(_ statement: String) {
        var db: OpaquePointer?
        assert(sqlite3_open_v2(loc.database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(db) }
        assert(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
    }
    let a = capture([[.png: png, .string: Data("alpha".utf8)]])
    let b = capture([[.png: png, .string: Data("beta".utf8)]])
    let text = capture([[.string: Data("  会议记录\n".utf8)]])
    var h: ClipboardStore! = openHistory()
    assert(h.storageError == nil && h.items.isEmpty && h.retentionDays == 7)
    assert(openHistory().storageError != nil)
    h.record(a)
    h.record(a)
    h.record(b)
    h.record(text)
    h.record(files)
    h.record(rich)
    assert(h.items.count == 5 && h.usage.images == png.count)
    assert(loc.files(loc.images).count == 1)
    assert(h.togglePin(fingerprint:a.fingerprint))
    assert(h.usage.pinned == a.size)
    let original = loc.files(loc.images)[0]
    let mtime = try original.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
    h.remove(fingerprint:text.fingerprint)
    assert(h.restoreDeleted(text) == .restored)
    assert((try! original.resourceValues(forKeys:[.contentModificationDateKey])).contentModificationDate == mtime)
    h = nil
    assert(prefs.data(forKey:"clipboardItems") == old && prefs.data(forKey:"clipboardImageOCR") == old)
    let orphan = loc.images.appendingPathComponent(String(repeating:"a",count:64))
    try old.write(to:orphan)
    let tmp = loc.images.appendingPathComponent(UUID().uuidString + ".tmp")
    try old.write(to:tmp)
    h = openHistory()
    assert(h.items.count == 5 && h.search("").first?.isPinned == true)
    assert(h.search("hyjl").first?.text == text.text)
    assert(h.search("",kind:.file).first?.payloads == files.payloads)
    assert(h.search("rich").first?.payloads == rich.payloads)
    assert(!fm.fileExists(atPath:orphan.path) && !fm.fileExists(atPath:tmp.path))
    // 打开历史和搜索不应提前读取原图。同长度损坏也必须被拦截。
    try Data(repeating: 0, count: png.count).write(to: original, options: .atomic)
    assert(h.search("alpha")[0].missingImage)
    h = nil
    try png.write(to: original, options: .atomic)
    h = openHistory()
    let saved = h.search("alpha")[0]
    h.remove(fingerprint:a.fingerprint)
    assert(fm.fileExists(atPath:original.path))
    h.remove(fingerprint:b.fingerprint)
    assert(!fm.fileExists(atPath:original.path))
    assert(h.restoreDeleted(saved) == .restored)
    assert(try! Data(contentsOf:original) == png)
    h = nil
    try fm.removeItem(at:original)
    h = openHistory()
    assert(h.search("alpha")[0].missingImage && !h.search("alpha")[0].restore(to:board))
    assert(h.search("hyjl").first?.text == text.text)
    h.record(a)
    assert(!h.search("alpha")[0].missingImage)
    h = nil
    // 坏库、未知版本、只读和无权限都不能自动新建或覆盖。
    func blocked() {
        let bad = openHistory()
        assert(bad.storageError != nil)
        bad.record(text)
        assert(!bad.clear() && bad.items.isEmpty)
    }
    sql("PRAGMA user_version=99")
    let future = try Data(contentsOf:loc.database)
    blocked()
    assert(try! Data(contentsOf:loc.database) == future)
    sql("PRAGMA user_version=1")
    let good = try Data(contentsOf:loc.database)
    try fm.setAttributes([.posixPermissions:0o000], ofItemAtPath:loc.database.path)
    blocked()
    try fm.setAttributes([.posixPermissions:0o600], ofItemAtPath:loc.database.path)
    assert(try! Data(contentsOf:loc.database) == good)
    try old.write(to:loc.database)
    blocked()
    blocked()
    assert(try! Data(contentsOf:loc.database) == old)
    try fm.removeItem(at:loc.database)
    blocked()
    assert(!fm.fileExists(atPath:loc.database.path))
    try good.write(to:loc.database)
    h = openHistory()
    assert(h.items.count == 4)
    // 让 SQLite 到达实际页数上限，触发 SQLITE_FULL。
    try h.database!.simulateFullDisk()
    let big = ClipItem(payloads:[["sample":Data(repeating:7,count:1_000_000)]],date:Date(),source:"sample")
    h.recordInBackground(big) { assertionFailure("保存失败不应报告成功") }
    h.finishPendingWrites()
    assert(h.storageError != nil && h.items.count == 4)
    h = nil
    h = openHistory()
    assert(h.items.count == 4 && h.storageError == nil)
    assert(h.clear())
    h = nil
    assert(openHistory().items.isEmpty)
    assert(fm.fileExists(atPath:loc.database.path) && loc.files(loc.images).isEmpty)
    assert(prefs.data(forKey:"clipboardItems") == old)
    print("PASS: 不导入旧历史、设置保留、共享原图、撤销、缺图、损坏/权限/版本保护、空间不足及中断清理")
}
try testStorage080()

func testCapacity080() throws {
    let suite = "shiyi.capacity.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let h = ClipboardStore(defaults:prefs)
    func item(_ byte: UInt8, _ count: Int) -> ClipItem {
        ClipItem(payloads:[["data":Data(repeating:byte,count:count)]],date:Date(),source:"sample")
    }
    let a = item(1,10_000_000), b = item(2,10_000_000), c = item(3,1)
    h.record(a); h.record(b)
    assert(h.historyLimit == 100_000_000 && h.plan(limitMB:20).keys.isEmpty)
    h.record(c)
    let cancel = h.plan(limitMB:20)
    assert(cancel.keys == [a.fingerprint] && h.items.count == 3 && cancel.estimated == a.size)
    h.togglePin(fingerprint:a.fingerprint)
    assert(!h.applyLimit(cancel))
    h.togglePin(fingerprint:b.fingerprint)
    h.togglePin(fingerprint:c.fingerprint)
    assert(h.applyLimit(h.plan(limitMB:20)) && h.items.count == 3)
    assert(h.usage.pinned == 20_000_001)
    h.togglePin(fingerprint:b.fingerprint)
    h.togglePin(fingerprint:a.fingerprint)
    assert(h.items.count == 3)
    h.togglePin(fingerprint:c.fingerprint)
    assert(h.items.count == 2 && !h.items.contains { $0.fingerprint == a.fingerprint })
    h.record(item(4,20_000_001))
    assert(h.items.count == 2)
    let loader = ImagePreviewLoader(directory:h.location.cache)
    h.onCacheClear = { loader.clear() }
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:200,pixelsHigh:200,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let sample = capture([[.png:bitmap.representation(using:.png,properties:[:])!]])
    var ready = false
    loader.load(sample,pixels:40) { ready = $0 != nil }
    waitForOCR { ready }
    assert(h.usage.cache > 0)
    assert(h.clearCache() && h.usage.cache == 0 && h.items.count == 2)
    assert(h.clear() && ClipboardStore(defaults:prefs).historyLimit == 20_000_000)
    print("PASS: 容量边界、取消与过期确认、全部置顶、取消置顶、缩略图清理及上限持久化")
}
try testCapacity080()

func testStorageProtection080() throws {
    let suite = "shiyi.protection.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let location = isolatedLocation(prefs)
    let sourceFile = testRoot.appendingPathComponent("sample.txt")
    let sample = Data("source".utf8)
    try sample.write(to: sourceFile)
    let file = capture([[.fileURL: Data(sourceFile.absoluteString.utf8)]])
    var history: ClipboardStore! = ClipboardStore(defaults: prefs)
    history.record(file)
    assert(history.clear() && (try! Data(contentsOf: sourceFile)) == sample)
    assert(history.applyLimit(history.plan(limitMB: 20)))
    let pngData = Data(repeating: 7, count: 10_000_000)
    func shared(_ value: String, pinned: Bool) -> ClipItem {
        ClipItem(payloads: [[NSPasteboard.PasteboardType.png.rawValue: pngData,
                             NSPasteboard.PasteboardType.string.rawValue: Data(value.utf8)]],
                 date: Date(), source: "sample", isPinned: pinned)
    }
    let first = shared("1", pinned: true)
    let second = shared("2", pinned: true)
    history.record(first)
    history.record(second)
    assert(history.usage.images == pngData.count && history.usage.pinned == pngData.count + 2)
    assert(history.usage.total == location.bytes(location.database) + pngData.count)
    assert(history.clear())
    let original = ClipItem(payloads: [["data": Data(repeating: 2, count: 19_999_999)]], date: Date(), source: "sample")
    history.record(original)
    // 先移除最旧行，再写入更大的内容。中途失败时需回滚整笔事务。
    try history.database!.simulateFullDisk()
    let replacement = ClipItem(payloads: [["data": Data(repeating: 1, count: 20_000_000)]], date: Date(), source: String(repeating: "x", count: 100_000))
    history.record(replacement)
    assert(history.storageError != nil && history.items.first?.fingerprint == original.fingerprint)
    history = nil
    history = ClipboardStore(defaults: prefs)
    assert(history.items.count == 1 && history.items.first?.payloads == original.payloads)
    assert(history.clear())
    print("PASS: 共享图片统计、源文件保护、空间不足时回滚已删除的行")
}
try testStorageProtection080()

func test082() {
    let suite = "shiyi.082.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let h = ClipboardStore(defaults: prefs)
    let samples = ["会议", "会议安排记录", "会议记录", "hyjl", "aß", "👋会议", "大写ABC",
                   String(repeating:"abc ",count:2000)+"xyz", String(repeating:"会议记录",count:1500)]
    var saved: [Int] = []
    for (i, value) in samples.enumerated() {
        board.clearContents()
        assert(board.setString(value,forType:.string))
        h.captureInBackground(board,source:"App") { saved.append(i) }
    }
    board.clearContents()
    assert(h.pendingWriteCount == samples.count)
    h.finishPendingWrites()
    assert(h.items.map(\.text) == Array(samples.reversed()))
    assert(ClipboardStore(defaults:prefs).items.map(\.text) == h.items.map(\.text))
    waitForOCR { saved.count == samples.count }
    assert(saved == Array(samples.indices))
    for sequence in [["h","hy","hyj","hyjl","hy","会议","HYJL"],["a","as","ass","x","xy","xyz","XYZ"]] {
        for term in sequence {
            let actual = h.search(term).map(\.fingerprint)
            let expected = h.items.compactMap { item -> (Int, String)? in
                let rank = [item.text,item.source].compactMap { SearchHighlight.match(in:$0,query:term)?.rank.rawValue }.min()
                return rank.map { ($0,item.fingerprint) }
            }.sorted { $0.0 < $1.0 }.map { $0.1 }
            assert(actual == expected)
        }
    }
    let before = h.search("hyjl").map(\.fingerprint)
    h.releaseSearchCache()
    assert(h.search("会议").count == samples.filter { $0.contains("会议") }.count)
    assert(h.search("👋").count == 1 && h.searchCacheBytes == 0)
    assert(h.search("hyjl").map(\.fingerprint) == before)
    assert(h.searchCacheBytes > 0 && h.searchCacheBytes <= SearchField.Cache.defaultLimit)
    let fields = SearchField.prepare(for: h.items[0], ocrText: "")
    let cost = SearchField.Cache.cost(fields)
    var cache = SearchField.Cache(limit: cost)
    cache["one"] = fields
    cache["two"] = fields
    assert(cache.bytes == cost && cache["one"] != nil && cache["two"] == nil)
    cache["one"] = nil
    cache["two"] = fields
    assert(cache["two"] != nil && cache.bytes == cost)
    cache.removeAll()
    assert(cache.bytes == 0)
    assert(h.search("missing").isEmpty)
    h.record(capture([[.string:Data("missingnew".utf8)]]))
    assert(h.search("missingnew").count == 1)
    for row in h.items.prefix(3) { h.recordInBackground(row) {} }
    assert(h.clear() && ClipboardStore(defaults:prefs).items.isEmpty)
    print("PASS: 连续复制、退出前保存、搜索排序、缓存释放与清空")
}
test082()

func testRecognitionDuringWrites() {
    let id = "shiyi.interleave.\(UUID().uuidString)"
    let prefs = UserDefaults(suiteName: id)!
    defer { prefs.removePersistentDomain(forName: id) }
    let history = ClipboardStore(defaults: prefs) { _, _ in "识别成功" }
    history.record(redImage)
    // 识别结果已排入主队列，先安排检查，再提交两笔写入，避免依赖磁盘速度。
    history.waitForRecognitionInTests()
    var observed = false
    DispatchQueue.main.async {
        assert(history.pendingWriteCount == 2)
        assert(history.ocrText(for: redImage).isEmpty)
        observed = true
    }
    for text in ["第一条", "第二条"] {
        history.recordInBackground(capture([[.string: Data(text.utf8)]])) {}
    }
    waitForOCR { observed && history.ocrText(for: redImage) == "识别成功" }
    let restored = ClipboardStore(defaults: prefs)
    assert(restored.items.prefix(2).map(\.text) == ["第二条", "第一条"])
    assert(restored.search("识别成功").first?.fingerprint == redImage.fingerprint)
    assert(restored.searchCacheBytes == 0)
    assert(restored.search("sbcg").first?.fingerprint == redImage.fingerprint)
    print("PASS: 识别结果等待连续写入完成，重启后文字、图片和拼音检索均可用")
}
testRecognitionDuringWrites()
