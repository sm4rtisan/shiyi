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
struct ClipItem: Codable {
    let payloads: [[String: Data]]
    let date: Date
    let source: String
    var isPinned: Bool
    let fingerprint: String

    init(payloads: [[String: Data]], date: Date, source: String, isPinned: Bool = false) {
        self.payloads = payloads
        self.date = date
        self.source = source
        self.isPinned = isPinned
        fingerprint = Self.fingerprint(for: payloads)
    }

    var text: String {
        for payload in payloads {
            if let data = payload[NSPasteboard.PasteboardType.string.rawValue], let value = String(data: data, encoding: .utf8) { return value }
        }
        return ""
    }
    var files: [URL] { payloads.compactMap { $0[NSPasteboard.PasteboardType.fileURL.rawValue].flatMap { String(data: $0, encoding: .utf8) }.flatMap(URL.init(string:)) } }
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
    var kind: ClipKind {
        if !files.isEmpty { return .file }
        if payloads.contains(where: { $0[NSPasteboard.PasteboardType.png.rawValue] != nil || $0[NSPasteboard.PasteboardType.tiff.rawValue] != nil }) { return .image }
        if payloads.contains(where: { $0[NSPasteboard.PasteboardType.color.rawValue] != nil }) { return .color }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.range(of: "^#[0-9a-fA-F]{3}([0-9a-fA-F]{3})?([0-9a-fA-F]{2})?$", options: .regularExpression) != nil { return .color }
        if value.range(of: "^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$", options: .regularExpression) != nil { return .email }
        if let url = URL(string: value), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { return .link }
        if !value.isEmpty { return .text }
        return .other
    }
    var title: String {
        if !files.isEmpty { return files.map { $0.lastPathComponent }.joined(separator: "、") }
        if !text.isEmpty {
            // 列表行只展示首行内容片段，避免多行内容被压成一行后看起来"都一样"
            let firstLine = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            return String(firstLine.prefix(300))
        }
        return kind == .image ? "图片" : "\(kind.rawValue)内容"
    }
    var previewTag: String {
        switch kind {
        case .text:
            if payloads.contains(where: { $0[NSPasteboard.PasteboardType.rtf.rawValue] != nil || $0[NSPasteboard.PasteboardType.html.rawValue] != nil }) {
                return "富文本 · UTF-8"
            }
            return "纯文本 · UTF-8"
        case .image:
            if payloads.contains(where: { $0[NSPasteboard.PasteboardType.png.rawValue] != nil }) { return "图片 · PNG" }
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
    var size: Int { payloads.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } } }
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
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    /// 把全部原始格式写回剪贴板
    @discardableResult func restore(to board: NSPasteboard) -> Bool {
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
        let clip = ClipItem(payloads: payloads, date: Date(), source: source)
        if entries.contains(where: { $0.types.contains(.string) }),
           entries.allSatisfy({ item in
               (item.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
               item.types.allSatisfy { webTextTypes.contains($0) || item.data(forType: $0)?.isEmpty != false }
           }) { return nil }
        return clip
    }
}
/// 历史记录仓库：入库去重、过期清理、检索与持久化（UserDefaults）
final class ClipboardStore {
    static let defaultRetentionDays = 30
    /// UserDefaults 中的键名
    private enum StorageKey {
        static let items = "clipboardItems"
        static let enabled = "clipboardEnabled"
        static let retentionDays = "clipboardRetentionDays"
        static let imageOCR = "clipboardImageOCR"
        static let separateOCRFailures = "ocrDistinguishesFailures"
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
    private var kinds: [String: ClipKind] = [:]
    private func category(_ item: ClipItem) -> ClipKind {
        if let cached = kinds[item.fingerprint] { return cached }
        let value = item.kind
        kinds[item.fingerprint] = value
        return value
    }
    private var sortedHistory: [ClipItem]?
    private var categories: [ClipKind: [ClipItem]]?
    private func ordered(_ kind: ClipKind?) -> [ClipItem] {
        if sortedHistory == nil {
            sortedHistory = items.sorted { a,b in
                if a.isPinned != b.isPinned { return a.isPinned }
                return a.date > b.date
            }
        }
        guard let kind else { return sortedHistory! }
        if categories == nil { categories = Dictionary(grouping: sortedHistory!, by: category) }
        return categories?[kind] ?? []
    }
    private(set) var items: [ClipItem] {
        didSet { sortedHistory = nil; categories = nil }
    }
    /// 拼音首字母按内容指纹缓存：单次转换约 1.4ms，不缓存时每次按键都要全量重算
    private var pinyinCache: [String: [SearchField]] = [:]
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
    private let recognize: (NSImage, VNRecognizeTextRequest) -> String?
    private let historyWrites = DispatchQueue(label: "com.shiyi.history-save", qos: .utility)
    private var pendingHistory: DispatchWorkItem?
    private let writes = DispatchQueue(label: "com.shiyi.ocr-save", qos: .utility)
    private var pendingSave: DispatchWorkItem?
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
    /// 读取已保存的记录并清理过期项
    init(defaults: UserDefaults = .standard,
         recognize: @escaping (NSImage, VNRecognizeTextRequest) -> String? = ClipboardStore.recognizeText) {
        self.recognize = recognize
        self.defaults = defaults
        items = []
        if let data = defaults.data(forKey: StorageKey.items), let saved = try? PropertyListDecoder().decode([ClipItem].self, from: data) { items = saved }
        if let data = defaults.data(forKey: StorageKey.imageOCR),
           let saved = try? PropertyListDecoder().decode([String: String].self, from: data) {
            // 老版本空值也可能是失败，升级后仅重新识别这部分图片。
            let keys = Set(items.map(\.fingerprint))
            let keepEmpty = defaults.bool(forKey: StorageKey.separateOCRFailures)
            imageOCRCache = saved.filter { keys.contains($0.key) && (keepEmpty || !$0.value.isEmpty) }
            if imageOCRCache.count != saved.count { saveOCRCache() }
        }
        defaults.set(true, forKey: StorageKey.separateOCRFailures)
        trim()
    }
    /// 入库：同内容去重后放到最前，保留原有的置顶状态，随后清理超限记录
    func record(_ item: ClipItem) {
        guard enabled, item.size <= 20_000_000 else { return }
        insert(item)
    }

