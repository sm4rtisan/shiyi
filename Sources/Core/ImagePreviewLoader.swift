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

    func clear() {
        cancel()
        queue.sync {}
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
        if let data = item.payloads.lazy.compactMap({ entry in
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
                if let file, FileManager.default.fileExists(atPath: file.path),
                   let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                   let cached = CGImageSourceCreateImageAtIndex(source, 0, nil) { return cached }
                guard let image = Self.thumbnail(item, pixels: pixels) else { return nil }
                if let file, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
                    let folder = file.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    guard (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return image }
                    try? data.write(to: file, options: .atomic)
                    // 限制磁盘缓存，优先保留较新的缩略图。
                    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey]
                    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
                    let entries = files.filter { HistoryLocation.isThumbnail($0) && (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true }.map { ($0, try? $0.resourceValues(forKeys: keys)) }
                    var bytes = 0
                    for (url, info) in entries.sorted(by: { ($0.1?.contentModificationDate ?? .distantPast) > ($1.1?.contentModificationDate ?? .distantPast) }) {
                        bytes += info?.fileSize ?? 0
                        if bytes > 32_000_000 { try? FileManager.default.removeItem(at: url) }
                    }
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
