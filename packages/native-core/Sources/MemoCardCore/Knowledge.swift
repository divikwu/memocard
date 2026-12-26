import Foundation

// Supplied only by a native grant, never decoded from bridge params or a note.
public struct MCPPolicy: Sendable {
    enum Access: String, Sendable { case hide, read, write }
    static let fields = ["mc_kind": "text", "mc_project": "text", "mc_stage": "text", "mc_review": "date", "mc_source": "text"]
    private var rules: [(Access, String)] = []
    var allowedFields = Set<String>()
    let writable: Bool
    let generation: UUID
    public var permitsNoteWrites: Bool {
        guard writable else { return false }
        guard restricted else { return true }
        // A later rule for the same target, its entire parent folder, or
        // the whole vault can remove a previously granted write permission.
        for index in rules.indices.reversed() where rules[index].0 == .write {
            let target = rules[index].1
            if !rules[(index + 1)...].contains(where: { _, later in
                later == "*" || later == target || (!target.hasPrefix("id:") && later.hasSuffix("/") && target.hasPrefix(later))
            }) { return true }
        }
        return false
    }
    public var canPatch: Bool { permitsNoteWrites && !allowedFields.isEmpty }
    public var restricted: Bool { !rules.isEmpty }

    public init(rules source: String, writable: Bool, generation: UUID = UUID()) throws {
        self.writable = writable
        self.generation = generation
        let invalid = VaultError(code: "INVALID_ARGUMENT", message: "范围规则无效。每行输入 hide、read、write 加路径或 id:UUID，或 field 加允许的属性键。")
        guard source.utf8.count <= 16_384 else { throw invalid }
        for line in source.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard pair.count == 2 else { throw invalid }
            var name = pair[1].trimmingCharacters(in: .whitespaces)
            if pair[0] == "field" {
                guard Self.fields[name] != nil else { throw invalid }
                allowedFields.insert(name)
                continue
            }
            guard let access = Access(rawValue: String(pair[0])) else { throw invalid }
            if name.hasPrefix("id:") {
                guard let id = try? canonicalID(String(name.dropFirst(3))) else { throw invalid }
                name = "id:" + id
            } else if name != "*" {
                guard !name.hasPrefix("/"), !name.contains("//"), !name.contains("\\"), !name.contains("*"),
                      !name.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                      name.hasSuffix("/") || name.lowercased().hasSuffix(".md") else { throw invalid }
                name = name.lowercased()
            }
            rules.append((access, name))
        }
    }

    func access(_ note: Note) -> Access {
        let path = note.relativePath.lowercased()
        let result = rules.last { _, target in
            target == "*" || target == "id:" + note.id || target == path || (target.hasSuffix("/") && path.hasPrefix(target))
        }?.0 ?? (restricted ? .hide : .write)
        return result == .write && !writable ? .read : result
    }
}

// A body replacement must not change metadata, including reviving obsolete
// personal statements by recreating their missing (or previously ambiguous) text.
func validateAssistantBody(_ body: String, original: ParsedNote?) throws {
    guard !hasKnowledgeHeader(body), noteContent(body, path: "", header: "").body == body else {
        throw VaultError(code: "INVALID_PARAMS", message: "助手正文不能包含文件头或隐藏标题。")
    }
    struct Mark: Decodable { let kind, quote: String }
    guard let original, let raw = original.frontmatter["mc_origins"]?.scalar?.string,
          let marks = try? JSONDecoder().decode([Mark].self, from: Data(raw.utf8)) else { return }
    let personal = Set(marks.filter { ["decision", "experience", "opinion"].contains($0.kind) }.map(\.quote))
    guard !personal.isEmpty else { return }
    func unique(_ text: String) -> Set<String> {
        var seen = Set<String>(), repeated = Set<String>()
        for line in text.split(whereSeparator: \.isNewline) {
            let quote = line.trimmingCharacters(in: .whitespaces)
            if personal.contains(quote), !seen.insert(quote).inserted { repeated.insert(quote) }
        }
        return seen.subtracting(repeated)
    }
    guard unique(body).isSubset(of: unique(original.note.body)) else {
        throw VaultError(code: "INVALID_PARAMS", message: "此修改会重新启用待复核的本人标注，请先在原文核对。")
    }
}

