import Foundation

/// ImageIO sometimes reports only the preview IFD or does not recognize a camera.
/// Read the DNG default crop directly. Never substitute the size of a preview or the sensor.
struct DNGPhotoHeader {
    var make: String?
    var model: String?
    var orientation: Int?
    var crop: (Int, Int)?

    init?(url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        func read(_ offset: Int, _ length: Int) throws -> Data? {
            try file.seek(toOffset: UInt64(offset))
            guard let bytes = try file.read(upToCount: length), bytes.count == length else { return nil }
            return bytes
        }
        guard let header = try read(0, 8) else { return nil }
        let little = header.starts(with: [73, 73, 42, 0])
        guard little || header.starts(with: [77, 77, 0, 42]) else { return nil }
        func value(_ data: Data, _ start: Int, _ length: Int = 4) -> Int {
            var result = 0
            for index in 0..<length {
                result = (result << 8) | Int(data[start + (little ? length - 1 - index : index)])
            }
            return result
        }
        func directory(_ offset: Int) throws -> [Int: Data] {
            guard offset >= 8, let bytes = try read(offset, 2) else { return [:] }
            let count = value(bytes, 0, 2)
            guard count > 0, count <= 4096, let entries = try read(offset + 2, count * 12) else { return [:] }
            var tags = [Int: Data]()
            for i in stride(from: 0, to: entries.count, by: 12) {
                let key = value(entries, i, 2)
                if [254, 271, 272, 274, 330, 50706, 50720].contains(key) {
                    tags[key] = entries.subdata(in: i..<(i + 12))
                }
            }
            return tags
        }
        func payload(_ tag: Data, _ size: Int) throws -> Data? {
            if size <= 4 { return tag.subdata(in: 8..<(8 + size)) }
            return try read(value(tag, 8), size)
        }
        func string(_ tag: Data?) throws -> String? {
            guard let tag, value(tag, 2, 2) == 2 else { return nil }
            let length = value(tag, 4)
            guard (1...256).contains(length), let bytes = try payload(tag, length) else { return nil }
            let name = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        }
        let root = try directory(value(header, 4))
        guard let version = root[50706], value(version, 2, 2) == 1, value(version, 4) == 4, version[8] == 1 else { return nil }
        make = try string(root[271])
        model = try string(root[272])
        if let tag = root[274] { orientation = value(tag, 8, 2) }
        var directories = [root]
        if let sub = root[330], [4, 13].contains(value(sub, 2, 2)), (1...16).contains(value(sub, 4)),
           let offsets = try payload(sub, value(sub, 4) * 4) {
            for index in stride(from: 0, to: offsets.count, by: 4) {
                directories.append(try directory(value(offsets, index)))
            }
        }
        for tags in directories {
            if let role = tags[254], value(role, 8) != 0 { continue }
            guard let tag = tags[50720], value(tag, 4) == 2,
                  let length = [3: 2, 4: 4, 5: 8][value(tag, 2, 2)], let data = try payload(tag, length * 2) else { continue }
            func dimension(_ i: Int) -> Int {
                if length < 8 { return value(data, i, length) }
                let divisor = value(data, i + 4)
                return divisor == 0 ? 0 : Int((Double(value(data, i)) / Double(divisor)).rounded())
            }
            crop = (dimension(0), dimension(length))
            break
        }
    }
}
