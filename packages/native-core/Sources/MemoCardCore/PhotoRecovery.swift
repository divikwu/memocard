import Foundation
import ImageIO

/// Only capture fields may cross from Photos into a vault. File facts always describe the attachment.
public struct PhotoFields: Codable, Equatable, Sendable {
    public var originalFilename, capturedAt, offset, make, model, lens: String?
    public var focalLength, equivalent, aperture, iso, compensation, seconds, latitude, longitude: Double?
    public var place: String?

    public var hasLocation: Bool { latitude != nil || place != nil }
    public var isEmpty: Bool { self == PhotoFields() }

    func missing(in info: PhotoFields, includeLocation: Bool) -> Self {
        func text(_ value: String?) -> String? {
            guard let value, value.utf16.count <= 256, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return value
        }
        func positive(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value > 0 else { return nil }
            return value
        }
        var result = Self()
        if info.originalFilename == nil, let name = text(originalFilename), !name.contains("/"), !name.contains("\\") {
            result.originalFilename = name
        }
        let existingTime = PhotoInfo.validTime(info.capturedAt)
        if existingTime == nil { result.capturedAt = PhotoInfo.validTime(capturedAt) }
        if PhotoInfo.validOffset(info.offset) == nil,
           result.capturedAt != nil || (existingTime != nil && capturedAt == existingTime) {
            result.offset = PhotoInfo.validOffset(offset)
        }
        if info.make == nil { result.make = text(make) }
        if info.model == nil { result.model = text(model) }
        if info.lens == nil { result.lens = text(lens) }
        if info.focalLength == nil { result.focalLength = positive(focalLength) }
        if info.equivalent == nil { result.equivalent = positive(equivalent) }
        if info.aperture == nil { result.aperture = positive(aperture) }
        if info.iso == nil { result.iso = positive(iso) }
        if info.compensation == nil, compensation?.isFinite == true { result.compensation = compensation }
        if info.seconds == nil { result.seconds = positive(seconds) }
        if includeLocation {
            if info.latitude == nil, info.longitude == nil, let latitude, let longitude,
               abs(latitude) <= 90, abs(longitude) <= 180 {
                result.latitude = latitude
                result.longitude = longitude
            }
            if info.place == nil { result.place = text(place) }
        }
        return result
    }

    mutating func add(_ other: Self) {
        originalFilename = originalFilename ?? other.originalFilename
        capturedAt = capturedAt ?? other.capturedAt
        offset = offset ?? other.offset
        make = make ?? other.make
        model = model ?? other.model
        lens = lens ?? other.lens
        focalLength = focalLength ?? other.focalLength
        equivalent = equivalent ?? other.equivalent
        aperture = aperture ?? other.aperture
        iso = iso ?? other.iso
        compensation = compensation ?? other.compensation
        seconds = seconds ?? other.seconds
        latitude = latitude ?? other.latitude
        longitude = longitude ?? other.longitude
        place = place ?? other.place
    }
}

extension PhotoInfo {
    var fields: PhotoFields {
        PhotoFields(originalFilename: originalFilename, capturedAt: Self.validTime(capturedAt), offset: Self.validOffset(offset),
                    make: make, model: model,
                    lens: lens, focalLength: focalLength, equivalent: equivalent, aperture: aperture, iso: iso,
                    compensation: compensation, seconds: seconds, latitude: latitude, longitude: longitude, place: place)
    }

    mutating func apply(_ fields: PhotoFields) {
        var merged = self.fields
        // An offset can be the only missing part of an existing camera clock.
        var stored = fields
        if stored.offset != nil, stored.capturedAt == nil { stored.capturedAt = capturedAt }
        merged.add(stored.missing(in: merged, includeLocation: true))
        originalFilename = merged.originalFilename
        capturedAt = merged.capturedAt
        offset = merged.offset
        make = merged.make
        model = merged.model
        lens = merged.lens
        focalLength = merged.focalLength
        equivalent = merged.equivalent
        aperture = merged.aperture
        iso = merged.iso
        compensation = merged.compensation
        seconds = merged.seconds
        latitude = merged.latitude
        longitude = merged.longitude
        place = merged.place
    }

    /// Either the actual or the 35 mm equivalent focal length is sufficient for a single photo.
    public var isMissingCoreCaptureInfo: Bool {
        Self.validTime(capturedAt) == nil || model == nil || iso == nil ||
            seconds == nil || aperture == nil || (equivalent == nil && focalLength == nil)
    }

