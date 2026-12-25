import Cocoa
import CryptoKit
import SQLite3

struct HistoryLocation {
    let directory: URL
    let cache: URL
    var database: URL { directory.appendingPathComponent("history.sqlite") }
    var images: URL { directory.appendingPathComponent("Images") }

    static var application: HistoryLocation {
        let fm = FileManager.default
        let name = "com.shiyi.launcher"
        return HistoryLocation(
            directory: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(
                name + "/History"),
            cache: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name + "/Thumbnails"))
    }

    static func isolated(_ root: URL) -> HistoryLocation {
        HistoryLocation(
            directory: root.appendingPathComponent("History"), cache: root.appendingPathComponent("Thumbnails"))
    }

    func files(_ folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
            .filter {
                (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }) ?? []
    }

    func directoryBytes(_ folder: URL) -> Int {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return files.reduce(0) { total, file in
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true else { return total }
            return total + (info.fileSize ?? 0)
        }
    }

    func bytes(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
    static func isThumbnail(_ file: URL) -> Bool {
        file.lastPathComponent.range(of: #"^[0-9a-f]{64}-[0-9]+\.png$"#, options: .regularExpression) != nil
    }

    func clearCache() throws {
        guard FileManager.default.fileExists(atPath: cache.path) else { return }
        guard try cache.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw HistoryFailure.invalid
        }
        for url in try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.isRegularFileKey])
            where Self.isThumbnail(url) && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            try FileManager.default.removeItem(at: url)
        }
    }
}

struct ImageReference: Codable {
    let index: Int
    let type: String
    let digest: String
    let bytes: Int
}

// 同一原图只在第一次使用时校验，多个格式和记录共用结果。
final class StoredImage {
    private let file: URL
    private let lock = NSLock()
    private var loaded = false
    private var value: Data?

    init(file: URL) { self.file = file }

    func read(bytes: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if !loaded {
            loaded = true
            if let data = try? Data(contentsOf: file, options: .alwaysMapped),
               data.count == bytes, HistoryDatabase.hash(data) == file.lastPathComponent {
                value = data
            }
        }
        return value?.count == bytes ? value : nil
    }
}

struct Attachment {
    let ref: ImageReference
    let image: StoredImage
    var data: Data? { image.read(bytes: ref.bytes) }
}

private struct HistoryRecord: Codable {
    var payloads: [[String: Data]]
    let source: String
    let date: Date
    let kind: ClipKind
    let size: Int
    let images: [ImageReference]
}

enum HistoryFailure: Error {
    case invalid, unavailable, writing, busy
}

/// 事务只提交受影响的行。原图不可变，提交之前只新增，提交之后才回收。
final class HistoryDatabase {
    let location: HistoryLocation
    private let fm = FileManager.default
    private var db: OpaquePointer?
    private var lock: Int32 = -1
    private var references: [String: [ImageReference]] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let formats = Set([
        NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue,
        "public.jpeg", "public.heic", "public.heif", "com.compuserve.gif", "org.webmproject.webp",
    ])
    static func hex(_ digest: SHA256.Digest) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var result = [UInt8]()
        result.reserveCapacity(64)
        for byte in digest {
            result.append(digits[Int(byte >> 4)])
            result.append(digits[Int(byte & 15)])
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static func validDigest(_ key: String) -> Bool {
        key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    fileprivate static func hash(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    init(_ location: HistoryLocation, exclusive: Bool = true) throws {
        self.location = location
        let parent = location.directory.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if exclusive {
            lock = open(parent.appendingPathComponent(".history.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw HistoryFailure.busy }
        }
        // 只有确认整个历史目录不存在时才创建。目录存在但库丢失也停止。
        let names = try fm.contentsOfDirectory(atPath: parent.path)
        if !names.contains(location.directory.lastPathComponent) {
            let stage = parent.appendingPathComponent(".new-" + UUID().uuidString)
            try fm.createDirectory(
                at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: stage) }
            try fm.createDirectory(at: stage.appendingPathComponent("Images"), withIntermediateDirectories: false)
            try connect(
                stage.appendingPathComponent("history.sqlite"),
                flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_EXCLUSIVE)
            try run("PRAGMA auto_vacuum=FULL")
            try run(
                "CREATE TABLE history(id TEXT PRIMARY KEY NOT NULL, body BLOB NOT NULL, checksum TEXT NOT NULL, pinned INTEGER NOT NULL, state INTEGER NOT NULL DEFAULT 0, ocr BLOB)"
            )
            try run("PRAGMA user_version=1")
            sqlite3_close(db)
            db = nil
            try fm.moveItem(at: stage, to: location.directory)
        }
        guard try location.directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
            try location.database.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
            try location.database.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
            location.bytes(location.database) > 0
        else { throw HistoryFailure.invalid }
        try connect(location.database, flags: SQLITE_OPEN_READWRITE)
        guard sqlite3_db_readonly(db, "main") == 0 else { throw HistoryFailure.unavailable }
        try run("PRAGMA trusted_schema=OFF")
        guard try scalar("PRAGMA user_version") == "1", try scalar("PRAGMA quick_check") == "ok" else {
            throw HistoryFailure.invalid
        }
        try run("PRAGMA synchronous=FULL")
    }

    deinit {
        if let db { sqlite3_close(db) }
        if lock >= 0 { close(lock) }
    }

    private func connect(_ url: URL, flags: Int32) throws {
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK else { throw HistoryFailure.unavailable }
    }

    private enum Value {
        case text(String)
        case blob(Data)
        case int(Int)
        case null
    }
    private func run(_ sql: String, _ values: [Value] = [], row: ((OpaquePointer) throws -> Void)? = nil) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw HistoryFailure.invalid }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            let result: Int32
            switch value {
            case .text(let s): result = sqlite3_bind_text(stmt, n, s, -1, Self.transient)
            case .blob(let data):
                result = data.withUnsafeBytes {
                    sqlite3_bind_blob(stmt, n, $0.baseAddress, Int32(data.count), Self.transient)
                }
            case .int(let x): result = sqlite3_bind_int64(stmt, n, Int64(x))
            case .null: result = sqlite3_bind_null(stmt, n)
            }
            guard result == SQLITE_OK else { throw HistoryFailure.writing }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: try row?(stmt)
            case SQLITE_DONE: return
            default: throw HistoryFailure.writing
            }
        }
    }

