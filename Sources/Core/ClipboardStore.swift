import Cocoa
import CryptoKit
import Vision

/// 记录类型，按内容自动识别
enum ClipKind: String, Codable, CaseIterable {
    case text = "文字", image = "图片", file = "文件", link = "链接", email = "邮箱", color = "颜色", other = "其他"
}

extension ClipKind {
    static let filters: [ClipKind?] = [nil] + allCases.map(Optional.some)

    static func nextFilter(after current: ClipKind?) -> ClipKind? {
        guard let index = filters.firstIndex(of: current) else { return nil }
        return filters[(index + 1) % filters.count]
    }
}

struct ClipTimestamp {
    let short: String
    let full: String

    init(_ date: Date, now: Date = Date()) {
        let calendar = Calendar(identifier: .gregorian)
        let year = calendar.component(.year, from: date)
        let time = String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        let monthDay = String(format: "%02d-%02d ", calendar.component(.month, from: date), calendar.component(.day, from: date)) + time
        full = "\(year)-" + monthDay
        if calendar.isDate(date, inSameDayAs: now) {
            short = "今天 " + time
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
                  calendar.isDate(date, inSameDayAs: yesterday) {
            short = "昨天 " + time
        } else {
            short = year == calendar.component(.year, from: now) ? monthDay : full
        }
    }
}

/// 一条剪贴板记录：各格式的原始数据、时间、来源，以及置顶状态；fingerprint 用于去重
struct ClipItem {
    private let inline: [[String: Data]]
    let attachments: [Attachment]
    var payloads: [[String: Data]] {
        var result = inline
        for attachment in attachments {
            result[attachment.ref.index][attachment.ref.type] = attachment.data ?? Data()
        }
        return result
    }
    let date: Date
    let source: String
    var isPinned: Bool
    let fingerprint: String
    var missingImage: Bool { attachments.contains { $0.data == nil } }
    private var storedKind: ClipKind?
    let size: Int

    init(payloads: [[String: Data]], date: Date, source: String, isPinned: Bool = false,
         storedID: String? = nil, storedSize: Int? = nil, attachments: [Attachment] = [], storedKind: ClipKind? = nil) {
        self.inline = payloads
        self.date = date
        self.source = source
        self.isPinned = isPinned
        self.attachments = attachments
        self.storedKind = storedKind
        size = storedSize ?? payloads.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        fingerprint = storedID ?? Self.fingerprint(for: payloads)
    }