    enum RestoreResult { case restored, alreadyPresent, expired, full }

    func restoreDeleted(_ item: ClipItem) -> RestoreResult {
        guard !items.contains(where: { $0.fingerprint == item.fingerprint }) else { return .alreadyPresent }
        if !item.isPinned {
            guard item.date > retentionCutoff(from: Date()) else { return .expired }
            let used = items.reduce(0) { $0 + ($1.isPinned ? 0 : $1.size) }
            guard used + item.size <= Self.historyLimit else { return .full }
        }
        insert(item)
        return .restored
    }

    private static let historyLimit = 100_000_000

    private func insert(_ item: ClipItem) {
        let fingerprint = item.fingerprint
        let wasPinned = item.isPinned || items.contains { $0.fingerprint == fingerprint && $0.isPinned }
        items.removeAll { $0.fingerprint == fingerprint }
        var inserted = item
        inserted.isPinned = wasPinned
        items.insert(inserted, at: 0)
        pinyinCache.removeValue(forKey: fingerprint)
        kinds.removeValue(forKey: fingerprint)
        if category(inserted) == .image {
            scheduleImageOCR(for: inserted, priority: .veryHigh)
        }
        trim(changed: true)
    }
    @discardableResult
    /// 切换置顶状态，返回切换后的状态
    func togglePin(fingerprint: String, now: Date = Date()) -> Bool {
        guard let idx = items.firstIndex(where: { $0.fingerprint == fingerprint }) else { return false }
        items[idx].isPinned.toggle()
        let pinned = items[idx].isPinned
        trim(now: now, changed: true)
        return pinned
    }
    /// 按指纹删除单条记录
    func remove(fingerprint: String) {
        items.removeAll { $0.fingerprint == fingerprint }
        pinyinCache.removeValue(forKey: fingerprint)
        kinds.removeValue(forKey: fingerprint)
        jobs.removeValue(forKey: fingerprint)?.cancel()
        if imageOCRCache.removeValue(forKey: fingerprint) != nil { saveOCRCache() }
        save(immediate: true)
    }
    /// 某类型的记录数，kind 为 nil 时统计全部
    func count(for kind: ClipKind?) -> Int {
        kind == nil ? items.count : ordered(kind).count
    }
    /// 清空全部历史
    func clear() {
        for job in jobs.values { job.cancel() }
        jobs.removeAll()
        items.removeAll()
        kinds.removeAll()
        pinyinCache.removeAll()
        imageOCRCache.removeAll()
        saveOCRCache()
        save(immediate: true)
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
        for item in ordered(.image) {
            scheduleImageOCR(for: item)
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
        if let work = jobs[item.fingerprint]?.work, work.queuePriority == .normal {
            work.queuePriority = .high
        }
    }

    private func scheduleImageOCR(for item: ClipItem, retries: Int = 2, priority: Operation.QueuePriority = .normal) {
        let key = item.fingerprint
        guard imageOCRCache[key] == nil else { return }
        if let existing = jobs[key] {
            if priority.rawValue > existing.work.queuePriority.rawValue { existing.work.queuePriority = priority }
            return
        }
        let job = OCRJob()
        job.work.queuePriority = priority
        jobs[key] = job
        job.work.addExecutionBlock { [weak self, weak job, recognize] in
            guard let job, !job.work.isCancelled else { return }
            let text = item.image.flatMap { recognize($0, job.request) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.jobs[key] === job else { return }
                self.jobs.removeValue(forKey: key)
                guard let text else {
                    if retries > 0 { self.scheduleImageOCR(for: item, retries: retries - 1, priority: job.work.queuePriority) }
                    return
                }
                self.imageOCRCache[key] = text
                self.pinyinCache.removeValue(forKey: key)
                self.scheduleOCRSave()
                if !text.isEmpty { self.onOCRUpdated?() }
            }
        }
        ocrQueue.addOperation(job.work)
    }

    /// 后台预热已有记录的拼音首字母，避免启动后首次搜索卡顿；结果回主线程合并
    func prewarmPinyin(completion: (() -> Void)? = nil) {
        // 已有的键在主线程取好，后台只读记录快照，结果回主线程合并，避免并发读写缓存
        let snapshot = items
        let ocrSnapshot = imageOCRCache
        let known = Set(pinyinCache.keys)
        let dates = Dictionary(snapshot.map { ($0.fingerprint, $0.date) }, uniquingKeysWith: { first, _ in first })
        DispatchQueue.global(qos: .utility).async {
            var computed: [String: [SearchField]] = [:]
            for item in snapshot where !known.contains(item.fingerprint) {
                computed[item.fingerprint] = SearchField.prepare(for: item, ocrText: ocrSnapshot[item.fingerprint] ?? "")
            }
            DispatchQueue.main.async {
                for item in self.items where self.pinyinCache[item.fingerprint] == nil {
                    guard item.date == dates[item.fingerprint], self.imageOCRCache[item.fingerprint] == ocrSnapshot[item.fingerprint] else { continue }
                    self.pinyinCache[item.fingerprint] = computed[item.fingerprint]
                }
                completion?()
            }
        }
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
        let cutoff = retentionCutoff(from: now)
        guard items.contains(where: { !$0.isPinned && $0.date <= cutoff }) else { return false }
        trim(now: now)
        return true
    }
    /// 保留天数对应的截止时间
    private func retentionCutoff(from now: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: -retentionDays, to: now) ?? now.addingTimeInterval(-Double(retentionDays) * 86_400)
    }
    /// 清理超期与超量的记录，置顶记录豁免
    private func trim(now: Date = Date(), changed: Bool = false) {
        let cutoff = retentionCutoff(from: now)
        let pinned = items.filter { $0.isPinned }
        var bytes = 0
        let kept = items.filter { !$0.isPinned && $0.date > cutoff }.prefix { item in bytes += item.size; return bytes <= Self.historyLimit }
        let remaining = pinned + Array(kept)
        let removed = remaining.count < items.count
        guard changed || removed else { return }
        if removed {
            let keys = Set(remaining.map(\.fingerprint))
            kinds = kinds.filter { keys.contains($0.key) }
            pinyinCache = pinyinCache.filter { keys.contains($0.key) }
            for key in jobs.keys.filter({ !keys.contains($0) }) {
                jobs.removeValue(forKey: key)?.cancel()
            }
            let filteredOCR = imageOCRCache.filter { keys.contains($0.key) }
            if filteredOCR.count != imageOCRCache.count {
                imageOCRCache = filteredOCR
                saveOCRCache()
            }
        }
        items = remaining
        save(immediate: removed)
    }

