import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Only fields shown by the viewer. Never pass through the original metadata dictionary.
public struct PhotoInfo: Encodable, Sendable {
    public var format: String?
    public var filename: String?
    public var originalFilename: String?
    public var supplementHash: String?
    public var supplementUnavailable: Bool?
    public var byteCount: Int?
    public var pairedByteCount: Int?
    public var live = false
    public var issue: String?
    public var width: Int?
    public var height: Int?
    public var capturedAt: String?
    public var offset: String?
    public var make: String?
    public var model: String?
    public var lens: String?
    public var focalLength: Double?
    public var equivalent: Double?
    public var aperture: Double?
    public var iso: Double?
    public var compensation: Double?
    public var seconds: Double?
    public var latitude: Double?
    public var longitude: Double?
    public var place: String?

    private static let cameraClock: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return format
    }()

    static func validTime(_ value: String?) -> String? {
        guard let value, value.utf8.count == 19, let date = cameraClock.date(from: value),
              cameraClock.string(from: date) == value else { return nil }
        return value
    }

    static func validOffset(_ value: String?) -> String? {
        guard let value, value.utf8.count == 6,
              value.range(of: #"^[+-]((0[0-9]|1[0-3]):[0-5][0-9]|14:00)$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    init(url: URL, live: Bool, pairedByteCount: Int?) throws {
        self.live = live
        self.pairedByteCount = pairedByteCount
        byteCount = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let name = url.deletingPathExtension().lastPathComponent
        if !live && UUID(uuidString: name) == nil { filename = name }
        let dngHeader = url.pathExtension.lowercased() == "dng" ? try DNGPhotoHeader(url: url) : nil
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let identifier = CGImageSourceGetType(source) else { issue = "unreadable"; return }
        let type = UTType(identifier as String)
        let raw = type?.conforms(to: .rawImage) == true || dngHeader != nil
        switch type {
        case .jpeg: format = "JPEG"
        case .heic, .heif: format = "HEIF"
        default: format = raw ? "DNG" : type?.preferredFilenameExtension?.uppercased()
        }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any] ?? [:]
        if info.isEmpty { issue = raw ? "unsupported" : "unreadable" }
        let exif = info[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = info[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        let iptc = info[kCGImagePropertyIPTCDictionary] as? [CFString: Any] ?? [:]
        let dng = info[kCGImagePropertyDNGDictionary] as? [CFString: Any]
        let crop = dng?[kCGImagePropertyDNGDefaultCropSize] as? [NSNumber]
        // For RAW only trust the explicit default crop, never an embedded preview.
        let w = raw ? dngHeader?.crop?.0 ?? crop?.first?.intValue : info[kCGImagePropertyPixelWidth] as? Int
        let h = raw ? dngHeader?.crop?.1 ?? (crop?.count == 2 ? crop?.last?.intValue : nil) : info[kCGImagePropertyPixelHeight] as? Int
        if let w, let h, w > 0, h > 0, w <= 1_000_000, h <= 1_000_000 {
            let rotated = (5...8).contains(dngHeader?.orientation ?? info[kCGImagePropertyOrientation] as? Int ?? 1)
            width = rotated ? h : w
            height = rotated ? w : h
        }
        func text(_ value: Any?) -> String? {
            guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !string.isEmpty, string.count <= 256 else { return nil }
            return string
        }
        func number(_ value: Any?, signed: Bool = false) -> Double? {
            guard let n = (value as? NSNumber)?.doubleValue, n.isFinite, signed || n > 0 else { return nil }
            return n
        }
        capturedAt = Self.validTime(text(exif[kCGImagePropertyExifDateTimeOriginal]))
        offset = Self.validOffset(text(exif[kCGImagePropertyExifOffsetTimeOriginal]))
        make = text(tiff[kCGImagePropertyTIFFMake]) ?? dngHeader?.make
        model = text(tiff[kCGImagePropertyTIFFModel]) ?? dngHeader?.model
        lens = text(exif[kCGImagePropertyExifLensModel])
        focalLength = number(exif[kCGImagePropertyExifFocalLength])
        equivalent = number(exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        aperture = number(exif[kCGImagePropertyExifFNumber])
        iso = number((exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first)
        compensation = number(exif[kCGImagePropertyExifExposureBiasValue], signed: true)
        seconds = number(exif[kCGImagePropertyExifExposureTime])
        if let lat = number(gps[kCGImagePropertyGPSLatitude], signed: true), (0...90).contains(lat),
           let lon = number(gps[kCGImagePropertyGPSLongitude], signed: true), (0...180).contains(lon),
           let ns = text(gps[kCGImagePropertyGPSLatitudeRef]), ["N","S"].contains(ns),
           let ew = text(gps[kCGImagePropertyGPSLongitudeRef]), ["E","W"].contains(ew) {
            latitude = ns == "S" ? -lat : lat
            longitude = ew == "W" ? -lon : lon
        }
        place = Self.placeName(city: text(iptc[kCGImagePropertyIPTCCity]), detail: text(iptc[kCGImagePropertyIPTCSubLocation]))
    }

    /// Compose only names from the same source. Words like "Near" can be part of a proper name.
    public static func placeName(city: String?, detail: String?) -> String? {
        let city = city?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let detail, !detail.isEmpty else { return city?.isEmpty == false ? city : nil }
        guard let city, !city.isEmpty, city.caseInsensitiveCompare(detail) != .orderedSame else { return detail }
        let chinese = (city + detail).range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let label = chinese ? city + " · " + detail : detail + ", " + city
        return label.utf16.count <= 256 ? label : detail
    }
}