struct KnowledgeRow: Encodable {
    let id: String
    let title: String?
    let relativePath, sourceUrl, contentHash, createdAt, updatedAt: String
    let tags: [String]
    let access: String
    var fields: [String: PropertyValue] = [:]
    var types: [String: String] = [:]
    let body: String?
    let propertiesReadOnly: Bool

    init(_ note: Note, properties: NoteProperties?, policy: MCPPolicy?, includeBody: Bool) {
        id = note.id; title = note.title
        relativePath = note.relativePath; sourceUrl = note.sourceUrl; contentHash = note.contentHash
        createdAt = note.createdAt; updatedAt = note.updatedAt; tags = note.tags
        access = policy?.access(note).rawValue ?? "write"
        body = includeBody ? note.body : nil
        propertiesReadOnly = properties?.writable != true
        for property in properties?.properties ?? [] {
            types[property.name] = property.type
            guard property.type != "unsupported" else { continue }
            // Paragraph annotations contain verbatim quotations. Keep the key
            // discoverable, but never copy quotations into metadata-only pages.
            if includeBody || property.name != "mc_origins" { fields[property.name] = property.value }
        }
    }

    func values(_ key: String) -> [String] {
        switch fields[key] {
        case .text(let text): return [text]
        case .checkbox(let checked): return [String(checked)]
        case .list(let values): return values
        case nil: return []
        }
    }
}

struct KnowledgeQuery: Codable {
    var ids: [String]?
    var fields: [String: String]?
    var sortBy: String?
    var descending: Bool?
    var includeBody: Bool?
    var cursor: String?
    var limit: Int?
}

// A compact, scoped snapshot. A continuation is valid only for the same
// projection. Offset alone is never used to continue across a changed scan.
struct KnowledgePage: Encodable {
    var notes: [KnowledgeRow]
    let coverage: Coverage
    let snapshot: String
    var nextCursor: String?
    var unavailable: [String] = []

    static func read(_ query: KnowledgeQuery, rows: [KnowledgeRow], coverage: Coverage, scope: String) throws -> Self {
        var filter = query
        filter.cursor = nil
        let limit = query.limit ?? 50
        guard (1...100).contains(limit) else { throw VaultError(code: "INVALID_PARAMS", message: "每页 1 到 100 条。") }
        let keys = rows.map { [$0.id, $0.contentHash, $0.relativePath, $0.updatedAt] }
        let stamp = sha256(try MemoCardCore.encode(keys) + MemoCardCore.encode(filter) + Data("\(scope)/\(coverage.complete)".utf8))
        if let ids = query.ids {
            guard (1...50).contains(ids.count) else { throw VaultError(code: "INVALID_PARAMS", message: "每批 1 到 50 条。") }
            let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            return Self(notes: ids.compactMap { byID[$0] }, coverage: coverage, snapshot: stamp,
                        unavailable: ids.filter { byID[$0] == nil })
        }
        var result = rows.filter { row in
            (query.fields ?? [:]).allSatisfy { key, value in row.values(key).contains(value) }
        }
        if let key = query.sortBy {
            result.sort {
                let a = $0.values(key).first ?? "", b = $1.values(key).first ?? ""
                if a == b { return $0.id < $1.id }
                if a.isEmpty || b.isEmpty { return b.isEmpty }
                return query.descending == true ? a > b : a < b
            }
        }
        var offset = 0
        if let cursor = query.cursor {
            let parts = cursor.split(separator: ":")
            guard parts.count == 2, parts[0] == stamp, let index = Int(parts[1]), result.indices.contains(index) else { throw staleKnowledgeCursor }
            offset = index
        }
        var page = Self(notes: [], coverage: coverage, snapshot: stamp)
        var size = 0
        for row in result.dropFirst(offset).prefix(limit) {
            size += try MemoCardCore.encode(row).count
            if !page.notes.isEmpty && size > 1_500_000 { break }
            page.notes.append(row)
        }
        let end = offset + page.notes.count
        if end < result.count { page.nextCursor = "\(stamp):\(end)" }
        return page
    }
}

