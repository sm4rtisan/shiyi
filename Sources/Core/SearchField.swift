import Foundation

/// 独立准备每个字段，不把正文、来源和文件名拼接成一次命中。
struct SearchField {
    let text: String
    let initials: String

    static func prepare(for item: ClipItem, ocrText: String) -> [SearchField] {
        let fields = [item.text, ocrText, item.source] + item.files.map { $0.lastPathComponent }
        return fields.filter { !$0.isEmpty }.map { SearchField(text: $0, initials: SearchHighlight.initials($0)) }
    }

    static func bestRank(in fields: [SearchField], query: String) -> Int? {
        var best: Int?
        for field in fields {
            if let hit = SearchHighlight.match(in: field.text, query: query, prepared: field.initials, positions: false) {
                if hit.rank == .literal { return 0 }
                best = min(best ?? Int.max, hit.rank.rawValue)
            }
        }
        return best
    }
}