    var text: String {
        for payload in inline {
            if let data = payload[NSPasteboard.PasteboardType.string.rawValue], let value = String(data: data, encoding: .utf8) { return value }
        }
        return ""
    }
    var files: [URL] { inline.compactMap { $0[NSPasteboard.PasteboardType.fileURL.rawValue].flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:)) } }
    var image: NSImage? {
        for payload in payloads {
            for type in [NSPasteboard.PasteboardType.png, .tiff] {
                if let data = payload[type.rawValue], let image = NSImage(data: data) {
                    return image
                }
            }
        }
        return nil
    }
    fileprivate func classified() -> ClipItem {
        var copy = self
        copy.storedKind = kind
        return copy
    }

    var kind: ClipKind {
        if let storedKind { return storedKind }
        if !files.isEmpty { return .file }
        if inline.contains(where: { $0[NSPasteboard.PasteboardType.png.rawValue] != nil || $0[NSPasteboard.PasteboardType.tiff.rawValue] != nil }) { return .image }
        if inline.contains(where: { $0[NSPasteboard.PasteboardType.color.rawValue] != nil }) { return .color }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.range(of: "^#[0-9a-fA-F]{3}([0-9a-fA-F]{3})?([0-9a-fA-F]{2})?$", options: .regularExpression) != nil { return .color }
        if value.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil { return .email }
        if let url = URL(string: value), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { return .link }
        if !value.isEmpty { return .text }
        return .other
    }
    var title: String { title(body: text) }
    func title(body: String) -> String {
        if !files.isEmpty { return files.map { $0.lastPathComponent }.joined(separator: "、") }
        if !body.isEmpty {
            return String(body.drop(while: { $0 == "\n" }).prefix(300).prefix(while: { $0 != "\n" }))
        }
        return kind == .image ? "图片" : "\(kind.rawValue)内容"
    }
    var previewTag: String {
        switch kind {
        case .text:
            if inline.contains(where: { $0[NSPasteboard.PasteboardType.rtf.rawValue] != nil || $0[NSPasteboard.PasteboardType.html.rawValue] != nil }) {
                return "富文本 · UTF-8"
            }
            return "纯文本 · UTF-8"
        case .image:
            if inline.contains(where: { $0[NSPasteboard.PasteboardType.png.rawValue] != nil }) { return "图片 · PNG" }
            return "图片 · TIFF"
        case .file:
            if files.count == 1, let ext = files.first?.pathExtension, !ext.isEmpty {
                return "\(ext.uppercased()) 文件"
            }
            return "文件引用"
        case .link: return "URL 链接"
        case .email: return "邮箱地址"
        case .color: return "颜色值"
        case .other: return "其他格式"
        }
    }
    /// 每条记录仅计算一次。没有核心格式时也要按实际内容区分记录。
    private static func fingerprint(for payloads: [[String: Data]]) -> String {
        let text = NSPasteboard.PasteboardType.string.rawValue
        let png = NSPasteboard.PasteboardType.png.rawValue
        let tiff = NSPasteboard.PasteboardType.tiff.rawValue
        let file = NSPasteboard.PasteboardType.fileURL.rawValue
        var hash = SHA256()
        for payload in payloads {
            let core = [text, file, payload[png] == nil ? tiff : png].filter { payload[$0] != nil }
            for key in core.isEmpty ? payload.keys.sorted() : core {
                guard var data = payload[key] else { continue }
                if key == text {
                    data = Data(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).utf8)
                }
                hash.update(data: Data("\(key.utf8.count):\(key)\(data.count):".utf8))
                hash.update(data: data)
            }
            hash.update(data: Data([0]))
        }
        return HistoryDatabase.hex(hash.finalize())
    }
    /// 把全部原始格式写回剪贴板
    @discardableResult func restore(to board: NSPasteboard) -> Bool {
        guard !missingImage else { return false }
        let entries = payloads.map { payload -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in payload { item.setData(data, forType: .init(type)) }
            return item
        }
        guard !entries.isEmpty else { return false }
        board.clearContents()
        return board.writeObjects(entries)
    }
    /// 仅以纯文本写回剪贴板，丢弃富文本/HTML 等格式（用于"粘贴为纯文本"）
    @discardableResult func restorePlainText(to board: NSPasteboard) -> Bool {
        let plain = text
        guard !plain.isEmpty else { return false }
        board.clearContents()
        return board.setString(plain, forType: .string)
    }
    private static let webArchive = NSPasteboard.PasteboardType("com.apple.webarchive")
    private static let webTextTypes: Set<NSPasteboard.PasteboardType> = [
        .string, .html, .rtf, webArchive, .init("public.utf16-external-plain-text"),
        .init("com.apple.WebKit.custom-pasteboard-data")
    ]

    // 只精简可独立粘贴的网页文字。附件、未知格式和引用外部资源的图文保留存档。
    private static func isWebText(_ item: NSPasteboardItem) -> Bool {
        guard item.types.contains(webArchive),
              item.types.allSatisfy({ webTextTypes.contains($0) ||
                  ($0.rawValue.hasPrefix("dyn.") && item.data(forType: $0)?.isEmpty == true) }),
              let text = item.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let html = item.string(forType: .html), !html.isEmpty else { return false }
        return html.range(of: #"<\s*(img|picture|video|audio|source|object|embed|iframe|svg|canvas|link)\b|url\s*\("#,
                          options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// 从剪贴板抓取一条记录；跳过标记为敏感或临时的内容，空文本或超过 20MB 时返回 nil
    static func capture(_ board: NSPasteboard, source: String) -> ClipItem? {
        snapshot(board, source: source)?.makeItem()
    }

    // 在主线程取出系统剪贴板的值，返回的任务不再访问剪贴板。
    fileprivate static func snapshot(_ board: NSPasteboard, source: String) -> (size: Int, makeItem: () -> ClipItem)? {
        let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType"]
        guard let entries = board.pasteboardItems, !entries.isEmpty else { return nil }
        var total = 0
        var payloads: [[String: Data]] = []
        for item in entries {
            let types = item.types
            guard !excluded.contains(where: { types.contains(.init($0)) }) else { return nil }
            // 网页文字的存档可能附带整页脚本，在读取和计算大小前跳过。
            let skipArchive = isWebText(item)
            var payload: [String: Data] = [:]
            for type in types where !(skipArchive && type == webArchive) {
                if let data = item.data(forType: type) {
                    total += data.count
                    guard total <= 20_000_000 else { return nil }
                    payload[type.rawValue] = data
                }
            }
            if !payload.isEmpty { payloads.append(payload) }
        }
        guard !payloads.isEmpty else { return nil }
        let date = Date()
        if entries.contains(where: { $0.types.contains(.string) }),
           entries.allSatisfy({ item in
               (item.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               item.types.allSatisfy { webTextTypes.contains($0) || item.data(forType: $0)?.isEmpty != false }
           }) { return nil }
        return (total, { ClipItem(payloads: payloads, date: date, source: source) })
    }
}
/// 历史记录仓库：入库去重、过期清理、检索与持久化（SQLite）
final class ClipboardStore {
    static let defaultRetentionDays = 30
    /// UserDefaults 中的键名
    private enum StorageKey {
        static let enabled = "clipboardEnabled"
        static let retentionDays = "clipboardRetentionDays"
    }
    static let retentionOptions: [(days: Int, title: String)] = [
        (7, "7 天"),
        (15, "15 天"),
        (30, "30 天"),
        (90, "90 天"),
        (180, "半年"),
        (365, "一年"),
    ]
    private let defaults: UserDefaults
    private var sortedHistory: [ClipItem]?
    private var categories: [ClipKind: [ClipItem]] = [:]
    private func ordered(_ kind: ClipKind?) -> [ClipItem] {
        if let kind, let cached = categories[kind] { return cached }
        if sortedHistory == nil {
            sortedHistory = items.filter(\.isPinned) + items.filter { !$0.isPinned }
        }
        guard let kind else { return sortedHistory! }
        // 分类栏总是一次显示全部数量，首次访问只遍历一次。
        if categories.isEmpty {
            categories = Dictionary(grouping: sortedHistory!, by: \.kind)
            for bucket in ClipKind.allCases where categories[bucket] == nil { categories[bucket] = [] }
        }
        return categories[kind] ?? []
    }

    private(set) var items: [ClipItem]
    // 只保留上一轮查询的有限候选集。
    private static let candidateLimit = 4096
    private var candidates: (term: String, kind: ClipKind?, rows: [ClipItem])?
    private let indexing = DispatchQueue(label: "com.shiyi.index", qos: .utility)
    private var initialIndex: BlockOperation?
    private var indexingTasks: [String: BlockOperation] = [:]
    private var pinyinCache = SearchField.Cache()
    /// 图片 OCR 文字按内容指纹缓存，并单独持久化，不改动 ClipItem 结构
    private var imageOCRCache: [String: String] = [:]
    private final class OCRJob {
        let request = VNRecognizeTextRequest()
        let work = BlockOperation()
        func cancel() {
            work.cancel()
            request.cancel()
        }
    }
    private var jobs: [String: OCRJob] = [:]
    static let ocrBatchSize = 32
    private var waitingImages: [String: ClipItem] = [:]
    private var waitingOrder: [String] = []
    #if HISTORY_TESTS
    func waitForRecognitionInTests() { ocrQueue.waitUntilAllOperationsAreFinished() }
    var pendingWriteCount: Int { pending.count }
    var searchCacheBytes: Int { pinyinCache.bytes }
    var scheduledOCRCount: Int { jobs.count }
    #endif
    private let recognize: (NSImage, VNRecognizeTextRequest) -> String?
    private let ocrQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    /// 某张图片后台 OCR 完成后在主线程回调
    var onOCRUpdated: (() -> Void)?
    var enabled: Bool {
        get { defaults.object(forKey: StorageKey.enabled) as? Bool ?? true }
        set { defaults.set(newValue, forKey: StorageKey.enabled) }
    }
    var retentionDays: Int {
        get { let value = defaults.integer(forKey: StorageKey.retentionDays); return value > 0 ? min(value, 365) : Self.defaultRetentionDays }
        set { defaults.set(max(1, min(newValue, 365)), forKey: StorageKey.retentionDays); trim() }
    }
    let location: HistoryLocation
    private(set) var database: HistoryDatabase?
    private(set) var storageError: String?
    var onStorageError: ((String) -> Void)?
    var onCacheClear: (() -> Void)?
    var historyLimit: Int {
        let mb = defaults.integer(forKey: "historyLimitMB")
        return ((20...10000).contains(mb) ? mb : 100) * 1_000_000
    }

    init(defaults: UserDefaults, location: HistoryLocation, exclusive: Bool = true,
         recognize: @escaping (NSImage, VNRecognizeTextRequest) -> String? = ClipboardStore.recognizeText) {
        self.recognize = recognize
        self.defaults = defaults
        self.location = location
        items = []
        do {
            let db = try HistoryDatabase(location, exclusive: exclusive)
            let snapshot = try db.read()
            database = db
            items = snapshot.items
            imageOCRCache = snapshot.ocr
            trim()
        } catch HistoryFailure.busy {
            pause("历史目录不可用或已被占用，已暂停写入")
        } catch {
            pause("历史读取失败，已暂停写入。请检查文件权限和版本后重启")
        }
    }

    private func pause(_ message: String) {
        storageError = message
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        deferredOCR.removeAll()
        waitingImages.removeAll()
        waitingOrder.removeAll()
        onStorageError?(message)
    }

    private func write(_ action: (HistoryDatabase) throws -> Void) -> Bool {
        guard storageError == nil, let database else { return false }
        do { try action(database); return true }
        catch {
            pause("保存失败，已暂停写入。请检查磁盘空间和权限后重启")
            return false
        }
    }

    /// 入库：同内容去重后放到最前，保留原有的置顶状态，随后清理超限记录
    func record(_ item: ClipItem) {
        finishPendingWrites()
        guard storageError == nil, enabled, item.size <= 20_000_000 else { return }
        insert(item)
    }

    enum RestoreResult { case restored, alreadyPresent, expired, full, unavailable }

    func restoreDeleted(_ item: ClipItem) -> RestoreResult {
        finishPendingWrites()
        guard !items.contains(where: { $0.fingerprint == item.fingerprint }) else { return .alreadyPresent }
        if !item.isPinned {
            guard item.date > retentionCutoff(from: Date()) else { return .expired }
            let used = items.reduce(0) { $0 + ($1.isPinned ? 0 : $1.size) }
            guard used + item.size <= historyLimit else { return .full }
        }
        guard !item.missingImage, insert(item) else { return .unavailable }
        return .restored
    }

    private struct Insertion {
        let rows: [ClipItem]
        let inserted: ClipItem?
        let previousKind: ClipKind?
        let position: Int
        let removed: Set<String>

        func save(to db: HistoryDatabase) throws {
            try db.commit(put: inserted, remove: removed)
        }
    }

    private final class PendingWrite {
        let size: Int
        let makeItem: () -> ClipItem
        let completion: () -> Void
        var change: Insertion?
        init(size: Int, makeItem: @escaping () -> ClipItem, completion: @escaping () -> Void) {
            self.size = size
            self.makeItem = makeItem
            self.completion = completion
        }
    }
    private let writer = DispatchQueue(label: "com.shiyi.history", qos: .userInitiated)
    private var pending: [PendingWrite] = []
    private var deferredOCR: [() -> Void] = []

    // 图片识别结束时让出主线程，直到当前一批复制内容落盘后再保存识别结果。
    private func afterWrites(_ action: @escaping () -> Void) {
        if pending.isEmpty { action() }
        else { deferredOCR.append(action) }
    }

    func captureInBackground(_ board: NSPasteboard, source: String, completion: @escaping () -> Void) {
        guard enabled, storageError == nil, let snapshot = ClipItem.snapshot(board, source: source) else { return }
        enqueue(PendingWrite(size: snapshot.size, makeItem: snapshot.makeItem, completion: completion))
    }

    func recordInBackground(_ item: ClipItem, completion: @escaping () -> Void) {
        guard storageError == nil, enabled, item.size <= 20_000_000 else { return }
        enqueue(PendingWrite(size: item.size, makeItem: { item }, completion: completion))
    }

    private func enqueue(_ job: PendingWrite) {
        // 沿用原来四条满容量记录的内存预算，小条目可连续排队。
        var bytes = pending.reduce(job.size) { $0 + $1.size }
        while let first = pending.first, pending.count >= 32 || bytes > 80_000_000 {
            bytes -= first.size
            finishFirstWrite()
        }
        guard storageError == nil else { return }
        pending.append(job)
        if pending.count == 1 { startNextWrite() }
    }

    // 上一条成功后才取快照，保证连续复制的去重、置顶及容量计算顺序。
    private func startNextWrite() {
        guard let job = pending.first, let database else { return }
        let rows = items
        let limit = historyLimit
        let cutoff = retentionCutoff(from: Date())
        writer.async { [weak self, job] in
            let change = Self.prepareInsertion(job.makeItem(), in: rows, limit: limit, cutoff: cutoff)
            do {
                try change.save(to: database)
                job.change = change
            } catch { job.change = nil }
            DispatchQueue.main.async { [weak self, weak job] in
                guard let self, let job, self.pending.first === job else { return }
                self.accept(job)
            }
        }
    }

    func finishPendingWrites() {
        while !pending.isEmpty { finishFirstWrite() }
    }

    private func finishFirstWrite() {
        guard let job = pending.first else { return }
        writer.sync {}
        accept(job)
    }

    private func accept(_ job: PendingWrite) {
        pending.removeFirst()
        guard let change = job.change else {
            pending.removeAll()
            pause("保存失败，已暂停写入。请检查磁盘空间和权限后重启")
            return
        }
        publish(change)
        startNextWrite()
        DispatchQueue.main.async(execute: job.completion)
        if pending.isEmpty && !deferredOCR.isEmpty {
            let ready = deferredOCR
            deferredOCR.removeAll()
            for action in ready { afterWrites(action) }
        }
    }

    @discardableResult
    private func insert(_ item: ClipItem) -> Bool {
        let change = Self.prepareInsertion(item, in: items, limit: historyLimit, cutoff: retentionCutoff(from: Date()))
        guard write({ try change.save(to: $0) }) else { return false }
        publish(change)
        return change.inserted != nil
    }

    private static func prepareInsertion(_ item: ClipItem, in items: [ClipItem], limit: Int, cutoff: Date) -> Insertion {
        let key = item.fingerprint
        var next = items
        var inserted = item.classified()
        let existing = next.firstIndex { $0.fingerprint == key }
        if let index = existing {
            let previous = next.remove(at: index)
            inserted.isPinned = item.isPinned || previous.isPinned
        }
        let position = next.firstIndex { $0.date <= item.date } ?? next.endIndex
        next.insert(inserted, at: position)
        let removed = removals(in: next, limit: limit, cutoff: cutoff)
        return Insertion(rows: next, inserted: removed.contains(key) ? nil : inserted,
                         previousKind: existing.map { items[$0].kind }, position: position, removed: removed)
    }

    private func publish(_ change: Insertion) {
        apply(change.rows, removing: change.removed, changed: change.inserted, previousKind: change.previousKind, position: change.position)
        guard let inserted = change.inserted else { return }
        indexingTasks.removeValue(forKey: inserted.fingerprint)?.cancel()
        pinyinCache[inserted.fingerprint] = nil
        if inserted.size >= 4096 && inserted.kind != .image { warmIndex(inserted) }
        if inserted.kind == .image { scheduleImageOCR(for: inserted, priority: .veryHigh) }
    }

    @discardableResult
    func togglePin(fingerprint: String, now: Date = Date()) -> Bool {
        finishPendingWrites()
        guard let idx = items.firstIndex(where: { $0.fingerprint == fingerprint }) else { return false }
        var next = items
        next[idx].isPinned.toggle()
        let removed = removals(in: next, limit: historyLimit, now: now)
        let pin = removed.contains(fingerprint) ? nil : next[idx]
        guard write({ try $0.commit(pin: pin, remove: removed) }) else { return items[idx].isPinned }
        apply(next, removing: removed, changed: pin, previousKind: items[idx].kind, position: idx)
        return pin?.isPinned ?? false
    }

    @discardableResult
    func remove(fingerprint: String) -> Bool {
        finishPendingWrites()
        // 撤销删除需要在原图被回收前保留映射。
        _ = items.first { $0.fingerprint == fingerprint }?.payloads
        guard write({ try $0.commit(remove: [fingerprint]) }) else { return false }
        apply(items, removing: [fingerprint])
        return true
    }

    /// 某类型的记录数，kind 为 nil 时统计全部
    func count(for kind: ClipKind?) -> Int {
        kind == nil ? items.count : ordered(kind).count
    }
    /// 清空全部历史
    @discardableResult
    func clear() -> Bool {
        finishPendingWrites()
        let keys = Set(items.map(\.fingerprint))
        guard write({ try $0.commit(remove: keys) }) else { return false }
        releaseSearchCache()
        apply([], removing: keys)
        return clearCache()
    }

    deinit {
        for job in jobs.values { job.cancel() }
    }
    /// 读取某条图片记录已识别出的文字
    func ocrText(for item: ClipItem) -> String {
        guard item.kind == .image else { return "" }
        return imageOCRCache[item.fingerprint] ?? ""
    }
    /// 后台预热历史图片的文字识别索引（每张图仅识别一次并持久化）
    func prewarmImageOCR() {
        guard storageError == nil else { return }
        waitingOrder.removeAll(keepingCapacity: true)
        waitingImages.removeAll(keepingCapacity: true)
        for item in ordered(.image).reversed() {
            let key = item.fingerprint
            guard imageOCRCache[key] == nil, jobs[key] == nil else { continue }
            waitingOrder.append(key)
            waitingImages[key] = item
        }
        fillOCRQueue()
    }

    // 只为即将处理的历史图片创建系统识别请求，新复制和可见图片仍可优先。
    private func fillOCRQueue() {
        while jobs.count < Self.ocrBatchSize, let key = waitingOrder.popLast() {
            if let item = waitingImages.removeValue(forKey: key) { scheduleImageOCR(for: item) }
        }
    }
    /// nil 表示识别失败，空字符串表示识别成功但图片中没有文字。
    static func recognizeText(in image: NSImage, request: VNRecognizeTextRequest) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// 每次失败用新请求重试，删除后即使重新复制同一张图，也不会接收旧任务的结果。
    func prioritizeOCR(_ item: ClipItem) {
        if let waiting = waitingImages.removeValue(forKey: item.fingerprint) {
            scheduleImageOCR(for: waiting, priority: .high)
        } else if let work = jobs[item.fingerprint]?.work, work.queuePriority == .normal {
            work.queuePriority = .high
        }
    }

    private func scheduleImageOCR(for item: ClipItem, retries: Int = 2, priority: Operation.QueuePriority = .normal) {
        let key = item.fingerprint
        guard storageError == nil, imageOCRCache[key] == nil else { return }
        if let existing = jobs[key] {
            if priority.rawValue > existing.work.queuePriority.rawValue { existing.work.queuePriority = priority }
            return
        }
        waitingImages[key] = nil
        let job = OCRJob()
        job.work.queuePriority = priority
        jobs[key] = job
        job.work.addExecutionBlock { [weak self, weak job, recognize] in
            guard let job, !job.work.isCancelled else { return }
            let text = item.missingImage ? nil : item.image.flatMap { recognize($0, job.request) }
            DispatchQueue.main.async { [weak self] in
                self?.afterWrites { [weak self] in
                    guard let self, self.jobs[key] === job else { return }
                    self.jobs.removeValue(forKey: key)
                    defer { self.fillOCRQueue() }
                    guard let text else {
                        if retries > 0 { self.scheduleImageOCR(for: item, retries: retries - 1, priority: job.work.queuePriority) }
                        else { _ = self.write { try $0.recognize(key, text: nil) } }
                        return
                    }
                    guard self.write({ try $0.recognize(key, text: text) }) else { return }
                    self.imageOCRCache[key] = text
                    self.candidates = nil
                    self.pinyinCache[key] = nil
                    if !text.isEmpty {
                        self.warmIndex(item)
                        self.onOCRUpdated?()
                    }
                }
            }
        }
        ocrQueue.addOperation(job.work)
    }

    private func warmIndex(_ item: ClipItem) {
        let key = item.fingerprint
        let ocr = imageOCRCache[key] ?? ""
        indexingTasks[key]?.cancel()
        let task = BlockOperation()
        task.addExecutionBlock { [weak self, weak task] in
            let fields = SearchField.prepare(for: item, ocrText: ocr)
            DispatchQueue.main.async { [weak self, weak task] in
                guard let self, let task, self.indexingTasks[key] === task, !task.isCancelled,
                      (self.imageOCRCache[key] ?? "") == ocr else { return }
                self.indexingTasks[key] = nil
                if self.pinyinCache[key] == nil { self.pinyinCache[key] = fields }
            }
        }
        indexingTasks[key] = task
        indexing.async { task.start() }
    }

    func releaseSearchCache() {
        initialIndex?.cancel()
        initialIndex = nil
        for task in indexingTasks.values { task.cancel() }
        indexingTasks.removeAll()
        candidates = nil
        pinyinCache.removeAll()
        SearchHighlight.clearCache()
    }

    /// 后台预热已有记录的拼音首字母，避免启动后首次搜索卡顿；结果回主线程合并
    func prewarmPinyin(completion: (() -> Void)? = nil) {
        // 已有的键在主线程取好，后台只读记录快照，结果回主线程合并，避免并发读写缓存
        let snapshot = items
        let ocrSnapshot = imageOCRCache
        let known = pinyinCache.keySet
        let available = pinyinCache.limit - pinyinCache.bytes
        initialIndex?.cancel()
        let task = BlockOperation()
        initialIndex = task
        task.addExecutionBlock { [weak self, weak task] in
            var computed: [String: (Date, [SearchField])] = [:]
            var remaining = available
            for item in snapshot where !known.contains(item.fingerprint) {
                guard task?.isCancelled == false, remaining >= 192 else { break }
                let fields = SearchField.prepare(for: item, ocrText: ocrSnapshot[item.fingerprint] ?? "")
                let cost = SearchField.Cache.cost(fields)
                guard cost <= remaining else { continue }
                remaining -= cost
                computed[item.fingerprint] = (item.date, fields)
            }
            DispatchQueue.main.async { [weak self, weak task] in
                defer { completion?() }
                guard let self, let task, self.initialIndex === task, !task.isCancelled else { return }
                self.initialIndex = nil
                for item in self.items where self.pinyinCache[item.fingerprint] == nil {
                    guard let (date, fields) = computed[item.fingerprint], item.date == date,
                          self.imageOCRCache[item.fingerprint] == ocrSnapshot[item.fingerprint] else { continue }
                    self.pinyinCache[item.fingerprint] = fields
                }
            }
        }
        indexing.async { task.start() }
    }
    func preparedInitials(for item: ClipItem, text: String) -> String? {
        pinyinCache[item.fingerprint]?.first { $0.text == text }?.initials
    }

    private func pinyinInitials(of item: ClipItem) -> [SearchField] {
        let key = item.fingerprint
        if let cached = pinyinCache[key] { return cached }
        let value = SearchField.prepare(for: item, ocrText: imageOCRCache[key] ?? "")
        pinyinCache[key] = value
        return value
    }
    @discardableResult
    /// 清理过期记录，返回是否有变化（置顶记录不算过期）
    func purgeExpired(now: Date = Date()) -> Bool {
        finishPendingWrites()
        let cutoff = retentionCutoff(from: now)
        guard items.contains(where: { !$0.isPinned && $0.date <= cutoff }) else { return false }
        trim(now: now)
        return true
    }
    /// 保留天数对应的截止时间
    private func retentionCutoff(from now: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: -retentionDays, to: now) ?? now.addingTimeInterval(-Double(retentionDays) * 86_400)
    }
    // items 始终按时间倒序排列。先排除过期项，再从最旧的未置顶项开始释放。
    private func removals(in rows: [ClipItem], limit: Int, now: Date) -> Set<String> {
        Self.removals(in: rows, limit: limit, cutoff: retentionCutoff(from: now))
    }

    private static func removals(in rows: [ClipItem], limit: Int, cutoff: Date) -> Set<String> {
        var bytes = 0
        var removed = Set<String>()
        for item in rows where !item.isPinned {
            if item.date <= cutoff { removed.insert(item.fingerprint) }
            else { bytes += item.size }
        }
        if bytes > limit {
            for item in rows.reversed() where !item.isPinned && item.date > cutoff {
                removed.insert(item.fingerprint)
                bytes -= item.size
                if bytes <= limit { break }
            }
        }
        return removed
    }

    private func apply(_ rows: [ClipItem], removing keys: Set<String>, changed: ClipItem? = nil, previousKind: ClipKind? = nil, position: Int? = nil) {
        candidates = nil
        // 只更新已访问的分类。批量清理或同一时刻的多条记录按原始顺序重新生成。
        var replaced = keys
        if previousKind != nil, let changed { replaced.insert(changed.fingerprint) }
        let tied = position.map { index in
            (index > 0 && rows[index - 1].date == rows[index].date) ||
                (index + 1 < rows.count && rows[index + 1].date == rows[index].date)
        } ?? false
        if keys.count > 1 || tied {
            sortedHistory = nil
            categories.removeAll()
        } else if sortedHistory != nil {
            func update(_ rows: inout [ClipItem], adding new: ClipItem?) {
                if !replaced.isEmpty { rows.removeAll { replaced.contains($0.fingerprint) } }
                guard let new else { return }
                let index = rows.firstIndex {
                    $0.isPinned != new.isPinned ? new.isPinned : $0.date < new.date
                } ?? rows.endIndex
                rows.insert(new, at: index)
            }
            update(&sortedHistory!, adding: changed)
            let kind = changed?.kind
            for bucket in Array(categories.keys) where !keys.isEmpty || bucket == previousKind || bucket == kind {
                update(&categories[bucket]!, adding: bucket == kind ? changed : nil)
            }
        }
        items = keys.isEmpty ? rows : rows.filter { !keys.contains($0.fingerprint) }
        for key in keys {
            indexingTasks.removeValue(forKey: key)?.cancel()
            waitingImages[key] = nil
            jobs.removeValue(forKey: key)?.cancel()
            pinyinCache[key] = nil
            imageOCRCache[key] = nil
        }
        if !keys.isEmpty { fillOCRQueue() }
    }

    private func trim(now: Date = Date()) {
        finishPendingWrites()
        let keys = removals(in: items, limit: historyLimit, now: now)
        guard !keys.isEmpty, write({ try $0.commit(remove: keys) }) else { return }
        apply(items, removing: keys)
    }

    var cacheBytes: Int { location.directoryBytes(location.cache) }

    var usage: StorageUsage {
        finishPendingWrites()
        return StorageUsage(images: location.directoryBytes(location.images),
                            other: location.directoryBytes(location.directory),
                            cache: cacheBytes, pinned: database?.pinnedBytes(items) ?? 0)
    }

    struct LimitPlan: Equatable {
        let mb: Int
        let keys: Set<String>
        let estimated: Int
    }

    func plan(limitMB: Int) -> LimitPlan {
        finishPendingWrites()
        let mb = max(20, min(limitMB, 10000))
        let keys = removals(in: items, limit: mb * 1_000_000, now: Date())
        let raw = items.reduce(0) { $0 + (keys.contains($1.fingerprint) ? $1.size : 0) }
        let estimate = database?.estimatedBytes(removing: keys, raw: raw) ?? 0
        return LimitPlan(mb: mb, keys: keys, estimated: estimate + (mb * 1_000_000 < historyLimit ? cacheBytes : 0))
    }

    @discardableResult
    func applyLimit(_ confirmed: LimitPlan) -> Bool {
        finishPendingWrites()
        guard storageError == nil, plan(limitMB: confirmed.mb) == confirmed else { return false }
        if confirmed.mb * 1_000_000 < historyLimit && !clearCache() { return false }
        guard write({ try $0.commit(remove: confirmed.keys) }) else { return false }
        apply(items, removing: confirmed.keys)
        defaults.set(confirmed.mb, forKey: "historyLimitMB")
        return true
    }

    @discardableResult
    func clearCache() -> Bool {
        onCacheClear?()
        do { try location.clearCache(); return true } catch { return false }
    }

    func search(_ query: String, kind: ClipKind? = nil) -> [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { candidates = nil; return ordered(kind) }
        // 只对继续输入英文字母复用候选集，按原顺序重新计算每条的匹配级别。
        let incremental = q.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) }
        let rows: [ClipItem]
        if incremental, let previous = candidates, previous.kind == kind, q.hasPrefix(previous.term) {
            rows = previous.rows
        } else {
            rows = ordered(kind)
        }
        var matched: [ClipItem] = []
        var query = SearchField.Query(q)
        var groups = Array(repeating: [ClipItem](), count: 6)
        for item in rows {
            if query.needle.isEmpty, pinyinCache[item.fingerprint] == nil {
                if query.matchesLiteral(item, ocr: imageOCRCache[item.fingerprint] ?? "") {
                    groups[item.isPinned ? 0 : 3].append(item)
                }
                continue
            }
            let fields = pinyinInitials(of: item)
            let rank = query.bestRank(in: fields)
            if incremental && matched.count <= Self.candidateLimit && (rank != nil || fields.contains(where: \.needsFullSearch)) {
                matched.append(item)
            }
            if let rank {
                groups[(item.isPinned ? 0 : 3) + rank].append(item)
            }
        }
        candidates = incremental && matched.count <= Self.candidateLimit ? (q, kind, matched) : nil
        return groups.flatMap { $0 }
    }
}
