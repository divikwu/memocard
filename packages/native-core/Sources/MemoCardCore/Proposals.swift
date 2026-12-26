import Foundation

struct ProposalSource: Codable, Equatable {
    let id, baseHash: String
}

struct ProposalInput: Codable, Equatable {
    let id, kind, title, reason, sample, nextStep: String
    let sources: [ProposalSource]
    var round: String?
}

struct Proposal: Codable {
    let input: ProposalInput
    let createdAt: String
    var revision = UUID().uuidString.lowercased()
    var state = "pending"
    var draftId, projectId, workId, revisitAt, condition, decision, ignoredRound: String?
    var appliedHash: String?
}

struct ProposalReview: Decodable {
    let id, revision, action: String
    var confirm, remember: Bool?
    var body, targetId, targetHash, revisitAt, condition, decision: String?
}

struct ProposalInbox {
    struct Listing: Encodable { let items: [Proposal]; let coverage: Coverage; let nextCursor: String? }

    func list(_ params: Data, items: [Proposal], coverage: Coverage, scope: String) throws -> Listing {
        struct Query: Decodable { let cursor, round: String? }
        let query = try decode(Query.self, params)
        let eligible = items.filter { visible($0) && (query.round == nil || $0.ignoredRound != query.round) }
        let stamp = sha256(try encode(eligible.map(\.revision) + [scope, query.round ?? ""]))
        var index = 0
        if let cursor = query.cursor {
            let parts = cursor.components(separatedBy: ":")
            guard parts.count == 2, parts[0] == stamp, let offset = Int(parts[1]), eligible.indices.contains(offset) else { throw staleKnowledgeCursor }
            index = offset
        }
        var size = 0, page: [Proposal] = []
        for item in eligible.dropFirst(index).prefix(50) {
            size += try encode(item).count
            if !page.isEmpty && size > 1_500_000 { break }
            page.append(item)
        }
        let end = index + page.count
        return Listing(items: page, coverage: coverage, nextCursor: end < eligible.count ? stamp + ":" + String(end) : nil)
    }
    let file: URL
    let notes: [String: Note]
    let policy: MCPPolicy?

    func load() throws -> [Proposal] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try decode([Proposal].self, Data(contentsOf: file))
    }

    func checkedData(_ items: [Proposal], reserving bytes: Int = 0) throws -> Data {
        let data = try encode(items)
        guard data.count + bytes <= 16 * 1024 * 1024 else {
            throw VaultError(code: "STORE_UNAVAILABLE", message: "本机提案存储已满，请保留已有记录。")
        }
        return data
    }

    func save(_ items: [Proposal]) throws {
        try checkedData(items).write(to: file, options: .atomic)
    }

    func visible(_ row: Proposal) -> Bool {
        let ids = row.input.sources.map(\.id) + [row.workId, row.projectId].compactMap { $0 }
        return ids.allSatisfy { notes[$0] != nil }
    }

    func fresh(_ input: ProposalInput) -> Bool {
        input.sources.allSatisfy { notes[$0.id]?.contentHash == $0.baseHash }
    }

    func submit(_ input: ProposalInput, original: ParsedNote?) throws -> Proposal {
        guard let policy, policy.writable, (1...8).contains(input.sources.count),
              let first = input.sources.first, let target = notes[first.id], policy.access(target) == .write else {
            throw VaultError(code: "WRITE_DISABLED", message: "未授权提交提案。")
        }
        guard try canonicalID(input.id) == input.id, ["edit", "idea"].contains(input.kind),
              (input.kind != "edit" || input.sources.count == 1),
              Set(input.sources.map(\.id)).count == input.sources.count, (input.round?.utf8.count ?? 0) <= 128,
              [input.title, input.reason, input.nextStep].allSatisfy({ !$0.isEmpty && $0.utf8.count <= 4096 }),
              !input.sample.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, input.sample.utf8.count <= 256 * 1024,
              input.kind != "edit" || !hasKnowledgeHeader(input.sample) else {
            throw VaultError(code: "INVALID_PARAMS", message: "提案内容无效。")
        }
        guard fresh(input) else { throw Self.conflict }
        if input.kind == "edit" { try validateAssistantBody(input.sample, original: original) }
        var items = try load()
        if let existing = items.first(where: { $0.input.id == input.id }) {
            guard existing.input == input && visible(existing) else { throw Self.conflict }
            return existing
        }
        // Retries cannot create a competing thread for the same proposal.
        if let index = items.firstIndex(where: {
            $0.input.kind == input.kind && $0.input.title == input.title &&
                Set($0.input.sources.map(\.id)) == Set(input.sources.map(\.id)) && !["dismissed", "superseded"].contains($0.state)
        }) {
            let old = items[index]
            // Only an unreviewed proposal whose source changed may be replaced.
            // Preserve the old record and invalidate any outstanding review.
            guard old.state == "pending", old.ignoredRound == nil, !fresh(old.input) else { throw Self.conflict }
            items[index].state = "superseded"
            items[index].revision = UUID().uuidString.lowercased()
        }
        let row = Proposal(input: input, createdAt: timestamp())
        items.insert(row, at: 0)
        try save(items)
        return row
    }

    static let conflict = VaultError(code: "HASH_CONFLICT", message: "提案或原文已变化，请重新核对。")
}
