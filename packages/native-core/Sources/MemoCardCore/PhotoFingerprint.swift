import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PhotoMatch: Equatable, Sendable { case strong, review }

/// Orient before sampling. The compact luminance hash filters the album scan;
/// colour distance, aspect and texture decide which pairs can enter review.
public struct PhotoFingerprint: Sendable {
    public let preview: Data?
    private let hash: UInt64
    private let rgb: [UInt8]
    private let width, height: Int
    private let contrast: Int

    init(url: URL, width: Int?, height: Int?) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 144,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let fingerprint = Self(image, width: width ?? image.width, height: height ?? image.height, keepPreview: true)
        else { throw VaultError(code: "INVALID_IMAGE", message: "无法读取照片内容。") }
        self = fingerprint
    }

    public init?(_ image: CGImage, width: Int, height: Int, keepPreview: Bool = false) {
        guard width > 0, height > 0 else { return nil }
        self.width = width
        self.height = height
        let size = 16
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        var values = [UInt8]()
        var blocks = [Int](repeating: 0, count: 64)
        for index in 0..<(size * size) {
            let pixel = data + (index * 4)
            values.append(contentsOf: UnsafeBufferPointer(start: pixel, count: 3))
            blocks[(index / 32) * 8 + (index % 16) / 2] += Int(pixel[0]) + 2 * Int(pixel[1]) + Int(pixel[2])
        }
        let mean = blocks.reduce(0, +) / blocks.count
        contrast = blocks.reduce(0) { $0 + abs($1 - mean) } / (64 * 16)
        hash = blocks.reduce(0) { ($0 << 1) | ($1 > mean ? 1 : 0) }
        rgb = values
        let bytes = NSMutableData()
        if keepPreview, let encoder = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(encoder, image, nil)
            preview = CGImageDestinationFinalize(encoder) ? bytes as Data : nil
        } else { preview = nil }
    }

    public func match(_ other: Self) -> PhotoMatch? {
        let aspect = Double(width) * Double(other.height) / (Double(height) * Double(other.width))
        guard abs(aspect - 1) < 0.035 else { return nil }
        let bits = (hash ^ other.hash).nonzeroBitCount
        let textured = min(contrast, other.contrast) >= 12
        guard !textured || bits <= 12 else { return nil }
        var distance = 0
        var peak = 0
        for i in rgb.indices {
            let diff = abs(Int(rgb[i]) - Int(other.rgb[i]))
            distance += diff
            peak = max(peak, diff)
            if distance > 16 * rgb.count { return nil }
        }
        if textured && bits <= 3 && distance <= 4 * rgb.count && peak <= 32 && abs(aspect - 1) < 0.006 {
            return .strong
        }
        return .review
    }
}
