import Foundation

enum SearchHighlight {
    enum Rank: Int { case literal, contiguous, skipped }
    struct Match {
        let rank: Rank
        let ranges: [NSRange]
    }

    private static let cache = NSCache<NSString, NSString>()

    // 每个原字符对应一个字节，非汉字占位，避免把英文段落误当拼音。
    static func initials(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else { return "" }
        var bytes = [UInt8]()
        for ch in text {
            guard ch.unicodeScalars.first?.properties.isIdeographic == true else {
                bytes.append(32)
                continue
            }
            let key = String(ch) as NSString
            if let cached = cache.object(forKey: key) {
                bytes.append(UInt8(cached.character(at: 0)))
                continue
            }
            let value = NSMutableString(string: String(ch))
            CFStringTransform(value, nil, kCFStringTransformMandarinLatin, false)
            CFStringTransform(value, nil, kCFStringTransformStripCombiningMarks, false)
            let byte = (value as String).lowercased().first?.asciiValue ?? 32
            cache.setObject(String(UnicodeScalar(byte)) as NSString, forKey: key)
            bytes.append(byte)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func match(in text: String, query: String, prepared: String? = nil, positions: Bool = true) -> Match? {
        guard !query.isEmpty else { return nil }
        let storage = text as NSString
        var ranges: [NSRange] = []
        var start = 0
        while start < storage.length {
            let found = storage.range(of: query, options: .caseInsensitive,
                                      range: NSRange(location: start, length: storage.length - start))
            guard found.length > 0 else { break }
            ranges.append(found)
            if !positions { break }
            start = NSMaxRange(found)
        }
        if !ranges.isEmpty { return Match(rank: .literal, ranges: ranges) }
        let q = query.lowercased()
        guard q.utf8.allSatisfy({ (97...122).contains($0) }) else { return nil }
        let letters = prepared ?? initials(text)
        guard !letters.isEmpty else { return nil }
        var offsets = [Int]()
        let rank: Rank
        if let hit = letters.range(of: q, options: .literal) {
            rank = .contiguous
            let first = hit.lowerBound.utf16Offset(in: letters)
            offsets = Array(first..<(first + q.utf8.count))
        } else {
            rank = .skipped
            let needle = Array(q.utf8)
            for (index, byte) in letters.utf8.enumerated() where byte == needle[offsets.count] {
                offsets.append(index)
                if offsets.count == needle.count { break }
            }
            guard offsets.count == needle.count else { return nil }
        }
        if positions {
            var index = text.startIndex
            var previous = 0
            for offset in offsets {
                index = text.index(index, offsetBy: offset - previous)
                ranges.append(NSRange(index..<text.index(after: index), in: text))
                previous = offset
            }
        }
        return Match(rank: rank, ranges: ranges)
    }

    static func matchRanges(in text: String, query: String) -> [NSRange] {
        match(in: text, query: query)?.ranges ?? []
    }

    static func preview(_ body: String, query: String) -> String {
        let prefix = body.prefix(50_000)
        guard prefix.endIndex != body.endIndex, !query.isEmpty,
              let hit = match(in: body, query: query, positions: true)?.ranges.first,
              hit.location + hit.length > prefix.utf16.count else { return String(prefix) }
        let text = body as NSString
        let start = text.rangeOfComposedCharacterSequence(at: max(0,hit.location - 24)).location
        return "…" + String(text.substring(from:start).prefix(50_000))
    }

    static func snippet(in text: String, query: String) -> String? {
        guard let hit = match(in: text, query: query), let first = hit.ranges.first else { return nil }
        let ns = text as NSString
        var start = ns.lineRange(for: first).location
        let last = hit.rank == .literal ? first : hit.ranges.last!
        let end = NSMaxRange(ns.lineRange(for: last))
        let cropped = first.location - start > 10
        if cropped { start = ns.rangeOfComposedCharacterSequence(at: first.location - 6).location }
        return (cropped ? "…" : "") + ns.substring(with: NSRange(location: start, length: end - start))
            .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