    /// Batch scans also look for optional camera details.
    public var needsRecovery: Bool {
        isMissingCoreCaptureInfo || make == nil || lens == nil || compensation == nil
    }
}

struct PhotoSupplement: Codable {
    let version: Int
    let digest: String
    let fields: PhotoFields

    // Codable ignores unknown keys. A read can show understood values, but writing
    // back that subset would lose data or mix coordinates from different sources.
    static func fieldsForUpdate(_ bytes: Data) throws -> PhotoFields {
        let saved = try JSONDecoder().decode(Self.self, from: bytes)
        let original = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary
        let roundTrip = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? NSDictionary
        let fields = saved.fields
        // A stored value ignored on read would still win over a new value in add(_:).
        var validated = fields.missing(in: PhotoFields(), includeLocation: true)
        // The capture time can belong to the attachment and only its offset to the record.
        validated.offset = PhotoInfo.validOffset(fields.offset)
        guard original == roundTrip, fields == validated else {
            throw VaultError(code: "INVALID_SUPPLEMENT", message: "补全记录含有无效或无法识别的字段，已保留原记录。")
        }
        return fields
    }

    static func filename(_ path: String) -> String {
        "photo-info-" + sha256(Data(path.precomposedStringWithCanonicalMapping.utf8)) + ".json"
    }

    // Same bounded-memory digest as browser-photo-supplement.ts. Hash a sequence of
    // fixed-size block hashes for large files, so WebCrypto never buffers a full RAW.
    static func digest(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = 8 * 1024 * 1024
        var hashes = ""
        while true {
            try Task.checkCancellation()
            var chunk = Data()
            while chunk.count < size, let bytes = try file.read(upToCount: size - chunk.count), !bytes.isEmpty {
                chunk.append(bytes)
            }
            if chunk.isEmpty { break }
            hashes += sha256(chunk)
            if chunk.count < size { break }
        }
        return hashes.count == 64 ? hashes : sha256(Data(hashes.utf8))
    }
}

public struct PhotoRecoveryTarget: Sendable {
    public let path: String
    public let info: PhotoInfo
    public let image: PhotoFingerprint
    let digest: String
    let previous: Data?
    let binding: UUID

    public func changes(from original: PhotoOriginal, includeLocation: Bool) -> PhotoFields {
        original.fields.missing(in: info.fields, includeLocation: includeLocation)
    }

    public func match(_ source: PhotoOriginal) -> PhotoMatch? {
        if digest == source.digest { return .strong }
        guard let result = image.match(source.image) else { return nil }
        if let model = info.model, let other = source.fields.model, model != other { return nil }
        if let time = info.capturedAt, let other = source.fields.capturedAt, time != other { return .review }
        // Consecutive frames can have virtually identical previews, but different exposures.
        let known = info.fields
        for key in [\PhotoFields.iso, \.seconds, \.aperture, \.compensation, \.equivalent, \.focalLength] {
            if let old = known[keyPath: key], let new = source.fields[keyPath: key],
               abs(old - new) > max(abs(old), abs(new)) * 0.01 { return .review }
        }
        return result
    }
}

public struct PhotoRecoveryChange: Sendable {
    public let added: PhotoFields
    let path: String
    let digest: String
    let previous: Data?
    let hash: String
    let binding: UUID
}

public struct PhotoOriginal: Sendable {
    public let image: PhotoFingerprint
    public let fields: PhotoFields
    let digest: String

    public init(url: URL, filename: String?, creationDate: Date? = nil, latitude: Double? = nil, longitude: Double? = nil) throws {
        let info = try PhotoInfo(url: url, live: false, pairedByteCount: nil)
        var fields = info.fields
        if let filename, UUID(uuidString: (filename as NSString).deletingPathExtension) == nil {
            fields.originalFilename = filename
        }
        if fields.latitude == nil, let latitude, let longitude {
            fields.latitude = latitude
            fields.longitude = longitude
        }
        if fields.capturedAt == nil, let creationDate {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy:MM:dd HH:mm:ss"
            fields.capturedAt = format.string(from: creationDate)
            format.dateFormat = "xxx"
            fields.offset = format.string(from: creationDate)
        }
        self.fields = fields
        image = try PhotoFingerprint(url: url, width: info.width, height: info.height)
        digest = try PhotoSupplement.digest(url)
    }
}
