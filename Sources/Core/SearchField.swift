import Foundation

/// 独立准备每个字段，不把正文、来源和文件名拼接成一次命中。
struct SearchField {
    let text: String
    let initials: String
    private let isSource: Bool

    private init(_ text: String, isSource: Bool = false) {
        self.text = text
        initials = SearchHighlight.initials(text)
        self.isSource = isSource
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

        init(_ text: String) {
            self.text = text
            letters = text.lowercased()
            needle = letters.utf8.allSatisfy { (97...122).contains($0) } ? Array(letters.utf8) : []
        }

        private var lastSource: (name: String, rank: SearchHighlight.Rank?)?

        private func rank(_ field: SearchField) -> SearchHighlight.Rank? {
            if (field.text as NSString).range(of: text, options: .caseInsensitive).length > 0 { return .literal }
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