    // 快速连续操作只保存最后一份快照。删除、清空及退出时等待写入完成。
    private func save(immediate: Bool = false) {
        pendingHistory?.cancel()
        let snapshot = items
        let work = DispatchWorkItem { [defaults] in
            if snapshot.isEmpty {
                defaults.removeObject(forKey: StorageKey.items)
            } else if let data = try? PropertyListEncoder().encode(snapshot) {
                defaults.set(data, forKey: StorageKey.items)
            }
        }
        pendingHistory = work
        if immediate {
            historyWrites.sync(execute: work)
            pendingHistory = nil
        } else {
            historyWrites.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
        }
    }

    func flushHistory() {
        pendingHistory?.wait()
        pendingHistory = nil
    }

    /// 连续识别时每秒至多提交一次快照，删除和退出时等待之前的写入结束。
    private func scheduleOCRSave() {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveOCRCache(wait: false) }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func flushOCRCache() {
        if pendingSave != nil { saveOCRCache() }
        else { writes.sync {} }
    }

    private func saveOCRCache(wait: Bool = true) {
        pendingSave?.cancel()
        pendingSave = nil
        let snapshot = imageOCRCache
        let write = DispatchWorkItem { [defaults] in
            if snapshot.isEmpty {
                defaults.removeObject(forKey: StorageKey.imageOCR)
            } else if let data = try? PropertyListEncoder().encode(snapshot) {
                defaults.set(data, forKey: StorageKey.imageOCR)
            }
        }
        writes.async(execute: write)
        if wait { write.wait() }
    }
    func search(_ query: String, kind: ClipKind? = nil) -> [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = ordered(kind)
        guard !q.isEmpty else { return rows }
        var groups = Array(repeating: [ClipItem](), count: 6)
        for item in rows {
            if let rank = SearchField.bestRank(in: pinyinInitials(of: item), query: q) {
                groups[(item.isPinned ? 0 : 3) + rank].append(item)
            }
        }
        return groups.flatMap { $0 }
    }
}
