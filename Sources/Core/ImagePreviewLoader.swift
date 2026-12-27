import Cocoa
import ImageIO

/// 主线程维护唯一的详情请求，后台最多解码一张图。
final class ImagePreviewLoader {
    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.shiyi.thumbnail", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var generation = 0
    private let directory: URL?
    init(directory: URL? = nil) {
        self.directory = directory
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 32
    }

    // 仅在缩略图队列使用。首次写入时统计已有文件，以后只更新当前文件。
    private var entries: [String: (date: Date, bytes: Int)] = [:]
    private var diskBytes = 0
    private var indexed = false

    private func save(_ data: Data, to file: URL) throws {
        let folder = file.deletingLastPathComponent()
        let fm = FileManager.default
        if !indexed {
            let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
            for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
                where HistoryLocation.isThumbnail(url) {
                guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true else { continue }
                entries[url.lastPathComponent] = (info.contentModificationDate ?? .distantPast, info.fileSize ?? 0)
                diskBytes += info.fileSize ?? 0
            }
            indexed = true
        }
        try data.write(to: file, options: .atomic)
        let old = entries.updateValue((Date(), data.count), forKey: file.lastPathComponent)
        diskBytes += data.count - (old?.bytes ?? 0)
        guard diskBytes > 32_000_000 else { return }
        for (name, entry) in entries.sorted(by: { $0.value.date < $1.value.date }) {
            let url = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      (try? fm.removeItem(at: url)) != nil else { continue }
            }
            entries[name] = nil
            diskBytes -= entry.bytes
            if diskBytes <= 32_000_000 { break }
        }
    }

    func releaseMemory() { cache.removeAllObjects() }

    func clear() {
        cancel()
        queue.sync { entries.removeAll(); diskBytes = 0; indexed = false }
        cache.removeAllObjects()
    }

    func cancel() {
        generation += 1
        pending?.cancel()
        pending = nil
    }

    func load(_ item: ClipItem, pixels: Int, completion: @escaping (NSImage?) -> Void) {
        cancel()
        let token = generation
        let key = "\(item.fingerprint)-\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { completion(hit); return }
        // 已适合预览的小图交给 AppKit 延迟绘制，避免再分配一份位图。
        if item.attachments.isEmpty || item.size <= 4_194_304, !item.missingImage,
           let data = item.payloads.lazy.compactMap({ entry in
            entry[NSPasteboard.PasteboardType.png.rawValue] ?? entry[NSPasteboard.PasteboardType.tiff.rawValue]
        }).first, let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) <= min(1024, pixels), let image = NSImage(data: data) {
            // 大于 256 KiB 的原图仅由当前视图持有，避免挤掉解码代价较高的缩略图。
            let cost = max(data.count, width * height * 4)
            if cost <= 256 * 1024 { cache.setObject(image, forKey: key, cost: cost) }
            completion(image)
            return
        }
        let file = directory?.appendingPathComponent((key as String) + ".png")
        let work = DispatchWorkItem { [weak self] in
            let thumbnail: CGImage? = autoreleasepool {
                guard !item.missingImage else { return nil }
                if let file, FileManager.default.fileExists(atPath: file.path),
                   let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                   let cached = CGImageSourceCreateImageAtIndex(source, 0, nil) { return cached }
                guard let image = Self.thumbnail(item, pixels: pixels) else { return nil }
                if let file, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    let folder = file.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return image }
                    try? self?.save(data, to: file)
                }
                return image
            }
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                self.pending = nil
                guard let thumbnail else { completion(nil); return }
                let image = NSImage(cgImage: thumbnail, size: .zero)
                self.cache.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
                completion(image)
            }
        }
        pending = work
        queue.async(execute: work)
    }

    static func thumbnail(_ item: ClipItem, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1,pixels)
        ]
        for entry in item.payloads {
            for type in [NSPasteboard.PasteboardType.png, .tiff] {
                guard let data = entry[type.rawValue],
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { continue }
                return image
            }
        }
        return nil
    }
}
