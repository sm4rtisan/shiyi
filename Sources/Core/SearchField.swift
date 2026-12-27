import Foundation

/// 独立准备每个字段，不把正文、来源和文件名拼接成一次命中。
struct SearchField {
    let text: String
    let initials: String
    private let isSource: Bool
    private let ascii: Data?
    let needsFullSearch: Bool
    private let excludesLatin: Bool

    private init(_ text: String, isSource: Bool = false) {
        self.text = text
        // 仅长纯 ASCII 字段走字节搜索，其他语言保留系统的大小写与组合字符规则。
        if text.utf8.count >= 4096, text.utf8.allSatisfy({ $0 < 128 }) {
            ascii = Data(text.lowercased().utf8)
            initials = ""
            needsFullSearch = false
            excludesLatin = false
        } else {
            ascii = nil
            initials = SearchHighlight.initials(text)
            // 一些字符可展开成多个英文字母，不能仅凭较短的前缀排除它们。
            needsFullSearch = text.unicodeScalars.contains { !$0.isASCII && !$0.properties.isIdeographic }
            excludesLatin = !needsFullSearch && text.utf8.count >= 4096 && !text.utf8.contains {
                (65...90).contains($0) || (97...122).contains($0)
            }
        }
        self.isSource = isSource
    }

    // 预算按字段内容及容器开销估算，超限时只计算本次结果，不挤掉整批已有索引。
    struct Cache {
        static let defaultLimit = 32_000_000
        let limit: Int
        private var entries: [String: (fields: [SearchField], cost: Int)] = [:]
        private(set) var bytes = 0
        init(limit: Int = defaultLimit) { self.limit = limit }
        var keySet: Set<String> { Set(entries.keys) }

        static func cost(_ fields: [SearchField]) -> Int {
            fields.reduce(192) { total, field in
                total + 128 + field.text.utf8.count + field.initials.utf8.count + (field.ascii?.count ?? 0)
            }
        }

        subscript(key: String) -> [SearchField]? {
            get { entries[key]?.fields }
            set {
                if let old = entries.removeValue(forKey: key) { bytes -= old.cost }
                guard let fields = newValue else { return }
                let cost = Self.cost(fields)
                guard cost <= limit - bytes else { return }
                entries[key] = (fields, cost)
                bytes += cost
            }
        }

        mutating func removeAll() {
            entries.removeAll()
            bytes = 0
        }
    }

    static func prepare(for item: ClipItem, ocrText: String) -> [SearchField] {
        let fields = [item.text, ocrText] + item.files.map { $0.lastPathComponent }
        var result = fields.filter { !$0.isEmpty }.map { SearchField($0) }
        if !item.source.isEmpty { result.append(SearchField(item.source, isSource: true)) }
        return result
    }

    /// 每次输入只准备一次搜索词。列表排序不需要生成高亮位置。
    struct Query {
        let text: String
        let letters: String
        let needle: [UInt8]
        let ascii: Data?

        init(_ text: String) {
            self.text = text
            letters = text.lowercased()
            ascii = text.utf8.allSatisfy { $0 < 128 } ? Data(letters.utf8) : nil
            needle = letters.utf8.allSatisfy { (97...122).contains($0) } ? Array(letters.utf8) : []
        }

        // 非拼音查询在缓存为空时直接查原文，避免为中文、数字和符号生成整条拼音。
        func matchesLiteral(_ item: ClipItem, ocr: String) -> Bool {
            func contains(_ field: String) -> Bool {
                !field.isEmpty && (field as NSString).range(of: text, options: .caseInsensitive).length > 0
            }
            return contains(item.source) || contains(ocr) || contains(item.text)
                || item.files.contains { contains($0.lastPathComponent) }
        }

        private var lastSource: (name: String, rank: SearchHighlight.Rank?)?

        private func rank(_ field: SearchField) -> SearchHighlight.Rank? {
            if let ascii, let bytes = field.ascii {
                return bytes.range(of: ascii) == nil ? nil : .literal
            }
            if needle.isEmpty || !field.excludesLatin {
                if (field.text as NSString).range(of: text, options: .caseInsensitive).length > 0 { return .literal }
            }
            guard !needle.isEmpty, field.initials.utf8.count >= needle.count else { return nil }
            var matched = 0
            for byte in field.initials.utf8 where byte == needle[matched] {
                matched += 1
                if matched == needle.count { break }
            }
            guard matched == needle.count else { return nil }
            if needle.count == 1 || field.initials.range(of: letters, options: .literal) != nil { return .contiguous }
            return .skipped
        }

        mutating func bestRank(in fields: [SearchField]) -> Int? {
            var best: Int?
            for field in fields {
                let hit: SearchHighlight.Rank?
                // 同一应用连续复制只需匹配一次来源。
                if field.isSource {
                    if let cached = lastSource, cached.name == field.text {
                        hit = cached.rank
                    } else {
                        hit = rank(field)
                        lastSource = (field.text, hit)
                    }
                } else {
                    hit = rank(field)
                }
                guard let hit else { continue }
                if hit == .literal { return hit.rawValue }
                best = min(best ?? Int.max, hit.rawValue)
            }
            return best
        }
    }
}