    private func scalar(_ sql: String) throws -> String {
        var result = ""
        try run(sql) { if let p = sqlite3_column_text($0, 0) { result = String(cString: p) } }
        return result
    }

    func read() throws -> (items: [ClipItem], ocr: [String: String]) {
        var items: [ClipItem] = []
        var ocr: [String: String] = [:]
        var refs: [String: [ImageReference]] = [:]
        if try fm.contentsOfDirectory(atPath: location.directory.path).contains("Images") {
            let info = try location.images.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw HistoryFailure.invalid }
        }
        let decoder = PropertyListDecoder()
        var loaded: [String: StoredImage] = [:]
        try run("SELECT id,body,checksum,pinned,state,ocr FROM history ORDER BY rowid DESC") { stmt in
            guard let id = sqlite3_column_text(stmt, 0), let blob = sqlite3_column_blob(stmt, 1),
                let checksum = sqlite3_column_text(stmt, 2)
            else { throw HistoryFailure.invalid }
            let key = String(cString: id)
            let encoded = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 1)))
            guard Self.hash(encoded) == String(cString: checksum),
                Self.validDigest(key),
                refs[key] == nil
            else { throw HistoryFailure.invalid }
            let stored = try decoder.decode(HistoryRecord.self, from: encoded)
            var payloads = stored.payloads
            var attachments: [Attachment] = []
            for ref in stored.images {
                guard payloads.indices.contains(ref.index), Self.formats.contains(ref.type),
                    Self.validDigest(ref.digest)
                else { throw HistoryFailure.invalid }
                let image = loaded[ref.digest] ?? StoredImage(file: self.location.images.appendingPathComponent(ref.digest))
                loaded[ref.digest] = image
                attachments.append(Attachment(ref: ref, image: image))
                payloads[ref.index][ref.type] = Data()
            }
            let pinned = sqlite3_column_int(stmt, 3)
            let state = sqlite3_column_int(stmt, 4)
            guard (0...1).contains(pinned), (0...2).contains(state) else { throw HistoryFailure.invalid }
            if state == 1 {
                guard let text = sqlite3_column_text(stmt, 5) else { throw HistoryFailure.invalid }
                ocr[key] = String(
                    decoding: UnsafeBufferPointer(start: text, count: Int(sqlite3_column_bytes(stmt, 5))), as: UTF8.self
                )
            }
            let item = ClipItem(
                payloads: payloads, date: stored.date, source: stored.source, isPinned: pinned == 1,
                storedID: key, storedSize: stored.size, attachments: attachments, storedKind: stored.kind)
            items.append(item)
            refs[key] = stored.images
        }
        references = refs
        if !fm.fileExists(atPath: location.images.path) {
            try fm.createDirectory(at: location.images, withIntermediateDirectories: false)
        }
        let used = Set(refs.values.flatMap { $0.map(\.digest) })
        for name in try fm.contentsOfDirectory(atPath: location.images.path) where !used.contains(name) {
            let file = location.images.appendingPathComponent(name)
            if (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                name.range(of: "^([0-9a-f]{64}|[0-9A-F-]{36}\\.tmp)$", options: .regularExpression) != nil
            {
                try? fm.removeItem(at: file)
            }
        }
        return (items.sorted { $0.date > $1.date }, ocr)
    }

    private func stage(_ item: ClipItem) throws -> HistoryRecord {
        guard !item.missingImage else { throw HistoryFailure.writing }
        let original = item.payloads
        var payloads = original
        var refs: [ImageReference] = []
        for (index, entry) in original.enumerated() {
            for (type, data) in entry where Self.formats.contains(type) && !data.isEmpty {
                let id = Self.hash(data)
                let url = location.images.appendingPathComponent(id)
                if fm.fileExists(atPath: url.path) {
                    guard try Data(contentsOf: url, options: .alwaysMapped) == data else {
                        throw HistoryFailure.invalid
                    }
                } else {
                    let tmp = location.images.appendingPathComponent(UUID().uuidString + ".tmp")
                    defer { try? fm.removeItem(at: tmp) }
                    try data.write(to: tmp, options: .withoutOverwriting)
                    let handle = try FileHandle(forWritingTo: tmp)
                    try handle.synchronize()
                    try handle.close()
                    guard try Data(contentsOf: tmp, options: .alwaysMapped) == data else {
                        throw HistoryFailure.writing
                    }
                    try fm.moveItem(at: tmp, to: url)
                }
                payloads[index].removeValue(forKey: type)
                refs.append(ImageReference(index: index, type: type, digest: id, bytes: data.count))
            }
        }
        return HistoryRecord(
            payloads: payloads, source: item.source, date: item.date, kind: item.kind, size: item.size, images: refs)
    }

    func commit(put: ClipItem? = nil, pin: ClipItem? = nil, remove: Set<String> = []) throws {
        let record = try put.map(stage)
        var obsolete = remove
        if let put { obsolete.insert(put.fingerprint) }
        let candidates = Set(obsolete.flatMap { references[$0, default: []].map(\.digest) })
        try run("BEGIN IMMEDIATE")
        do {
            for id in remove { try run("DELETE FROM history WHERE id=?", [.text(id)]) }
            if let record, let item = put {
                let data = try PropertyListEncoder().encode(record)
                try run(
                    """
                    INSERT INTO history(id,body,checksum,pinned) VALUES(?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET body=excluded.body,checksum=excluded.checksum,pinned=excluded.pinned
                    """, [.text(item.fingerprint), .blob(data), .text(Self.hash(data)), .int(item.isPinned ? 1 : 0)])
            }
            if let pin {
                try run("UPDATE history SET pinned=? WHERE id=?", [.int(pin.isPinned ? 1 : 0), .text(pin.fingerprint)])
            }
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
        for key in remove { references.removeValue(forKey: key) }
        if let put { references[put.fingerprint] = record?.images }
        if !candidates.isEmpty {
            let live = Set(references.values.flatMap { $0.map(\.digest) })
            for name in candidates.subtracting(live) {
                try? fm.removeItem(at: location.images.appendingPathComponent(name))
            }
        }
    }

    #if HISTORY_TESTS
        func simulateFullDisk() throws {
            let pages = try scalar("PRAGMA page_count")
            guard try scalar("PRAGMA max_page_count=" + pages) == pages else { throw HistoryFailure.invalid }
        }
    #endif

    func recognize(_ key: String, text: String?) throws {
        try run(
            "UPDATE history SET state=?,ocr=? WHERE id=?",
            [.int(text == nil ? 2 : 1), text.map { .text($0) } ?? .null, .text(key)])
    }

    func pinnedBytes(_ items: [ClipItem]) -> Int {
        var total = 0
        var seen = Set<String>()
        for item in items where item.isPinned {
            total += item.size
            for ref in references[item.fingerprint] ?? [] {
                total -= ref.bytes
                if seen.insert(ref.digest).inserted {
                    total += location.bytes(location.images.appendingPathComponent(ref.digest))
                }
            }
        }
        return total
    }

    func estimatedBytes(removing keys: Set<String>, raw: Int) -> Int {
        let inline = raw - keys.reduce(0) { $0 + (references[$1] ?? []).reduce(0) { $0 + $1.bytes } }
        var sizes: [String: Int] = [:]
        for key in keys { for ref in references[key] ?? [] { sizes[ref.digest] = ref.bytes } }
        for (key, refs) in references where !keys.contains(key) { for ref in refs { sizes[ref.digest] = nil } }
        return sizes.keys.reduce(inline) { $0 + location.bytes(location.images.appendingPathComponent($1)) }
    }
}

struct StorageUsage {
    let images: Int
    let other: Int
    let cache: Int
    let pinned: Int
    var total: Int { images + other + cache }
}
