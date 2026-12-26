import XCTest
@testable import MemoCardCore

extension VaultStoreTests {
    func testKnowledgeLegacyHeaderOnBodySaveAndRename() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let date = "2026-09-28T04:00:00Z"
        let header = "---\r\nid: \(id)\r\ncreatedAt: \"\(date)\"\r\nupdatedAt: \"\(date)\" # date\r\ntags: [old]\r\nforeign: {large: 90071992547409931234} # keep\r\nnested:\r\n  updatedAt: original\r\n---\r\n"
        let original = Data((header + "正文").utf8)
        try original.write(to: vault.appendingPathComponent("notes/旧稿.md"))
        var hash = sha256(original)
        for title in ["旧稿", "移动后"] {
            let body = "新正文 ![[old.png]]"
            let note = try await call(core, "saveNote", ["id": id, "body": body, "tags": [], "baseHash": hash, "title": title])
            let data = try Data(contentsOf: vault.appendingPathComponent("notes/\(title).md"))
            let updated = try XCTUnwrap(note["updatedAt"] as? String)
            XCTAssertEqual(String(decoding: data, as: UTF8.self).replacingOccurrences(of: updated, with: date), header + body)
            hash = sha256(data)
        }
    }

    func testKnowledgeHistoryPreservesBytesAndRequiresReview() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let first = try await save(core, id: id, body: "最初 ![[海岸.png]]")
        let url = vault.appendingPathComponent(first["relativePath"] as! String)
        let initial = try Data(contentsOf: url)
        let next = try await save(core, id: id, body: "修订", hash: first["contentHash"] as? String)
        let history = try await call(core, "listHistory", ["id": id])
        let version = try XCTUnwrap((history["versions"] as? [[String: Any]])?.first)
        XCTAssertEqual(version["source"] as? String, "editor")
        XCTAssertNil(version["original"])
        var request: [String: Any] = ["id": id, "version": version["version"]!, "baseHash": next["contentHash"]!]
        let diff = try await call(core, "getRevision", request)
        XCTAssertEqual(diff["before"] as? String, String(decoding: initial, as: UTF8.self))
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "restoreRevision", request) }
        request["confirm"] = true
        var latest = try await call(core, "restoreRevision", request)
        XCTAssertEqual(try Data(contentsOf: url), initial)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "restoreRevision", request) }
        for i in 0..<21 {
            latest = try await save(core, id: id, body: "修订 \(i)", hash: latest["contentHash"] as? String)
        }
        let bounded = try await call(core, "listHistory", ["id": id])
        XCTAssertEqual((bounded["versions"] as? [[String: Any]])?.count, 20)
    }

    func testKnowledgePolicyAndPartialCoverage() throws {
        XCTAssertFalse(hasKnowledgeHeader("---\n横线后的正文"))
        XCTAssertTrue(hasKnowledgeHeader("\u{FEFF}---\r\nmc_origins: injected\r\n---\r\n原文"))
        XCTAssertThrowsError(try MCPPolicy(rules: "write ../\nfield mc_origins", writable: true))
        XCTAssertThrowsError(try MCPPolicy(rules: "field mc_origins", writable: true))
        var log = ChangeLog()
        let coverage = Coverage(complete: false, indexed: 0, pending: 1, issues: 0, indexedAt: nil)
        let page = try log.page(Data("{}".utf8), notes: [], coverage: coverage, scope: "test")
        XCTAssertNil(page.checkpoint)
        XCTAssertTrue(page.changes.isEmpty)
    }

    func testKnowledgeAccessPrecedenceAndReadOnlyCeiling() throws {
        let id = UUID().uuidString.lowercased()
        let note = Note(title: nil, id: id, body: "read *\nwrite *\nfield mc_project", tags: [], createdAt: timestamp(),
                        updatedAt: timestamp(), deletedAt: nil, contentHash: "", relativePath: "私人/旧稿.md", sourceUrl: "")
        let source = "hide *\nwrite id:" + id + "\nfield mc_project"
        XCTAssertEqual(try MCPPolicy(rules: source, writable: false).access(note), .read)
        XCTAssertEqual(try MCPPolicy(rules: source, writable: true).access(note), .write)
        XCTAssertEqual(try MCPPolicy(rules: source + "\nhide " + note.relativePath, writable: true).access(note), .hide)
        XCTAssertEqual(try MCPPolicy(rules: "read team/", writable: true).access(note), .hide)
        XCTAssertTrue(try MCPPolicy(rules: "", writable: true).allowedFields.isEmpty)
        XCTAssertFalse(try MCPPolicy(rules: "write 旧稿.md\nread 旧稿.md\nfield mc_project", writable: true).canPatch)
        XCTAssertFalse(try MCPPolicy(rules: "write 个人/旧稿.md\nhide 个人/", writable: true).permitsNoteWrites)
        XCTAssertTrue(try MCPPolicy(rules: "write 个人/\nhide 个人/旧稿.md", writable: true).permitsNoteWrites)
    }
}
