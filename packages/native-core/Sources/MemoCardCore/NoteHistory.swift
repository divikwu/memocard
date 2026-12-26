import Foundation

// Local pre-images only. No new vault marker or migration. Never follow a
// user-supplied version path. The file name indexes timestamp and note ID.
struct NoteHistory {
    struct Version: Codable {
        let version, id, path, timestamp, source, contentHash, nextHash: String
        var original: Data?
    }
    let directory: URL
    private let fm = FileManager.default

    private func files() throws -> [URL] {
        guard fm.fileExists(atPath: directory.path) else { return [] }
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            .filter { url in
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return url.pathExtension == "json" && values.isRegularFile == true && values.isSymbolicLink != true
            }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func record(id: String, path: String, source: String, before: Data?, after: Data) throws {
        guard let before, before != after else { return }
        let version = UUID().uuidString.lowercased()
        let record = Version(version: version, id: id, path: path, timestamp: timestamp(), source: source,
                             contentHash: sha256(before), nextHash: sha256(after), original: before)
        let url = directory.appendingPathComponent("\(UInt64(Date().timeIntervalSince1970 * 1_000_000))-\(id)-\(version).json")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try encode(record).write(to: url, options: .atomic)
        // Bound this device cache independently of the existing rename journal.
        var bytes = 0, counts: [String: Int] = [:]
        for file in try files() {
            let name = file.lastPathComponent
            guard name.count > 79, name.dropLast(79).allSatisfy(\.isNumber),
                  name.dropLast(78).last == "-", name.dropLast(41).last == "-",
                  UUID(uuidString: String(name.dropLast(5).suffix(36))) != nil else { continue }
            let note = String(name.dropLast(42).suffix(36))
            guard UUID(uuidString: note) != nil else { continue }
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            if counts[note, default: 0] >= 20 || bytes + size > 48 * 1024 * 1024 {
                try fm.removeItem(at: file)
            } else {
                bytes += size
                counts[note, default: 0] += 1
            }
        }
    }

    func read(id: String, version: String? = nil) throws -> [Version] {
        try files().filter {
            $0.lastPathComponent.contains("-" + id + "-") && (version == nil || $0.lastPathComponent.hasSuffix("-" + version! + ".json"))
        }.map {
            var row = try decode(Version.self, Data(contentsOf: $0))
            guard row.id == id, let bytes = row.original, version == nil || (row.version == version && sha256(bytes) == row.contentHash) else {
                throw VaultError(code: "INVALID_LOCAL_DATA", message: "本机版本记录损坏。")
            }
            if version == nil { row.original = nil }
            return row
        }
    }
}
