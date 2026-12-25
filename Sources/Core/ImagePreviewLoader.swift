import Cocoa
import ImageIO

/// 主线程维护唯一的详情请求，后台最多解码一张图。
final class ImagePreviewLoader {
    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.shiyi.thumbnail", qos: .userInitiated)
    private var pending: DispatchWorkItem?
    private var generation = 0
    init() {
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 32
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
        let work = DispatchWorkItem { [weak self] in
            let thumbnail = autoreleasepool { Self.thumbnail(item, pixels: pixels) }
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