let staleKnowledgeCursor = VaultError(code: "STALE_CURSOR", message: "读取范围、版本或服务已变化，请清空该库的本地副本并从头读取。")

// Only hashes and object identifiers are retained. A missing file is reported
// only after a complete scan. Never advance a checkpoint on partial coverage.
struct ChangeLog {
    struct Entry: Encodable {
        let id, kind: String
        var contentHash: String?
    }
    struct Page: Encodable {
        let changes: [Entry]
        let coverage: Coverage
        let nextCursor: String?
        let checkpoint: String?
    }
    private struct State {
        let token: String
        let scope: String
        let versions: [String: String]
        let removed: Set<String>
    }
    private var states: [State] = []

    mutating func page(_ params: Data, notes: [Note], coverage: Coverage, scope: String) throws -> Page {
        struct Request: Decodable { var cursor: String?; var limit: Int? }
        let request = try decode(Request.self, params)
        let limit = request.limit ?? 50
        guard (1...100).contains(limit) else { throw VaultError(code: "INVALID_PARAMS", message: "每页 1 到 100 条。") }
        let parts = request.cursor?.components(separatedBy: ":") ?? ["start"]
        guard parts.count == 1 || parts.count == 4 else { throw staleKnowledgeCursor }
        let before = states.first { $0.scope == scope && $0.token == parts[0] }
        guard before != nil || parts[0] == "start" else { throw staleKnowledgeCursor }
        guard coverage.complete else { return Page(changes: [], coverage: coverage, nextCursor: nil, checkpoint: nil) }
        let previous = before?.versions ?? [:]
        let paths = notes.map(\.relativePath)
        let byPath = Dictionary(uniqueKeysWithValues: notes.map { ($0.relativePath, $0) })
        var dependencies: [String: [String]] = [:]
        for note in notes where note.body.contains("[") {
            _ = rewriteNoteLinks(note.body, sourcePath: note.relativePath, paths: paths, renames: [:]) { matches in
                for path in matches {
                    guard let target = byPath[path] else { continue }
                    // Both the source and the destination can change the rendered
                    // passage even when the other file has not been touched.
                    dependencies[note.id, default: []].append(target.id + target.contentHash + path)
                    dependencies[target.id, default: []].append(note.id + note.contentHash + note.relativePath)
                }
            }
        }
        var versions: [String: String] = [:]
        var changes: [Entry] = []
        for note in notes {
            let fingerprint = sha256(try encode([note.contentHash, note.relativePath, note.updatedAt] + (dependencies[note.id] ?? []).sorted()))
            versions[note.id] = fingerprint
            if previous[note.id] != fingerprint {
                let kind = previous[note.id] != nil ? "modified" : before?.removed.contains(note.id) == true ? "restored" : "added"
                changes.append(Entry(id: note.id, kind: kind, contentHash: note.contentHash))
            }
        }
        var removed = before?.removed ?? []
        removed.subtract(versions.keys)
        for id in previous.keys where versions[id] == nil {
            removed.insert(id)
            changes.append(Entry(id: id, kind: "removed"))
        }
        changes.sort { $0.id < $1.id }
        let token: String
        if let known = states.last(where: { $0.scope == scope && $0.versions == versions && $0.removed == removed }) {
            token = known.token
        } else {
            token = UUID().uuidString
            states.append(State(token: token, scope: scope, versions: versions, removed: removed))
            if states.count > 24 { states.removeFirst() }
        }
        var start = 0
        if parts.count == 4 {
            guard parts[1] == token, Int(parts[2]) == limit, let offset = Int(parts[3]), changes.indices.contains(offset) else { throw staleKnowledgeCursor }
            start = offset
        }
        let page = Array(changes.dropFirst(start).prefix(limit))
        let end = start + page.count
        let next = end < changes.count ? "\(parts[0]):\(token):\(limit):\(end)" : nil
        return Page(changes: page, coverage: coverage, nextCursor: next, checkpoint: next == nil ? token : nil)
    }
}
