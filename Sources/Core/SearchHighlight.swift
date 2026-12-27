import Foundation

enum SearchHighlight {
    enum Rank: Int { case literal, contiguous, skipped }
    struct Match {
        let rank: Rank
        let ranges: [NSRange]
    }

    private static let cache: NSCache<NSString, NSString> = {
        let result = NSCache<NSString, NSString>()
        result.countLimit = 8192
        return result
    }()

    static func clearCache() { cache.removeAllObjects() }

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

    static func match(in text: String, query: String, prepared: String? = nil, firstOnly: Bool = false) -> Match? {
        guard !query.isEmpty else { return nil }
        let storage = text as NSString
        var ranges: [NSRange] = []
        var start = 0
        while start < storage.length {
            let found = storage.range(of: query, options: .caseInsensitive,
                                      range: NSRange(location: start, length: storage.length - start))
            guard found.length > 0 else { break }
            ranges.append(found)
            if firstOnly { break }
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
        var index = text.startIndex
        var previous = 0
        for offset in offsets {
            index = text.index(index, offsetBy: offset - previous)
            ranges.append(NSRange(index..<text.index(after: index), in: text))
            previous = offset
        }
        return Match(rank: rank, ranges: ranges)
    }

    static func matchRanges(in text: String, query: String) -> [NSRange] {
        match(in: text, query: query)?.ranges ?? []
    }

    static func preview(_ body: String, query: String, prepared: String? = nil) -> String {
        let prefix = body.prefix(50_000)
        guard prefix.endIndex != body.endIndex, !query.isEmpty,
              let hit = match(in: body, query: query, prepared: prepared, firstOnly: true)?.ranges.first,
              NSMaxRange(hit) > prefix.utf16.count else { return String(prefix) }
        let start = (body as NSString).rangeOfComposedCharacterSequence(at: max(0, hit.location - 24)).location
        return "…" + body[String.Index(utf16Offset: start, in: body)...].prefix(50_000)
    }

    static func snippet(in text: String, query: String, prepared: String? = nil) -> String? {
        guard let hit = match(in: text, query: query, prepared: prepared, firstOnly: true),
              let first = hit.ranges.first, let last = hit.ranges.last else { return nil }
        let ns = text as NSString
        let window = NSRange(location: max(0, first.location - 11), length: min(11, first.location))
        let newline = ns.rangeOfCharacter(from: .newlines, options: .backwards, range: window)
        let lineStart = newline.location == NSNotFound ? 0 : NSMaxRange(newline)
        let cropped = first.location - lineStart > 10
        let start = cropped ? ns.rangeOfComposedCharacterSequence(at: first.location - 6).location : lineStart
        // 先截取可显示的部分，避免复制和高亮整行长文字。
        let slice = text[String.Index(utf16Offset: start, in: text)...].prefix(300)
        let end = slice.utf16.count
        let after = min(end, NSMaxRange(last) - start)
        let part = String(slice) as NSString
        let stop = part.rangeOfCharacter(from: .newlines, range: NSRange(location: after, length: end - after))
        let content = stop.location == NSNotFound ? String(slice) : part.substring(to: stop.location)
        return (cropped ? "…" : "") + content.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
