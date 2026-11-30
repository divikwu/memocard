import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CardThumbnailDiskCache {
    private static let writer = DispatchQueue(label: "MemoCard.cardThumbnailCache", qos: .utility)
    private static let byteLimit = 96 * 1024 * 1024

    static func image(at url: URL, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              max(image.width, image.height) <= maxPixels else { return nil }
        return image
    }

    static func save(_ image: CGImage, at url: URL) {
        writer.async {
            let directory = url.deletingLastPathComponent()
            let type: UTType
            switch image.alphaInfo {
            case .none, .noneSkipFirst, .noneSkipLast: type = .jpeg
            default: type = .png
            }
            let bytes = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else { return }
            let options = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary : nil
            CGImageDestinationAddImage(destination, image, options)
            guard CGImageDestinationFinalize(destination), bytes.length <= byteLimit else { return }

            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try (bytes as Data).write(to: url, options: .atomic)
                trim(directory)
            } catch {
                // The cover is already available in memory. Disk caching is best effort.
            }
        }
    }

    private static func trim(_ directory: URL) {
        let keys: Set<URLResourceKey> = [.fileAllocatedSizeKey, .fileSizeKey, .contentModificationDateKey]
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                     options: .skipsHiddenFiles) else { return }
        let entries = urls.compactMap { url -> (url: URL, size: Int, date: Date)? in
            guard url.pathExtension == "thumbnail", let values = try? url.resourceValues(forKeys: keys),
                  let size = values.fileAllocatedSize ?? values.fileSize else { return nil }
            return (url, size, values.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(0) { $0 + $1.size }
        guard total > byteLimit else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) where total > byteLimit {
            do {
                try fm.removeItem(at: entry.url)
                total -= entry.size
            } catch { continue }
        }
    }
}
