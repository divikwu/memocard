import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CardThumbnailDiskCache {
    private static let writer = DispatchQueue(label: "MemoCard.cardThumbnailCache", qos: .utility)
    private static let byteLimit = 96 * 1024 * 1024

    static func image(at url: URL, maxPixels: Int, maxArea: Int = .max) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) > 0, max(width, height) <= maxPixels, width <= maxArea / height,
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              max(image.width, image.height) <= maxPixels else { return nil }
        return image
    }

    // The caller holds a coordinated read of the current, downloaded provider version through rendering.
    static func providerCover(file: URL, directory: URL, scope: String, path: String, pixels: Int,
                              crop: CGSize?, fitWidth: Bool = false, render: () -> CGImage?) throws -> CGImage? {
        let version: String
        var info = stat()
        let values = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.generationIdentifierKey, .isUbiquitousItemKey])
        // iCloud can replace the local inode and generation when it materializes identical content again.
        if values?.isUbiquitousItem != true, let generation = values?.generationIdentifier as? Data, !generation.isEmpty, lstat(file.path, &info) == 0 {
            version = "\(info.st_dev):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec):\(generation.base64EncodedString())"
        } else {
            version = sha256(try Data(contentsOf: file, options: .mappedIfSafe))
        }
        let shape = crop.map { "\(Int($0.width))x\(Int($0.height))" } ?? "fit"
        let key = sha256(Data("provider-v1:\(scope):\(pixels):\(shape):\(version):\(path)".utf8))
        let url = directory.appendingPathComponent(key).appendingPathExtension("thumbnail")
        if let cached = image(at: url, maxPixels: fitWidth ? 16384 : pixels, maxArea: fitWidth ? 8_000_000 : .max) { return cached }
        guard let cover = render() else { return nil }
        writer.sync { persist(cover, at: url, lossless: (fitWidth || pixels == 2560) && file.pathExtension.lowercased() == "png") }
        return cover
    }

    static func save(_ image: CGImage, at url: URL, lossless: Bool = false) {
        writer.async { persist(image, at: url, lossless: lossless) }
    }

    private static func persist(_ image: CGImage, at url: URL, lossless: Bool) {
        let directory = url.deletingLastPathComponent()
        let type: UTType
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: type = lossless ? .png : .jpeg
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
