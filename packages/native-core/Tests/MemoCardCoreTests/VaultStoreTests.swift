import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import MemoCardCore

final class VaultStoreTests: XCTestCase {
    func testEditableTagSpansKeepSourceOffsetsAndIncompleteTags() {
        let body = "✏️ #记录/设计 (#记录/设计) #工作/ # #123 C#\n" +
            "# 标题\n` #行内 ` [链接](url/#片段)\n```\n#代码\n```"
        let spans = editableInlineTags(in: body)
        XCTAssertEqual(spans.map { (body as NSString).substring(with: $0.range) },
                       ["#记录/设计", "#记录/设计", "#工作/", "#", "#123", "#"])
        XCTAssertEqual(spans.compactMap(\.name), ["记录/设计", "记录/设计"])
        XCTAssertEqual(Set(spans.compactMap(\.name)), Set(inlineTags(body)))
    }

    func testMCPCreateAndUpdatePreserveMetadataAndRejectStaleOrMissingVersions() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let created = try await call(core, "createNote", ["id": id, "title": "MCP 新笔记", "body": "初稿 #work"])
        XCTAssertEqual(created["id"] as? String, id)
        XCTAssertEqual(created["body"] as? String, "初稿 #work")
        let path = vault.appendingPathComponent(created["relativePath"] as! String)
        var source = try String(contentsOf: path, encoding: .utf8)
        source = source.replacingOccurrences(of: "---\n", with: "---\ncustom: preserve-me\ntags: [frontmatter]\n", range: source.range(of: "---\n"))
        try Data(source.utf8).write(to: path)
        let current = try await call(core, "getNote", ["id": id])
        let updated = try await call(core, "updateNote", ["id": id, "body": "修改后 #ideas", "baseHash": current["contentHash"]!])
        XCTAssertEqual(updated["body"] as? String, "修改后 #ideas")
        XCTAssertEqual(updated["createdAt"] as? String, created["createdAt"] as? String)
        XCTAssertEqual(updated["relativePath"] as? String, created["relativePath"] as? String)
        XCTAssertTrue(try String(contentsOf: path, encoding: .utf8).contains("custom: preserve-me"))
        XCTAssertEqual(Set(updated["tags"] as! [String]), Set(["frontmatter", "ideas"]))
        let before = try Data(contentsOf: path)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNote", ["id": id, "title": "Stale rename", "body": "stale", "baseHash": current["contentHash"]!]) }
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "updateNote", ["id": id, "body": "missing hash"]) }
        await expectCode("INVALID_ARGUMENT") { _ = try await self.call(core, "updateNote", ["id": id, "body": "empty hash", "baseHash": ""]) }
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "createNote", ["id": id, "body": "must not overwrite"]) }
        XCTAssertEqual(try Data(contentsOf: path), before)
        let renamed = try await call(core, "updateNote", ["id": id, "title": "MCP 改名", "body": "新正文", "baseHash": updated["contentHash"]!])
        XCTAssertNotEqual(renamed["relativePath"] as? String, created["relativePath"] as? String)
        let missing = UUID().uuidString.lowercased()
        await expectCode("NOTE_NOT_FOUND") { _ = try await self.call(core, "updateNote", ["id": missing, "body": "no resurrection", "baseHash": updated["contentHash"]!]) }
        _ = try await call(core, "deleteNote", ["id": id, "baseHash": renamed["contentHash"]!])
        await expectCode("NOTE_NOT_FOUND") { _ = try await self.call(core, "updateNote", ["id": id, "body": "deleted", "baseHash": renamed["contentHash"]!]) }
        let generated = try await call(core, "createNote", ["body": "Generated ID"])
        XCTAssertNotNil(UUID(uuidString: generated["id"] as! String))
    }

    func testMCPWritesUseTheObsidianSavePathAndPreserveFrontmatter() async throws {
        let path = vault.appendingPathComponent("Existing.md")
        try Data("---\ncustom: keep\ntags: [existing]\n---\nOriginal".utf8).write(to: path)
        let core = try await store(create: false)
        let original = (try await call(core, "queryNotes")["notes"] as! [[String: Any]])[0]
        let saved = try await call(core, "updateNote", ["id": original["id"]!, "body": "Edited #inline", "baseHash": original["contentHash"]!])
        XCTAssertEqual(saved["relativePath"] as? String, "Existing.md")
        XCTAssertEqual(Set(saved["tags"] as! [String]), Set(["existing", "inline"]))
        XCTAssertTrue(try String(contentsOf: path, encoding: .utf8).contains("custom: keep"))
        let id = UUID().uuidString.lowercased()
        let created = try await call(core, "createNote", ["id": id, "title": "New Markdown", "body": "Created"])
        XCTAssertEqual(created["relativePath"] as? String, "New Markdown.md")
        let read = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(read["contentHash"] as? String, created["contentHash"] as? String)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "createNote", ["id": id, "body": "duplicate"]) }
    }

    func testCaptureOperationsRejectAnotherVaultOrDirectoryBindingBeforeMutation() async throws {
        let core = try await store()
        for operation in ["listTags", "queryNotes", "getNoteProperties", "updateNoteProperty", "getNote", "createNote", "updateNote", "saveNote", "saveDraft", "deleteDraft", "deleteNote", "getTrash", "getTrashedNote", "restoreNote", "permanentlyDeleteNote", "importAttachment"] {
            await expectCode("VAULT_CHANGED") { _ = try await self.call(core, operation, ["vaultId": "other-vault"]) }
            await expectCode("UNAUTHORIZED") { _ = try await self.call(core, operation, ["vaultBinding": UUID().uuidString.lowercased()]) }
        }
        let notes = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertTrue(notes.isEmpty)
        XCTAssertTrue(drafts.isEmpty)
    }

    func testTagPreferencesAreSharedAcrossIndependentClientsAndDetectConflicts() async throws {
        let core = try await store()
        let initial = try await call(core, "getTagPreferences")
        XCTAssertEqual(initial["initialized"] as? Bool, false)
        let groups: [[String: Any]] = [
            ["id":"a", "name":"收藏", "tags":["area/coffee"], "icon":"🌱", "description":"收藏的阅读笔记", "color":"purple"],
            ["id":"b", "name":"饮品", "tags":["area/coffee"]]
        ]
        let saved = try await call(core, "setTagPreferences", ["pinned":["area/coffee"], "icons":["area/coffee":"☕", "area/ai":"🧑🏽‍💻"], "groups":groups, "labels":["brewing":"冲煮笔记"], "baseHash":initial["contentHash"]!])
        let other = try VaultStore(localDataURL: temporary.appendingPathComponent("independent-tag-client"))
        try await other.open(url: vault, create: false)
        let loaded = try await call(other, "getTagPreferences")
        XCTAssertEqual(loaded["pinned"] as? [String], ["area/coffee"])
        XCTAssertEqual(loaded["icons"] as? [String:String], ["area/coffee":"☕", "area/ai":"🧑🏽‍💻"])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(other, "setTagPreferences", ["pinned":[], "icons":[:], "baseHash":initial["contentHash"]!]) }
        _ = try await call(other, "setTagPreferences", ["pinned":[], "icons":[:], "baseHash":saved["contentHash"]!])
        let empty = try await call(core, "getTagPreferences")
        XCTAssertEqual(empty["initialized"] as? Bool, true)
        XCTAssertEqual(empty["pinned"] as? [String], [])
        XCTAssertEqual(empty["labels"] as? [String: String], ["brewing":"冲煮笔记"])
        let indexed = try await call(other, "listTags", ["flat":true])
        let tags = try XCTUnwrap(indexed["tags"] as? [[String: Any]])
        XCTAssertEqual(tags.first { $0["name"] as? String == "brewing" }?["count"] as? Int, 0)
        let savedGroups = try XCTUnwrap(empty["groups"] as? [[String: Any]])
        XCTAssertEqual(savedGroups.compactMap { $0["name"] as? String }, ["收藏", "饮品"])
        XCTAssertEqual(savedGroups.compactMap { $0["icon"] as? String }, ["🌱"])
        XCTAssertEqual(savedGroups.compactMap { $0["description"] as? String }, ["收藏的阅读笔记"])
        XCTAssertEqual(savedGroups.compactMap { $0["color"] as? String }, ["purple"])
        XCTAssertEqual(savedGroups.compactMap { $0["tags"] as? [String] }, [["area/coffee"], ["area/coffee"]])
        await expectCode("VAULT_CHANGED") { _ = try await self.call(core, "getTagPreferences", ["vaultId":"wrong-vault"]) }
    }

    func testTagPreferencesRejectInvalidAndCorruptSettingsWithoutOverwriting() async throws {
        let core = try await store()
        let initial = try await call(core, "getTagPreferences")
        for input: [String:Any] in [["pinned":["area\ncoffee"], "icons":[:]], ["pinned":["AREA/COFFEE"], "icons":[:]], ["pinned":[], "icons":["area/coffee":String(repeating:"x",count:33)]]] {
            var params = input; params["baseHash"] = initial["contentHash"]!
            await expectCode("INVALID_TAG_PREFERENCES") { _ = try await self.call(core,"setTagPreferences",params) }
        }
        let path = vault.appendingPathComponent(".memocard/tag-preferences.json")
        try Data("{broken".utf8).write(to:path)
        await expectCode("INVALID_TAG_PREFERENCES") { _ = try await self.call(core,"getTagPreferences") }
        await expectCode("INVALID_TAG_PREFERENCES") { _ = try await self.call(core,"setTagPreferences",["pinned":[],"icons":[:],"baseHash":initial["contentHash"]!]) }
        XCTAssertEqual(try String(contentsOf:path,encoding:.utf8),"{broken")
    }

    func testTagPreferencesRecoverAnEmptyFileFromAnInterruptedBrowserWrite() async throws {
        let core = try await store()
        try Data().write(to: vault.appendingPathComponent(".memocard/tag-preferences.json"))
        let initial = try await call(core, "getTagPreferences")
        XCTAssertEqual(initial["initialized"] as? Bool, false)
        let saved = try await call(core, "setTagPreferences", ["pinned":["work"], "icons":[:], "baseHash":initial["contentHash"]!])
        XCTAssertEqual(saved["pinned"] as? [String], ["work"])
        XCTAssertEqual(saved["initialized"] as? Bool, true)
    }

    func testMarkdownPinsAreSharedAcrossLocalIdentitiesAndFollowTransactionalRenames() async throws {
        let source = vault.appendingPathComponent("Original.md")
        try Data("Body".utf8).write(to: source)
        let core = try await store(create: false)
        let note = (try await call(core, "queryNotes")["notes"] as! [[String: Any]])[0]
        let initial = try await call(core, "getNotePins")
        let pinned = try await call(core, "setNotePinned", ["id": note["id"]!, "pinned": true, "baseHash": initial["contentHash"]!])
        let other = try VaultStore(localDataURL: temporary.appendingPathComponent("other-local"))
        try await other.open(url: vault, create: false)
        let otherNote = (try await call(other, "queryNotes")["notes"] as! [[String: Any]])[0]
        XCTAssertNotEqual(note["id"] as? String, otherNote["id"] as? String)
        let state = try await call(other, "getNotePins")
        XCTAssertEqual((state["pins"] as? [String: String])?[otherNote["id"] as! String], (pinned["pins"] as? [String: String])?[note["id"] as! String])
        let renamed = try await call(other, "saveNote", ["id": otherNote["id"]!, "title": "Renamed", "body": "Edited", "tags": [], "baseHash": otherNote["contentHash"]!])
        let fresh = try VaultStore(localDataURL: temporary.appendingPathComponent("fresh-local"))
        try await fresh.open(url: vault, create: false)
        let list = try await call(fresh, "queryNotes", ["pinned": true, "sort": "pinnedAt"])["notes"] as! [[String: Any]]
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?["relativePath"] as? String, renamed["relativePath"] as? String)
        XCTAssertEqual(list.first?["body"] as? String, "Edited")
        let metadata = try String(contentsOf: vault.appendingPathComponent(".memocard/pins.json"), encoding: .utf8)
        XCTAssertTrue(metadata.contains("path:Renamed.md"))
        XCTAssertFalse(metadata.contains("path:Original.md"))
    }

    func testNotePinsPersistWithoutChangingSourcesAndRejectStaleWrites() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        let path = try writeNote(id: id)
        _ = try writeNote(id: other)
        let original = try Data(contentsOf: path)
        let modified = try path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let initial = try await call(core, "getNotePins")
        let pinned = try await call(core, "setNotePinned", ["id": id, "pinned": true, "baseHash": initial["contentHash"]!])
        let again = try await call(core, "setNotePinned", ["id": id, "pinned": true, "baseHash": pinned["contentHash"]!])
        XCTAssertEqual(again["contentHash"] as? String, pinned["contentHash"] as? String)
        XCTAssertEqual(try Data(contentsOf: path), original)
        XCTAssertEqual(try path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified)
        let reopened = try await store(create: false)
        let restored = try await call(reopened, "getNotePins")
        XCTAssertEqual(restored["pins"] as? [String: String], pinned["pins"] as? [String: String])
        let list = try await call(reopened, "queryNotes", ["pinned": true, "sort": "pinnedAt"])["notes"] as! [[String: Any]]
        XCTAssertEqual(list.compactMap { $0["id"] as? String }, [id])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "setNotePinned", ["id": other, "pinned": true, "baseHash": initial["contentHash"]!]) }
        _ = try await call(core, "setNotePinned", ["id": id, "pinned": false, "baseHash": pinned["contentHash"]!])
        let empty = try await call(core, "queryNotes", ["pinned": true])["notes"] as! [[String: Any]]
        XCTAssertTrue(empty.isEmpty)
        let config = vault.appendingPathComponent(".memocard/pins.json")
        try Data("{broken".utf8).write(to: config)
        await expectCode("INVALID_PINS") { _ = try await self.call(core, "setNotePinned", ["id": id, "pinned": true, "baseHash": pinned["contentHash"]!]) }
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "{broken")
    }

    func testUpdatedAndPinnedQueriesUseStablePaginationAcrossTheWholeVault() async throws {
        let core = try await store()
        let old = "11111111-1111-4111-8111-111111111111", newer = "11111111-1111-4111-8111-111111111112"
        let path = try writeNote(id: old, date: "2026-09-01T09:00:00Z")
        let original = try String(contentsOf: path, encoding: .utf8)
        try Data(original.replacingOccurrences(of: "updatedAt: \"2026-09-01T09:00:00Z\"", with: "updatedAt: \"2026-10-14T09:00:00Z\"").utf8).write(to: path)
        _ = try writeNote(id: newer, date: "2026-10-13T09:00:00Z")
        let first = try await call(core, "queryNotes", ["sort": "updatedAt", "limit": 1])
        XCTAssertEqual((first["notes"] as! [[String: Any]])[0]["id"] as? String, old)
        let second = try await call(core, "queryNotes", ["sort": "updatedAt", "limit": 1, "cursor": first["nextCursor"]!])
        XCTAssertEqual((second["notes"] as! [[String: Any]])[0]["id"] as? String, newer)
        await expectCode("CURSOR_QUERY_MISMATCH") { _ = try await self.call(core, "queryNotes", ["limit": 1, "cursor": first["nextCursor"]!]) }
        let config = vault.appendingPathComponent(".memocard/pins.json")
        try encode([old: "2026-10-14T10:00:00Z", newer: "2026-10-14T10:00:00Z"]).write(to: config)
        let pinned = try await call(core, "queryNotes", ["sort": "pinnedAt", "pinned": true, "limit": 1])
        XCTAssertEqual((pinned["notes"] as! [[String: Any]])[0]["id"] as? String, old)
        let next = try await call(core, "queryNotes", ["sort": "pinnedAt", "pinned": true, "limit": 1, "cursor": pinned["nextCursor"]!])
        XCTAssertEqual((next["notes"] as! [[String: Any]])[0]["id"] as? String, newer)
        let state = try await call(core, "getNotePins")
        _ = try await call(core, "setNotePinned", ["id": old, "pinned": false, "baseHash": state["contentHash"]!])
        await expectCode("STALE_CURSOR") { _ = try await self.call(core, "queryNotes", ["sort": "pinnedAt", "pinned": true, "limit": 1, "cursor": pinned["nextCursor"]!]) }
    }

    func testBackgroundStatusReturnsBeforeReadingSourcesAndDraftsRemainAvailable() async throws {
        let core = try await store()
        for _ in 0..<200 { _ = try writeNote(id: UUID().uuidString.lowercased()) }
        let status = try await call(core, "getStatus", ["background": true])
        let progress = try XCTUnwrap(status["indexing"] as? [String: Any])
        XCTAssertEqual(progress["phase"] as? String, "reading")
        XCTAssertTrue(progress["total"] is NSNull)
        XCTAssertEqual((status["coverage"] as? [String: Any])?["complete"] as? Bool, false)
        let id = UUID().uuidString.lowercased()
        _ = try await call(core, "saveDraft", ["id": id, "body": "Typed during indexing", "tags": []])
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.first?["body"] as? String, "Typed during indexing")
        await core.close()
    }

    func testHomeIndexScopeSurvivesReopenAndBackgroundScanReconcilesSourceChanges() async throws {
        let first = try await store()
        let originalBinding = UUID()
        try await first.open(url: vault, create: false, binding: originalBinding)
        let scope = try await first.homeIndexScope(expectedBinding: originalBinding)
        let modified = UUID().uuidString.lowercased()
        let removed = UUID().uuidString.lowercased()
        _ = try writeNote(id: modified, body: "Before")
        let removedURL = try writeNote(id: removed)
        let before = try await call(first, "getStatus")
        let vaultID = try XCTUnwrap(before["vaultId"] as? String)
        await first.close()

        let added = UUID().uuidString.lowercased()
        _ = try writeNote(id: modified, body: "After")
        _ = try writeNote(id: added, date: "2026-09-02T09:00:00Z", body: "Added")
        try FileManager.default.removeItem(at: removedURL)

        let reopened = try VaultStore(localDataURL: local)
        let binding = UUID()
        try await reopened.open(url: vault, create: false, binding: binding, expectedVaultID: vaultID)
        let reopenedScope = try await reopened.homeIndexScope(expectedBinding: binding)
        XCTAssertEqual(reopenedScope, scope)
        let scansBeforeReconciliation = await reopened.scanCount
        XCTAssertEqual(scansBeforeReconciliation, 0)
        let data = try await reopened.reconcileHomeIndex(expectedBinding: binding)
        let status = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((status["coverage"] as? [String: Any])?["complete"] as? Bool, true)
        let page = try await call(reopened, "queryNotes", ["sort": "updatedAt", "includeCardPreview": true])
        let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
        XCTAssertEqual(notes.compactMap { $0["id"] as? String }, [added, modified])
        XCTAssertEqual(notes.compactMap { $0["body"] as? String }, ["Added", "After"])
        let totalScans = await reopened.scanCount
        XCTAssertEqual(totalScans, 1)

        let copy = temporary.appendingPathComponent("copy")
        try FileManager.default.copyItem(at: vault, to: copy)
        let copyBinding = UUID()
        try await reopened.open(url: copy, create: false, binding: copyBinding, expectedVaultID: vaultID)
        let copyScope = try await reopened.homeIndexScope(expectedBinding: copyBinding)
        XCTAssertNotEqual(copyScope, scope)
        await expectCode("UNAUTHORIZED") { _ = try await reopened.homeIndexScope(expectedBinding: binding) }
    }

    func testStartupNoteReadsCurrentFileAndDefersMissingPathsToReconciliation() async throws {
        let core = try await store(create: false)
        let changed = try await save(core, body: "Before")
        let moved = try await save(core, body: "Moving")
        let deleted = try await save(core, body: "Deleting")
        let changedID = try XCTUnwrap(changed["id"] as? String)
        let movedID = try XCTUnwrap(moved["id"] as? String)
        let deletedID = try XCTUnwrap(deleted["id"] as? String)
        await core.close()
        let bytes = Data("---\ncover: ../assets/cover.png # memocard:type=image\n---\nAfter external edit".utf8)
        try Data(#"{"cover":{"type":"image"}}"#.utf8).write(to: vault.appendingPathComponent(propertyDefinitionPath))
        try bytes.write(to: vault.appendingPathComponent(try XCTUnwrap(changed["relativePath"] as? String)))
        try FileManager.default.moveItem(at: vault.appendingPathComponent(try XCTUnwrap(moved["relativePath"] as? String)),
                                         to: vault.appendingPathComponent("Renamed.md"))
        try FileManager.default.removeItem(at: vault.appendingPathComponent(try XCTUnwrap(deleted["relativePath"] as? String)))

        let reopened = try VaultStore(localDataURL: local), binding = UUID()
        try await reopened.open(url: vault, create: false, binding: binding)
        let data = try await reopened.readStartupNote(id: changedID, expectedBinding: binding, includeCardPreview: true)
        let note = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
        XCTAssertEqual(note["id"] as? String, changedID)
        XCTAssertEqual(note["body"] as? String, "After external edit")
        XCTAssertEqual(note["contentHash"] as? String, sha256(bytes))
        XCTAssertEqual((note["cardPreview"] as? [String: Any])?["images"] as? [String], ["../assets/cover.png"])
        for id in [movedID, deletedID] {
            let missing = try await reopened.readStartupNote(id: id, expectedBinding: binding)
            XCTAssertNil(missing)
        }
        await expectCode("UNAUTHORIZED") { _ = try await reopened.readStartupNote(id: changedID, expectedBinding: UUID()) }
        let scans = await reopened.scanCount, reads = await reopened.sourceReadCount
        XCTAssertEqual(scans, 0)
        XCTAssertEqual(reads, 2) // The selected Markdown file and the stored property definitions.
        _ = try await reopened.reconcileHomeIndex(expectedBinding: binding)
        let relocated = try await call(reopened, "getNote", ["id": movedID])
        XCTAssertEqual(relocated["relativePath"] as? String, "Renamed.md")
        await expectCode("NOTE_NOT_FOUND") { _ = try await self.call(reopened, "getNote", ["id": deletedID]) }
        await expectCode("HASH_CONFLICT") {
            _ = try await self.save(reopened, id: changedID, body: "Stale edit", hash: changed["contentHash"] as? String)
        }
        try FileManager.default.moveItem(at: vault.appendingPathComponent("Renamed.md"), to: vault.appendingPathComponent("RENAMED.md"))
        let oldSpelling = try await reopened.readStartupNote(id: movedID, expectedBinding: binding)
        XCTAssertNil(oldSpelling)
    }

    func testStartupPreviewDefersConflictingLibraryPropertyTypes() async throws {
        let core = try await store(create: false)
        try Data("---\ncover: cover.png # memocard:type=image\n---\nPhoto".utf8).write(to: vault.appendingPathComponent("Photo.md"))
        try Data("---\ncover: ordinary text\n---\nText".utf8).write(to: vault.appendingPathComponent("Text.md"))
        let page = try await call(core, "queryNotes")
        let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
        let id = try XCTUnwrap(notes.first { $0["relativePath"] as? String == "Photo.md" }?["id"] as? String)
        await core.close()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let early = try await core.readStartupNote(id: id, expectedBinding: binding, includeCardPreview: true)
        XCTAssertNil(early, "The library's mixed cover types resolve to text once indexing finishes.")
        let current = try await call(core, "getNote", ["id": id, "includeCardPreview": true])
        let preview = try XCTUnwrap(current["cardPreview"] as? [String: Any])
        XCTAssertEqual(preview["images"] as? [String], [])
        XCTAssertEqual(preview["text"] as? String, "cover.png")
    }

    func testIncompleteCompatibleScanKeepsReadableIdentitiesAcrossQueriesAndReopen() async throws {
        let good = vault.appendingPathComponent("Good.md"), bad = vault.appendingPathComponent("Bad.md")
        let original = Data("Readable note #keep".utf8)
        try original.write(to: good)
        try Data("---\ninvalid: [\n---\nBroken frontmatter".utf8).write(to: bad)
        let core = try await store(create: false)
        let first = try await call(core, "queryNotes")
        XCTAssertEqual((first["coverage"] as? [String: Any])?["complete"] as? Bool, false)
        let note = try XCTUnwrap((first["notes"] as? [[String: Any]])?.first)
        let id = try XCTUnwrap(note["id"] as? String)
        for _ in 0..<3 {
            let page = try await call(core, "queryNotes")
            XCTAssertEqual((page["notes"] as? [[String: Any]])?.first?["id"] as? String, id)
            let read = try await call(core, "getNote", ["id": id])
            XCTAssertEqual(read["body"] as? String, "Readable note #keep")
        }
        await expectCode("SCAN_INCOMPLETE") {
            _ = try await self.call(core, "updateNote", ["id": id, "body": "Must remain blocked", "baseHash": note["contentHash"]!])
        }
        XCTAssertEqual(try Data(contentsOf: good), original)
        await core.close()
        let reopened = try await store(create: false)
        let read = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(read["relativePath"] as? String, "Good.md")
        XCTAssertEqual(read["contentHash"] as? String, note["contentHash"] as? String)
        await reopened.close()
    }

    func testIncompleteCompatibleScanRetainsUnknownIdentitiesAndLaterResolvesMoves() async throws {
        let retained = vault.appendingPathComponent("Retained.md"), moved = vault.appendingPathComponent("Moved.md")
        let original = Data("Existing identity".utf8)
        try original.write(to: retained)
        let core = try await store(create: false)
        let initial = try await call(core, "queryNotes")
        let old = try XCTUnwrap((initial["notes"] as? [[String: Any]])?.first)
        let oldID = try XCTUnwrap(old["id"] as? String)
        try Data("---\ninvalid: [\n---\nUnreadable temporarily".utf8).write(to: retained)
        try Data("A new readable source".utf8).write(to: vault.appendingPathComponent("New.md"))
        let incomplete = try await call(core, "queryNotes")
        let newID = try XCTUnwrap((incomplete["notes"] as? [[String: Any]])?.first?["id"] as? String)
        let identityURL = await core.identityURL
        let identities = try JSONDecoder().decode([FileIdentity].self, from: Data(contentsOf: identityURL))
        XCTAssertTrue(identities.contains { $0.id == oldID && $0.path == "Retained.md" })
        XCTAssertTrue(identities.contains { $0.id == newID && $0.path == "New.md" })
        await core.close()
        try original.write(to: retained)
        try FileManager.default.moveItem(at: retained, to: moved)
        let reopened = try await store(create: false)
        let oldRead = try await call(reopened, "getNote", ["id": oldID])
        XCTAssertEqual(oldRead["relativePath"] as? String, "Moved.md")
        let newRead = try await call(reopened, "getNote", ["id": newID])
        XCTAssertEqual(newRead["relativePath"] as? String, "New.md")
        await reopened.close()
    }

    func testIncompleteCompatibleScanDoesNotMoveAnUnreadableSourceIdentityToACopy() async throws {
        for directoryUnavailable in [false, true] {
            let sourceFolder = vault.appendingPathComponent("Unavailable-\(directoryUnavailable)")
            try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
            let original = sourceFolder.appendingPathComponent("Original.md")
            let body = Data("Identical body \(directoryUnavailable)".utf8)
            try body.write(to: original)
            let core = try await store(create: false)
            let before = try await call(core, "queryNotes")
            let old = try XCTUnwrap((before["notes"] as? [[String: Any]])?.first { $0["relativePath"] as? String == "Unavailable-\(directoryUnavailable)/Original.md" })
            let oldID = try XCTUnwrap(old["id"] as? String)
            let blocked = directoryUnavailable ? sourceFolder : original
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: blocked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: directoryUnavailable ? 0o755 : 0o644], ofItemAtPath: blocked.path) }
            let copyPath = "Copy-\(directoryUnavailable).md"
            try body.write(to: vault.appendingPathComponent(copyPath))
            let partial = try await call(core, "queryNotes")
            XCTAssertEqual((partial["coverage"] as? [String: Any])?["complete"] as? Bool, false)
            let copy = try XCTUnwrap((partial["notes"] as? [[String: Any]])?.first { $0["relativePath"] as? String == copyPath })
            let copyID = try XCTUnwrap(copy["id"] as? String)
            XCTAssertNotEqual(copyID, oldID)
            await expectCode("NOTE_UNAVAILABLE") { _ = try await self.call(core, "getNote", ["id": oldID]) }
            try FileManager.default.setAttributes([.posixPermissions: directoryUnavailable ? 0o755 : 0o644], ofItemAtPath: blocked.path)
            await core.close()
            let reopened = try await store(create: false)
            let originalRead = try await call(reopened, "getNote", ["id": oldID])
            XCTAssertEqual(originalRead["relativePath"] as? String, old["relativePath"] as? String)
            let copyRead = try await call(reopened, "getNote", ["id": copyID])
            XCTAssertEqual(copyRead["relativePath"] as? String, copyPath)
            await reopened.close()
        }
    }

    func waitForIndexPhase(_ core: VaultStore, _ phase: String) async throws -> [String: Any] {
        for _ in 0..<5000 {
            let status = try await call(core, "getStatus", ["background": true])
            if (status["indexing"] as? [String: Any])?["phase"] as? String == phase { return status }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("Index phase was not reached: \(phase)")
        return [:]
    }

    func testSourceEditsDuringBackgroundFiltersKeepHashesPropertiesAndReopenConsistent() async throws {
        for shared in [false, true] {
            vault = temporary.appendingPathComponent("background-\(shared)")
            try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            let core = try await store(create: !shared)
            for n in 0..<80 {
                if shared { try Data("---\nsummary: original\n---\nBody \(n)".utf8).write(to: vault.appendingPathComponent("Note-\(n).md")) }
                else { _ = try writeNote(id: UUID().uuidString.lowercased(), extra: "summary: original\n") }
            }
            let original = try Dictionary(uniqueKeysWithValues: FileManager.default.enumerator(at: vault, includingPropertiesForKeys: nil)!.compactMap { item -> (String, Data)? in
                guard let url = item as? URL, url.pathExtension == "md" else { return nil }
                return (url.path, try Data(contentsOf: url))
            })
            let gate = IndexingTestGate()
            await core.setIndexingCheckpoint { phase in if phase == "indexing" { await gate.wait() } }
            _ = try await call(core, "getStatus", ["background": true])
            let status = try await waitForIndexPhase(core, "indexing")
            XCTAssertEqual((status["coverage"] as? [String: Any])?["complete"] as? Bool, true)
            let page = try await call(core, "queryNotes", ["limit": 100])
            var note = (page["notes"] as! [[String: Any]])[0]
            let id = note["id"] as! String, path = note["relativePath"] as! String
            for n in 0..<4 {
                note = try await call(core, "saveNote", ["id": id, "body": "Saved during indexing \(n) [link](https://example.com)", "tags": [], "baseHash": note["contentHash"]!])
                note = try await call(core, "updateNoteProperty", ["id": id, "name": "summary", "type": "text", "value": "Indexed value \(n)", "baseHash": note["contentHash"]!])
                XCTAssertEqual(sha256(try Data(contentsOf: vault.appendingPathComponent(path))), note["contentHash"] as? String)
                let progress = try await call(core, "getStatus", ["background": true])
                XCTAssertEqual((progress["indexing"] as? [String: Any])?["phase"] as? String, "indexing")
            }
            await gate.release()
            await core.setIndexingCheckpoint(nil)
            for _ in 0..<5000 {
                if try await call(core, "getStatus", ["background": true])["indexing"] == nil { break }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let filtered = try await call(core, "queryNotes", ["quickFilter": "links"])
            XCTAssertEqual((filtered["notes"] as! [[String: Any]]).map { $0["id"] as! String }, [id])
            for (file, bytes) in original where URL(fileURLWithPath: file).resolvingSymlinksInPath().path != vault.appendingPathComponent(path).resolvingSymlinksInPath().path { XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), bytes) }
            await core.close()
            let reopened = try VaultStore(localDataURL: local)
            try await reopened.open(url: vault, create: false)
            let actual = try await call(reopened, "getNote", ["id": id])
            XCTAssertEqual(actual["body"] as? String, note["body"] as? String)
            XCTAssertEqual(actual["contentHash"] as? String, note["contentHash"] as? String)
            let properties = try await call(reopened, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
            XCTAssertEqual(properties.first { $0["name"] as? String == "summary" }?["value"] as? String, "Indexed value 3")
            await reopened.close()
        }
    }

    func testValidationQueuesSourceCommitWhileDraftsContinueAndCorruptionStillBlocksIt() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased(), file = try writeNote(id: id)
        let before = try Data(contentsOf: file)
        let bad = vault.appendingPathComponent("notes/bad.md")
        try Data("invalid note".utf8).write(to: bad)
        let gate = IndexingTestGate()
        await core.setIndexingCheckpoint { phase in if phase == "reading" { await gate.wait() } }
        _ = try await call(core, "getStatus", ["background": true])
        let commit = Task { try await self.call(core, "saveNote", ["id": id, "body": "Do not commit", "tags": [], "baseHash": sha256(before)]) }
        for body in ["First draft", "Latest draft"] { _ = try await call(core, "saveDraft", ["id": id, "body": body, "tags": [], "baseHash": sha256(before)]) }
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.first?["body"] as? String, "Latest draft")
        await expectCode("INDEXING") {
            _ = try await self.call(core, "saveNote", ["id": id, "body": "Latest draft", "tags": [], "baseHash": sha256(before), "deferWhileIndexing": true])
        }
        XCTAssertEqual(try Data(contentsOf: file), before)
        await gate.release()
        await expectCode("SCAN_INCOMPLETE") { _ = try await commit.value }
        XCTAssertEqual(try Data(contentsOf: file), before)
        await core.close()
    }

    func testClosingDuringIndexingRejectsQueuedSaveInReplacementVault() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let file = try writeNote(id: id), before = try Data(contentsOf: file)
        let gate = IndexingTestGate(), saveStarted = IndexingTestGate()
        await core.setIndexingCheckpoint { phase in
            if phase == "reading" { await gate.wait() }
            if phase == "waiting" { await saveStarted.release() }
        }
        _ = try await call(core, "getStatus", ["background": true])
        let commit = Task { try await self.call(core, "saveNote", ["id": id, "body": "Old request", "tags": [], "baseHash": sha256(before)]) }
        await saveStarted.wait()
        await core.close()
        let next = temporary.appendingPathComponent("replacement")
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        try await core.open(url: next, create: true)
        await gate.release()
        await expectCode("UNAUTHORIZED") { _ = try await commit.value }
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: next.path).filter { !$0.hasPrefix(".") }, [])
        await core.close()
    }

    func testClosingAfterPartialCompatibleIndexPreservesVisibleIdentityAndRecovery() async throws {
        let core = try await store(create: false)
        for n in 0..<100 { try Data("Body \(n)".utf8).write(to: vault.appendingPathComponent("Note-\(n).md")) }
        let gate = IndexingTestGate(skip: 1)
        await core.setIndexingCheckpoint { phase in if phase == "reading" { await gate.wait() } }
        _ = try await call(core, "getStatus", ["background": true])
        var note: [String: Any]?
        for _ in 0..<5000 {
            let page = try await call(core, "queryNotes")
            if let first = (page["notes"] as! [[String: Any]]).first { note = first; break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        let visible = try XCTUnwrap(note), id = visible["id"] as! String
        _ = try await call(core, "saveDraft", ["id": id, "body": "Recovery before full scan", "tags": [], "baseHash": visible["contentHash"]!])
        await core.close()
        await gate.release()
        let reopened = try VaultStore(localDataURL: local)
        try await reopened.open(url: vault, create: false)
        let actual = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(actual["relativePath"] as? String, visible["relativePath"] as? String)
        XCTAssertEqual(actual["contentHash"] as? String, visible["contentHash"] as? String)
        let drafts = try await call(reopened, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.first?["id"] as? String, id)
        XCTAssertEqual(drafts.first?["body"] as? String, "Recovery before full scan")
        await reopened.close()
    }

    func testBackgroundIndexStillProtectsExternalChangesAndDuplicateIdentities() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let first = try writeNote(id: id), other = try writeNote(id: UUID().uuidString.lowercased())
        let before = try Data(contentsOf: first), otherBytes = try Data(contentsOf: other)
        let gate = IndexingTestGate()
        await core.setIndexingCheckpoint { phase in if phase == "indexing" { await gate.wait() } }
        _ = try await call(core, "getStatus", ["background": true])
        _ = try await waitForIndexPhase(core, "indexing")
        try before.write(to: other, options: .atomic)
        await expectCode("DUPLICATE_ID") { _ = try await self.save(core, id: id, body: "Must not overwrite", hash: sha256(before)) }
        XCTAssertEqual(try Data(contentsOf: first), before)
        try otherBytes.write(to: other, options: .atomic)
        let external = before + Data("\nExternal during indexing".utf8)
        try external.write(to: first, options: .atomic)
        await expectCode("HASH_CONFLICT") { _ = try await self.save(core, id: id, body: "Old content", hash: sha256(before)) }
        XCTAssertEqual(try Data(contentsOf: first), external)
        let actual = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(actual["contentHash"] as? String, sha256(external))
        await core.close()
        await gate.release()
    }

    func testInterruptedCommitRecoversAfterSameVolumeVaultMove() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Before")
        let identity = await core.identityURL, identityBytes = try Data(contentsOf: identity)
        let path = note["relativePath"] as! String, before = try Data(contentsOf: vault.appendingPathComponent(path))
        let input: [String: Any] = ["id": note["id"]!, "body": "Pending", "tags": [], "baseHash": note["contentHash"]!]
        _ = try await call(core, "saveDraft", input)
        let journal = identity.appendingPathExtension("rename.json")
        let scope = String(identity.deletingPathExtension().lastPathComponent.dropFirst("identities-".count))
        let after = Data("Interrupted".utf8)
        try JSONSerialization.data(withJSONObject: ["root": vault.path, "scope": scope,
            "identities": JSONSerialization.jsonObject(with: identityBytes),
            "changes": [["path": path, "before": before.base64EncodedString(), "after": after.base64EncodedString()]]]).write(to: journal)
        try after.write(to: vault.appendingPathComponent(path))
        await core.close()
        let moved = temporary.appendingPathComponent("moved-with-journal")
        try FileManager.default.moveItem(at: vault, to: moved)
        let reopened = try VaultStore(localDataURL: local)
        try await reopened.open(url: moved, create: false)
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent(path)), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        let recovered = try await call(reopened, "getDrafts")
        XCTAssertEqual((recovered["drafts"] as! [[String: Any]]).first?["body"] as? String, "Pending")
        let saved = try await call(reopened, "saveNote", input)
        XCTAssertEqual(saved["id"] as? String, note["id"] as? String)
        XCTAssertEqual(saved["body"] as? String, "Pending")
    }

    func testScopedJournalRejectsAnotherInstanceAtTheSamePath() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Before")
        let path = note["relativePath"] as! String, file = vault.appendingPathComponent(path)
        let before = try Data(contentsOf: file), after = Data("Interrupted".utf8)
        let journal = await core.identityURL.appendingPathExtension("rename.json")
        try JSONSerialization.data(withJSONObject: ["root": vault.path, "scope": String(repeating: "0", count: 64), "identities": [],
            "changes": [["path": path, "before": before.base64EncodedString(), "after": after.base64EncodedString()]]]).write(to: journal)
        try after.write(to: file)
        await expectCode("RENAME_RECOVERY_REQUIRED") { _ = try await self.call(core, "getNote", ["id": note["id"]!]) }
        XCTAssertEqual(try Data(contentsOf: file), after)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
        _ = try await call(core, "saveDraft", ["id": note["id"]!, "body": "Protected recovery", "tags": [], "baseHash": note["contentHash"]!])
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.first?["body"] as? String, "Protected recovery")
    }

    func testStableLocalIndexAvoidsEnumerationAcrossContinuousEdits() async throws {
        for shared in [false, true] {
            vault = temporary.appendingPathComponent("index-\(shared)")
            try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            let core = try await store(create: !shared)
            if shared {
                for n in 0..<40 { try Data("---\nsummary: original\n---\nBody \(n)".utf8).write(to: vault.appendingPathComponent("Note-\(n).md")) }
            } else {
                for _ in 0..<40 { _ = try writeNote(id: UUID().uuidString.lowercased(), extra: "summary: original\n") }
            }
            let page = try await call(core, "queryNotes")
            var note = (page["notes"] as! [[String: Any]])[0]
            let scans = await core.scanCount
            for n in 0..<3 {
                _ = try await call(core, "getNote", ["id": note["id"]!])
                _ = try await call(core, "getNoteProperties", ["id": note["id"]!])
                note = try await call(core, "saveNote", ["id": note["id"]!, "body": "Revision \(n)", "tags": [], "baseHash": note["contentHash"]!])
                note = try await call(core, "updateNoteProperty", ["id": note["id"]!, "name": "summary", "type": "text", "value": "Value \(n)", "baseHash": note["contentHash"]!])
                await core.invalidateSnapshot() // Same invalidation delivered by native file presenters.
            }
            let after = await core.scanCount
            XCTAssertEqual(after, scans, "Stable topology must not be re-enumerated for single-note operations")
            let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
            let saved = try await call(reopened, "getNote", ["id": note["id"]!])
            XCTAssertEqual(saved["body"] as? String, "Revision 2")
            XCTAssertEqual(saved["contentHash"] as? String, note["contentHash"] as? String)
            let properties = try await call(reopened, "getNoteProperties", ["id": note["id"]!])
            XCTAssertEqual((properties["properties"] as! [[String: Any]]).first { $0["name"] as? String == "summary" }?["value"] as? String, "Value 2")
        }
    }

    func testWarmIndexStillBlocksWritesAfterUnrelatedCorruptionOrDuplicate() async throws {
        let core = try await store()
        let first = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased()
        let a = try writeNote(id: first), b = try writeNote(id: second)
        let note = try await call(core, "getNote", ["id": first])
        let bytes = try Data(contentsOf: a), originalB = try Data(contentsOf: b)
        try Data("invalid".utf8).write(to: b)
        await expectCode("SCAN_INCOMPLETE") { _ = try await self.save(core, id: first, body: "Must not commit", hash: note["contentHash"] as? String) }
        XCTAssertEqual(try Data(contentsOf: a), bytes)
        try originalB.write(to: b)
        _ = try await call(core, "getStatus")
        try bytes.write(to: b)
        await expectCode("DUPLICATE_ID") { _ = try await self.save(core, id: first, body: "Must not commit", hash: note["contentHash"] as? String) }
        XCTAssertEqual(try Data(contentsOf: a), bytes)
    }

    func testWarmIndexReconcilesNestedAddRenameDeleteAndPreservesOtherSources() async throws {
        let core = try await store(create: false)
        let nested = vault.appendingPathComponent("Nested/Deep")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let first = nested.appendingPathComponent("First.md"), untouched = vault.appendingPathComponent("Untouched.md")
        try Data("First #before".utf8).write(to: first)
        let preserved = Data("---\nunknown: keep\n---\nUntouched".utf8)
        try preserved.write(to: untouched)
        let initial = try await call(core, "queryNotes")
        let original = (initial["notes"] as! [[String: Any]]).first { $0["relativePath"] as? String == "Nested/Deep/First.md" }!
        let added = nested.appendingPathComponent("Added.md")
        try Data("Added #external".utf8).write(to: added)
        let listed = try await call(core, "queryNotes")
        XCTAssertEqual((listed["notes"] as? [Any])?.count, 3)
        let moved = nested.appendingPathComponent("Moved.md")
        try FileManager.default.moveItem(at: first, to: moved)
        let renamed = try await call(core, "getNote", ["id": original["id"]!])
        XCTAssertEqual(renamed["relativePath"] as? String, "Nested/Deep/Moved.md")
        try FileManager.default.removeItem(at: added)
        await core.invalidateSnapshot()
        let refreshed = try await call(core, "getStatus")
        XCTAssertEqual((refreshed["coverage"] as? [String: Any])?["indexed"] as? Int, 2)
        XCTAssertEqual(try Data(contentsOf: untouched), preserved)
        let tags = try await call(core, "listTags")
        XCTAssertFalse((tags["tags"] as! [[String: Any]]).contains { $0["name"] as? String == "external" })
    }

    func testCopiedVaultDraftsAreIsolatedAndSameVolumeMovePreservesRecovery() async throws {
        for shared in [false, true] {
            vault = temporary.appendingPathComponent("instance-\(shared)")
            try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            let core = try await store(create: !shared)
            let source = try await save(core, body: "Source"), id = source["id"] as! String
            let input: [String: Any] = ["id": id, "body": "Original recovery", "tags": [], "baseHash": source["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id]
            _ = try await call(core, "saveDraft", input)
            let copy = temporary.appendingPathComponent("copy-\(shared)")
            try FileManager.default.copyItem(at: vault, to: copy)
            let copyBytes = try Data(contentsOf: copy.appendingPathComponent(source["relativePath"] as! String))
            let clone = try VaultStore(localDataURL: local)
            try await clone.open(url: copy, create: false)
            let checked1 = try await call(clone, "getDrafts")
            XCTAssertEqual((checked1["drafts"] as? [Any])?.count, 0)
            let cloneNote = (try await call(clone, "queryNotes")["notes"] as! [[String: Any]]).first!
            _ = try await call(clone, "saveDraft", ["id": cloneNote["id"]!, "body": "Copy recovery", "tags": [], "baseHash": cloneNote["contentHash"]!])
            let checked2 = try await call(core, "getDrafts")
            XCTAssertEqual((checked2["drafts"] as! [[String: Any]]).first?["body"] as? String, "Original recovery")
            let moved = temporary.appendingPathComponent("moved-\(shared)")
            await core.close()
            try FileManager.default.moveItem(at: vault, to: moved)
            let reopened = try VaultStore(localDataURL: local)
            try await reopened.open(url: moved, create: false)
            let checked3 = try await call(reopened, "getDrafts")
            XCTAssertEqual((checked3["drafts"] as! [[String: Any]]).first?["body"] as? String, "Original recovery")
            let same = try await call(reopened, "getNote", ["id": id])
            XCTAssertEqual(same["id"] as? String, id)
            _ = try await call(reopened, "saveNote", input)
            let checked4 = try await call(reopened, "getNote", ["id": id])
            XCTAssertEqual((checked4)["body"] as? String, "Original recovery")
            XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent(source["relativePath"] as! String)), copyBytes)
            let checked5 = try await call(clone, "getDrafts")
            XCTAssertEqual((checked5["drafts"] as! [[String: Any]]).first?["body"] as? String, "Copy recovery")
        }
    }

    func testCorruptDraftsReturnIndividualIssuesWithoutBlockingGoodVersions() async throws {
        let core = try await store(), source = try await save(core, body: "Source")
        let ids = [UUID().uuidString.lowercased(), UUID().uuidString.lowercased()]
        for (index,id) in ids.enumerated() { _ = try await call(core, "saveDraft", ["id": id, "body": "Good \(index)", "tags": [], "baseHash": NSNull()]) }
        let files = FileManager.default.enumerator(at: local.appendingPathComponent("drafts"), includingPropertiesForKeys: nil)!.allObjects as! [URL]
        let directory = files.first { $0.lastPathComponent == ids[0] + ".json" }!.deletingLastPathComponent()
        let corrupt = directory.appendingPathComponent("broken.json"), invalid = directory.appendingPathComponent("invalid.json")
        let bytes = Data("{truncated".utf8)
        try bytes.write(to: corrupt)
        try Data("{\"id\":\"invalid\",\"body\":\"Keep\",\"tags\":[],\"baseHash\":null,\"updatedAt\":\"invalid\"}".utf8).write(to: invalid)
        let result = try await call(core, "getDrafts")
        XCTAssertEqual(Set((result["drafts"] as! [[String: Any]]).map { $0["body"] as! String }), Set(["Good 0", "Good 1"]))
        let issues = result["issues"] as! [[String: Any]]
        XCTAssertEqual(issues.count, 2); XCTAssertTrue(issues.contains { ($0["path"] as? String)?.hasSuffix("broken.json") == true })
        XCTAssertEqual(try Data(contentsOf: corrupt), bytes)
        let checked6 = try await call(core, "getNote", ["id": source["id"]!])
        XCTAssertEqual((checked6)["body"] as? String, "Source")
        let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
        let checked7 = try await call(reopened, "getDrafts")
        XCTAssertEqual((checked7["drafts"] as? [Any])?.count, 2)
    }

    func testBlankDraftCanQueueImageTypeBeforeFirstSave() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let change = ["name": "memocard:contentTypeOverride", "type": "text", "value": "image"]
        let request: [String: Any] = ["id": id, "title": "", "body": "", "tags": [], "pendingProperties": [change]]
        _ = try await call(core, "saveDraft", request)
        let drafts = try await call(core, "getDrafts")["drafts"] as? [[String: Any]]
        XCTAssertEqual(drafts?.first?["pendingProperties"] as? [[String: String]], [change])
        let note = try await call(core, "saveNote", request)
        var update = change
        update["id"] = id
        let unversioned = update
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "updateNoteProperty", unversioned) }
        update["baseHash"] = try XCTUnwrap(note["contentHash"] as? String)
        let saved = try await call(core, "updateNoteProperty", update)
        XCTAssertEqual(saved["contentTypeOverride"] as? String, "image")
    }

    func testIdentityWriteFailureRollsBackBodyAndPreservesRetryableRecovery() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Before"), id = note["id"] as! String
        let source = vault.appendingPathComponent(note["relativePath"] as! String), before = try Data(contentsOf: source)
        let identity = try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("identities-") && $0.pathExtension == "json" }!
        let identityBytes = try Data(contentsOf: identity)
        let input: [String: Any] = ["id": id, "body": "After", "tags": [], "baseHash": note["contentHash"]!]
        _ = try await call(core, "saveDraft", input)
        try FileManager.default.removeItem(at: identity); try FileManager.default.createDirectory(at: identity, withIntermediateDirectories: false)
        await expectCode("IO_ERROR") { _ = try await self.call(core, "saveNote", input) }
        XCTAssertEqual(try Data(contentsOf: source), before)
        let checked8 = try await call(core, "getDrafts")
        XCTAssertEqual((checked8["drafts"] as! [[String: Any]]).first?["body"] as? String, "After")
        try FileManager.default.removeItem(at: identity); try identityBytes.write(to: identity)
        let committed = try await call(core, "saveNote", input)
        XCTAssertEqual(committed["id"] as? String, id); XCTAssertEqual(committed["body"] as? String, "After")
        let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
        let checked9 = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual((checked9)["contentHash"] as? String, committed["contentHash"] as? String)
        let checked10 = try await call(reopened, "getDrafts")
        XCTAssertEqual((checked10["drafts"] as? [Any])?.count, 0)
    }

    func testIdentityWriteFailureRollsBackPropertyWithoutChangingBodyOrHash() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Body"), id = note["id"] as! String
        let source = vault.appendingPathComponent(note["relativePath"] as! String), before = try Data(contentsOf: source)
        let identity = try FileManager.default.contentsOfDirectory(at: local, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("identities-") && $0.pathExtension == "json" }!
        let identityBytes = try Data(contentsOf: identity)
        let change: [String: Any] = ["id": id, "baseHash": note["contentHash"]!, "name": "summary", "type": "text", "create": true, "value": "After"]
        _ = try await call(core, "saveDraft", ["id": id, "body": "Body", "tags": [], "baseHash": note["contentHash"]!, "pendingProperties": [change]])
        try FileManager.default.removeItem(at: identity); try FileManager.default.createDirectory(at: identity, withIntermediateDirectories: false)
        await expectCode("IO_ERROR") { _ = try await self.call(core, "updateNoteProperty", change) }
        XCTAssertEqual(try Data(contentsOf: source), before)
        let checked11 = try await call(core, "getDrafts")
        XCTAssertEqual(((checked11["drafts"] as! [[String: Any]]).first?["pendingProperties"] as? [Any])?.count, 1)
        try FileManager.default.removeItem(at: identity); try identityBytes.write(to: identity)
        let committed = try await call(core, "updateNoteProperty", change)
        XCTAssertEqual(committed["id"] as? String, id); XCTAssertEqual(committed["body"] as? String, "Body")
        let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
        let checked12 = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual((checked12)["contentHash"] as? String, committed["contentHash"] as? String)
    }

    func testAbandonedInstanceRemainsExplicitlyRecoverableWithoutAdoptingActiveCopyDrafts() async throws {
        let core = try await store(), note = try await save(core, body: "Source"), id = note["id"] as! String
        let draft = try await call(core, "saveDraft", ["id": id, "body": "Moved recovery", "tags": [], "baseHash": note["contentHash"]!])
        let copy = temporary.appendingPathComponent("relocated-instance"); try FileManager.default.copyItem(at: vault, to: copy)
        let clone = try VaultStore(localDataURL: local); try await clone.open(url: copy, create: false)
        let active = try await call(clone, "getDrafts")
        XCTAssertEqual((active["drafts"] as? [Any])?.count, 0); XCTAssertEqual((active["unscopedDrafts"] as? [Any])?.count, 0)
        await core.close(); try FileManager.default.removeItem(at: vault)
        let available = try await call(clone, "getDrafts")
        XCTAssertEqual((available["drafts"] as? [Any])?.count, 0)
        let orphan = try XCTUnwrap((available["unscopedDrafts"] as? [[String: Any]])?.first)
        XCTAssertEqual(orphan["body"] as? String, "Moved recovery")
        let scope = try XCTUnwrap(orphan["recoveryScope"] as? String)
        let sourceFile = copy.appendingPathComponent(note["relativePath"] as! String), originalBytes = try Data(contentsOf: sourceFile)
        let input: [String: Any] = ["id": id, "body": "Recovered explicitly", "tags": [], "baseHash": note["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id, "recoveredFrom": ["draftKey": id, "revision": draft["revision"]!, "unscoped": true, "scope": scope]]
        _ = try await call(clone, "saveDraft", input)
        await expectCode("INVALID_DRAFT") { _ = try await self.call(clone, "saveNote", input.merging(["recoveredFrom": ["draftKey": id, "revision": "old", "unscoped": true, "scope": "../other"]]) { _,next in next }) }
        XCTAssertEqual(try Data(contentsOf: sourceFile), originalBytes)
        _ = try await call(clone, "saveNote", input)
        let after = try await call(clone, "getDrafts")
        XCTAssertEqual((after["unscopedDrafts"] as? [Any])?.count, 0)
        let committed = try await call(clone, "getNote", ["id": id])
        XCTAssertEqual(committed["body"] as? String, "Recovered explicitly")
    }

    func testLegacyUnscopedRecoveryRequiresSelectionAndOnlyRetiresAfterCommit() async throws {
        let core = try await store(), note = try await save(core, body: "Source"), id = note["id"] as! String
        let draft = try await call(core, "saveDraft", ["id": id, "body": "Old recovery", "tags": [], "baseHash": note["contentHash"]!])
        let metadata = try JSONDecoder().decode(VaultMetadata.self, from: Data(contentsOf: vault.appendingPathComponent(".memocard/vault.json")))
        let legacy = local.appendingPathComponent("drafts/\(metadata.vaultId)")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let original = legacy.appendingPathComponent("\(id).json")
        try FileManager.default.moveItem(at: await core.draftDirectory().appendingPathComponent("\(id).json"), to: original)
        let found = try await call(core, "getDrafts")
        XCTAssertEqual((found["drafts"] as? [Any])?.count, 0)
        XCTAssertEqual((found["unscopedDrafts"] as! [[String: Any]]).first?["unscoped"] as? Bool, true)
        let copy = temporary.appendingPathComponent("legacy-copy"); try FileManager.default.copyItem(at: vault, to: copy)
        let clone = try VaultStore(localDataURL: local); try await clone.open(url: copy, create: false)
        let verified1 = try await call(clone, "getDrafts")
        XCTAssertEqual((verified1["drafts"] as? [Any])?.count, 0)
        let fork: [String: Any] = ["id": id, "body": "Recovered explicitly", "tags": [], "baseHash": note["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id, "recoveredFrom": ["draftKey": id, "revision": draft["revision"]!, "unscoped": true]]
        _ = try await call(core, "saveDraft", fork)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "saveNote", fork.merging(["baseHash": "stale"]) { _,next in next }) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        _ = try await call(core, "saveNote", fork)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
        let verified2 = try await call(core, "getNote", ["id": id])
        XCTAssertEqual((verified2)["body"] as? String, "Recovered explicitly")
        let verified3 = try await call(clone, "getNote", ["id": id])
        XCTAssertEqual((verified3)["body"] as? String, "Source")
    }

    func testPermanentDeletionChecksReviewedHashAndRemovesOnlyOneArchive() async throws {
        let core=try await store(), first=try await save(core,body:"Erase this"), second=try await save(core,body:"Keep archive"), live=try await save(core,body:"Keep live")
        let asset=vault.appendingPathComponent("assets/shared.png");try Data([1,2,3]).write(to:asset)
        for note in [first,second] { _ = try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!]) }
        let items=try await call(core,"getTrash")["notes"] as! [[String:Any]], target=items.first{$0["id"] as? String == first["id"] as? String}!
        let archived=vault.appendingPathComponent(".memocard/trash/"+(target["trashKey"] as! String)), original=try Data(contentsOf:archived)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core,"permanentlyDeleteNote",["trashKey":target["trashKey"]!,"baseHash":"stale"]) }
        XCTAssertEqual(try Data(contentsOf:archived),original)
        let deleted=try await call(core,"permanentlyDeleteNote",["trashKey":target["trashKey"]!,"baseHash":target["contentHash"]!])
        XCTAssertEqual(deleted["deleted"] as? Bool,true);XCTAssertFalse(FileManager.default.fileExists(atPath:archived.path))
        let remaining=try await call(core,"getTrash")["notes"] as! [[String:Any]]
        XCTAssertEqual(remaining.compactMap{$0["id"] as? String},[second["id"] as! String])
        let loaded=try await call(core,"getNote",["id":live["id"]!]);XCTAssertEqual(loaded["body"] as? String,"Keep live")
        XCTAssertEqual(try Data(contentsOf:asset),Data([1,2,3]))
        do { _ = try await call(core,"restoreNote",["trashKey":target["trashKey"]!,"baseHash":target["contentHash"]!]);XCTFail("Deleted source must not restore") } catch {}
        await expectCode("PATH_NOT_ALLOWED") { _ = try await self.call(core,"permanentlyDeleteNote",["trashKey":UUID().uuidString.lowercased()+"/../outside.md","baseHash":"stale"]) }
    }

    func testPermanentDeletionRejectsSymlinkWithoutTouchingTarget() async throws {
        let core=try await store(), note=try await save(core,body:"Keep this")
        let receipt=try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!]), archive=vault.appendingPathComponent(receipt["trashPath"] as! String)
        let target=temporary.appendingPathComponent("outside.md");try Data("External".utf8).write(to:target)
        try FileManager.default.removeItem(at:archive);try FileManager.default.createSymbolicLink(at:archive,withDestinationURL:target)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await self.call(core,"permanentlyDeleteNote",["trashKey":String((receipt["trashPath"] as! String).dropFirst(".memocard/trash/".count)),"baseHash":note["contentHash"]!]) }
        XCTAssertEqual(try String(contentsOf:target,encoding:.utf8),"External")
    }

    func testTrashRestoresExactCompatibleSourceAndIdentityAfterReopening() async throws {
        let folder = vault.appendingPathComponent("Folder");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let path=folder.appendingPathComponent("Raw.md"), bytes=Data("\u{feff}---\r\ntags: [work]\r\n---\r\nBody ![image](../assets/keep.png)\r\n".utf8)
        try bytes.write(to:path)
        let core=try await store(create:false), note=(try await call(core,"queryNotes")["notes"] as! [[String:Any]])[0]
        let receipt = try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!])
        XCTAssertEqual(receipt["contentHash"] as? String, note["contentHash"] as? String)
        XCTAssertEqual(receipt["trashPath"] as? String, ".memocard/trash/" + (receipt["trashKey"] as! String))
        try FileManager.default.removeItem(at:folder)
        await core.close()
        let reopened=try await store(create:false), items=try await call(reopened,"getTrash")["notes"] as! [[String:Any]]
        XCTAssertEqual(items.count,1);XCTAssertEqual(items[0]["id"] as? String,note["id"] as? String)
        let preview=try await call(reopened,"getTrashedNote",["trashKey":items[0]["trashKey"]!])["note"] as! [String:Any]
        XCTAssertEqual(preview["body"] as? String,note["body"] as? String)
        let restored=try await call(reopened,"restoreNote",["trashKey":items[0]["trashKey"]!,"baseHash":items[0]["contentHash"]!])
        XCTAssertEqual(restored["id"] as? String,note["id"] as? String);XCTAssertEqual(try Data(contentsOf:path),bytes)
        let remaining=try await call(reopened,"getTrash")["notes"] as! [[String:Any]]
        XCTAssertTrue(remaining.isEmpty)
        let loaded=try await call(reopened,"getNote",["id":note["id"]!])
        XCTAssertEqual(loaded["contentHash"] as? String,note["contentHash"] as? String)
    }

    func testTrashRestoreAvoidsFilenameCollisionAndRejectsStaleHash() async throws {
        let core=try await store(), note=try await save(core,body:"Original #work"), path=vault.appendingPathComponent(note["relativePath"] as! String)
        _ = try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!])
        let item=(try await call(core,"getTrash")["notes"] as! [[String:Any]])[0]
        let other=try await save(core,body:"Do not overwrite"), before=try Data(contentsOf:path)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core,"restoreNote",["trashKey":item["trashKey"]!,"baseHash":"stale"]) }
        let restored=try await call(core,"restoreNote",["trashKey":item["trashKey"]!,"baseHash":item["contentHash"]!])
        XCTAssertEqual(restored["relativePath"] as? String,"notes/新内容 (2).md")
        XCTAssertEqual(try Data(contentsOf:path),before)
        let notes=try await call(core,"queryNotes")["notes"] as! [[String:Any]]
        XCTAssertEqual(Set(notes.compactMap{$0["id"] as? String}),Set([note["id"] as! String,other["id"] as! String]))
        await expectCode("PATH_NOT_ALLOWED") { _ = try await self.call(core,"getTrashedNote",["trashKey":UUID().uuidString.lowercased()+"/../outside.md"]) }
    }

    func testMCPCompatibleNoteKeepsIDAfterDeleteReopenAndRestore() async throws {
        let core = try await store(create: false)
        _ = try await call(core, "createNote", ["id": UUID().uuidString.lowercased(), "title": "保留原笔记", "body": "untouched"])
        let id = UUID().uuidString.lowercased()
        let first = try await call(core, "createNote", ["id": id, "title": "临时测试 · MCP 删除与恢复", "body": "first"])
        let updated = try await call(core, "updateNote", ["id": id, "baseHash": first["contentHash"]!, "body": "latest"])
        let receipt = try await call(core, "deleteNote", ["id": id, "baseHash": updated["contentHash"]!])
        // A file provider can retain hidden metadata on an archived source.
        // Restoring must publish a visible active file without losing its note ID.
        var archiveURL = vault.appendingPathComponent(receipt["trashPath"] as! String)
        var attributes = URLResourceValues(); attributes.isHidden = true
        try archiveURL.setResourceValues(attributes)
        _ = try await call(core, "queryNotes")
        await core.close()
        let reopened = try await store(create: false)
        _ = try await call(reopened, "getStatus", ["background": true])
        let archived = try await call(reopened, "getTrashedNote", ["trashKey": receipt["trashKey"]!])
        let note = archived["note"] as! [String: Any]
        let restored = try await call(reopened, "restoreNote", ["trashKey": receipt["trashKey"]!, "baseHash": note["contentHash"]!])
        XCTAssertEqual(restored["id"] as? String, id)
        let loaded = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(loaded["body"] as? String, "latest")
        XCTAssertEqual(loaded["contentHash"] as? String, restored["contentHash"] as? String)
    }

    func testRestoreRollsBackPublishedFileWhenArchiveRemovalFails() async throws {
        let core = try await store(create: false)
        let note = try await call(core, "createNote", ["id": UUID().uuidString.lowercased(), "body": "Keep exact archived bytes"])
        let receipt = try await call(core, "deleteNote", ["id": note["id"]!, "baseHash": note["contentHash"]!])
        let archive = vault.appendingPathComponent(receipt["trashPath"] as! String)
        let original = try Data(contentsOf: archive)
        let directory = archive.deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        do {
            _ = try await call(core, "restoreNote", ["trashKey": receipt["trashKey"]!, "baseHash": note["contentHash"]!])
            XCTFail("A failed archive removal must not report restoration")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent(note["relativePath"] as! String).path))
        XCTAssertEqual(try Data(contentsOf: archive), original)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        let restored = try await call(core, "restoreNote", ["trashKey": receipt["trashKey"]!, "baseHash": note["contentHash"]!])
        XCTAssertEqual(restored["id"] as? String, note["id"] as? String)
        XCTAssertEqual(restored["contentHash"] as? String, note["contentHash"] as? String)
    }

    func testTrashReadsOldArchiveWithoutMetadataAndRetainsUnreadableEntries() async throws {
        let core=try await store(), note=try await save(core)
        let deleted=try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!]), archive=vault.appendingPathComponent(deleted["trashPath"] as! String)
        try FileManager.default.removeItem(at:archive.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("entry.json"))
        let corrupt=vault.appendingPathComponent(".memocard/trash/"+UUID().uuidString.lowercased()+"/Broken.md")
        try FileManager.default.createDirectory(at:corrupt.deletingLastPathComponent(),withIntermediateDirectories:true);try Data([0xff]).write(to:corrupt)
        let list=try await call(core,"getTrash"), items=list["notes"] as! [[String:Any]]
        XCTAssertEqual(items.count,1);XCTAssertEqual((list["issues"] as! [[String:Any]]).count,1)
        _ = try await call(core,"restoreNote",["trashKey":items[0]["trashKey"]!,"baseHash":items[0]["contentHash"]!])
        XCTAssertTrue(FileManager.default.fileExists(atPath:corrupt.path))
    }

    func testCompatibleRestoreHandlesImmediateReplacementAndBlockedJournal() async throws {
        let path=vault.appendingPathComponent("Raw.md");try Data("Original".utf8).write(to:path)
        let core=try await store(create:false), note=(try await call(core,"queryNotes")["notes"] as! [[String:Any]])[0]
        _ = try await call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!])
        try Data("Replacement".utf8).write(to:path)
        let item=(try await call(core,"getTrash")["notes"] as! [[String:Any]])[0]
        let blocked=await core.identityURL.appendingPathExtension("rename.json")
        try FileManager.default.createDirectory(at:blocked,withIntermediateDirectories:true)
        do { _ = try await call(core,"restoreNote",["trashKey":item["trashKey"]!,"baseHash":item["contentHash"]!]);XCTFail("Blocked journal should fail") } catch {}
        try FileManager.default.removeItem(at:blocked)
        XCTAssertEqual(try String(contentsOf:path,encoding:.utf8),"Replacement")
        let restored=try await call(core,"restoreNote",["trashKey":item["trashKey"]!,"baseHash":item["contentHash"]!])
        XCTAssertEqual(restored["relativePath"] as? String,"Raw (2).md")
        XCTAssertEqual(restored["id"] as? String,note["id"] as? String)
        XCTAssertEqual(try String(contentsOf:path,encoding:.utf8),"Replacement")
    }

    func testDeleteNoteArchivesExactSourceAndPreservesAttachmentsAndOtherNotes() async throws {
        let core = try await store(), note = try await save(core, body: "Keep bytes #work ![image](../assets/keep.png)")
        let other = try await save(core, body: "Other source"), id = note["id"] as! String
        let path = vault.appendingPathComponent(note["relativePath"] as! String), original = try Data(contentsOf: path)
        let asset = vault.appendingPathComponent("assets/keep.png"); try Data([1,2,3]).write(to:asset)
        _ = try await call(core, "setNotePinned", ["id":id,"pinned":true,"baseHash":try await call(core,"getNotePins")["contentHash"]!])
        let receipt = try await call(core, "deleteNote", ["id":id,"baseHash":note["contentHash"]!])
        XCTAssertFalse(FileManager.default.fileExists(atPath:path.path))
        XCTAssertEqual(try Data(contentsOf:vault.appendingPathComponent(receipt["trashPath"] as! String)),original)
        XCTAssertEqual(try Data(contentsOf:asset),Data([1,2,3]))
        let notes = try await call(core,"queryNotes")["notes"] as! [[String:Any]]
        XCTAssertEqual(notes.compactMap{$0["id"] as? String},[other["id"] as! String])
        let resolvedPins = try await call(core,"getNotePins")["pins"] as! [String:String]
        let resolvedTags = try await call(core,"listTags")["tags"] as! [[String:Any]]
        XCTAssertTrue(resolvedPins.isEmpty)
        XCTAssertTrue(resolvedTags.isEmpty)
        await expectCode("NOTE_NOT_FOUND") { _ = try await self.call(core,"getNote",["id":id]) }
        await expectCode("NOTE_NOT_FOUND") { _ = try await self.save(core,id:id,body:"Stale save",hash:note["contentHash"] as? String) }
    }

    func testDeleteCompatibleNoteRejectsExternalEditsAndPreservesOriginalFormatting() async throws {
        let folder = vault.appendingPathComponent("Folder");try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let path = folder.appendingPathComponent("Raw.md"), original = Data("\u{feff}---\r\nid: user-owned\r\ndeletedAt: user-owned\r\n---\r\nBody\r\n".utf8)
        try original.write(to:path)
        let core = try await store(create:false), note = (try await call(core,"queryNotes")["notes"] as! [[String:Any]])[0], id = note["id"] as! String
        var changed=original;changed.append(Data("External\r\n".utf8));try changed.write(to:path)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core,"deleteNote",["id":id,"baseHash":note["contentHash"]!]) }
        XCTAssertEqual(try Data(contentsOf:path),changed)
        let receipt = try await call(core,"deleteNote",["id":id,"baseHash":sha256(changed)])
        XCTAssertEqual(try Data(contentsOf:vault.appendingPathComponent(receipt["trashPath"] as! String)),changed)
        XCTAssertEqual(receipt["relativePath"] as? String,"Folder/Raw.md")
    }

    func testDeleteNoteRejectsSymlinkedRecoveryDirectoryWithoutMovingSource() async throws {
        let core = try await store(), note = try await save(core), path=vault.appendingPathComponent(".memocard/trash")
        try FileManager.default.createSymbolicLink(at:path,withDestinationURL:temporary)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await self.call(core,"deleteNote",["id":note["id"]!,"baseHash":note["contentHash"]!]) }
        XCTAssertTrue(FileManager.default.fileExists(atPath:vault.appendingPathComponent(note["relativePath"] as! String).path))
    }

    func testDeleteDraftIsRevisionCheckedAndPreservesSiblingDraftAndSource() async throws {
        let core = try await store(), note = try await save(core, body: "Saved source"), id = note["id"] as! String
        let key = "\(UUID().uuidString.lowercased()):\(id)", sibling = "\(UUID().uuidString.lowercased()):\(id)"
        let original = try await call(core, "saveDraft", ["id":id, "draftKey":key, "body":"First edit", "tags":[], "baseHash":note["contentHash"]!])
        _ = try await call(core, "saveDraft", ["id":id, "draftKey":sibling, "body":"Other edit", "tags":[], "baseHash":note["contentHash"]!])
        let changed = try await call(core, "saveDraft", ["id":id, "draftKey":key, "body":"Newer edit", "tags":[], "baseHash":note["contentHash"]!])
        await expectCode("DRAFT_CHANGED") { _ = try await self.call(core, "deleteDraft", ["id":id, "draftKey":key, "revision":original["revision"]!]) }
        let result = try await call(core, "deleteDraft", ["id":id, "draftKey":key, "revision":changed["revision"]!])
        XCTAssertEqual(result["deleted"] as? Bool, true)
        let remaining = try await call(core, "getDrafts")["drafts"] as! [[String:Any]]
        XCTAssertEqual(remaining.compactMap { $0["draftKey"] as? String }, [sibling])
        let saved = try await call(core, "getNote", ["id":id])
        XCTAssertEqual(saved["body"] as? String, "Saved source")
        await expectCode("DRAFT_CHANGED") { _ = try await self.call(core, "deleteDraft", ["id":id, "draftKey":key, "revision":changed["revision"]!]) }
        await expectCode("INVALID_DRAFT") { _ = try await self.call(core, "deleteDraft", ["id":id, "draftKey":"../other", "revision":"unknown"]) }
    }

    func testDeleteLegacyDraftUsesExactRecoveryScopeAndDerivedRevision() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        _ = try await call(core, "saveDraft", ["id":id, "body":"Legacy edit", "tags":[]])
        let metadata = try JSONDecoder().decode(VaultMetadata.self, from: Data(contentsOf: vault.appendingPathComponent(".memocard/vault.json")))
        let legacy = local.appendingPathComponent("drafts/\(metadata.vaultId)")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let current = try await core.draftDirectory().appendingPathComponent("\(id).json")
        let original = legacy.appendingPathComponent("\(id).json")
        var record = try JSONSerialization.jsonObject(with: Data(contentsOf: current)) as! [String:Any]
        record.removeValue(forKey:"revision")
        try JSONSerialization.data(withJSONObject:record).write(to:original)
        let found = try await call(core, "getDrafts")["unscopedDrafts"] as! [[String:Any]]
        let draft = found.first!
        _ = try await call(core, "deleteDraft", ["id":id, "draftKey":id, "revision":draft["revision"]!, "unscoped":true])
        XCTAssertFalse(FileManager.default.fileExists(atPath:original.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:current.path))
    }

    func testHistoricalDraftReminderReviewPreservesOriginalAndIsRevisionAndVaultScoped() async throws {
        let core = try await store(), note = try await save(core, body: "Saved source"), id = note["id"] as! String
        _ = try await call(core, "saveDraft", ["id": id, "body": "Historical edit", "tags": [], "baseHash": note["contentHash"]!])
        let metadata = try JSONDecoder().decode(VaultMetadata.self, from: Data(contentsOf: vault.appendingPathComponent(".memocard/vault.json")))
        let legacy = local.appendingPathComponent("drafts/\(metadata.vaultId)")
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let original = legacy.appendingPathComponent("\(id).json")
        try FileManager.default.moveItem(at: await core.draftDirectory().appendingPathComponent("\(id).json"), to: original)
        let bytes = try Data(contentsOf: original)
        let found = try await call(core, "getDrafts")
        let draft = (found["unscopedDrafts"] as! [[String: Any]])[0]
        let input: [String: Any] = ["id": id, "draftKey": draft["draftKey"]!, "revision": draft["revision"]!, "unscoped": true]
        _ = try await call(core, "dismissDraftReminder", input)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        await core.close()
        let reopened = try await store()
        let reviewed = try await call(reopened, "getDrafts")
        XCTAssertEqual((reviewed["unscopedDrafts"] as! [[String: Any]])[0]["reminderDismissed"] as? Bool, true)
        let copy = temporary.appendingPathComponent("review-copy")
        try FileManager.default.copyItem(at: vault, to: copy)
        let clone = try VaultStore(localDataURL: local); try await clone.open(url: copy, create: false)
        let other = try await call(clone, "getDrafts")
        XCTAssertNotEqual((other["unscopedDrafts"] as! [[String: Any]])[0]["reminderDismissed"] as? Bool, true)
        var changed = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        changed["body"] = "Changed historical edit"; changed["revision"] = UUID().uuidString.lowercased()
        let changedBytes = try JSONSerialization.data(withJSONObject: changed)
        try changedBytes.write(to: original, options: .atomic)
        await expectCode("DRAFT_CHANGED") { _ = try await self.call(reopened, "dismissDraftReminder", input) }
        let updated = try await call(reopened, "getDrafts")
        XCTAssertNotEqual((updated["unscopedDrafts"] as! [[String: Any]])[0]["reminderDismissed"] as? Bool, true)
        XCTAssertEqual(try Data(contentsOf: original), changedBytes)
        let saved = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(saved["body"] as? String, "Saved source")
    }

    func testDraftReminderWriteFailureAndCorruptReviewKeepDraftVisibleAndUnchanged() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let draft = try await call(core, "saveDraft", ["id": id, "body": "Recoverable", "tags": []])
        let file = try await core.draftDirectory().appendingPathComponent("\(id).json")
        let bytes = try Data(contentsOf: file), directory = local.appendingPathComponent("draft-reminders")
        try Data("blocked".utf8).write(to: directory)
        let input: [String: Any] = ["id": id, "draftKey": id, "revision": draft["revision"]!]
        await expectCode("IO_ERROR") { _ = try await self.call(core, "dismissDraftReminder", input) }
        let failed = try await call(core, "getDrafts")
        XCTAssertNotEqual((failed["drafts"] as! [[String: Any]])[0]["reminderDismissed"] as? Bool, true)
        try FileManager.default.removeItem(at: directory)
        _ = try await call(core, "dismissDraftReminder", input)
        let review = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
        try Data("corrupt review".utf8).write(to: review)
        let corrupt = try await call(core, "getDrafts")
        XCTAssertNotEqual((corrupt["drafts"] as! [[String: Any]])[0]["reminderDismissed"] as? Bool, true)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testLegacyIdentityAndJournalMigrationPreserveIDsWithoutReplayingRollback() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Before"), id = note["id"] as! String
        let identity = await core.identityURL, bytes = try Data(contentsOf: identity)
        let metadata = try JSONDecoder().decode(VaultMetadata.self, from: Data(contentsOf: vault.appendingPathComponent(".memocard/vault.json")))
        let old = local.appendingPathComponent("identities-\(sha256(Data((vault.path + ":" + metadata.vaultId).utf8))).json")
        let source = vault.appendingPathComponent(note["relativePath"] as! String), before = try Data(contentsOf: source), after = Data("Interrupted".utf8)
        await core.close(); try FileManager.default.moveItem(at: identity, to: old)
        let journal = old.appendingPathExtension("rename.json")
        try JSONSerialization.data(withJSONObject: ["root": vault.path, "identities": JSONSerialization.jsonObject(with: bytes), "changes": [["path": note["relativePath"]!, "before": before.base64EncodedString(), "after": after.base64EncodedString()]]]).write(to: journal)
        try after.write(to: source)
        let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
        XCTAssertEqual(try Data(contentsOf: source), before); XCTAssertEqual(try Data(contentsOf: old), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        let verified4 = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual((verified4)["contentHash"] as? String, note["contentHash"] as? String)
        let committed = try await save(reopened, id: id, body: "Later edit", hash: note["contentHash"] as? String)
        let again = try VaultStore(localDataURL: local); try await again.open(url: vault, create: false)
        let verified5 = try await call(again, "getNote", ["id": id])
        XCTAssertEqual((verified5)["contentHash"] as? String, committed["contentHash"] as? String)
    }

    func testInterruptedSourceAndIdentityCommitRestoresBeforeVersionAtEveryStage() async throws {
        for stage in 0...2 {
            vault = temporary.appendingPathComponent("interrupt-\(stage)"); try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            let core = try await store(create: false), note = try await save(core, body: "Before"), id = note["id"] as! String
            let identity = await core.identityURL, bytes = try Data(contentsOf: identity)
            let source = vault.appendingPathComponent(note["relativePath"] as! String), before = try Data(contentsOf: source), after = Data("Interrupted".utf8)
            _ = try await call(core, "saveDraft", ["id": id, "body": "Pending newest", "tags": [], "baseHash": note["contentHash"]!])
            let journal = identity.appendingPathExtension("rename.json")
            try JSONSerialization.data(withJSONObject: ["root": vault.path, "identities": JSONSerialization.jsonObject(with: bytes), "changes": [["path": note["relativePath"]!, "before": before.base64EncodedString(), "after": after.base64EncodedString()]]]).write(to: journal)
            if stage > 0 { try after.write(to: source) }
            if stage > 1 { try encode([FileIdentity(id: id, path: note["relativePath"] as! String, hash: sha256(after), createdAt: note["createdAt"] as! String)]).write(to: identity) }
            let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
            XCTAssertEqual(try Data(contentsOf: source), before); XCTAssertEqual(try Data(contentsOf: identity), bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
            let verified6 = try await call(reopened, "getNote", ["id": id])
            XCTAssertEqual((verified6)["contentHash"] as? String, note["contentHash"] as? String)
            let verified7 = try await call(reopened, "getDrafts")
            XCTAssertEqual((verified7["drafts"] as! [[String: Any]]).first?["body"] as? String, "Pending newest")
            let saved = try await save(reopened, id: id, body: "Pending newest", hash: note["contentHash"] as? String)
            XCTAssertEqual(saved["id"] as? String, id)
        }
    }

    func testNewNoteCommitFailureLeavesNoSourceAndRetainsDraft() async throws {
        for stage in ["journal", "identity"] {
            vault = temporary.appendingPathComponent("new-failure-\(stage)"); try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            let core = try await store(create: false), id = UUID().uuidString.lowercased()
            let identity = await core.identityURL, blocked = stage == "journal" ? identity.appendingPathExtension("rename.json") : identity
            try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
            let input: [String: Any] = ["id": id, "body": "Newest", "tags": [], "baseHash": NSNull()]
            _ = try await call(core, "saveDraft", input)
            await expectCode("IO_ERROR") { _ = try await self.call(core, "saveNote", input) }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: vault.path).contains { $0.hasSuffix(".md") })
            let verified8 = try await call(core, "getDrafts")
            XCTAssertEqual((verified8["drafts"] as! [[String: Any]]).first?["body"] as? String, "Newest")
            try FileManager.default.removeItem(at: blocked)
            let verified9 = try await call(core, "saveNote", input)
            XCTAssertEqual((verified9)["id"] as? String, id)
        }
    }

    func testLostReplyDoesNotPermitOldRevisionToWriteTwice() async throws {
        let core = try await store(create: false), note = try await save(core, body: "Before"), id = note["id"] as! String
        let input: [String: Any] = ["id": id, "body": "After", "tags": [], "baseHash": note["contentHash"]!]
        _ = try await call(core, "saveDraft", input)
        _ = try await call(core, "saveNote", input) // The caller loses this successful reply.
        let source = vault.appendingPathComponent(note["relativePath"] as! String), committed = try Data(contentsOf: source)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "saveNote", input) }
        XCTAssertEqual(try Data(contentsOf: source), committed)
        let reopened = try VaultStore(localDataURL: local); try await reopened.open(url: vault, create: false)
        let verified10 = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual((verified10)["body"] as? String, "After")
        let verified11 = try await call(reopened, "getDrafts")
        XCTAssertEqual((verified11["drafts"] as? [Any])?.count, 0)
    }

    func testClientDraftsSurviveReopenAndCommitOnlyRetiresItsOwnVersion() async throws {
        let core = try await store()
        let note = try await save(core, body: "Source"), id = note["id"] as! String
        let keyA = UUID().uuidString.lowercased() + ":" + id, keyB = UUID().uuidString.lowercased() + ":" + id
        let a: [String: Any] = ["id": id, "body": "Window A", "tags": [], "baseHash": note["contentHash"]!, "draftKey": keyA]
        let b: [String: Any] = ["id": id, "body": "Window B", "tags": [], "baseHash": note["contentHash"]!, "draftKey": keyB, "pendingProperties": [["id": id, "baseHash": note["contentHash"]!, "name": "summary", "type": "text", "value": "B pending"]]]
        _ = try await call(core, "saveDraft", a); _ = try await call(core, "saveDraft", b)
        let reopened = try await store(create: false)
        var drafts = try await call(reopened, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(Set(drafts.compactMap { $0["draftKey"] as? String }), Set([keyA, keyB]))
        let committed = try await call(reopened, "saveNote", a)
        XCTAssertEqual(committed["body"] as? String, "Window A")
        drafts = try await call(reopened, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 1); XCTAssertEqual(drafts.first?["body"] as? String, "Window B")
        XCTAssertEqual((drafts.first?["pendingProperties"] as? [[String: Any]])?.first?["value"] as? String, "B pending")
        await expectCode("HASH_CONFLICT") { _ = try await self.call(reopened, "saveNote", b) }
        let unchanged = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(unchanged["body"] as? String, "Window A")
        await expectCode("INVALID_DRAFT") { _ = try await self.call(core, "saveDraft", a.merging(["draftKey": "../escape"]) { _, next in next }) }
    }

    func testRecoveredClientDraftForkKeepsOriginalUntilSuccessfulCommit() async throws {
        let core = try await store()
        let note = try await save(core, body: "Source"), id = note["id"] as! String
        _ = try await call(core, "saveDraft", ["id": id, "body": "Legacy intent", "tags": [], "baseHash": note["contentHash"]!])
        let oldFile = try await core.draftDirectory().appendingPathComponent("\(id).json")
        var oldBytes = try JSONSerialization.jsonObject(with: Data(contentsOf: oldFile)) as! [String: Any]
        oldBytes.removeValue(forKey: "draftKey"); oldBytes.removeValue(forKey: "revision")
        try JSONSerialization.data(withJSONObject: oldBytes).write(to: oldFile)
        let legacyDrafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        let legacy = try XCTUnwrap(legacyDrafts.first)
        let key = UUID().uuidString.lowercased() + ":" + id
        var fork: [String: Any] = ["id": id, "body": "Continued intent", "tags": [], "baseHash": note["contentHash"]!, "draftKey": key, "recoveredFrom": ["draftKey": id, "revision": legacy["revision"]!]]
        _ = try await call(core, "saveDraft", fork)
        var drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 2)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "saveNote", fork.merging(["baseHash": "stale"]) { _, next in next }) }
        drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 2)
        // A second recovery of the same record must retain its own independent intent.
        fork["draftKey"] = UUID().uuidString.lowercased() + ":" + id; fork["body"] = "Other recovery"
        _ = try await call(core, "saveDraft", fork)
        let firstFork = try XCTUnwrap(drafts.first { $0["draftKey"] as? String == key })
        _ = try await call(core, "saveNote", firstFork.merging(["recoveredFrom": ["draftKey": id, "revision": legacy["revision"]!]]) { _, next in next })
        drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 1); XCTAssertEqual(drafts.first?["body"] as? String, "Other recovery")
    }

    func testBlockedSourceTransactionStillAllowsLocalRecoveryReadAndWrite() async throws {
        let core = try await store()
        let note = try await save(core, body: "Before"), id = note["id"] as! String
        let path = note["relativePath"] as! String, file = vault.appendingPathComponent(path)
        let before = try Data(contentsOf: file), external = Data("External third version".utf8)
        let journal = await core.identityURL.appendingPathExtension("rename.json")
        let encoded = try JSONSerialization.data(withJSONObject: ["root": vault.path, "identities": [], "changes": [["path": path, "before": before.base64EncodedString(), "after": Data("Transaction after".utf8).base64EncodedString()]]])
        try encoded.write(to: journal); try external.write(to: file)
        await expectCode("RENAME_RECOVERY_REQUIRED") { _ = try await self.call(core, "queryNotes") }
        let input: [String: Any] = ["id": id, "body": "Newest protected input", "tags": [], "baseHash": note["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id, "pendingProperties": [["id": id, "baseHash": note["contentHash"]!, "name": "summary", "type": "text", "value": "Protected property"]]]
        _ = try await call(core, "saveDraft", input)
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.first?["body"] as? String, "Newest protected input")
        XCTAssertEqual((drafts.first?["pendingProperties"] as? [[String: Any]])?.first?["value"] as? String, "Protected property")
        await expectCode("RENAME_RECOVERY_REQUIRED") { _ = try await self.call(core, "saveNote", input) }
        XCTAssertEqual(try Data(contentsOf: file), external); XCTAssertEqual(try Data(contentsOf: journal), encoded)
        let reopened = try VaultStore(localDataURL: local)
        await expectCode("RENAME_RECOVERY_REQUIRED") { try await reopened.open(url: self.vault, create: false) }
        let restored = try await call(reopened, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(restored.first?["body"] as? String, "Newest protected input")
        _ = try await call(reopened, "saveDraft", input.merging(["body": "After restart"]) { _, next in next })
        XCTAssertEqual(try Data(contentsOf: file), external); XCTAssertEqual(try Data(contentsOf: journal), encoded)
    }

    func testRecoveryCleanupDoesNotRemoveANewerVersionOfTheOriginal() async throws {
        let core = try await store()
        let note = try await save(core, body: "Source"), id = note["id"] as! String
        let old = try await call(core, "saveDraft", ["id": id, "body": "Old", "tags": [], "baseHash": note["contentHash"]!])
        let fork: [String: Any] = ["id": id, "body": "Fork", "tags": [], "baseHash": note["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id, "recoveredFrom": ["draftKey": id, "revision": old["revision"]!]]
        _ = try await call(core, "saveDraft", fork)
        _ = try await call(core, "saveDraft", ["id": id, "body": "Newer independent input", "tags": [], "baseHash": note["contentHash"]!])
        _ = try await call(core, "saveNote", fork)
        let drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 1); XCTAssertEqual(drafts.first?["body"] as? String, "Newer independent input")
    }

    func testRecoveryWithPendingPropertiesRetainsOriginalUntilIntentIsCommitted() async throws {
        let core = try await store()
        let note = try await save(core, body: "Source"), id = note["id"] as! String
        let old = try await call(core, "saveDraft", ["id": id, "body": "Original intent", "tags": [], "baseHash": note["contentHash"]!])
        var fork: [String: Any] = ["id": id, "body": "Fork", "tags": [], "baseHash": note["contentHash"]!, "draftKey": UUID().uuidString.lowercased() + ":" + id, "recoveredFrom": ["draftKey": id, "revision": old["revision"]!], "pendingProperties": [["id": id, "baseHash": note["contentHash"]!, "name": "summary", "type": "text", "value": "Pending"]]]
        _ = try await call(core, "saveDraft", fork)
        let bodyCommit = try await call(core, "saveNote", fork)
        var drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertEqual(drafts.count, 2)
        _ = try await call(core, "updateNoteProperty", ["id": id, "baseHash": bodyCommit["contentHash"]!, "name": "summary", "type": "text", "value": "Pending", "create": true])
        fork["baseHash"] = NSNull(); fork["body"] = ""; fork["pendingProperties"] = []
        _ = try await call(core, "saveDraft", fork)
        drafts = try await call(core, "getDrafts")["drafts"] as! [[String: Any]]
        XCTAssertFalse(drafts.contains { $0["body"] as? String == "Original intent" })
        let fields = try await call(core, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
        XCTAssertEqual(fields.first?["value"] as? String, "Pending")
    }

    func testLossyDefinitionSwitchRejectsWholeBatchWithoutChangingAnyBytes() async throws {
        for shared in [false, true] {
          for (type, first, second) in [("date", "field: 2026-10-12\n", "field: important-beta\n"), ("checkbox", "field: true\n", "field: important-beta\n"), ("select", "field: [One]\n", "field: [One, Two]\n")] {
            vault = temporary.appendingPathComponent("lossless-\(shared)-\(type)")
            if shared { try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true) }
            let core = try await store(create: !shared)
            let aid = UUID().uuidString.lowercased(), bid = UUID().uuidString.lowercased()
            let a: URL, b: URL
            if shared {
                a = vault.appendingPathComponent("A.md"); b = vault.appendingPathComponent("B.md")
                try Data(("---\n" + first + "---\nA").utf8).write(to: a)
                try Data(("---\n" + second + "---\nB").utf8).write(to: b)
            } else {
                a = try writeNote(id: aid, filename: "A", body: "A", extra: first)
                b = try writeNote(id: bid, filename: "B", body: "B", extra: second)
            }
            let originals = try [Data(contentsOf: a), Data(contentsOf: b)]
            let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
            let note = page.first { ($0["relativePath"] as! String).hasSuffix("A.md") }!
            await expectCode("LOSSY_PROPERTY_CONVERSION") { _ = try await self.call(core, "updateNoteProperty", ["id": note["id"]!, "baseHash": note["contentHash"]!, "name": "field", "type": type, "definition": true]) }
            XCTAssertEqual(try [Data(contentsOf: a), Data(contentsOf: b)], originals)
            XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent(propertyDefinitionPath).path))
          }
        }
    }

    func testEditCreationTimePersistsAcrossReadersAndReordersNotes() async throws {
        for shared in [false, true] {
            vault = temporary.appendingPathComponent("created-time-\(shared)")
            if shared { try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true) }
            let core = try await store(create: !shared)
            let target = try await save(core, body: "First #keep")
            _ = try await save(core, body: "Second")
            let id = target["id"] as! String
            let path = vault.appendingPathComponent(target["relativePath"] as! String)
            var request: [String: Any] = ["id": id, "baseHash": target["contentHash"]!, "createdAt": "invalid"]
            await expectCode("INVALID_DATE") { _ = try await self.call(core, "setNoteCreatedAt", request) }
            request["createdAt"] = "2035-06-12T20:34:00+08:00"
            let saved = try await call(core, "setNoteCreatedAt", request)
            XCTAssertEqual(try parseDate(saved["createdAt"] as! String), try parseDate("2035-06-12T12:34:00Z"))
            XCTAssertEqual(saved["body"] as? String, "First #keep")
            await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "setNoteCreatedAt", request) }
            let reader = try VaultStore(localDataURL: temporary.appendingPathComponent("other-reader-\(shared)"))
            try await reader.open(url: vault, create: false)
            let notes = try await call(reader, "queryNotes", ["sort": "createdAt"])["notes"] as! [[String: Any]]
            XCTAssertEqual(notes.first?["relativePath"] as? String, target["relativePath"] as? String)
            XCTAssertEqual(notes.first?["createdAt"] as? String, saved["createdAt"] as? String)
            XCTAssertTrue(try String(contentsOf: path, encoding: .utf8).contains("First #keep"))
            let fields = try await call(reader, "getNoteProperties", ["id": notes[0]["id"]!])["properties"] as! [[String: Any]]
            XCTAssertFalse(fields.contains { $0["name"] as? String == creationTimePropertyKey })
        }
    }

    func testRemovingObsidianCreationOverrideRestoresIdentityDateAfterSaveAndTrash() async throws {
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let file = vault.appendingPathComponent("Field.md")
        try Data("Original".utf8).write(to: file)
        let core = try await store(create: false)
        let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
        let original = try XCTUnwrap(page.first)
        let id = original["id"] as! String
        let changed = try await call(core, "setNoteCreatedAt", ["id": id, "baseHash": original["contentHash"]!, "createdAt": "2001-01-01T00:00:00Z"])
        let edited = try await save(core, id: id, body: "Edited", hash: changed["contentHash"] as? String)
        let receipt = try await call(core, "deleteNote", ["id": id, "baseHash": edited["contentHash"]!])
        let restored = try await call(core, "restoreNote", ["trashKey": receipt["trashKey"]!, "baseHash": edited["contentHash"]!])
        XCTAssertEqual(restored["createdAt"] as? String, changed["createdAt"] as? String)
        try Data("Edited".utf8).write(to: file)
        let reread = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(reread["createdAt"] as? String, original["createdAt"] as? String)
    }

    func testPropertyWritesReturnFreshPropertiesWithoutAnotherScan() async throws {
        for shared in [false, true] {
            if shared {
                vault = temporary.appendingPathComponent("shared-write-result")
                try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            }
            let core = try await store(create: !shared)
            let id = UUID().uuidString.lowercased()
            if shared { try Data("---\naliases: [One]\nsummary: before\n---\nBody #keep".utf8).write(to: vault.appendingPathComponent("A.md")) }
            else { _ = try writeNote(id: id, body: "Body #keep", extra: "aliases: [One]\nsummary: before\n") }
            var note = (try await call(core, "queryNotes")["notes"] as! [[String: Any]]).first!
            let noteID = note["id"] as! String
            for change: [String: Any] in [
                ["name": "summary", "type": "text", "value": "after"],
                ["name": "aliases", "type": "multiSelect", "value": ["Two"], "options": [["name": "Two", "color": "red"]]],
                ["name": "aliases", "type": "multiSelect", "value": ["One", "Two"], "options": [["name": "One", "color": "blue"], ["name": "Two", "color": "red"]], "definition": true],
                ["name": "aliases", "type": "text", "definition": true],
                ["name": "summary", "remove": true]
            ] {
                let before = await core.scanCount
                note = try await call(core, "updateNoteProperty", change.merging(["id": noteID, "baseHash": note["contentHash"]!]) { _, value in value })
                let scans = await core.scanCount
                XCTAssertLessThanOrEqual(scans - before, 1)
                let returned = try XCTUnwrap(note["propertyData"] as? [String: Any])
                XCTAssertEqual(returned["contentHash"] as? String, note["contentHash"] as? String)
                let loaded = try await call(core, "getNoteProperties", ["id": noteID])
                XCTAssertEqual(returned as NSDictionary, loaded as NSDictionary)
            }
        }
    }

    func testLegacyListsUseMultiSelectWithoutLosingValues() async throws {
        for shared in [false, true] {
            if shared {
                vault = temporary.appendingPathComponent("shared-vault")
                try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            }
            let core = try await store(create: !shared)
            let values = ["One", " One ", "", "One", "[[项目]]", String(repeating: "x", count: 101), "two\nlines"]
            let encoded = String(data: try JSONSerialization.data(withJSONObject: values), encoding: .utf8)!
            let file: URL
            if shared {
                file = vault.appendingPathComponent("List.md")
                try Data("---\naliases: \(encoded)\nunknown: {nested: keep}\n---\nBody #keep".utf8).write(to: file)
            } else {
                file = try writeNote(id: UUID().uuidString.lowercased(), body: "Body #keep", extra: "aliases: \(encoded)\nunknown: {nested: keep}\n")
            }
            let config = vault.appendingPathComponent(propertyDefinitionPath)
            try FileManager.default.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{\"aliases\":{\"type\":\"list\"}}".utf8).write(to: config)
            let original = try Data(contentsOf: file)
            let page = try await call(core, "queryNotes")
            let note = (page["notes"] as! [[String: Any]]).first { ($0["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Body #keep" }!
            let id = note["id"] as! String
            let fields = try await call(core, "getNoteProperties", ["id": id])
            let property = (fields["properties"] as! [[String: Any]]).first { $0["name"] as? String == "aliases" }!
            XCTAssertEqual(property["type"] as? String, "multiSelect")
            XCTAssertEqual(property["value"] as? [String], values)
            XCTAssertEqual(try Data(contentsOf: file), original)
            var options = property["options"] as! [[String: String]]
            options.append(["name": "Added", "color": "blue"])
            let saved = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "definitionHash": fields["definitionHash"]!, "name": "aliases", "type": "multiSelect", "value": values + ["Added"], "options": options, "definition": true])
            XCTAssertEqual((saved["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), "Body #keep")
            XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("unknown: {nested: keep}"))
            if shared {
                try Data("---\naliases: [External]\n---\nOutside".utf8).write(to: vault.appendingPathComponent("Outside.md"))
            } else { _ = try writeNote(id: UUID().uuidString.lowercased(), body: "Outside", extra: "aliases: [External]\n") }
            let outsidePage = try await call(core, "queryNotes")
            let outside = (outsidePage["notes"] as! [[String: Any]]).first { ($0["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "Outside" }!
            options = options.map { ["name": $0["name"]!, "color": "green"] }
            let changed = try await call(core, "updateNoteProperty", ["id": id, "baseHash": saved["contentHash"]!, "name": "aliases", "type": "multiSelect", "value": values + ["Added"], "options": options, "definition": true])
            let external = try await call(core, "getNoteProperties", ["id": outside["id"]!])["properties"] as! [[String: Any]]
            XCTAssertEqual(external.first { $0["name"] as? String == "aliases" }?["value"] as? [String], ["External"])
            let reopened = try await store(create: !shared)
            _ = try await call(reopened, "saveNote", ["id": id, "body": "Edited body", "tags": [], "baseHash": changed["contentHash"]!])
            let after = try await call(reopened, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
            XCTAssertEqual(after.first { $0["name"] as? String == "aliases" }?["value"] as? [String], values + ["Added"])
        }
    }
    func testLegacyOptionLimitDoesNotBlockCreationOrPruneValues() async throws {
        let core = try await store()
        let values = (0..<210).map { "Option \($0)" }
        let firstId = UUID().uuidString.lowercased(), secondId = UUID().uuidString.lowercased()
        for (id, items) in [(firstId, Array(values.prefix(105))), (secondId, Array(values.suffix(105)))] {
            let encoded = String(data: try JSONSerialization.data(withJSONObject: items), encoding: .utf8)!
            _ = try writeNote(id: id, body: id, extra: "field: \(encoded)\n")
        }
        for registered in [false, true] {
            if registered { try Data("{\"field\":{\"type\":\"list\"}}".utf8).write(to: vault.appendingPathComponent(propertyDefinitionPath)) }
            let preview = try await call(core, "getNoteProperties")["properties"] as! [[String: Any]]
            XCTAssertEqual((preview.first { $0["name"] as? String == "field" }?["options"] as? [Any])?.count, 200)
            _ = try await save(core, body: "New body")
            let note = try await call(core, "getNote", ["id": firstId])
            let fields = try await call(core, "getNoteProperties", ["id": firstId])
            let property = (fields["properties"] as! [[String: Any]]).first { $0["name"] as? String == "field" }!
            _ = try await call(core, "updateNoteProperty", ["id": firstId, "baseHash": note["contentHash"]!, "name": "field", "type": "multiSelect", "value": property["value"]!, "options": property["options"]!, "definition": true])
            let after = try await call(core, "getNoteProperties", ["id": secondId])["properties"] as! [[String: Any]]
            XCTAssertEqual(after.first { $0["name"] as? String == "field" }?["value"] as? [String], Array(values.suffix(105)))
        }
    }
    func testMixedSourceTypesKeepTheirValuesWhenCreatingSharedDefinition() async throws {
        let core = try await store()
        let firstId = UUID().uuidString.lowercased(), secondId = UUID().uuidString.lowercased()
        _ = try writeNote(id: firstId, body: "A", extra: "field: One # memocard:choice={\"type\":\"select\",\"options\":[{\"name\":\"One\",\"color\":\"blue\"}]}\n")
        _ = try writeNote(id: secondId, body: "B", extra: "field: Two\n")
        let note = try await call(core, "getNote", ["id": firstId])
        _ = try await call(core, "updateNoteProperty", ["id": firstId, "baseHash": note["contentHash"]!, "name": "field", "type": "multiSelect", "definition": true])
        let fields = try await call(core, "getNoteProperties", ["id": secondId])["properties"] as! [[String: Any]]
        XCTAssertEqual(fields.first { $0["name"] as? String == "field" }?["value"] as? [String], ["Two"])
    }
    func testLegacyListCopiesAndOptionRenamesPreserveLiteralValues() async throws {
        for shared in [false, true] {
            if shared {
                vault = temporary.appendingPathComponent("shared-copy")
                try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
            }
            let core = try await store(create: !shared), values = ["One", "One", "", " spaced "]
            let encoded = String(data: try JSONSerialization.data(withJSONObject: values), encoding: .utf8)!
            for body in ["A", "B"] {
                if shared { try Data("---\naliases: \(encoded)\n---\n\(body)".utf8).write(to: vault.appendingPathComponent("\(body).md")) }
                else { _ = try writeNote(id: UUID().uuidString.lowercased(), body: body, extra: "aliases: \(encoded)\n") }
            }
            let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
            let a = page.first { ($0["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "A" }!
            let b = page.first { ($0["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) == "B" }!
            let fields = try await call(core, "getNoteProperties", ["id": a["id"]!])["properties"] as! [[String: Any]]
            let property = fields.first { $0["name"] as? String == "aliases" }!
            let copied = try await call(core, "updateNoteProperty", ["id": a["id"]!, "baseHash": a["contentHash"]!, "name": "aliases copy", "type": "multiSelect", "value": values, "options": property["options"]!, "create": true, "copyFrom": "aliases"])
            let afterCopy = try await call(core, "getNoteProperties", ["id": a["id"]!])["properties"] as! [[String: Any]]
            XCTAssertEqual(afterCopy.first { $0["name"] as? String == "aliases copy" }?["value"] as? [String], values)
            let changed = try await call(core, "updateNoteProperty", ["id": a["id"]!, "baseHash": copied["contentHash"]!, "name": "aliases", "type": "multiSelect", "value": ["Two", "Two", "", " spaced "], "options": [["name": "Two", "color": "blue"]], "definition": true, "optionRename": ["from": "One", "to": "Two"]])
            for id in [a["id"]!, b["id"]!] {
                let after = try await call(core, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
                XCTAssertEqual(after.first { $0["name"] as? String == "aliases" }?["value"] as? [String], ["Two", "Two", "", " spaced "])
            }
            await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": a["id"]!, "baseHash": changed["contentHash"]!, "name": "bad copy", "type": "multiSelect", "value": ["", "", ""], "options": [], "create": true, "copyFrom": "aliases"]) }
        }
    }
    func testPendingPropertiesSurviveReopenAndBodyCommit() async throws {
        for shared in [false, true] {
            let core = try await store(create: !shared)
            let id = UUID().uuidString.lowercased()
            let note = try await call(core, "saveNote", ["id": id, "title": "恢复属性", "body": "原文", "tags": [], "baseHash": NSNull()])
            let fieldName = "recovery-" + UUID().uuidString
            let pending: [[String: Any]] = [["id": id, "baseHash": note["contentHash"]!, "name": fieldName, "type": "text", "value": "保留属性", "create": true]]
            let input: [String: Any] = ["id": id, "title": note["title"]!, "body": "更新正文", "tags": [], "baseHash": note["contentHash"]!, "pendingProperties": pending]
            _ = try await call(core, "saveDraft", input)
            let reopened = try await store(create: !shared)
            let recoveredDrafts = try await call(reopened, "getDrafts")["drafts"] as? [[String: Any]]
            let recovered = try XCTUnwrap(recoveredDrafts?.first { $0["id"] as? String == id })
            XCTAssertEqual((recovered["pendingProperties"] as? [[String: Any]])?.first?["value"] as? String, "保留属性")
            let body = try await call(reopened, "saveNote", recovered)
            let retained = try await call(reopened, "getDrafts")["drafts"] as! [[String: Any]]
            XCTAssertTrue(retained.contains { $0["id"] as? String == id })
            let saved = try await call(reopened, "updateNoteProperty", pending[0].merging(["baseHash": body["contentHash"]!]) { _, value in value })
            XCTAssertEqual(saved["body"] as? String, "更新正文")
            let fields = try await call(reopened, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
            XCTAssertEqual(fields.first { $0["name"] as? String == fieldName }?["value"] as? String, "保留属性")
        }
    }
    func testInheritedTagsStayInPropertiesForLegacyNotes() async throws { try await inheritedTagsStayInProperties(shared: false) }
    func testInheritedTagsStayInPropertiesForObsidianNotes() async throws { try await inheritedTagsStayInProperties(shared: true) }
    private func inheritedTagsStayInProperties(shared: Bool) async throws {
        let core = try await store(create: !shared)
        let id = UUID().uuidString.lowercased()
        let input: [String: Any] = ["id": id, "title": "实际标题", "body": "实际正文 #手动", "tags": ["手动"], "inheritedTags": ["生活/记录"], "baseHash": NSNull()]
        _ = try await call(core, "saveDraft", input)
        let reopened = try await store(create: !shared)
        let drafts = try await call(reopened, "getDrafts")
        let recovered = try XCTUnwrap((drafts["drafts"] as? [[String: Any]])?.first)
        XCTAssertEqual(recovered["inheritedTags"] as? [String], ["生活/记录"])
        let saved = try await call(reopened, "saveNote", recovered)
        XCTAssertEqual(saved["body"] as? String, "实际正文 #手动")
        XCTAssertEqual(saved["tags"] as? [String], ["生活/记录", "手动"])
        let properties = try await call(reopened, "getNoteProperties", ["id": id])
        XCTAssertEqual((properties["tagProperty"] as? [String: Any])?["value"] as? [String], ["生活/记录"])
        let afterSave = try await call(reopened, "getDrafts")
        XCTAssertEqual((afterSave["drafts"] as? [Any])?.count, 0)
        let edited = try await call(reopened, "saveNote", ["id": id, "body": "继续写", "tags": [], "baseHash": saved["contentHash"]!])
        XCTAssertEqual(edited["body"] as? String, "继续写")
        XCTAssertEqual(edited["tags"] as? [String], ["生活/记录"])
        let page = try await call(reopened, "queryNotes", ["tags": ["生活"]])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.first?["id"] as? String, id)
    }

    func testNewLegacyNotesInheritLibraryProperties() async throws { try await newNotesInheritLibraryProperties(shared: false) }
    func testNewObsidianNotesInheritLibraryProperties() async throws { try await newNotesInheritLibraryProperties(shared: true) }
    private func newNotesInheritLibraryProperties(shared: Bool) async throws {
        let core = try await store(create: !shared)
        let fields = "summary: Existing\naliases: [One]\nwhen: 2026-10-11\nchecked: true\nchoice: One # memocard:choice={\"type\":\"select\",\"options\":[{\"name\":\"One\",\"color\":\"purple\"}]}\nadvanced: {nested: keep}\n"
        let source: URL
        if shared {
            source = vault.appendingPathComponent("A.md")
            try Data(("---\n" + fields + "---\nBody A").utf8).write(to: source)
        } else { source = try writeNote(id: UUID().uuidString.lowercased(), filename: "A", body: "Body A", extra: fields) }
        let before = try Data(contentsOf: source)
        let config = vault.appendingPathComponent(propertyDefinitionPath)
        try Data(#"{"choice":{"type":"multiSelect","options":[{"name":"Shared","color":"green"}]},"registered":{"type":"text"}}"#.utf8).write(to: config)
        let preview = try await call(core, "getNoteProperties")
        let properties = preview["properties"] as! [[String: Any]]
        XCTAssertEqual(properties.map { $0["name"] as! String }, ["aliases", "checked", "choice", "registered", "summary", "when"])
        XCTAssertEqual(properties.first { $0["name"] as? String == "checked" }?["value"] as? Bool, false)
        XCTAssertEqual(properties.first { $0["name"] as? String == "when" }?["value"] as? String, "")
        XCTAssertEqual(properties.first { $0["name"] as? String == "choice" }?["type"] as? String, "multiSelect")
        XCTAssertEqual(properties.first { $0["name"] as? String == "choice" }?["value"] as? [String], [])
        XCTAssertEqual(properties.first { $0["name"] as? String == "choice" }?["options"] as? [[String: String]], [["name": "Shared", "color": "green"]])
        XCTAssertEqual(try Data(contentsOf: source), before)
        let initialPage = try await call(core, "queryNotes")
        XCTAssertEqual((initialPage["notes"] as! [[String: Any]]).count, 1)
        let note = try await save(core, body: "New content"), id = note["id"] as! String
        let saved = try await call(core, "getNoteProperties", ["id": id])
        XCTAssertEqual(saved["properties"] as! NSArray, properties as NSArray)
        XCTAssertEqual(note["body"] as? String, "New content")
        XCTAssertEqual(try Data(contentsOf: source), before)
        let reopened = try await store(create: !shared)
        let reloaded = try await call(reopened, "getNoteProperties", ["id": id])
        XCTAssertEqual(reloaded["properties"] as! NSArray, properties as NSArray)
        let edited = try await save(reopened, id: id, body: "Edited", hash: note["contentHash"] as? String)
        let afterEdit = try await call(reopened, "getNoteProperties", ["id": id])
        XCTAssertEqual(afterEdit["properties"] as! NSArray, properties as NSArray)
        try Data("{broken".utf8).write(to: config)
        await expectCode("INVALID_PROPERTY") { _ = try await self.save(reopened, body: "Must not create") }
        let finalPage = try await call(reopened, "queryNotes")
        XCTAssertEqual((finalPage["notes"] as! [[String: Any]]).count, 2)
        XCTAssertEqual(edited["body"] as? String, "Edited")
    }

    func testLegacyMissingLibraryFieldsStayVirtualUntilEdited() async throws { try await missingLibraryFieldsStayVirtual(shared: false) }
    func testObsidianMissingLibraryFieldsStayVirtualUntilEdited() async throws { try await missingLibraryFieldsStayVirtual(shared: true) }
    private func missingLibraryFieldsStayVirtual(shared: Bool) async throws {
        let core = try await store(create: !shared)
        let a = vault.appendingPathComponent(shared ? "A.md" : "notes/A.md"), b = vault.appendingPathComponent(shared ? "B.md" : "notes/B.md")
        if shared {
            try Data("---\nsummary: Original\n---\nBody A".utf8).write(to: a)
            try Data("Body B".utf8).write(to: b)
        } else {
            _ = try writeNote(id: UUID().uuidString.lowercased(), filename: "A", body: "Body A", extra: "summary: Original\n")
            _ = try writeNote(id: UUID().uuidString.lowercased(), filename: "B", body: "Body B")
        }
        let config = vault.appendingPathComponent(propertyDefinitionPath)
        try Data(#"{"choice":{"type":"select","options":[{"name":"One","color":"blue"}]},"checked":{"type":"checkbox"},"when":{"type":"date"}}"#.utf8).write(to: config)
        let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
        let aid = page.first { $0["body"] as? String == "Body A" }!["id"] as! String, bid = page.first { $0["body"] as? String == "Body B" }!["id"] as! String
        let originalA = try Data(contentsOf: a), originalB = try Data(contentsOf: b)
        func fields(_ id: String) async throws -> [[String: Any]] { try await call(core, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]] }
        let initial = try await fields(bid)
        XCTAssertEqual(initial.map { $0["name"] as! String }, ["checked", "choice", "summary", "when"])
        XCTAssertEqual(initial.first { $0["name"] as? String == "checked" }?["value"] as? Bool, false)
        XCTAssertEqual(initial.first { $0["name"] as? String == "summary" }?["value"] as? String, "")
        let aFields = try await fields(aid)
        XCTAssertEqual(aFields.first { $0["name"] as? String == "summary" }?["value"] as? String, "Original")
        XCTAssertEqual(try Data(contentsOf: a), originalA); XCTAssertEqual(try Data(contentsOf: b), originalB)
        let misses = await core.propertyParseMissCount
        _ = try await fields(bid)
        let warmMisses = await core.propertyParseMissCount
        XCTAssertEqual(warmMisses, misses)
        var note = try await call(core, "getNote", ["id": bid])
        note = try await save(core, id: bid, body: "Edited body", hash: note["contentHash"] as? String)
        XCTAssertFalse(String(decoding: try Data(contentsOf: b), as: UTF8.self).contains("summary:"))
        func change(_ params: [String: Any]) async throws -> [String: Any] {
            let note = try await call(core, "getNote", ["id": bid]), data = try await call(core, "getNoteProperties", ["id": bid])
            return try await call(core, "updateNoteProperty", params.merging(["id": bid, "baseHash": note["contentHash"]!, "definitionHash": data["definitionHash"]!]) { first, _ in first })
        }
        let beforeOptions = try Data(contentsOf: b)
        _ = try await change(["name": "choice", "type": "select", "value": "", "options": [["name": "One", "color": "purple"]], "definition": true])
        XCTAssertEqual(try Data(contentsOf: b), beforeOptions)
        _ = try await change(["name": "summary copy", "type": "text", "value": "", "create": true, "copyFrom": "summary"])
        var source = String(decoding: try Data(contentsOf: b), as: UTF8.self)
        XCTAssertTrue(source.contains("\"summary copy\": \"\"")); XCTAssertFalse(source.contains("\"summary\":"))
        let result = try await change(["name": "choice", "type": "select", "value": "One", "options": [["name": "One", "color": "purple"]]])
        let loaded = try await call(core, "getNoteProperties", ["id": bid])
        XCTAssertEqual(result["propertyData"] as! NSDictionary, loaded as NSDictionary)
        source = String(decoding: try Data(contentsOf: b), as: UTF8.self)
        XCTAssertTrue(source.contains("\"choice\": \"One\"")); XCTAssertFalse(source.contains("\"when\":")); XCTAssertFalse(source.contains("\"checked\":"))
        XCTAssertEqual(try Data(contentsOf: a), originalA)
        _ = try await change(["name": "when", "type": "date", "value": "2026-10-13"])
        _ = try await change(["name": "checked", "type": "checkbox", "value": true])
        _ = try await change(["name": "choice", "remove": true])
        let cleared = try await fields(bid)
        XCTAssertFalse(cleared.contains { $0["name"] as? String == "choice" })
        XCTAssertEqual(cleared.first { $0["name"] as? String == "when" }?["value"] as? String, "2026-10-13")
        XCTAssertEqual(cleared.first { $0["name"] as? String == "checked" }?["value"] as? Bool, true)
        let beforeRemove = try Data(contentsOf: b)
        await expectCode("INVALID_PROPERTY") { _ = try await change(["name": "choice", "remove": true]) }; XCTAssertEqual(try Data(contentsOf: b), beforeRemove)
        _ = try await change(["name": "new field", "type": "text", "value": "Value", "create": true])
        let inherited = try await fields(aid)
        XCTAssertEqual(inherited.first { $0["name"] as? String == "new field" }?["value"] as? String, "")
        XCTAssertEqual(try Data(contentsOf: a), originalA)
        let beforeReopen = try await fields(bid)
        let reopened = try await store(create: !shared)
        let afterReopen = try await call(reopened, "getNoteProperties", ["id": bid])["properties"] as! [[String: Any]]
        XCTAssertEqual(afterReopen as NSArray, beforeReopen as NSArray)
    }

    func testLegacyLibraryDeletionRemovesEveryValueAndDefinition() async throws { try await libraryDeletionRemovesEveryValue(shared: false) }
    func testObsidianLibraryDeletionRemovesEveryValueAndDefinition() async throws { try await libraryDeletionRemovesEveryValue(shared: true) }
    private func libraryDeletionRemovesEveryValue(shared: Bool) async throws {
        let core = try await store(create: !shared)
        var files: [URL] = []
        for index in 0..<3 {
            let name = ["A", "B", "C"][index], fields = (index < 2 ? "field: Value \(index)\n" : "") + "keep: Keep\n"
            if shared {
                let file = vault.appendingPathComponent("\(name).md")
                try Data("---\n\(fields)---\nBody \(index)".utf8).write(to: file); files.append(file)
            } else { files.append(try writeNote(id: UUID().uuidString.lowercased(), filename: name, body: "Body \(index)", extra: fields)) }
        }
        let config = vault.appendingPathComponent(propertyDefinitionPath)
        try Data(#"{"field":{"type":"text"},"onlySchema":{"type":"date"},"keep":{"type":"text"}}"#.utf8).write(to: config)
        let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
        let c = page.first { $0["body"] as? String == "Body 2" }!, b = page.first { $0["body"] as? String == "Body 1" }!, cid = c["id"] as! String
        func fields(_ id: String) async throws -> [String: Any] { try await call(core, "getNoteProperties", ["id": id]) }
        let before = try Data(contentsOf: files[2]), initial = try await fields(cid), staleHash = initial["definitionHash"]!
        let result = try await call(core, "updateNoteProperty", ["id": cid, "baseHash": c["contentHash"]!, "definitionHash": staleHash, "name": "field", "remove": true])
        let current = try await fields(cid)
        XCTAssertEqual(result["propertyData"] as! NSDictionary, current as NSDictionary)
        for note in page {
            let values = try await fields(note["id"] as! String)["properties"] as! [[String: Any]]
            XCTAssertFalse(values.contains { $0["name"] as? String == "field" })
            XCTAssertEqual(values.first { $0["name"] as? String == "keep" }?["value"] as? String, "Keep")
        }
        for file in files { XCTAssertFalse(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("field:")) }
        XCTAssertEqual(try Data(contentsOf: files[2]), before)
        let definitions = try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as! [String: Any]
        XCTAssertEqual(Set(definitions.keys), Set(["onlySchema", "keep"]))
        let freshB = try await call(core, "getNote", ["id": b["id"]!])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": b["id"]!, "baseHash": freshB["contentHash"]!, "definitionHash": staleHash, "name": "field", "type": "text", "value": "Stale"]) }
        _ = try await call(core, "updateNoteProperty", ["id": cid, "baseHash": c["contentHash"]!, "definitionHash": current["definitionHash"]!, "name": "onlySchema", "remove": true])
        XCTAssertEqual(try Data(contentsOf: files[2]), before)
        let preview = try await call(core, "getNoteProperties")["properties"] as! [[String: Any]]
        XCTAssertEqual(preview.map { $0["name"] as! String }, ["keep"])
        let saved = try await save(core, body: "New")
        let savedFields = try await fields(saved["id"] as! String)["properties"] as! [[String: Any]]
        XCTAssertEqual(savedFields.map { $0["name"] as! String }, ["keep"])
        let reopened = try await store(create: !shared)
        let reloaded = try await call(reopened, "getNoteProperties", ["id": b["id"]!])["properties"] as! [[String: Any]]
        XCTAssertEqual(reloaded.map { $0["name"] as! String }, ["keep"])
    }

    func testLibraryDeletionRejectsReadonlyValueWithoutPartialChanges() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let a = try writeNote(id: id, filename: "A", extra: "field: One\n"), b = try writeNote(id: UUID().uuidString.lowercased(), filename: "B", extra: "field: {nested: keep}\n")
        let config = vault.appendingPathComponent(propertyDefinitionPath)
        try Data(#"{"field":{"type":"text"}}"#.utf8).write(to: config)
        let originals = try [a, b, config].map { try Data(contentsOf: $0) }, note = try await call(core, "getNote", ["id": id])
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "field", "remove": true]) }
        XCTAssertEqual(try [a, b, config].map { try Data(contentsOf: $0) }, originals)
    }

    func testInterruptedLibraryDeletionRestoresEveryValueAndDefinition() async throws {
        let core = try await store()
        let ids = [UUID().uuidString.lowercased(), UUID().uuidString.lowercased()]
        let files = try ids.map { try writeNote(id: $0, extra: "field: Original\n") }
        let config = vault.appendingPathComponent(propertyDefinitionPath), definition = Data(#"{"field":{"type":"text"}}"#.utf8)
        try definition.write(to: config)
        _ = try await call(core, "queryNotes")
        let originals = try files.map { try Data(contentsOf: $0) }
        let after = try originals.enumerated().map { index, data in try patchNoteProperty(data, change: PropertyChange(id: ids[index], baseHash: "", name: "field", type: nil, value: nil, remove: true, create: nil)) }
        var changes = files.indices.map { ["path": "notes/\(ids[$0]).md", "before": originals[$0].base64EncodedString(), "after": after[$0].base64EncodedString()] }
        changes.append(["path": propertyDefinitionPath, "before": definition.base64EncodedString(), "after": Data("{}".utf8).base64EncodedString()])
        let journal = await core.identityURL.appendingPathExtension("rename.json")
        try JSONSerialization.data(withJSONObject: ["root": vault.path, "changes": changes, "identities": []]).write(to: journal)
        try after[0].write(to: files[0]); try Data("{}".utf8).write(to: config)
        let reopened = try await store()
        _ = try await call(reopened, "queryNotes")
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, originals)
        XCTAssertEqual(try Data(contentsOf: config), definition)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
    }

    func testExistingNotesShareInferredPropertyTypesAndOrder() async throws {
        let core = try await store()
        let firstID = UUID().uuidString.lowercased(), secondID = UUID().uuidString.lowercased()
        let a = try writeNote(id: firstID, filename: "A", body: "Body A", extra: "tail: A\nfield: 12\nchecked: false\n")
        let b = try writeNote(id: secondID, filename: "B", body: "Body B", extra: "field: Text\ntail: B\n")
        let originals = try [Data(contentsOf: a), Data(contentsOf: b)]
        let first = try await call(core, "getNoteProperties", ["id": firstID])["properties"] as! [[String: Any]]
        let second = try await call(core, "getNoteProperties", ["id": secondID])["properties"] as! [[String: Any]]
        XCTAssertEqual(first.compactMap { $0["name"] as? String }, ["checked", "field", "tail"])
        XCTAssertEqual(second.compactMap { $0["name"] as? String }, ["checked", "field", "tail"])
        XCTAssertEqual(first.first { $0["name"] as? String == "field" }?["type"] as? String, "text")
        XCTAssertEqual(first.first { $0["name"] as? String == "field" }?["value"] as? String, "12")
        XCTAssertEqual(second.first { $0["name"] as? String == "field" }?["type"] as? String, "text")
        XCTAssertNil(first.first { $0["name"] as? String == "checked" }?["missing"])
        XCTAssertEqual(second.first { $0["name"] as? String == "checked" }?["missing"] as? Bool, true)
        XCTAssertEqual(try [Data(contentsOf: a), Data(contentsOf: b)], originals)
    }

    func testVaultPropertyDefinitionsSynchronizeTypesOptionsAndKeepValuesIndependent() async throws {
        try await verifySharedPropertyDefinitions(shared: false)
    }

    func testObsidianPropertyDefinitionsSynchronizeAndPersistAfterReopen() async throws {
        try await verifySharedPropertyDefinitions(shared: true)
    }

    private func verifySharedPropertyDefinitions(shared: Bool) async throws {
        let core = try await store(create: !shared)
        let aid = UUID().uuidString.lowercased(), bid = UUID().uuidString.lowercased()
        func choice(_ name: String, _ color: String) -> String {
            "field: \"\(name)\" # memocard:choice={\"type\":\"select\",\"options\":[{\"name\":\"\(name)\",\"color\":\"\(color)\"}]}\nother: keep\n"
        }
        if shared {
            try Data(("---\r\n" + choice("设计", "blue").replacingOccurrences(of: "\n", with: "\r\n") + "---\r\nBody A").utf8).write(to: vault.appendingPathComponent("A.md"))
            try Data(("---\n" + choice("开发", "green") + "---\nBody B").utf8).write(to: vault.appendingPathComponent("B.md"))
        } else {
            _ = try writeNote(id: aid, filename: "A", body: "Body A", extra: choice("设计", "blue"))
            _ = try writeNote(id: bid, filename: "B", body: "Body B", extra: choice("开发", "green"))
        }
        let unrelated = vault.appendingPathComponent(shared ? "Unrelated.md" : "notes/Unrelated.md")
        if shared { try Data("---\nunrelated: keep\n---\nUnrelated".utf8).write(to: unrelated) }
        else { _ = try writeNote(id: UUID().uuidString.lowercased(), filename: "Unrelated", body: "Unrelated", extra: "unrelated: keep\n") }
        let untouched = try Data(contentsOf: unrelated)
        let page = try await call(core, "queryNotes")["notes"] as! [[String: Any]]
        let firstID = page.first { ($0["relativePath"] as! String).hasSuffix("A.md") }!["id"] as! String
        let secondID = page.first { ($0["relativePath"] as! String).hasSuffix("B.md") }!["id"] as! String
        func fields(_ id: String) async throws -> [String: Any] { try await call(core, "getNoteProperties", ["id": id]) }
        func field(_ id: String) async throws -> [String: Any] { try await (fields(id)["properties"] as! [[String: Any]]).first { $0["name"] as? String == "field" }! }
        func change(_ options: [[String: String]], _ value: [String], _ extra: [String: Any] = [:]) async throws {
            let note = try await call(core, "getNote", ["id": firstID])
            let data = try await fields(firstID)
            var params: [String: Any] = ["id": firstID.uppercased(), "baseHash": note["contentHash"]!, "definitionHash": data["definitionHash"]!, "name": "field", "type": "multiSelect", "options": options, "value": value, "definition": true]
            params.merge(extra) { _, next in next }
            _ = try await call(core, "updateNoteProperty", params)
        }
        var options = [["name": "设计", "color": "blue"], ["name": "开发", "color": "green"]]
        let initial = try await fields(firstID), initialField = try await field(firstID)
        XCTAssertEqual(initialField["options"] as? [[String: String]], options)
        try await change(options, ["设计"])
        var a = try await field(firstID), b = try await field(secondID)
        XCTAssertEqual(a["type"] as? String, "multiSelect"); XCTAssertEqual(b["type"] as? String, "multiSelect")
        XCTAssertEqual(a["value"] as? [String], ["设计"]); XCTAssertEqual(b["value"] as? [String], ["开发"])
        let fresh = try await call(core, "getNote", ["id": secondID])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": secondID, "baseHash": fresh["contentHash"]!, "definitionHash": initial["definitionHash"]!, "name": "field", "type": "multiSelect", "value": [String]()]) }
        options[0]["color"] = "purple"
        try await change(options, ["设计"])
        b = try await field(secondID); XCTAssertEqual(b["options"] as? [[String: String]], options)
        options[1]["name"] = "工程"
        try await change(options, ["设计"], ["optionRename": ["from": "开发", "to": "工程"]])
        b = try await field(secondID); XCTAssertEqual(b["value"] as? [String], ["工程"])
        options.removeFirst()
        try await change(options, [])
        a = try await field(firstID); b = try await field(secondID)
        XCTAssertEqual(a["value"] as? [String], []); XCTAssertEqual(b["value"] as? [String], ["工程"])
        options.append(["name": "写作", "color": "blue"])
        try await change(options, ["写作"])
        let note = try await call(core, "getNote", ["id": secondID]), schema = try await fields(secondID)
        _ = try await call(core, "updateNoteProperty", ["id": secondID, "baseHash": note["contentHash"]!, "definitionHash": schema["definitionHash"]!, "name": "field", "type": "multiSelect", "value": [String](), "options": options])
        a = try await field(firstID); b = try await field(secondID)
        XCTAssertEqual(a["value"] as? [String], ["写作"]); XCTAssertEqual(b["value"] as? [String], [])
        XCTAssertEqual(try Data(contentsOf: unrelated), untouched)
        for (id, body) in [(firstID, "Body A"), (secondID, "Body B")] {
            let current = try await call(core, "getNote", ["id": id])
            XCTAssertEqual(current["body"] as? String, body)
            let properties = try await fields(id)["properties"] as! [[String: Any]]
            XCTAssertEqual(properties.first { $0["name"] as? String == "other" }?["value"] as? String, "keep")
        }
        let reopened = try await store(create: false)
        let persisted = try await call(reopened, "getNoteProperties", ["id": secondID])["properties"] as! [[String: Any]]
        let persistedField = persisted.first { $0["name"] as? String == "field" }!
        XCTAssertEqual(persistedField["type"] as? String, "multiSelect")
        XCTAssertEqual(persistedField["options"] as? [[String: String]], options)
        XCTAssertEqual(persistedField["value"] as? [String], [])
        try Data("{broken".utf8).write(to: vault.appendingPathComponent(propertyDefinitionPath))
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(reopened, "getNoteProperties", ["id": firstID]) }
    }

    func testSharedDefinitionRejectsReadonlyNotesWithoutPartialChanges() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let a = try writeNote(id: id, body: "A", extra: "field: One\n")
        let b = try writeNote(id: UUID().uuidString.lowercased(), body: "B", extra: "field: {nested: Two}\n")
        let originals = try [Data(contentsOf: a), Data(contentsOf: b)]
        let note = try await call(core, "getNote", ["id": id])
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "field", "type": "list", "definition": true]) }
        XCTAssertEqual(try [Data(contentsOf: a), Data(contentsOf: b)], originals)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent(propertyDefinitionPath).path))
    }

    func testInterruptedPropertyDefinitionBatchRestoresNotesAndRegistry() async throws {
        let core = try await store(), id = UUID().uuidString.lowercased()
        let file = try writeNote(id: id, body: "Body", extra: "field: One\n")
        _ = try await call(core, "queryNotes")
        let original = try Data(contentsOf: file), after = Data("partial note update".utf8)
        let config = vault.appendingPathComponent(propertyDefinitionPath), definition = Data("{\"field\":{\"type\":\"list\"}}".utf8)
        let journal = await core.identityURL.appendingPathExtension("rename.json")
        let changes: [[String: Any]] = [["path": "notes/\(id).md", "before": original.base64EncodedString(), "after": after.base64EncodedString()], ["path": propertyDefinitionPath, "after": definition.base64EncodedString()]]
        let encoded = try JSONSerialization.data(withJSONObject: ["root": vault.path, "changes": changes, "identities": []])
        try after.write(to: file); try definition.write(to: config); try encoded.write(to: journal)
        _ = try await call(core, "queryNotes")
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        try after.write(to: file); try Data("external config".utf8).write(to: config); try encoded.write(to: journal)
        await expectCode("RENAME_RECOVERY_REQUIRED") { _ = try await self.call(core, "queryNotes") }
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "external config")
        XCTAssertEqual(try Data(contentsOf: file), after)
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
    }

    func testContentTypePreservesLegacyField() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let path = try writeNote(id: id, body: "正文", extra: "contentTypeOverride: text\n")
        let read = try await call(core, "getNote", ["id": id])
        XCTAssertNil(read["contentTypeOverride"])
        let fields = try await call(core, "getNoteProperties", ["id": id])
        let custom = (fields["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "contentTypeOverride" }
        XCTAssertEqual(custom?["editable"] as? Bool, true)
        let fixed = try await call(core, "updateNoteProperty", ["id": id, "baseHash": read["contentHash"]!, "name": ContentType.propertyKey, "type": "text", "value": "image"])
        XCTAssertEqual(fixed["contentTypeOverride"] as? String, "image")
        let cleared = try await call(core, "updateNoteProperty", ["id": id, "baseHash": fixed["contentHash"]!, "name": ContentType.propertyKey, "remove": true])
        XCTAssertNil(cleared["contentTypeOverride"])
        let source = try String(contentsOf: path, encoding: .utf8)
        XCTAssertTrue(source.contains("contentTypeOverride: text\n"))
        XCTAssertFalse(source.contains("memocard:contentTypeOverride"))
    }

    func testPhotoRemovalCommitsBodyCoverAndOrderTogether() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let id = UUID().uuidString.lowercased()
        let file = try writeNote(id: id, body: "![](a.png)\n\n![](b.png)", extra: "cover: a.png # memocard:type=image\n")
        let note = try await call(core, "getNote", ["id": id])
        let hash = try XCTUnwrap(note["contentHash"] as? String)
        let original = try Data(contentsOf: file)
        await expectCode("PHOTOS_CHANGED") {
            _ = try await core.removePhotoFromNote(id: id, baseHash: hash, body: "![](b.png)", covers: ["missing.png"],
                                                   remainingOrder: [], expectedBinding: binding)
        }
        XCTAssertEqual(try Data(contentsOf: file), original)
        let updated = try await core.removePhotoFromNote(id: id, baseHash: hash, body: "![](b.png)", covers: ["a.png"],
                                                         remainingOrder: ["0:b.png"], expectedBinding: binding)
        let reopened = try await call(core, "getNote", ["id": id, "includeCardPreview": true])
        XCTAssertEqual(reopened["body"] as? String, "![](b.png)")
        XCTAssertEqual(reopened["photoOrder"] as? [String], ["0:b.png"])
        XCTAssertEqual(reopened["contentHash"] as? String, updated)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("a.png"))
        await expectCode("HASH_CONFLICT") {
            _ = try await core.removePhotoFromNote(id: id, baseHash: hash, body: "", covers: [], remainingOrder: nil, expectedBinding: binding)
        }
    }

    func testPhotoOrderPersistsWithoutMovingBodyOrCoverProperties() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let body = "正文 ![原图](a.png)\n\n<figure><img src=\"b.png\" data-image-caption=\"图注\"></figure>"
        let path = try writeNote(id: id, body: body, extra: "cover: ./cover.png # memocard:type=image\n")
        let note = try await call(core, "getNote", ["id": id])
        let order = ["0:b.png", "0:./cover.png", "0:a.png"]
        let change: [String: Any] = ["id": id, "baseHash": note["contentHash"]!, "name": NotePhotoOrder.propertyKey, "type": "list", "value": order]
        let updated = try await call(core, "updateNoteProperty", change)
        XCTAssertEqual(updated["photoOrder"] as? [String], order)
        let reopened = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(reopened["photoOrder"] as? [String], order)
        XCTAssertEqual(reopened["body"] as? String, body)
        XCTAssertTrue(try String(contentsOf: path, encoding: .utf8).contains("cover: ./cover.png # memocard:type=image"))
        let properties = try await call(core, "getNoteProperties", ["id": id])
        XCTAssertFalse((properties["properties"] as? [[String: Any]] ?? []).contains { $0["name"] as? String == NotePhotoOrder.propertyKey })
        let card = NoteCardContent.read(body: "![](a.png)\n\n![](b.png)\n\n![](new.png)", tags: [], covers: ["./cover.png"], photoOrder: order)
        XCTAssertEqual(card.images, ["b.png", "./cover.png", "a.png", "new.png"])
        let repeated = NoteCardContent.read(body: "![](a.png)\n\n![](b.png)\n\n![](b.png)", tags: [], covers: [],
                                            photoOrder: ["1:b.png", "0:a.png", "0:b.png"])
        XCTAssertEqual(repeated.images, ["b.png", "a.png"])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", change) }
    }

    func testContentTypeOverrideIsNoteLocalAndVersionChecked() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let path = try writeNote(id: id, body: "正文", extra: "内容类型: 自定义\n")
        let original = try Data(contentsOf: path)
        let read = try await call(core, "getNote", ["id": id])
        XCTAssertNil(read["contentTypeOverride"])
        XCTAssertEqual(try Data(contentsOf: path), original)
        let fixed = try await call(core, "updateNoteProperty", ["id": id, "baseHash": read["contentHash"]!, "name": ContentType.propertyKey, "type": "text", "value": "image"])
        XCTAssertEqual(fixed["contentTypeOverride"] as? String, "image")
        let page = try await call(core, "queryNotes", ["includeCardPreview": true])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.first?["contentTypeOverride"] as? String, "image")
        await expectCode("HASH_CONFLICT") {
            _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": read["contentHash"]!, "name": ContentType.propertyKey, "remove": true])
        }
        let cleared = try await call(core, "updateNoteProperty", ["id": id, "baseHash": fixed["contentHash"]!, "name": ContentType.propertyKey, "remove": true])
        XCTAssertNil(cleared["contentTypeOverride"])
        let source = try String(contentsOf: path, encoding: .utf8)
        XCTAssertFalse(source.contains("contentTypeOverride"))
        XCTAssertTrue(source.contains("内容类型: 自定义"))
    }

    func testPropertyOnlyImageFilterCountsVisibleCovers() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id, body: String(repeating: "字", count: 100), extra: "cover: ./cover.png # memocard:type=image\n")
        let page = try await call(core, "queryNotes", ["quickFilter": "images"])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.first?["id"] as? String, id)
        XCTAssertEqual((page["filterCounts"] as? [String: Int])?["images"], 1)
    }

    func testHomeCardPropertiesFollowVisibleLayoutAndAreOptIn() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id, body: "Body", extra: """
        a: First by name
        z: First by layout
        hidden: Hidden text
        front: "../assets/front.png" # memocard:type=image
        second: "../assets/second.png" # memocard:type=image
        hiddenImage: "../assets/hidden.png" # memocard:type=image

        """)
        let layout = try await call(core, "getPropertyLayout")
        _ = try await call(core, "setPropertyLayout", [
            "order": ["property:hidden", "property:z", "property:second", "property:front"],
            "visibility": ["property:hidden": "hidden", "property:hiddenImage": "hidden"],
            "baseHash": layout["contentHash"]!,
        ])
        let regular = try await call(core, "queryNotes")
        XCTAssertNil((regular["notes"] as? [[String: Any]])?.first?["cardPreview"])
        let home = try await call(core, "queryNotes", ["includeCardPreview": true])
        let preview = (home["notes"] as? [[String: Any]])?.first?["cardPreview"] as? [String: Any]
        XCTAssertEqual(preview?["text"] as? String, "First by layout")
        XCTAssertEqual(preview?["images"] as? [String], ["../assets/second.png", "../assets/front.png"])
        let plainNote = try await call(core, "getNote", ["id": id])
        XCTAssertNil(plainNote["cardPreview"])
        let detail = try await call(core, "getNote", ["id": id, "includeCardPreview": true])
        let detailPreview = try XCTUnwrap(detail["cardPreview"] as? [String: Any])
        XCTAssertEqual(detailPreview["images"] as? [String], preview?["images"] as? [String])
    }

    func testPropertyLayoutPersistsAcrossClientsWithoutRewritingNotesAndRejectsStaleVersions() async throws {
        let core = try await store()
        let path = try writeNote(id: UUID().uuidString.lowercased(), body: "Body #keep", extra: "summary: One\n")
        let original = try Data(contentsOf: path)
        let modified = try FileManager.default.attributesOfItem(atPath: path.path)[.modificationDate] as? Date
        let initial = try await call(core, "getPropertyLayout")
        XCTAssertEqual(initial["order"] as? [String], [])
        XCTAssertEqual(initial["visibility"] as? [String: String], [:])
        let config = vault.appendingPathComponent(".memocard/property-layout.json")
        _ = try await call(core, "setPropertyLayout", ["order": [], "visibility": [:], "baseHash": initial["contentHash"]!])
        XCTAssertFalse(FileManager.default.fileExists(atPath: config.path))
        let order = ["property:summary", "system:tags", "property:absent-on-this-note"]
        let visibility = ["system:tags": "hide-empty", "system:filename": "hidden", "property:absent-on-this-note": "always"]
        let saved = try await call(core, "setPropertyLayout", ["order": order, "visibility": visibility, "baseHash": initial["contentHash"]!])
        XCTAssertEqual(saved["order"] as? [String], order)
        XCTAssertEqual(saved["visibility"] as? [String: String], visibility)
        let stored = try Data(contentsOf: config)
        let disk = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [String: Any])
        XCTAssertEqual(Set(disk.keys), ["order", "visibility"])
        let other = try VaultStore(localDataURL: temporary.appendingPathComponent("independent-layout-client"))
        try await other.open(url: vault, create: false)
        let loaded = try await call(other, "getPropertyLayout")
        XCTAssertEqual(loaded["order"] as? [String], order)
        XCTAssertEqual(loaded["visibility"] as? [String: String], visibility)
        XCTAssertEqual(loaded["contentHash"] as? String, saved["contentHash"] as? String)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(other, "setPropertyLayout", ["order": [], "visibility": [:], "baseHash": initial["contentHash"]!]) }
        XCTAssertEqual(try Data(contentsOf: config), stored)
        XCTAssertEqual(try Data(contentsOf: path), original)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: path.path)[.modificationDate] as? Date, modified)
        let capabilities = try await call(core, "getStatus")["capabilities"] as! [String]
        XCTAssertTrue(capabilities.contains("getPropertyLayout"))
        XCTAssertTrue(capabilities.contains("setPropertyLayout"))
    }

    func testPropertyLayoutRejectsInvalidInputAndCorruptStoredFilesWithoutOverwriting() async throws {
        let core = try await store()
        let initial = try await call(core, "getPropertyLayout")
        let invalid: [[String: Any]] = [
            ["order": ["system:tags", "system:tags"], "visibility": [:]],
            ["order": ["system:unknown"], "visibility": [:]],
            ["order": ["property:"], "visibility": [:]],
            ["order": ["property:name\n"], "visibility": [:]],
            ["order": [], "visibility": ["__proto__": "always"]],
            ["order": [], "visibility": ["system:tags": "sometimes"]],
            ["order": [:], "visibility": [:]],
            ["order": [], "visibility": ["system:tags": false]],
        ]
        for var params in invalid {
            params["baseHash"] = initial["contentHash"]!
            await expectCode("INVALID_PROPERTY_LAYOUT") { _ = try await self.call(core, "setPropertyLayout", params) }
        }
        let path = vault.appendingPathComponent(".memocard/property-layout.json")
        for raw in ["{broken", "[]", "{\"order\":[],\"visibility\":{},\"extra\":true}", "{\"order\":[],\"visibility\":[]}", "{\"order\":[\"system:tags\",\"system:tags\"],\"visibility\":{}}"] {
            try Data(raw.utf8).write(to: path)
            await expectCode("INVALID_PROPERTY_LAYOUT") { _ = try await self.call(core, "getPropertyLayout") }
            await expectCode("INVALID_PROPERTY_LAYOUT") { _ = try await self.call(core, "setPropertyLayout", ["order": [], "visibility": [:], "baseHash": initial["contentHash"]!]) }
            XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), raw)
        }
    }

    func testPropertyLayoutRetainsEmptyDefaultsAndPreservesNoncanonicalNoOpBytes() async throws {
        let core = try await store()
        let path = vault.appendingPathComponent(".memocard/property-layout.json")
        try Data().write(to: path)
        let empty = try await call(core, "getPropertyLayout")
        XCTAssertEqual(empty["order"] as? [String], [])
        let key = "property:" + String(repeating: "长", count: 150)
        let raw = "{\n \"visibility\":{\"property:__proto__\":\"hidden\",\"\(key)\":\"hide-empty\"}, \"order\":[\"property:__proto__\",\"\(key)\"]\n}"
        try Data(raw.utf8).write(to: path)
        let loaded = try await call(core, "getPropertyLayout")
        let saved = try await call(core, "setPropertyLayout", ["order": loaded["order"]!, "visibility": loaded["visibility"]!, "baseHash": loaded["contentHash"]!])
        XCTAssertEqual(saved["contentHash"] as? String, loaded["contentHash"] as? String)
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), raw)
    }

    func testPropertyLayoutChecksVaultScopeAndRejectsSymlinkConfiguration() async throws {
        let core = try await store()
        let initial = try await call(core, "getPropertyLayout")
        for operation in ["getPropertyLayout", "setPropertyLayout"] {
            await expectCode("VAULT_CHANGED") { _ = try await self.call(core, operation, ["vaultId": "another-vault"]) }
            await expectCode("UNAUTHORIZED") { _ = try await self.call(core, operation, ["vaultBinding": UUID().uuidString.lowercased()]) }
        }
        let outside = temporary.appendingPathComponent("outside-layout.json")
        let original = Data("{\"order\":[],\"visibility\":{}}".utf8)
        try original.write(to: outside)
        try FileManager.default.createSymbolicLink(at: vault.appendingPathComponent(".memocard/property-layout.json"), withDestinationURL: outside)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await self.call(core, "getPropertyLayout") }
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await self.call(core, "setPropertyLayout", ["order": ["system:tags"], "visibility": [:], "baseHash": initial["contentHash"]!]) }
        XCTAssertEqual(try Data(contentsOf: outside), original)
    }

    func testPropertyIconsPersistWithoutRewritingNotes() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let file = try writeNote(id: id, body: "First", extra: "summary: One\n")
        let original = try Data(contentsOf: file)
        let initial = try await call(core, "getPropertyIcons")
        let key = "property:summary", filenameKey = "note:\(id)"
        let icons = try await call(core, "setPropertyIcon", ["key": key, "icon": "icon:star", "baseHash": initial["contentHash"]!])
        await expectCode("INVALID_PROPERTY_ICON") {
            _ = try await self.call(core, "setPropertyIcon", ["key": key, "icon": "emoji:🚀", "baseHash": icons["contentHash"]!])
        }
        await expectCode("HASH_CONFLICT") {
            _ = try await self.call(core, "setPropertyIcon", ["key": key, "icon": NSNull(), "baseHash": initial["contentHash"]!])
        }
        let saved = try await call(core, "setPropertyIcon", ["key": filenameKey, "icon": "emoji:🚀", "baseHash": icons["contentHash"]!])
        let reopened = try await store(create: false)
        let persisted = try await call(reopened, "getPropertyIcons")
        XCTAssertEqual(persisted["icons"] as? [String: String], [key: "icon:star", filenameKey: "emoji:🚀"])
        XCTAssertEqual(persisted["contentHash"] as? String, saved["contentHash"] as? String)
        let restored = try await call(reopened, "setPropertyIcon", ["key": filenameKey, "icon": NSNull(), "baseHash": persisted["contentHash"]!])
        XCTAssertEqual(restored["icons"] as? [String: String], [key: "icon:star"])
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testVaultPropertyLabelsPersistWithoutRewritingNotesAndRejectConflicts() async throws {
        let core = try await store()
        let first = try writeNote(id: UUID().uuidString.lowercased(), body: "First", extra: "summary: One\n")
        let second = try writeNote(id: UUID().uuidString.lowercased(), body: "Second", extra: "summary: Two\n")
        let originals = try [Data(contentsOf: first), Data(contentsOf: second)]
        let initial = try await call(core, "getPropertyLabels")
        var labels = try await call(core, "renamePropertyLabel", ["key": "system:tags", "label": "分类", "baseHash": initial["contentHash"]!])
        labels = try await call(core, "renamePropertyLabel", ["key": "property:summary", "label": "摘要", "baseHash": labels["contentHash"]!])
        XCTAssertEqual(labels["labels"] as? [String: String], ["system:tags": "分类", "property:summary": "摘要"])
        XCTAssertEqual(try [Data(contentsOf: first), Data(contentsOf: second)], originals)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "renamePropertyLabel", ["key": "system:createdAt", "label": "时间", "baseHash": initial["contentHash"]!]) }
        for (key, label) in [("system:createdAt", "摘要"), ("system:createdAt", "文件名"), ("system:createdAt", " "), ("property:missing", "缺失")] {
            await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "renamePropertyLabel", ["key": key, "label": label, "baseHash": labels["contentHash"]!]) }
        }
        let reopened = try await store(create: false)
        let persisted = try await call(reopened, "getPropertyLabels")
        XCTAssertEqual(persisted["labels"] as? [String: String], labels["labels"] as? [String: String])
        let config = vault.appendingPathComponent(".memocard/property-labels.json")
        try Data("{broken".utf8).write(to: config)
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "getPropertyLabels") }
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), "{broken")
    }

    func testPropertyLabelsForObsidianNotesPreserveIndividualValuesAndSource() async throws {
        let a = vault.appendingPathComponent("A.md"), b = vault.appendingPathComponent("B.md")
        let first = Data("---\r\nsummary: One # keep\r\n---\r\nFirst".utf8), second = Data("---\nsummary: Two\n---\nSecond".utf8)
        try first.write(to: a); try second.write(to: b)
        let core = try await store(create: false)
        let initial = try await call(core, "getPropertyLabels")
        let saved = try await call(core, "renamePropertyLabel", ["key": "property:summary", "label": "摘要", "baseHash": initial["contentHash"]!])
        XCTAssertEqual(saved["labels"] as? [String: String], ["property:summary": "摘要"])
        XCTAssertEqual(try Data(contentsOf: a), first); XCTAssertEqual(try Data(contentsOf: b), second)
        let reopened = try await store(create: false)
        let persisted = try await call(reopened, "getPropertyLabels")
        XCTAssertEqual(persisted["labels"] as? [String: String], saved["labels"] as? [String: String])
    }
    func testNumbersAndOptionalDateTimesSurviveBodySaveAndReopen() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "Body #keep\n", extra: "unknown: {nested: value}\n")
        var note = try await call(core, "getNote", ["id": id])
        for (name, type) in [("weight", "number"), ("due", "date")] {
            note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": name, "type": type, "value": "", "create": true])
        }
        for value in ["0", "-3", "3.2", "9007199254740993", "3.0000000000000001", "1e3", ""] {
            note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "weight", "type": "number", "value": value])
            note = try await save(core, id: id, body: "Edited #keep\n", hash: note["contentHash"] as? String)
            let fields = try await call(core, "getNoteProperties", ["id": id])
            let field = (fields["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "weight" }
            XCTAssertEqual(field?["type"] as? String, "number"); XCTAssertEqual(field?["value"] as? String, value)
        }
        for value in ["2026-10-13T09:30:42.123+08:00", "2026-10-13T01:30:42.123Z", "2026-10-13", ""] {
            note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "due", "type": "date", "value": value])
            note = try await save(core, id: id, body: "Edited #keep\n", hash: note["contentHash"] as? String)
            let reopened = try await store(create: false)
            let fields = try await call(reopened, "getNoteProperties", ["id": id])
            let field = (fields["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "due" }
            XCTAssertEqual(field?["type"] as? String, "date"); XCTAssertEqual(field?["value"] as? String, value)
        }
        for (name, type, value) in [("weight", "number", "NaN"), ("weight", "number", "01"), ("weight", "number", "1e999"), ("due", "date", "2026-02-30T09:30:00Z"), ("due", "date", "2026-10-13T24:00:00Z")] {
            await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": name, "type": type, "value": value]) }
        }
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).hasSuffix("Edited #keep\n"))
        XCTAssertTrue(validPropertyDefinition(PropertyDefinition(type: "number")))
        XCTAssertEqual(convertedProperty(NoteProperty(name: "weight", type: "text", value: .text("3.2"), editable: true), definition: PropertyDefinition(type: "number")).type, "number")
    }

    func testImagePropertySurvivesBodySaveReopenAndClear() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "Body #keep\n", extra: "unknown: {nested: value}\n")
        var note = try await call(core, "getNote", ["id": id])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "cover", "type": "image", "value": "", "create": true])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "cover", "type": "image", "value": "../assets/cover.png"])
        note = try await save(core, id: id, body: "Edited #keep\n", hash: note["contentHash"] as? String)
        let reopened = try await store(create: false)
        var fields = try await call(reopened, "getNoteProperties", ["id": id])
        var cover = (fields["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "cover" }
        XCTAssertEqual(cover?["type"] as? String, "image")
        XCTAssertEqual(cover?["value"] as? String, "../assets/cover.png")
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(raw.contains("nested")); XCTAssertTrue(raw.hasSuffix("Edited #keep\n"))
        for path in ["https://example.com/a.png", "/tmp/a.png", "assets/.hidden.png", "assets/a.txt", "assets/%2e%2e/a.png", "assets/%2fetc.png"] {
            await expectCode("INVALID_PROPERTY") { _ = try await self.call(reopened, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "cover", "type": "image", "value": path]) }
        }
        note = try await call(reopened, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "cover", "type": "image", "value": ""])
        fields = try await call(reopened, "getNoteProperties", ["id": id])
        cover = (fields["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "cover" }
        XCTAssertEqual(cover?["type"] as? String, "image"); XCTAssertEqual(cover?["value"] as? String, "")
    }

    func testPropertyTypeSwitchPersistsTextDateAndChoiceTypesAfterBodySave() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "Body #keep\n", extra: "field: 2028-02-29\nunknown: {nested: value}\n")
        var note = try await call(core, "getNote", ["id": id])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "field", "type": "text", "value": "2028-02-29"])
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("\"field\": \"2028-02-29\" # memocard:type=text"))
        note = try await save(core, id: id, body: "Saved body #keep\n", hash: note["contentHash"] as? String)
        var fields = try await call(core, "getNoteProperties", ["id": id])
        XCTAssertEqual((fields["properties"] as? [[String: Any]])?.first?["type"] as? String, "text")
        for (type, value) in [("multiSelect", ["2028-02-29"] as Any), ("select", "2028-02-29" as Any), ("date", "2028-02-29" as Any), ("checkbox", false as Any)] {
            var params: [String: Any] = ["id": id, "baseHash": note["contentHash"]!, "name": "field", "type": type, "value": value]
            if type == "select" || type == "multiSelect" { params["options"] = [["name": "2028-02-29", "color": "purple"]] }
            note = try await call(core, "updateNoteProperty", params)
            fields = try await call(core, "getNoteProperties", ["id": id])
            XCTAssertEqual((fields["properties"] as? [[String: Any]])?.first?["type"] as? String, type)
            XCTAssertEqual(note["body"] as? String, "Saved body #keep\n")
        }
        let reopened = try await store(create: false)
        fields = try await call(reopened, "getNoteProperties", ["id": id])
        XCTAssertEqual((fields["properties"] as? [[String: Any]])?.first?["type"] as? String, "checkbox")
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(raw.contains("nested")); XCTAssertFalse(raw.contains("memocard:"))
        for suffix in ["# memocard:type=text extra", "# user # memocard:type=text"] {
            XCTAssertEqual(try readNoteProperties(Data("---\nfield: \"2028-02-29\" \(suffix)\n---\nBody".utf8)).properties[0].type, "date")
        }
    }
    func testPropertyRenamePreservesSourceMetadataAndRejectsUnsafeChanges() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let extra = "\"old: name\"  : \"设计\" # memocard:choice={\"type\":\"select\",\"options\":[{\"name\":\"设计\",\"color\":\"purple\"}]}\n# keep\naliases:\n  - One # item\n  - Two\nempty: null # memocard:type=date\n"
        let url = try writeNote(id: id, body: "Body #keep\n", extra: extra)
        let initial = try await call(core, "getNote", ["id": id])
        var note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": initial["contentHash"]!, "name": "old: name", "renameTo": "新名称: 引用"])
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(raw.contains(extra.replacingOccurrences(of: "\"old: name\"", with: "\"新名称: 引用\"")))
        XCTAssertTrue(raw.hasSuffix("Body #keep\n"))
        for (name, target) in [("新名称: 引用", "aliases"), ("新名称: 引用", "id"), ("新名称: 引用", "tags"), ("新名称: 引用", " "), ("missing", "new")] {
            await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": name, "renameTo": target]) }
        }
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": initial["contentHash"]!, "name": "新名称: 引用", "renameTo": "new"]) }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), raw)
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "aliases", "renameTo": "别名"])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "empty", "renameTo": "日期"])
        let reopened = try await store(create: false)
        let fields = try await call(reopened, "getNoteProperties", ["id": id])
        let properties = try XCTUnwrap(fields["properties"] as? [[String: Any]])
        XCTAssertEqual(properties.map { $0["name"] as! String }, ["别名", "新名称: 引用", "日期"])
        XCTAssertEqual(properties.map { $0["type"] as! String }, ["multiSelect", "select", "date"])
        XCTAssertEqual((properties[1]["options"] as? [[String: String]])?.first?["color"], "purple")
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("\"别名\":\n  - One # item\n  - Two"))
    }
    func testPropertyRenamePreservesBOMCRLFAndQuotedKeys() throws {
        let source = "\u{FEFF}---\r\n'old: ''name' : [One, Two] # keep\r\n---\r\nBody\r\n"
        let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": "id", "baseHash": "hash", "name": "old: 'name", "renameTo": "新名称"]))
        let saved = try patchNoteProperty(Data(source.utf8), change: change)
        XCTAssertEqual(String(decoding: saved, as: UTF8.self), source.replacingOccurrences(of: "'old: ''name'", with: "\"新名称\""))
    }
    func testPropertyTagEditingPreservesBodyAndMergesIndexWithoutDuplicateCounts() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let body = "正文 #共享 #正文/分类\n\n`#忽略`\n"
        let url = try writeNote(id: id, body: body, extra: "# keep\ncustom: value\n")
        let initial = try await call(core, "getNote", ["id": id])
        let saved = try await call(core, "updateNoteProperty", ["id": id, "baseHash": initial["contentHash"]!, "name": "tags", "type": "list", "value": ["#共享", " 属性/分类 ", "共享"]])
        XCTAssertEqual(saved["tags"] as? [String], ["共享", "属性/分类", "正文/分类"])
        XCTAssertEqual(saved["body"] as? String, body)
        let fields = try await call(core, "getNoteProperties", ["id": id])
        XCTAssertEqual((fields["tagProperty"] as? [String: Any])?["value"] as? [String], ["共享", "属性/分类"])
        let page = try await call(core, "queryNotes", ["tags": ["属性"]])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.count, 1)
        let listed = try await call(core, "listTags")
        XCTAssertEqual((listed["tags"] as? [[String: Any]])?.first { $0["name"] as? String == "共享" }?["count"] as? Int, 1)
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": initial["contentHash"]!, "name": "tags", "type": "list", "value": []]) }
        let cleared = try await call(core, "updateNoteProperty", ["id": id, "baseHash": saved["contentHash"]!, "name": "tags", "type": "list", "value": []])
        XCTAssertEqual(cleared["tags"] as? [String], ["共享", "正文/分类"])
        let raw = try Data(contentsOf: url)
        XCTAssertTrue(String(decoding: raw, as: UTF8.self).hasSuffix("# keep\ncustom: value\n---\n" + body))
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": cleared["contentHash"]!, "name": "tags", "type": "list", "value": ["bad tag"]]) }
        XCTAssertEqual(try Data(contentsOf: url), raw)
        let reopened = try await store(create: false)
        let loaded = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(loaded["tags"] as? [String], ["共享", "正文/分类"])
    }
    func testCompatibleTagPropertyUpsertPreservesBOMCRLFAndMalformedTagsStayReadOnly() throws {
        let source = "\u{FEFF}---\r\n# keep\r\ncustom: value\r\n---\r\n正文 #共享\r\n"
        let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": "id", "baseHash": "hash", "name": "tags", "type": "list", "value": ["#共享", "属性/分类"]]))
        let saved = try patchNoteProperty(Data(source.utf8), change: change)
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).hasPrefix("\u{FEFF}---\r\n# keep\r\ncustom: value\r\n"))
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).hasSuffix("---\r\n正文 #共享\r\n"))
        let identity = FileIdentity(id: "id", path: "Note.md", hash: "", createdAt: timestamp())
        let parsed = try parseObsidianNote(saved, relativePath: "Note.md", vaultID: "vault", identity: identity, modified: Date())
        XCTAssertEqual(parsed.note.tags, ["共享", "属性/分类"])
        for yaml in ["tags: [valid, 123]", "tags: {nested: value}", "tags: |\n  value", "tags: &ref [valid]"] {
            let bytes = Data("---\n\(yaml)\n---\nBody #keep".utf8)
            XCTAssertFalse(try readNoteProperties(bytes).tagProperty.editable)
            XCTAssertThrowsError(try patchNoteProperty(bytes, change: change))
        }
    }
    func testPropertyCRUDPreservesUnknownYAMLAndChecksSourceHash() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "# Body\n\n<!-- raw -->\n")
        var source = try String(contentsOf: url, encoding: .utf8)
        source = source.replacingOccurrences(of: "---\n# Body", with: "# keep\nsummary: old\nunknown: {nested: [1, two]}\n---\n# Body")
        try Data(source.utf8).write(to: url)
        var note = try await call(core, "getNote", ["id": id])
        let oldHash = note["contentHash"]!
        for (name, type, value) in [("summary", "text", "new: #literal" as Any), ("aliases", "multiSelect", ["One", "Two"] as Any), ("due", "date", "2026-10-12" as Any), ("done", "checkbox", false as Any)] {
            note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": name, "type": type, "value": value, "create": name != "summary"])
        }
        let raw = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(raw.contains("# keep\n\"summary\": \"new: #literal\"\nunknown: {nested: [1, two]}"))
        XCTAssertTrue(raw.hasSuffix("# Body\n\n<!-- raw -->\n"))
        let fields = try await call(core, "getNoteProperties", ["id": id])
        let values = try XCTUnwrap(fields["properties"] as? [[String: Any]])
        XCTAssertEqual(values.map { $0["type"] as! String }, ["multiSelect", "checkbox", "date", "text", "unsupported"])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": oldHash, "name": "summary", "remove": true]) }
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "id", "type": "text", "value": "bad"]) }
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "summary", "remove": true])
        let reopened = try await store()
        let loaded = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(note["contentHash"] as? String, loaded["contentHash"] as? String)
        XCTAssertEqual(loaded["body"] as? String, "# Body\n\n<!-- raw -->\n")
    }
    func testCompatiblePropertiesPreserveBOMCRLFAndRejectAdvancedSyntax() async throws {
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        let url = vault.appendingPathComponent("属性.md")
        let source = "\u{FEFF}---\r\n# keep\r\naliases: [One, Two]\r\nunknown: {nested: value}\r\n---\r\n# Body\r\n"
        try Data(source.utf8).write(to: url)
        let core = try await store(create: false)
        let page = try await call(core, "queryNotes")
        let note = (page["notes"] as! [[String: Any]])[0]
        _ = try await call(core, "updateNoteProperty", ["id": note["id"]!, "baseHash": note["contentHash"]!, "name": "aliases", "type": "multiSelect", "value": ["New", "Two"], "options": [["name": "New", "color": "default"], ["name": "Two", "color": "default"]]])
        let updated = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertTrue(updated.hasPrefix("\u{FEFF}---\r\n# keep\r\n"))
        XCTAssertTrue(updated.hasSuffix("unknown: {nested: value}\r\n---\r\n# Body\r\n"))
        let advanced = Data("---\nfirst: &ref value\nsecond: *ref\n---\nBody".utf8)
        XCTAssertFalse(try readNoteProperties(advanced).writable)
        let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": note["id"]!, "baseHash": "hash", "name": "first", "type": "text", "value": "new"]))
        XCTAssertThrowsError(try patchNoteProperty(advanced, change: change))
    }

    func testEmptyPropertiesPreserveTypesAfterReopenAndDateClear() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id, body: "Body #keep\n")
        var note = try await call(core, "getNote", ["id": id])
        for (name, type, value) in [("empty text", "text", "" as Any), ("empty list", "multiSelect", [String]() as Any), ("empty date", "date", "" as Any), ("unchecked", "checkbox", false as Any)] {
            note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": name, "type": type, "value": value, "create": true])
        }
        let reopened = try await store(create: false)
        note = try await save(reopened, id: id, body: "Body #keep\n", hash: note["contentHash"] as? String)
        note = try await call(reopened, "saveNote", ["id": id, "baseHash": note["contentHash"]!, "body": "Body #keep\n", "tags": [], "title": "Empty property renamed"])
        let renamedURL = vault.appendingPathComponent(note["relativePath"] as! String)
        let fields = try await call(reopened, "getNoteProperties", ["id": id])
        let values = try XCTUnwrap(fields["properties"] as? [[String: Any]])
        XCTAssertEqual(values.map { $0["type"] as! String }, ["date", "multiSelect", "text", "checkbox"])
        XCTAssertEqual(values[0]["value"] as? String, "")
        XCTAssertEqual(values[3]["value"] as? Bool, false)
        note = try await call(reopened, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "empty date", "type": "date", "value": "2028-02-29"])
        note = try await call(reopened, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "empty date", "type": "date", "value": ""])
        let raw = try String(contentsOf: renamedURL, encoding: .utf8)
        XCTAssertTrue(raw.contains("\"empty date\": null # memocard:type=date\n"))
        XCTAssertTrue(raw.hasSuffix("Body #keep\n"))
        let loaded = try readNoteProperties(Data(raw.utf8))
        XCTAssertEqual(loaded.properties[2].type, "date")
        if case .text(let value) = loaded.properties[2].value { XCTAssertEqual(value, "") } else { XCTFail("Expected empty date") }
        _ = try await call(reopened, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "empty date", "remove": true])
        XCTAssertFalse(try String(contentsOf: renamedURL, encoding: .utf8).contains("memocard:type=date"))
    }
    func testEmptyDateMarkerPreservesBOMCRLFAndDoesNotRetypeOrdinaryNulls() throws {
        let source = "\u{FEFF}---\r\n# keep\r\nunknown: null # user comment\r\n---\r\nBody\r\n"
        let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": "id", "baseHash": "hash", "name": "due", "type": "date", "value": "", "create": true]))
        let saved = try patchNoteProperty(Data(source.utf8), change: change)
        let raw = String(decoding: saved, as: UTF8.self)
        XCTAssertTrue(raw.hasPrefix("\u{FEFF}---\r\n# keep\r\nunknown: null # user comment\r\n"))
        XCTAssertTrue(raw.hasSuffix("---\r\nBody\r\n"))
        XCTAssertEqual(try readNoteProperties(saved).properties.map(\.type), ["unsupported", "date"])
        for field in ["due: null", "due: null # memocard:type=text", "due: null # memocard:type=date extra", "due: 123 # memocard:type=date", "due: \"\" # memocard:type=date"] {
            XCTAssertNotEqual(try readNoteProperties(Data("---\n\(field)\n---\nBody".utf8)).properties[0].type, "date")
        }
    }

    func testQuickFilterMarkdownSyntax() {
        let cases: [(String, Set<NoteQuickFilter>)] = [
            ("![照片][photo]\n\n[photo]: https://example.com/photo.png", [.untagged, .images]),
            ("[资料][]\n\n[资料]: https://example.com", [.untagged, .links]),
            ("[unused]: https://example.com\n<!-- ![隐藏](photo.png) -->", [.untagged]),
            ("<img src=\"https://example.com/photo.png\">", [.untagged, .images]),
            ("www.example.com", [.untagged, .links]),
            ("正文[^1]\n\n[^1]: 只有脚注内容。", [.untagged]),
            ("```\n![代码](photo.png) https://example.com", [.untagged]),
        ]
        for (body, expected) in cases {
            let note = Note(title: nil, id: "test", body: body, tags: [], createdAt: "", updatedAt: "", deletedAt: nil, contentHash: "", relativePath: "", sourceUrl: "")
            XCTAssertEqual(noteQuickFilters(note), expected, body)
        }
    }

    func testQuickFiltersShareClassificationWithBrowser() throws {
        struct Fixture: Decodable { let body: String; let expected: Set<NoteQuickFilter> }
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixtures = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures")
        let cases = try ["note-filters-unicode", "note-filters-links"].flatMap { name in
            try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: fixtures.appendingPathComponent("\(name).json")))
        }
        for item in cases {
            for prefix in ["", "[plain]\n", String(repeating: "普通正文 café 👩🏽‍💻 #工作/设计\n", count: 80)] {
                for tags in [[], ["工作/设计"]] {
                    let note = Note(title: nil, id: "test", body: prefix + item.body, tags: tags, createdAt: "", updatedAt: "", deletedAt: nil, contentHash: "", relativePath: "", sourceUrl: "")
                    XCTAssertEqual(noteQuickFilters(note), tags.isEmpty ? item.expected.union([.untagged]) : item.expected, item.body)
                }
            }
        }
    }

    func testQuickFilterGuardPreservesLongUnicodeAndCaseInsensitiveMarkdown() {
        let prefix = String(repeating: "普通正文 café 👩🏽‍💻 #工作/设计\n", count: 80)
        let cases: [(String, Set<NoteQuickFilter>)] = [
            ("只是正文 www 和 https 字样", []),
            ("HTTPS://EXAMPLE.COM/资料", [.links]),
            ("HTTP://example.com", [.links]),
            ("WWW.example.com", [.links]),
            ("httpſ://example.com", []),
            ("[资料](local.md)", []),
            ("[[资料]]", []),
            ("![照片](照片.png)", [.images]),
            ("<IMG SRC=\"照片.png\">", [.images]),
            ("<A HREF=\"local.md\">资料</A>", []),
            ("<!-- HTTPS://hidden.example -->", []),
            ("`WWW.hidden.example`", []),
            ("```\nHTTPS://hidden.example\n```", []),
            ("    HTTPS://hidden.example", []),
            ("[unused]: HTTPS://hidden.example", []),
        ]
        for (body, expected) in cases {
            for tags in [[], ["工作/设计"]] {
                let note = Note(title: nil, id: "test", body: prefix + body, tags: tags, createdAt: "", updatedAt: "", deletedAt: nil, contentHash: "", relativePath: "", sourceUrl: "")
                XCTAssertEqual(noteQuickFilters(note), tags.isEmpty ? expected.union([.untagged]) : expected, body)
            }
        }
    }

    func testRepeatedInlineTagsKeepUnicodeNormalizationAndFirstOccurrenceOrder() {
        let body = String(repeating: "#WORK #work #工作/设计 #123 #456 #__ #-- #工作/设计 ", count: 80)
        XCTAssertEqual(inlineTags(body + "#Café #Cafe\u{301} #Å #Å #第二项"), ["work", "工作/设计", "__", "--", "café", "cafe", "å", "第二项"])
        XCTAssertEqual(inlineTags("`#WORK`\n    #工作/设计\n````\n#Café\n````\n(#第二项) #WORK"), ["第二项", "work"])
    }

    func testSharedMarkdownExpressionsRemainConsistentAcrossConcurrentReaders() async {
        let matched = await withTaskGroup(of: Bool.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    for n in 0..<50 {
                        let body = "#工作/设计 #WORK #work 👩🏽‍💻 \(worker)-\(n)\n" + (n.isMultiple(of: 2) ? "HTTPS://example.com" : "ordinary text")
                        let tags = inlineTags(body)
                        let note = Note(title: nil, id: "test", body: body, tags: tags, createdAt: "", updatedAt: "", deletedAt: nil, contentHash: "", relativePath: "", sourceUrl: "")
                        if tags != ["工作/设计", "work"] || noteQuickFilters(note) != (n.isMultiple(of: 2) ? [.links] : []) { return false }
                    }
                    return true
                }
            }
            for await value in group { if !value { return false } }
            return true
        }
        XCTAssertTrue(matched)
    }

    func testQuickFiltersBeforePaginationAndGlobalCounts() async throws {
        let core = try await store()
        let linked = try await save(core, body: "#工作 ![照片](photo.png) https://example.com")
        let image = try await save(core, body: "![[photo.PNG|照片]]")
        let code = try await save(core, body: "`https://example.com`\n```md\n![代码](photo.png) https://example.com\n```\n    [[代码]]")
        _ = try await save(core, body: "#internal [[项目]] [计划](项目计划.md)")
        let first = try await call(core, "queryNotes", ["quickFilter": "images", "limit": 1])
        XCTAssertEqual(first["filterCounts"] as? [String: Int], ["untagged": 2, "images": 2, "links": 1])
        XCTAssertEqual(first["recentQuickFilterTags"] as? [String], ["工作"])
        XCTAssertEqual(first["quickFilterTagCounts"] as? [String: Int], ["工作": 1])
        let noMatches = try await call(core, "queryNotes", ["quickFilter": "images", "tags": ["missing"]])
        XCTAssertEqual((noMatches["notes"] as? [[String: Any]])?.count, 0)
        XCTAssertEqual(noMatches["recentQuickFilterTags"] as? [String], ["工作"])
        XCTAssertEqual(noMatches["quickFilterTagCounts"] as? [String: Int], ["工作": 1])
        let firstNotes = try XCTUnwrap(first["notes"] as? [[String: Any]])
        XCTAssertEqual(firstNotes.count, 1)
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let second = try await call(core, "queryNotes", ["quickFilter": "images", "limit": 1, "cursor": cursor])
        let secondNotes = try XCTUnwrap(second["notes"] as? [[String: Any]])
        XCTAssertEqual(secondNotes.count, 1)
        XCTAssertNotEqual(firstNotes.first?["id"] as? String, secondNotes.first?["id"] as? String)
        XCTAssertTrue(second["nextCursor"] is NSNull)
        XCTAssertEqual(second["quickFilterTagCounts"] as? [String: Int], ["工作": 1])
        let links = try await call(core, "queryNotes", ["quickFilter": "links", "query": "example", "tags": ["工作"]])
        XCTAssertEqual((links["notes"] as? [[String: Any]])?.map { $0["id"] as? String }, [linked["id"] as? String])
        let webLinks = try await call(core, "queryNotes", ["quickFilter": "links"])
        XCTAssertEqual((webLinks["notes"] as? [[String: Any]])?.map { $0["id"] as? String }, [linked["id"] as? String])
        XCTAssertEqual(webLinks["quickFilterTagCounts"] as? [String: Int], ["工作": 1])
        XCTAssertEqual(webLinks["recentQuickFilterTags"] as? [String], ["工作"])
        let untagged = try await call(core, "queryNotes", ["quickFilter": "untagged"])
        XCTAssertEqual(untagged["quickFilterTagCounts"] as? [String: Int], [:])
        XCTAssertEqual(Set((untagged["notes"] as? [[String: Any]])!.compactMap { $0["id"] as? String }), Set([image["id"] as! String, code["id"] as! String]))
        let either = try await call(core, "queryNotes", ["quickFilters": ["untagged", "links"]])
        XCTAssertEqual(Set((either["notes"] as? [[String: Any]])!.compactMap { $0["id"] as? String }),
                       Set([linked, image, code].compactMap { $0["id"] as? String }))
        await expectCode("CURSOR_QUERY_MISMATCH") { _ = try await self.call(core, "queryNotes", ["quickFilter": "links", "limit": 1, "cursor": cursor]) }
        _ = try await save(core, id: linked["id"] as! String, body: "#工作 移除图片和链接", hash: linked["contentHash"] as? String)
        let updated = try await call(core, "queryNotes", ["quickFilter": "links"])
        XCTAssertEqual(updated["filterCounts"] as? [String: Int], ["untagged": 2, "images": 1, "links": 0])
    }

    func testContentTypeUsesOverridesAndInferenceBeforePagination() async throws {
        let core = try await store()
        let photo = UUID().uuidString.lowercased()
        let forcedImage = UUID().uuidString.lowercased()
        let forcedText = UUID().uuidString.lowercased()
        let article = UUID().uuidString.lowercased()
        _ = try writeNote(id: photo, body: "![photo](photo.png)\n\n#trip")
        _ = try writeNote(id: forcedImage, body: "No attachment", extra: "memocard:contentTypeOverride: memocard:image\n")
        _ = try writeNote(id: forcedText, date: "2026-09-02T09:00:00Z", body: "![photo](photo.png)",
                          extra: "memocard:contentTypeOverride: memocard:text\n")
        _ = try writeNote(id: article, date: "2026-09-02T09:00:00Z",
                          body: String(repeating: "字", count: 100) + "\n\n![photo](photo.png)\n\n#trip")

        func ids(_ page: [String: Any]) -> [String] {
            (page["notes"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        let first = try await call(core, "queryNotes", ["contentType": "image", "limit": 1])
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let second = try await call(core, "queryNotes", ["contentType": "image", "limit": 1, "cursor": cursor])
        XCTAssertEqual(ids(first).count, 1)
        XCTAssertEqual(ids(second).count, 1)
        XCTAssertEqual(Set(ids(first) + ids(second)), [photo, forcedImage])
        XCTAssertTrue(second["nextCursor"] is NSNull)
        await expectCode("CURSOR_QUERY_MISMATCH") {
            _ = try await self.call(core, "queryNotes", ["contentType": "text", "limit": 1, "cursor": cursor])
        }
        let text = try await call(core, "queryNotes", ["contentType": "text"])
        XCTAssertEqual(Set(ids(text)), [forcedText, article])
        let filtered = try await call(core, "queryNotes", ["contentType": "text", "quickFilter": "images", "tags": ["trip"]])
        XCTAssertEqual(ids(filtered), [article])
        XCTAssertEqual((filtered["filterCounts"] as? [String: Int])?["images"], 3)
        XCTAssertEqual((filtered["quickFilterTagCounts"] as? [String: Int])?["trip"], 2)
        let all = try await call(core, "queryNotes")
        XCTAssertEqual(Set(ids(all)), [photo, forcedImage, forcedText, article])
    }

    func testChoicePropertyFiltersCombineBeforePagination() async throws {
        let core = try await store()
        let first = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased()
        let third = UUID().uuidString.lowercased()
        _ = try writeNote(id: first, body: "#trip https://example.com", extra: "stage: Open\ntopics: [Design, Travel]\n")
        _ = try writeNote(id: second, body: "#trip", extra: "stage: Open\ntopics: [Work]\n")
        _ = try writeNote(id: third, body: "#trip", extra: "stage: Done\ntopics: [Design]\n")
        _ = try writeNote(id: UUID().uuidString.lowercased(), extra: "stage: Open\n")
        let registry = vault.appendingPathComponent(propertyDefinitionPath)
        func defineStage(_ type: String) throws {
            let options = ["Open", "Done"].map { PropertyOption(name: $0, color: "default") }
            try encode(["stage": PropertyDefinition(type: type, options: type == "select" ? options : nil)]).write(to: registry)
        }
        try defineStage("select")
        let selection = ["stage": ["Open"], "topics": ["Design", "Work"]]
        let params: [String: Any] = ["propertyFilters": selection, "limit": 1]
        func ids(_ page: [String: Any]) -> [String] {
            (page["notes"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        let page = try await call(core, "queryNotes", params)
        let cursor = try XCTUnwrap(page["nextCursor"] as? String)
        let next = try await call(core, "queryNotes", params.merging(["cursor": cursor]) { _, new in new })
        XCTAssertEqual(Set(ids(page) + ids(next)), [first, second])
        XCTAssertTrue(next["nextCursor"] is NSNull)
        let combined = try await call(core, "queryNotes", ["propertyFilters": selection, "tags": ["trip"], "contentType": "text", "quickFilter": "links"])
        XCTAssertEqual(ids(combined), [first])
        let scoped = try await call(core, "queryNotes", ["scopeTag": "trip", "propertyFilters": ["stage": ["Open"]]])
        XCTAssertEqual(Set(ids(scoped)), [first, second])
        let stages = try await call(core, "queryNotes", ["propertyFilters": ["stage": ["Open", "Done"], "topics": ["Design"]]])
        XCTAssertEqual(Set(ids(stages)), [first, third])
        let unknown = try await call(core, "queryNotes", ["propertyFilters": ["stage": ["Unavailable"]]])
        XCTAssertTrue(ids(unknown).isEmpty)
        await expectCode("CURSOR_QUERY_MISMATCH") {
            _ = try await self.call(core, "queryNotes", ["propertyFilters": ["stage": ["Done"]], "limit": 1, "cursor": cursor])
        }
        try defineStage("text")
        await expectCode("STALE_CURSOR") {
            _ = try await self.call(core, "queryNotes", params.merging(["cursor": cursor]) { _, new in new })
        }
    }

    func testContentTypeCursorTracksChangesToVisibleCovers() async throws {
        let core = try await store()
        let cover = UUID().uuidString.lowercased()
        let photo = UUID().uuidString.lowercased()
        _ = try writeNote(id: cover, body: "Short caption", extra: "cover: ./cover.png # memocard:type=image\n")
        _ = try writeNote(id: photo, body: "![photo](photo.png)")
        let first = try await call(core, "queryNotes", ["contentType": "image", "limit": 1])
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let layout = try await call(core, "getPropertyLayout")
        _ = try await call(core, "setPropertyLayout", [
            "order": [], "visibility": ["property:cover": "hidden"], "baseHash": layout["contentHash"]!,
        ])
        await expectCode("STALE_CURSOR") {
            _ = try await self.call(core, "queryNotes", ["contentType": "image", "limit": 1, "cursor": cursor])
        }
        let images = try await call(core, "queryNotes", ["contentType": "image"])
        XCTAssertEqual((images["notes"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [photo])
        let text = try await call(core, "queryNotes", ["contentType": "text"])
        XCTAssertEqual((text["notes"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [cover])
    }

    func testTagScopeContainsAllFilterResultsAndCountsAcrossPages() async throws {
        let core = try await store()
        let first = try await save(core, body: "#field #red https://example.com/one")
        let second = try await save(core, body: "#field #blue https://example.com/two")
        _ = try await save(core, body: "#field #green plain")
        _ = try await save(core, body: "#field/child #red https://example.com/child")
        _ = try await save(core, body: "#red https://example.com/outside")
        let all = try await call(core, "queryNotes", ["scopeTag": "field"])
        XCTAssertEqual((all["notes"] as? [[String: Any]])?.count, 3)
        XCTAssertEqual(all["quickFilterTagCounts"] as? [String: Int], ["field": 3, "red": 1, "blue": 1, "green": 1])
        XCTAssertEqual((all["filterCounts"] as? [String: Int])?["links"], 2)
        let filters: [String: Any] = ["scopeTag": "field", "quickFilters": ["links"], "tags": ["red", "blue"], "tagMatch": "any", "limit": 1]
        let page = try await call(core, "queryNotes", filters)
        XCTAssertEqual(page["quickFilterTagCounts"] as? [String: Int], ["field": 2, "red": 1, "blue": 1])
        let cursor = try XCTUnwrap(page["nextCursor"] as? String)
        let last = try await call(core, "queryNotes", filters.merging(["cursor": cursor]) { _, new in new })
        let rows = (page["notes"] as! [[String: Any]]) + (last["notes"] as! [[String: Any]])
        XCTAssertEqual(Set(rows.compactMap { $0["id"] as? String }), [first["id"] as! String, second["id"] as! String])
        XCTAssertTrue(last["nextCursor"] is NSNull)
        await expectCode("CURSOR_QUERY_MISMATCH") {
            _ = try await self.call(core, "queryNotes", filters.merging(["scopeTag": "red", "cursor": cursor]) { _, new in new })
        }
    }

    func testMultipleFilterGroupsBeforePagination() async throws {
        let core = try await store()
        let image = try await save(core, body: "#alpha ![photo](photo.png)")
        let link = try await save(core, body: "#beta https://example.com")
        let plain = try await save(core, body: "#alpha #beta plain")
        _ = try await save(core, body: "![photo](photo.png)")
        let query: [String: Any] = ["tags": ["alpha", "beta"], "tagMatch": "any", "exactTags": true, "quickFilters": ["images", "links"], "limit": 1]
        let first = try await call(core, "queryNotes", query)
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let second = try await call(core, "queryNotes", query.merging(["cursor": cursor]) { _, new in new })
        let rows = (first["notes"] as! [[String: Any]]) + (second["notes"] as! [[String: Any]])
        XCTAssertEqual(Set(rows.compactMap { $0["id"] as? String }), Set([image["id"] as! String, link["id"] as! String]))
        XCTAssertTrue(second["nextCursor"] is NSNull)
        XCTAssertEqual((first["recentQuickFilterTags"] as? [String])?.sorted(), ["alpha", "beta"])
        XCTAssertEqual(first["quickFilterTagCounts"] as? [String: Int], ["alpha": 1, "beta": 1])
        let legacy = try await call(core, "queryNotes", ["tags": ["alpha", "beta"]])
        XCTAssertEqual((legacy["notes"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [plain["id"] as! String])
        let empty = try await call(core, "queryNotes", ["tags": [], "tagMatch": "any", "quickFilters": []])
        XCTAssertEqual((empty["notes"] as? [[String: Any]])?.count, 4)
        let mixed = try await call(core, "queryNotes", ["tags": ["alpha"], "quickFilters": ["untagged", "images"]])
        XCTAssertEqual((mixed["notes"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [image["id"] as! String])
        await expectCode("CURSOR_QUERY_MISMATCH") { _ = try await self.call(core, "queryNotes", query.merging(["cursor": cursor, "tags": ["alpha"]]) { _, new in new }) }
        await expectCode("CURSOR_QUERY_MISMATCH") { _ = try await self.call(core, "queryNotes", query.merging(["cursor": cursor, "quickFilters": ["images"]]) { _, new in new }) }
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "queryNotes", ["quickFilters": ["voice"]]) }
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "queryNotes", ["tagMatch": "invalid"]) }
    }

    func testRenameInlineTagPreservesMarkdownAndUnicodeOffsets() {
        let ignored = "`#旅行` [#旅行](#旅行) [[#旅行]] $x #旅行$"
        let source = "🗺️ #旅行 (#旅行) #旅行/计划 #123\n" + ignored + "\n~~~md\n#旅行\n~~~\n#旅行"
        let renamed = "🗺️ #出游 (#出游) #旅行/计划 #123\n" + ignored + "\n~~~md\n#旅行\n~~~\n#出游"
        XCTAssertEqual(replacingInlineTag(in: source, from: "旅行", to: "出游"), renamed)
        XCTAssertEqual(replacingInlineTag(in: "Keep #Work.", from: "work", to: nil), "Keep Work.")
    }

    func testInlineTagGrammarExcludesMarkdownSyntax() {
        XCTAssertEqual(inlineTags("#Work #work #WORK/Design #work/design"), ["work", "work/design"])
        XCTAssertEqual(inlineTags("# 标题\n正文 #工作/项目 #设计 #123 #/bad #bad/ #a//b C#"), ["工作/项目", "设计"])
        XCTAssertEqual(inlineTags("`#code`\n```md\n#fenced\n```\n    #indented\n[链接](#anchor) [#label](url) [[#wiki]] <span title=\"#html\">x</span> $x #math$\n#保留"), ["保留"])
        XCTAssertEqual(inlineTags("```\n#unfinished"), [])
    }

    func testTagCaseMergesSourcesCountsAndFiltersWithoutRewritingBody() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let body = "#Work #work #WORK/Design"
        let url = try writeNote(id: id, body: body)
        let source = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "tags: [\"work\", \"ideas\"]", with: "tags: [WORK, work]")
        try Data(source.utf8).write(to: url)
        let before = try Data(contentsOf: url)
        let note = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(note["tags"] as? [String], ["work", "work/design"])
        for tag in ["Work", "WORK", "work"] {
            let page = try await call(core, "queryNotes", ["tags": [tag]])
            XCTAssertEqual((page["notes"] as? [[String: Any]])?.count, 1)
        }
        let listed = try await call(core, "listTags")
        XCTAssertEqual((listed["tags"] as? [[String: Any]])?.first { $0["name"] as? String == "work" }?["count"] as? Int, 1)
        XCTAssertEqual(try Data(contentsOf: url), before)
        let saved = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "tags", "type": "list", "value": ["#AI", "ai", "Ai"]])
        XCTAssertEqual(saved["tags"] as? [String], ["ai", "work", "work/design"])
        XCTAssertEqual(saved["body"] as? String, body)
    }

    func testRenamePreservesMarkdownCodeSpans() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/rename-code-spans.json")
        struct Example: Decodable { let source: String; let expected: String }
        for example in try JSONDecoder().decode([Example].self, from: Data(contentsOf: file)) {
            XCTAssertEqual(rewriteNoteLinks(example.source, sourcePath: "Index.md", paths: ["Old.md"], renames: ["Old.md": "New.md"]), example.expected)
        }
    }

    func testCaseOnlyRenameSurvivesReopenAndUpdatesLinks() async throws {
        let core = try await store(create: false)
        let original = try await call(core, "createNote", ["title": "meeting", "body": "Original"])
        let index = try await call(core, "createNote", ["title": "Index", "body": "[[meeting]]"])
        let saved = try await call(core, "updateNote", ["id": original["id"]!, "baseHash": original["contentHash"]!, "title": "Meeting", "body": "Updated"])
        XCTAssertEqual(saved["relativePath"] as? String, "Meeting.md")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: vault.path).contains("meeting.md"))
        let reopened = try await store(create: false)
        let read = try await call(reopened, "getNote", ["id": original["id"]!])
        let link = try await call(reopened, "getNote", ["id": index["id"]!])
        XCTAssertEqual(read["body"] as? String, "Updated")
        XCTAssertEqual(link["body"] as? String, "[[Meeting]]")
    }

    func testRelevancePrecedesPageBoundary() async throws {
        let core = try await store()
        for (title, body) in [("会议", "Old"), ("会议计划", "Plan"), ("今天", "开会议")] {
            _ = try await call(core, "createNote", ["title": title, "body": body])
        }
        var params: [String:Any] = ["query":"会议", "sort":"relevance", "limit":1]
        for title in ["会议", "会议计划", "今天"] {
            let page = try await call(core, "queryNotes", params)
            XCTAssertEqual((page["notes"] as? [[String:Any]])?.first?["title"] as? String, title)
            params["cursor"] = page["nextCursor"]
        }
        XCTAssertTrue(params["cursor"] is NSNull)
    }

    func testFilenameTitleAndEmptyPageLifecycle() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        var note = try await call(core, "saveNote", ["id": id, "title": "", "body": "# 正文标题\n\n正文", "tags": [], "baseHash": NSNull()])
        XCTAssertEqual(note["title"] as? String, "新内容")
        XCTAssertEqual(note["relativePath"] as? String, "notes/新内容.md")
        let duplicate = try await save(core, body: "另一条正文")
        XCTAssertEqual(duplicate["title"] as? String, "新内容 (2)")
        let editedDuplicate = try await call(core, "saveNote", ["id": duplicate["id"]!, "title": duplicate["title"]!, "body": "继续写另一条正文", "tags": [], "baseHash": duplicate["contentHash"]!])
        XCTAssertEqual(editedDuplicate["relativePath"] as? String, "notes/新内容 (2).md")
        note = try await save(core, id: id, body: "修改正文", hash: note["contentHash"] as? String)
        XCTAssertEqual(note["title"] as? String, "新内容")
        XCTAssertEqual(note["relativePath"] as? String, "notes/新内容.md")
        for (title, body) in [("只有标题", ""), ("", "只有正文"), ("", "")] {
            note = try await call(core, "saveNote", ["id": id, "title": title, "body": body, "tags": [], "baseHash": note["contentHash"]!])
            XCTAssertEqual(note["title"] as? String, title.isEmpty ? "新内容" : title)
            XCTAssertEqual(note["body"] as? String, body)
            XCTAssertEqual(note["relativePath"] as? String, "notes/\(title.isEmpty ? "新内容" : title).md")
            let reopened = try await call(core, "getNote", ["id": id])
            XCTAssertEqual(reopened["title"] as? String, title.isEmpty ? "新内容" : title)
        }
    }

    var temporary: URL!
    var vault: URL!
    var local: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("MemoCardTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        vault = temporary.appendingPathComponent("vault")
        local = temporary.appendingPathComponent("local")
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: temporary)
    }

    func store(create: Bool = true) async throws -> VaultStore {
        if create && !FileManager.default.fileExists(atPath: vault.appendingPathComponent(".memocard/vault.json").path) {
            for name in [".memocard", "notes", "assets"] { try FileManager.default.createDirectory(at: vault.appendingPathComponent(name), withIntermediateDirectories: true) }
            try encode(VaultMetadata(formatVersion: 1, vaultId: UUID().uuidString.lowercased())).write(to: vault.appendingPathComponent(".memocard/vault.json"))
        }
        let store = try VaultStore(localDataURL: local)
        try await store.open(url: vault, create: create)
        return store
    }

    func call(_ store: VaultStore, _ operation: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: params)
        let result = try await store.perform(operation: operation, params: data)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
    }

    func save(_ store: VaultStore, id: String = UUID().uuidString.lowercased(), body: String = "Hello", tags: [String] = [], hash: String? = nil) async throws -> [String: Any] {
        try await call(store, "saveNote", ["id": id, "body": body, "tags": tags, "baseHash": hash as Any? ?? NSNull()])
    }

    func testNestedTagsIncludeDescendantsAndDeduplicateAncestors() async throws {
        let core = try await store()
        let saved = try await save(core, body: "#工作 #工作/项目/设计 #工作/项目/开发")
        _ = try await save(core, body: "#工作室")
        for tag in ["工作", "工作/项目", "工作/项目/设计"] {
            let page = try await call(core, "queryNotes", ["tags": [tag]])
            let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
            XCTAssertEqual(notes.count, 1)
            XCTAssertEqual(notes.first?["id"] as? String, saved["id"] as? String)
        }
        let exact = try await call(core, "queryNotes", ["tags": ["工作/项目"], "exactTags": true])
        XCTAssertTrue(try XCTUnwrap(exact["notes"] as? [[String: Any]]).isEmpty)
        let flat = try await call(core, "listTags", ["flat": true])
        let names = try XCTUnwrap(flat["tags"] as? [[String: Any]]).compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(names), ["工作", "工作/项目/设计", "工作/项目/开发", "工作室"])
        let result = try await call(core, "listTags")
        let tags = try XCTUnwrap(result["tags"] as? [[String: Any]])
        for name in ["工作", "工作/项目"] {
            XCTAssertEqual(tags.first { $0["name"] as? String == name }?["count"] as? Int, 1)
        }
    }

    func testListTagsRanksRecentExactTagsByNoteUpdate() async throws {
        let core = try await store()
        for (date, tags, deleted) in [
            ("2026-11-01", "[older, shared]", false),
            ("2026-11-02", "[latest/child, shared, ﬃ, 𐐨]", false),
            ("2026-11-03", "[deleted]", true),
        ] {
            let id = UUID().uuidString.lowercased()
            let path = vault.appendingPathComponent("notes/\(id).md")
            let deletion = deleted ? "deletedAt: \"2026-11-04T00:00:00Z\"\n" : ""
            let source = """
            ---
            id: "\(id)"
            createdAt: "2026-10-01T00:00:00Z"
            updatedAt: "\(date)T00:00:00Z"
            tags: \(tags)
            \(deletion)---
            内容
            """
            try Data(source.utf8).write(to: path)
        }
        let recent = try await call(core, "listTags", ["flat": true, "includeRecent": true])
        XCTAssertEqual(recent["recentTags"] as? [String], ["latest/child", "shared", "𐐨", "ﬃ", "older"])
        let ordinary = try await call(core, "listTags", ["flat": true])
        XCTAssertNil(ordinary["recentTags"])
    }

    func testPropertyTagsSurviveIndependentBodyEditingAndRecovery() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "#工作/项目\n\n句中 #工作/项目\n\n#生活")
        let original = try Data(contentsOf: url)
        let note = try await call(core, "getNote", ["id": id])
        XCTAssertEqual(note["tags"] as? [String], ["work", "ideas", "工作/项目", "生活"])
        XCTAssertEqual(try Data(contentsOf: url), original)
        let old = try await call(core, "queryNotes", ["tags": ["work"]])
        XCTAssertEqual((old["notes"] as? [Any])?.count, 1)
        let draft = try await call(core, "saveDraft", ["id": id, "body": "正文 #生活", "tags": ["work"], "baseHash": note["contentHash"]!])
        XCTAssertEqual(draft["tags"] as? [String], ["生活"])
        let saved = try await save(core, id: id, body: "正文 #生活", tags: ["work"], hash: note["contentHash"] as? String)
        XCTAssertEqual(saved["tags"] as? [String], ["work", "ideas", "生活"])
        let cleared = try await save(core, id: id, body: "正文", tags: ["work"], hash: saved["contentHash"] as? String)
        XCTAssertEqual(cleared["tags"] as? [String], ["work", "ideas"])
        let listed = try await call(core, "listTags")
        XCTAssertEqual((listed["tags"] as? [Any])?.count, 2)
        let reopened = try await store(create: false)
        let fetched = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(fetched["tags"] as? [String], ["work", "ideas"])
    }

    func testWarmLocalScanDetectsSameSizeEditsWithRestoredMtimeAndFileReplacement() async throws {
        for shared in [false, true] {
            let core = try await store(create: !shared)
            let id = UUID().uuidString.lowercased()
            let file: URL
            if shared {
                file = vault.appendingPathComponent("Warm.md")
                try Data("Body One".utf8).write(to: file)
            } else { file = try writeNote(id: id, body: "Body One") }
            let page = try await call(core, "queryNotes")
            let note = (page["notes"] as! [[String: Any]]).first { ($0["relativePath"] as! String).hasSuffix(shared ? "Warm.md" : "\(id).md") }!
            let noteID = note["id"] as! String
            let before = await core.sourceReadCount
            _ = try await call(core, "getNote", ["id": noteID])
            _ = try await call(core, "getStatus")
            let warm = await core.sourceReadCount
            XCTAssertEqual(warm, before)
            let modified = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate]!
            let original = try String(contentsOf: file, encoding: .utf8)
            let changed = original.replacingOccurrences(of: "Body One", with: "Body Two")
            try Data(changed.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            let edited = try await call(core, "getNote", ["id": noteID])
            XCTAssertEqual(edited["body"] as? String, "Body Two")
            XCTAssertNotEqual(edited["contentHash"] as? String, note["contentHash"] as? String)
            let replaced = changed.replacingOccurrences(of: "Body Two", with: "Body New")
            try Data(replaced.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            let replacement = try await call(core, "getNote", ["id": noteID])
            XCTAssertEqual(replacement["body"] as? String, "Body New")
            await core.close()
            // The second iteration needs a fresh compatible vault.
            try FileManager.default.removeItem(at: vault)
            try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        }
    }

    func testPropertyReadsUseOneScanAndReuseUnchangedPropertyParsing() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        let url = try writeNote(id: id, body: "Body", extra: "field: One\n")
        let before = await core.scanCount
        let initial = try await call(core, "getNoteProperties", ["id": id])
        let scans = await core.scanCount
        XCTAssertEqual(scans - before, 1)
        _ = try await call(core, "getNoteProperties")
        let misses = await core.propertyParseMissCount
        _ = try await call(core, "getNoteProperties", ["id": id])
        _ = try await call(core, "getNoteProperties")
        let warmMisses = await core.propertyParseMissCount
        XCTAssertEqual(warmMisses, misses)
        let source = try String(contentsOf: url, encoding: .utf8)
        try Data(source.replacingOccurrences(of: "field: One", with: "field: Two").utf8).write(to: url)
        let changed = try await call(core, "getNoteProperties", ["id": id])
        XCTAssertNotEqual(initial["contentHash"] as? String, changed["contentHash"] as? String)
        XCTAssertEqual((changed["properties"] as! [[String: Any]]).first { $0["name"] as? String == "field" }?["value"] as? String, "Two")
        _ = try await call(core, "getNoteProperties")
        let changedMisses = await core.propertyParseMissCount
        XCTAssertGreaterThan(changedMisses, warmMisses)
    }

    func testRefreshBatchReusesOneSnapshotAndInvalidationReadsExternalChanges() async throws {
        let core = try await store()
        _ = try writeNote(id: UUID().uuidString.lowercased())
        let status = try await call(core, "getStatus")
        let indexedAt = try XCTUnwrap((status["coverage"] as? [String: Any])?["indexedAt"] as? String)
        let firstParseMisses = await core.parseMissCount
        XCTAssertEqual(firstParseMisses, 1)

        let page = try await call(core, "queryNotes")
        let tags = try await call(core, "listTags")
        let folders = try await call(core, "listFolders")
        XCTAssertEqual((page["coverage"] as? [String: Any])?["indexedAt"] as? String, indexedAt)
        XCTAssertEqual((tags["coverage"] as? [String: Any])?["indexedAt"] as? String, indexedAt)
        XCTAssertEqual((folders["coverage"] as? [String: Any])?["indexedAt"] as? String, indexedAt)
        let batchParseMisses = await core.parseMissCount
        XCTAssertEqual(batchParseMisses, 1)

        _ = try writeNote(id: UUID().uuidString.lowercased())
        await core.invalidateSnapshot()
        let refreshed = try await call(core, "queryNotes")
        XCTAssertEqual((refreshed["notes"] as? [[String: Any]])?.count, 2)
        let refreshedParseMisses = await core.parseMissCount
        XCTAssertEqual(refreshedParseMisses, 2)
    }

    func expectCode(_ code: String, _ action: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await action()
            XCTFail("Expected \(code)", file: file, line: line)
        } catch let error as VaultError {
            XCTAssertEqual(error.code, code, file: file, line: line)
        } catch { XCTFail("Unexpected error: \(error)", file: file, line: line) }
    }

    func writeNote(id: String, filename: String? = nil, date: String = "2026-09-01T09:00:00Z", body: String = "External", extra: String = "") throws -> URL {
        let url = vault.appendingPathComponent("notes/\(filename ?? id).md")
        let source = "---\nid: \"\(id)\"\ncreatedAt: \"\(date)\"\nupdatedAt: \"\(date)\"\ntags: [\"work\", \"ideas\"]\n\(extra)---\n\(body)"
        try Data(source.utf8).write(to: url)
        return url
    }

    func testNestedFoldersAndDirectoryFilter() async throws {
        let core = try await store()
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("notes/work/empty"), withIntermediateDirectories: true)
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id, filename: "work/note")
        _ = try writeNote(id: UUID().uuidString.lowercased())
        let folders = try await call(core, "listFolders")
        XCTAssertEqual(folders["folders"] as? [String], ["notes", "notes/work", "notes/work/empty"])
        let page = try await call(core, "queryNotes", ["folder": "notes/work"])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.count, 1)
        let sibling = try await call(core, "queryNotes", ["folder": "notes/wor"])
        XCTAssertEqual((sibling["notes"] as? [[String: Any]])?.count, 0)
        await expectCode("INVALID_PARAMS") { _ = try await self.call(core, "queryNotes", ["folder": "notes/../assets"]) }
    }

    func testSaveReloadAndManifestIdentity() async throws {
        let first = try await store()
        let saved = try await save(first, body: "第一条\n\n**想法**", tags: ["工作"])
        let id = try XCTUnwrap(saved["id"] as? String)
        XCTAssertEqual((saved["contentHash"] as? String)?.count, 64)
        let initialStatus = try await call(first, "getStatus")
        let second = try await store(create: false)
        let fetched = try await call(second, "getNote", ["id": id])
        XCTAssertEqual(fetched["body"] as? String, "第一条\n\n**想法**")
        XCTAssertEqual(fetched["contentHash"] as? String, saved["contentHash"] as? String)
        let status = try await call(second, "getStatus")
        XCTAssertEqual(status["vaultId"] as? String, initialStatus["vaultId"] as? String)
        XCTAssertEqual(status["phase"] as? String, "M1")
        XCTAssertEqual(status["syncState"] as? String, "localReadComplete")
        XCTAssertEqual((status["coverage"] as? [String: Any])?["complete"] as? Bool, true)
    }

    func testUnknownYAMLAndExternalRenameSurviveSave() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        let original = try writeNote(id: id, extra: "custom:\n  rating: 3\n  links: [\"one\", \"two\"]\n")
        let renamed = vault.appendingPathComponent("notes/renamed externally.md")
        try FileManager.default.moveItem(at: original, to: renamed)
        let fetched = try await call(store, "getNote", ["id": id])
        XCTAssertEqual(fetched["relativePath"] as? String, "notes/renamed externally.md")
        let saved = try await save(store, id: id, body: "Updated", hash: fetched["contentHash"] as? String)
        XCTAssertEqual(saved["createdAt"] as? String, "2026-09-01T09:00:00Z")
        let result = try String(contentsOf: renamed, encoding: .utf8)
        XCTAssertTrue(result.contains("custom:"))
        XCTAssertTrue(result.contains("rating: 3"))
        XCTAssertTrue(result.contains("one"))
        XCTAssertTrue(result.contains("two"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
    }

    func testStaleHashNeverOverwritesExternalEdit() async throws {
        let store = try await store()
        let saved = try await save(store)
        let id = try XCTUnwrap(saved["id"] as? String)
        let path = vault.appendingPathComponent(saved["relativePath"] as! String)
        let externallyEdited = try String(contentsOf: path, encoding: .utf8) + " externally edited"
        try Data(externallyEdited.utf8).write(to: path)
        await expectCode("HASH_CONFLICT") {
            _ = try await self.save(store, id: id, body: "Overwrite", hash: saved["contentHash"] as? String)
        }
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), externallyEdited)
    }

    func testDeletedSourceCannotBeResurrectedFromOldHash() async throws {
        let store = try await store()
        let saved = try await save(store)
        let id = try XCTUnwrap(saved["id"] as? String)
        let path = vault.appendingPathComponent(saved["relativePath"] as! String)
        try FileManager.default.removeItem(at: path)
        await expectCode("NOTE_NOT_FOUND") {
            _ = try await self.save(store, id: id, hash: saved["contentHash"] as? String)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    }

    func testMalformedIDAndDateYieldIncompleteCoverageWithoutMutatingFiles() async throws {
        let store = try await store()
        let invalidID = try writeNote(id: "../../escape", filename: "bad-id")
        let invalidDate = try writeNote(id: UUID().uuidString.lowercased(), filename: "bad-date", date: "2026-02-30T12:00:00Z")
        let before = try Data(contentsOf: invalidID)
        let page = try await call(store, "queryNotes")
        XCTAssertEqual((page["notes"] as? [Any])?.count, 0)
        let coverage = try XCTUnwrap(page["coverage"] as? [String: Any])
        XCTAssertEqual(coverage["complete"] as? Bool, false)
        XCTAssertEqual(coverage["issues"] as? Int, 2)
        XCTAssertEqual(try Data(contentsOf: invalidID), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: invalidDate.path))
        await expectCode("SCAN_INCOMPLETE") { _ = try await self.save(store) }
    }

    func testFrontmatterOnlyAndCRLFFilesKeepOriginalByteHash() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        let path = try writeNote(id: id, body: "")
        var text = try String(contentsOf: path, encoding: .utf8)
        text.removeLast() // Closing frontmatter delimiter at EOF is valid.
        text = text.replacingOccurrences(of: "\n", with: "\r\n")
        let bytes = Data(text.utf8)
        try bytes.write(to: path)
        let note = try await call(store, "getNote", ["id": id])
        XCTAssertEqual(note["body"] as? String, "")
        XCTAssertEqual(note["contentHash"] as? String, sha256(bytes))
        XCTAssertEqual(try Data(contentsOf: path), bytes)
        XCTAssertThrowsError(try parseDate("2026-09-01T24:00:00Z"))
    }

    func testDuplicateIDsAreBothPreservedAndExcluded() async throws {
        let store = try await store()
        let binding = UUID()
        try await store.open(url: vault, create: false, binding: binding)
        let id = UUID().uuidString.lowercased()
        let first = try writeNote(id: id)
        let second = try writeNote(id: id.uppercased(), filename: "duplicate", body: "Different")
        let preview = try await store.readStartupNote(id: id, expectedBinding: binding)
        XCTAssertNil(preview)
        let page = try await call(store, "queryNotes")
        XCTAssertEqual((page["notes"] as? [Any])?.count, 0)
        XCTAssertEqual((page["coverage"] as? [String: Any])?["issues"] as? Int, 2)
        await expectCode("DUPLICATE_ID") { _ = try await self.call(store, "getNote", ["id": id]) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
    }

    func testQueryLiteralCaseInsensitiveTagsDateOrderingAndPagination() async throws {
        let store = try await store()
        let older = UUID().uuidString.lowercased(), newer = UUID().uuidString.lowercased()
        _ = try writeNote(id: older, date: "2026-09-01T10:00:00Z", body: "Case (literal) #work #ideas")
        _ = try writeNote(id: newer, date: "2026-09-02T10:00:00Z", body: "CASE (literal) #work #ideas")
        let page = try await call(store, "queryNotes", ["query": "case (", "tags": ["work", "ideas"], "limit": 1])
        XCTAssertEqual((page["notes"] as? [[String: Any]])?.first?["id"] as? String, newer)
        let next = try await call(store, "queryNotes", ["query": "case (", "tags": ["work", "ideas"], "limit": 1, "cursor": page["nextCursor"]!])
        XCTAssertEqual((next["notes"] as? [[String: Any]])?.first?["id"] as? String, older)
        let filtered = try await call(store, "queryNotes", ["from": "2026-09-02T00:00:00Z"])
        XCTAssertEqual((filtered["notes"] as? [Any])?.count, 1)
        let beforeBoundary = try await call(store, "queryNotes", ["to": "2026-09-02T10:00:00Z"])
        XCTAssertEqual((beforeBoundary["notes"] as? [[String: Any]])?.map { $0["id"] as? String }, [older])
        XCTAssertTrue(next["nextCursor"] is NSNull)
        let tags = try await call(store, "listTags")
        XCTAssertEqual((tags["tags"] as? [[String: Any]])?.first?["count"] as? Int, 2)
    }

    func testCursorRejectsChangedQueryOrSnapshotAndLimitOver100() async throws {
        let store = try await store()
        _ = try writeNote(id: UUID().uuidString.lowercased(), date: "2026-09-01T10:00:00Z")
        let edited = try writeNote(id: UUID().uuidString.lowercased(), date: "2026-09-02T10:00:00Z")
        let page = try await call(store, "queryNotes", ["limit": 1])
        let cursor = try XCTUnwrap(page["nextCursor"] as? String)
        await expectCode("CURSOR_QUERY_MISMATCH") {
            _ = try await self.call(store, "queryNotes", ["limit": 1, "query": "changed", "cursor": cursor])
        }
        let changed = try String(contentsOf: edited, encoding: .utf8) + " Changed"
        try Data(changed.utf8).write(to: edited)
        await expectCode("STALE_CURSOR") {
            _ = try await self.call(store, "queryNotes", ["limit": 1, "cursor": cursor])
        }
        await expectCode("INVALID_PARAMS") { _ = try await self.call(store, "queryNotes", ["limit": 101]) }
    }

    func testQueryPagesByEncodedByteBudgetWithoutSkippingNotes() async throws {
        let store = try await store()
        let ids = (0..<10).map { _ in UUID().uuidString.lowercased() }.sorted()
        let body = String(repeating: "x", count: 1024 * 1024)
        for id in ids { _ = try writeNote(id: id, body: body) }
        var received: [String] = []
        var cursor: String?
        repeat {
            let params: [String: Any] = cursor.map { ["cursor": $0] } ?? [:]
            let raw = try await store.perform(operation: "queryNotes", params: JSONSerialization.data(withJSONObject: params))
            XCTAssertLessThan(raw.count, 2 * 1024 * 1024 + 2048)
            let page = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
            let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
            XCTAssertFalse(notes.isEmpty)
            XCTAssertEqual(notes.count, 1)
            XCTAssertTrue(notes.allSatisfy { $0["body"] as? String == body })
            received.append(contentsOf: try notes.map { try XCTUnwrap($0["id"] as? String) })
            cursor = page["nextCursor"] as? String
            if received.count > ids.count { XCTFail("Pagination failed to advance"); break }
        } while cursor != nil
        XCTAssertEqual(received, ids)
    }

    func testEncodedOversizedFirstNoteStillAdvancesToNextPage() async throws {
        let store = try await store()
        let large = UUID().uuidString.lowercased(), small = UUID().uuidString.lowercased()
        // Escaping makes this 1.5-MiB source larger than the two-MiB JSON budget.
        let body = String(repeating: "\"", count: 1536 * 1024)
        _ = try writeNote(id: large, date: "2026-09-02T10:00:00Z", body: body)
        _ = try writeNote(id: small, date: "2026-09-01T10:00:00Z")
        let first = try await call(store, "queryNotes")
        let firstNotes = try XCTUnwrap(first["notes"] as? [[String: Any]])
        XCTAssertEqual(firstNotes.count, 1)
        XCTAssertEqual(firstNotes.first?["id"] as? String, large)
        XCTAssertEqual(firstNotes.first?["body"] as? String, body)
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let next = try await call(store, "queryNotes", ["cursor": cursor])
        XCTAssertEqual((next["notes"] as? [[String: Any]])?.map { $0["id"] as? String }, [small])
        XCTAssertTrue(next["nextCursor"] is NSNull)
    }

    func testDraftsAreDeviceOnlyAndRemainAvailableAfterVaultIsTemporarilyUnavailable() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        let input: [String: Any] = ["id": id, "body": "Never lose this", "tags": ["idea"], "baseHash": NSNull()]
        _ = try await call(store, "saveDraft", input)
        let second = try await self.store(create: false)
        let drafts = try await call(second, "getDrafts")
        XCTAssertEqual((drafts["drafts"] as? [[String: Any]])?.first?["body"] as? String, "Never lose this")
        let notes = try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("notes").path)
        XCTAssertTrue(notes.isEmpty)
        let moved = temporary.appendingPathComponent("temporarily-moved-vault")
        try FileManager.default.moveItem(at: vault, to: moved)
        _ = try await call(store, "saveDraft", input)
        let availableDrafts = try await call(store, "getDrafts")
        XCTAssertEqual((availableDrafts["drafts"] as? [Any])?.count, 1)
    }

    func testSuccessfulSaveRemovesOnlyMatchingCommittedDraft() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        let input: [String: Any] = ["id": id, "body": "Commit this draft", "tags": ["idea"], "baseHash": NSNull()]
        _ = try await call(store, "saveDraft", input)
        let saved = try await call(store, "saveNote", input)
        let cleared = try await call(store, "getDrafts")
        XCTAssertEqual((cleared["drafts"] as? [Any])?.count, 0)

        let hash = try XCTUnwrap(saved["contentHash"] as? String)
        _ = try await call(store, "saveDraft", ["id": id, "body": "Newer draft", "tags": [], "baseHash": hash])
        _ = try await save(store, id: id, body: "Different submitted content", hash: hash)
        let retained = try await call(store, "getDrafts")
        XCTAssertEqual((retained["drafts"] as? [[String: Any]])?.first?["body"] as? String, "Newer draft")
    }

    func testDraftRetainsChosenFolderAndDoesNotFallBackToRoot() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try await call(store, "saveDraft", ["id": id, "body": "![image](../../assets/pixel.png)",
            "tags": [], "baseHash": NSNull(), "relativePath": "notes/folder/moved.md"])
        let resumed = try await self.store(create: false)
        let drafts = try await call(resumed, "getDrafts")
        XCTAssertEqual((drafts["drafts"] as? [[String: Any]])?.first?["relativePath"] as? String, "notes/folder/moved.md")
        await expectCode("FOLDER_NOT_FOUND") {
            _ = try await self.call(resumed, "saveNote", ["id": id, "body": "New note", "tags": [],
                "baseHash": NSNull(), "relativePath": "notes/folder/moved.md"])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("notes/\(id).md").path))
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("notes/folder"), withIntermediateDirectories: false)
        let saved = try await call(resumed, "saveNote", ["id": id, "body": "New note", "tags": [],
            "baseHash": NSNull(), "relativePath": "notes/folder/moved.md"])
        XCTAssertEqual(saved["relativePath"] as? String, "notes/folder/moved.md")
    }

    func testNewNestedNoteAttachmentAndRejectedPaths() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("notes/work/project"), withIntermediateDirectories: true)
        let path = "notes/work/project/图片记录.md"
        let image = try await call(core, "importAttachment", ["name": "pixel.png", "noteId": id, "notePath": path,
            "base64": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM3sAAAAASUVORK5CYII="])
        XCTAssertEqual(image["notePath"] as? String, path)
        XCTAssertEqual(image["markdownPath"] as? String, "../../../" + (image["relativePath"] as! String))
        let saved = try await call(core, "saveNote", ["id": id, "body": "![image](\(image["markdownPath"] as! String))", "tags": [], "relativePath": path])
        XCTAssertEqual(saved["relativePath"] as? String, path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent(path).path))
        for invalid in ["assets/new.md", "notes/../new.md", "notes/new.txt"] {
            await expectCode("PATH_NOT_ALLOWED") {
                _ = try await self.call(core, "saveNote", ["id": UUID().uuidString.lowercased(), "body": "invalid", "tags": [], "relativePath": invalid])
            }
        }
    }

    func testFailedSaveRetainsLatestDraft() async throws {
        let store = try await store()
        let saved = try await save(store)
        let id = try XCTUnwrap(saved["id"] as? String), hash = try XCTUnwrap(saved["contentHash"] as? String)
        _ = try await call(store, "saveDraft", ["id": id, "body": "Unsaved changes", "tags": [], "baseHash": hash])
        let path = vault.appendingPathComponent(saved["relativePath"] as! String)
        try Data((String(contentsOf: path, encoding: .utf8) + " external change").utf8).write(to: path)
        await expectCode("HASH_CONFLICT") { _ = try await self.save(store, id: id, body: "Unsaved changes", hash: hash) }
        let drafts = try await call(store, "getDrafts")
        XCTAssertEqual((drafts["drafts"] as? [[String: Any]])?.first?["body"] as? String, "Unsaved changes")
    }

    func testSharedBridgeFixtureMatchesActualFilesAndCoreJSON() async throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixtures = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures")
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("bridge-v1.json"))) as? [String: Any])
        try FileManager.default.removeItem(at: vault)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("vault"), to: vault)
        let store = try await store(create: false)
        let expectedNote = try XCTUnwrap((fixture["note"] as? [String: Any])?["data"] as? [String: Any])
        let actualNote = try await call(store, "getNote", ["id": expectedNote["id"]!])
        XCTAssertTrue(NSDictionary(dictionary: actualNote).isEqual(to: expectedNote))
        var expectedStatus = try XCTUnwrap((fixture["status"] as? [String: Any])?["data"] as? [String: Any])
        var actualStatus = try await call(store, "getStatus")
        let scope = try XCTUnwrap(actualStatus.removeValue(forKey: "draftScope") as? String)
        XCTAssertFalse(scope.isEmpty)
        var expectedCoverage = try XCTUnwrap(expectedStatus["coverage"] as? [String: Any])
        var actualCoverage = try XCTUnwrap(actualStatus["coverage"] as? [String: Any])
        _ = try parseDate(XCTUnwrap(actualCoverage["indexedAt"] as? String))
        expectedCoverage.removeValue(forKey: "indexedAt"); actualCoverage.removeValue(forKey: "indexedAt")
        expectedStatus["coverage"] = expectedCoverage; actualStatus["coverage"] = actualCoverage
        XCTAssertTrue(NSDictionary(dictionary: actualStatus).isEqual(to: expectedStatus))
        do {
            _ = try await call(store, "getNote", ["id": UUID().uuidString.lowercased()])
            XCTFail("Expected missing-note error")
        } catch let error as VaultError {
            let actualError = try XCTUnwrap(JSONSerialization.jsonObject(with: encode(error)) as? [String: Any])
            let expectedError = try XCTUnwrap((fixture["error"] as? [String: Any])?["error"] as? [String: Any])
            XCTAssertTrue(NSDictionary(dictionary: actualError).isEqual(to: expectedError))
        }
    }

    func testAttachmentImportReturnsRelativePathAndExactCoordinatedBytes() async throws {
        let store = try await store()
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM3sAAAAASUVORK5CYII="
        let result = try await call(store, "importAttachment", ["name": "pixel.png", "base64": base64])
        let path = try XCTUnwrap(result["relativePath"] as? String)
        XCTAssertTrue(path.hasPrefix("assets/"))
        XCTAssertEqual(result["markdownPath"] as? String, "../" + path)
        let bytes = try await store.asset(relativePath: path)
        XCTAssertEqual(bytes, Data(base64Encoded: base64))
        await expectCode("INVALID_ATTACHMENT") {
            _ = try await self.call(store, "importAttachment", ["name": "../outside.png", "base64": base64])
        }
        await expectCode("INVALID_ATTACHMENT") {
            _ = try await self.call(store, "importAttachment", ["name": "not.png", "base64": Data("not image".utf8).base64EncodedString()])
        }
    }

    func testLivePhotoPublishesOneMarkdownAttachmentWithNativeAndWebRenditions() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let source = temporary.appendingPathComponent("prepared")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        for name in ["cover.jpg", "original.heic", "paired.mov", "motion.mp4"] {
            try Data(name.utf8).write(to: source.appendingPathComponent(name))
        }
        let imported = try await core.importLivePhoto(from: source, noteID: nil, requestedPath: nil, expectedBinding: binding)
        XCTAssertTrue(VaultStore.isLivePhotoCover(imported.relativePath))
        XCTAssertEqual(imported.markdownPath, "../" + imported.relativePath)
        try FileManager.default.removeItem(at: source.appendingPathComponent("paired.mov"))
        await expectCode("INVALID_ATTACHMENT") {
            _ = try await core.importLivePhoto(from: source, noteID: nil, requestedPath: nil, expectedBinding: binding)
        }
        try FileManager.default.removeItem(at: source)
        let urls = try await core.livePhotoResourceURLs(target: imported.markdownPath, sourcePath: "notes/test.md", wiki: false, expectedBinding: binding)
        XCTAssertEqual(urls.map(\.lastPathComponent), ["original.heic", "paired.mov"])
        let motion = String(imported.relativePath.dropLast("cover.jpg".count)) + "motion.mp4"
        let bytes = try await core.webImage(relativePath: motion, expectedBinding: binding)
        XCTAssertEqual(bytes, Data("motion.mp4".utf8))
        await expectCode("UNAUTHORIZED") { _ = try await core.webImage(relativePath: motion, expectedBinding: UUID()) }
        await expectCode("PATH_NOT_ALLOWED") { _ = try await core.webImage(relativePath: "assets/video.mp4") }
        await expectCode("PATH_NOT_ALLOWED") { _ = try await core.webImage(relativePath: "assets/../escape.livephoto/motion.mp4") }
        do {
            _ = try await core.importLivePhoto(from: source, noteID: nil, requestedPath: nil, expectedBinding: binding)
            XCTFail("An incomplete copy must fail")
        } catch {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("assets").path).count, 1)
        }
        await expectCode("UNAUTHORIZED") { try await core.discardUnattachedImport(imported, expectedBinding: UUID()) }
        try await core.discardUnattachedImport(imported, expectedBinding: binding)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("assets").path).isEmpty)
    }

    func testCardThumbnailSharesDecodedImageAndInvalidatesReplacedAttachment() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let attachment = vault.appendingPathComponent("assets/Cover 1.png")
        func writeImage(width: Int) throws {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let bytes = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            try (bytes as Data).write(to: attachment, options: .atomic)
        }
        @Sendable func thumbnail(_ target: String = "../../assets/Cover%201.png", wiki: Bool = false, pixels: Int = 64) async throws -> CGImage {
            let image = try await core.cardThumbnail(target: target, sourcePath: "notes/folder/Note.md", wiki: wiki,
                                                     maxPixels: pixels, expectedBinding: binding)
            return try XCTUnwrap(image)
        }
        try writeImage(width: 32)
        let initialScans = await core.scanCount
        async let first = thumbnail()
        async let concurrent = thumbnail()
        let (original, shared) = try await (first, concurrent)
        let scansAfterExactPaths = await core.scanCount
        XCTAssertEqual(scansAfterExactPaths, initialScans)
        XCTAssertEqual(original.width, 32)
        XCTAssertTrue(original === shared)
        let shortLink = try await thumbnail("Cover 1.png", wiki: true)
        XCTAssertTrue(original === shortLink)
        let smaller = try await thumbnail(pixels: 8)
        XCTAssertEqual(smaller.width, 8)

        let modificationDate = try attachment.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        try writeImage(width: 48)
        if let modificationDate {
            try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: attachment.path)
        }
        let replacement = try await thumbnail()
        XCTAssertEqual(replacement.width, 48)
        XCTAssertFalse(original === replacement)

        let duplicate = vault.appendingPathComponent("assets/other/Cover 1.png")
        try FileManager.default.createDirectory(at: duplicate.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: attachment, to: duplicate)
        await expectCode("AMBIGUOUS_LINK") { _ = try await thumbnail("Cover 1.png", wiki: true) }
        await expectCode("LINK_NOT_FOUND") { _ = try await thumbnail("../../assets/cover%201.png") }

        try FileManager.default.removeItem(at: attachment)
        try FileManager.default.createSymbolicLink(at: attachment, withDestinationURL: duplicate)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await thumbnail() }
        await core.close()
        await expectCode("UNAUTHORIZED") { _ = try await thumbnail() }
    }

    func testCancelledCardThumbnailStopsBeforeResolvingAFile() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let request = Task(priority: .utility) {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await core.cardThumbnail(target: "missing.png", sourcePath: "notes/Note.md", wiki: true,
                                                maxPixels: 600, expectedBinding: binding, priority: .utility)
        }
        do {
            _ = try await request.value
            XCTFail("Cancelled prefetch must stop before link resolution.")
        } catch is CancellationError {
            // A missing link would throw a vault error if resolution started.
        }
    }

    func testPhotoPlaceUsesOnlySuppliedNames() {
        XCTAssertEqual(PhotoInfo.placeName(city: "杭州", detail: "西湖"), "杭州 · 西湖")
        XCTAssertEqual(PhotoInfo.placeName(city: "Columbus", detail: "Near East Side"), "Near East Side, Columbus")
        XCTAssertEqual(PhotoInfo.placeName(city: "Paris", detail: "PARIS"), "PARIS")
        XCTAssertEqual(PhotoInfo.placeName(city: "上海", detail: nil), "上海")
        XCTAssertEqual(PhotoInfo.placeName(city: nil, detail: " Bay Area "), "Bay Area")
        XCTAssertNil(PhotoInfo.placeName(city: " ", detail: nil))
    }

    func testDNGHeaderUsesMainCropAndSkipsPreview() throws {
        let file = temporary.appendingPathComponent("sample.dng")
        var bytes = Data([0x49, 0x49, 42, 0, 8, 0, 0, 0, 2, 0,
                          0x12, 0xc6, 1, 0, 4, 0, 0, 0, 1, 4, 0, 0,
                          74, 1, 4, 0, 1, 0, 0, 0, 38, 0, 0, 0, 0, 0, 0, 0,
                          2, 0, 254, 0, 4, 0, 1, 0, 0, 0, 0, 0, 0, 0,
                          0x20, 0xc6, 3, 0, 2, 0, 0, 0, 112, 23, 160, 15, 0, 0, 0, 0])
        try bytes.write(to: file)
        let header = try XCTUnwrap(DNGPhotoHeader(url: file))
        XCTAssertEqual(header.crop?.0, 6000)
        XCTAssertEqual(header.crop?.1, 4000)
        bytes[48] = 1
        try bytes.write(to: file)
        XCTAssertNil(try DNGPhotoHeader(url: file)?.crop)
        try bytes.prefix(32).write(to: file)
        XCTAssertNil(try DNGPhotoHeader(url: file))
    }

    func testPhotoRecoveryPreservesSourceConsentAndConcurrentChanges() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let images = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images")
        let source = images.appendingPathComponent("info.heic")
        let original = try PhotoOriginal(url: source, filename: "IMG_6963.HEIC")
        let path = "assets/旧图.jpg"
        let file = vault.appendingPathComponent(path)
        let note = vault.appendingPathComponent("notes/旧图.md")
        let markdown = Data("![](../assets/旧图.jpg)".utf8)
        try markdown.write(to: note)
        let encoded = try XCTUnwrap(CGImageSourceCreateWithURL(source as CFURL, nil))
        let pixels = try XCTUnwrap(CGImageSourceCreateThumbnailAtIndex(encoded, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 144] as CFDictionary))
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, pixels, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifISOSpeedRatings: [100]]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        let before = try Data(contentsOf: file)
        let paths = try await core.photoRecoveryPaths(expectedBinding: binding)
        XCTAssertEqual(paths, [path])
        let pending = try await core.photoRecoveryTarget(path, expectedBinding: binding, missingOnly: true)
        let target = try XCTUnwrap(pending)
        XCTAssertTrue(target.info.isMissingCoreCaptureInfo)
        XCTAssertEqual(target.match(original), .review)
        XCTAssertFalse(target.changes(from: original, includeLocation: false).hasLocation)
        XCTAssertTrue(target.changes(from: original, includeLocation: true).hasLocation)
        let other = try PhotoOriginal(url: images.appendingPathComponent("large-monochrome.png"), filename: nil)
        await expectCode("PHOTO_MISMATCH") { _ = try await core.recoverPhoto(target, from: other, includeLocation: true) }
        let record = vault.appendingPathComponent(".memocard/" + PhotoSupplement.filename(path))
        let malformed = try JSONEncoder().encode(PhotoSupplement(version: 1, digest: target.digest,
                                                                 fields: PhotoFields(aperture: 0)))
        try malformed.write(to: record)
        let reread = try await core.photoRecoveryTarget(path, expectedBinding: binding)
        let damaged = try XCTUnwrap(reread)
        XCTAssertNil(damaged.info.aperture)
        XCTAssertNotNil(damaged.changes(from: original, includeLocation: false).aperture)
        await expectCode("INVALID_SUPPLEMENT") {
            _ = try await core.recoverPhoto(damaged, from: original, includeLocation: false)
        }
        XCTAssertEqual(try Data(contentsOf: record), malformed)
        try FileManager.default.removeItem(at: record)
        let first = try await core.recoverPhoto(target, from: original, includeLocation: false)
        XCTAssertEqual(first.added.originalFilename, "IMG_6963.HEIC")
        XCTAssertFalse(first.added.hasLocation)
        let saved = try JSONDecoder().decode(PhotoSupplement.self, from: Data(contentsOf: record))
        XCTAssertNil(saved.fields.latitude)
        XCTAssertNil(saved.fields.longitude)
        XCTAssertNil(saved.fields.iso)
        let newRead = try await core.photoRecoveryTarget(path, expectedBinding: binding)
        let next = try XCTUnwrap(newRead)
        XCTAssertFalse(next.info.isMissingCoreCaptureInfo)
        XCTAssertEqual(next.info.model, original.fields.model)
        XCTAssertEqual(next.info.iso, 100)
        XCTAssertEqual(next.info.compensation, 0)
        XCTAssertEqual(next.info.format, "JPEG")
        XCTAssertEqual(next.info.filename, "旧图")
        XCTAssertEqual(next.info.originalFilename, "IMG_6963.HEIC")
        XCTAssertNil(next.info.latitude)
        await expectCode("HASH_CONFLICT") { _ = try await core.recoverPhoto(target, from: original, includeLocation: true) }
        let second = try await core.recoverPhoto(next, from: original, includeLocation: true)
        let withLocation = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertEqual(withLocation.latitude, -1.25)
        await expectCode("HASH_CONFLICT") { try await core.undoPhotoRecovery(first) }
        try await core.undoPhotoRecovery(second)
        let restored = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertEqual(restored.supplementHash, next.info.supplementHash)
        try await core.removePhotoSupplement(path, hash: XCTUnwrap(restored.supplementHash), expectedBinding: binding)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.path))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try Data(contentsOf: note), markdown)
        _ = try await core.recoverPhoto(target, from: original, includeLocation: false)
        try Data(contentsOf: images.appendingPathComponent("info.jpg")).write(to: file)
        let replacement = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertNil(replacement.originalFilename)
        XCTAssertEqual(replacement.supplementUnavailable, true)
        await expectCode("HASH_CONFLICT") { try await core.undoPhotoRecovery(first) }
        try before.write(to: file)
        try await core.open(url: vault, create: false, binding: UUID())
        await expectCode("UNAUTHORIZED") { try await core.undoPhotoRecovery(first) }
    }

    func testPhotoRecoveryIgnoresHiddenFilesAndBlocksUnavailableSidecars() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let path = "assets/旧图.jpg"
        let fm = FileManager.default
        let file = vault.appendingPathComponent(path)
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images/info.jpg")
        try fm.copyItem(at: fixture, to: file)
        try fm.copyItem(at: fixture, to: vault.appendingPathComponent("assets/.hidden.jpg"))
        try fm.createSymbolicLink(at: vault.appendingPathComponent("assets/alias.jpg"), withDestinationURL: file)
        let bundle = vault.appendingPathComponent("assets/demo.livephoto")
        try fm.createDirectory(at: bundle, withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: bundle.appendingPathComponent("cover.jpg"))
        try fm.copyItem(at: file, to: bundle.appendingPathComponent("original.heic"))
        try Data().write(to: vault.appendingPathComponent("assets/.cloud.jpg.icloud"))
        try Data().write(to: vault.appendingPathComponent("assets/.other.md.icloud"))
        let paths = try await core.photoRecoveryPaths(expectedBinding: binding)
        XCTAssertEqual(paths, ["assets/cloud.jpg", "assets/demo.livephoto/cover.jpg", path])
        await expectCode("FILE_PENDING") {
            _ = try await core.photoRecoveryTarget("assets/cloud.jpg", expectedBinding: binding, missingOnly: true)
        }
        let name = PhotoSupplement.filename(path)
        let sidecar = vault.appendingPathComponent(".memocard/" + name)
        let marker = vault.appendingPathComponent(".memocard/." + name + ".icloud")
        try Data().write(to: marker)
        await expectCode("FILE_PENDING") { _ = try await core.photoRecoveryTarget(path, expectedBinding: binding) }
        try fm.removeItem(at: marker)
        try fm.createSymbolicLink(at: sidecar, withDestinationURL: file)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await core.photoRecoveryTarget(path, expectedBinding: binding) }
        try fm.removeItem(at: sidecar)
        let source = try PhotoOriginal(url: fixture, filename: "R0009313.JPG", latitude: 1, longitude: 2)
        let digest = try PhotoSupplement.digest(file)
        for fields in [["latitude": 30], ["unknownField": 42]] {
            let partial = try JSONSerialization.data(withJSONObject: ["version": 1, "digest": digest, "fields": fields])
            try partial.write(to: sidecar)
            let read = try await core.photoRecoveryTarget(path, expectedBinding: binding)
            let target = try XCTUnwrap(read)
            await expectCode("INVALID_SUPPLEMENT") {
                _ = try await core.recoverPhoto(target, from: source, includeLocation: true)
            }
            XCTAssertEqual(try Data(contentsOf: sidecar), partial)
        }
        let invalid = Data("invalid record".utf8)
        try invalid.write(to: sidecar)
        let read = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertEqual(read.model, "RICOH GR IIIx HDF")
        XCTAssertEqual(read.supplementUnavailable, true)
        await expectCode("INVALID_SUPPLEMENT") { _ = try await core.photoRecoveryTarget(path, expectedBinding: binding) }
        XCTAssertEqual(try Data(contentsOf: sidecar), invalid)
    }

    func testSinglePhotoRecoveryOnlyRequiresCoreCaptureInfo() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images/info.jpg")
        var info = try PhotoInfo(url: fixture, live: false, pairedByteCount: nil)
        info.make = nil
        info.lens = nil
        info.compensation = nil
        info.equivalent = nil
        XCTAssertFalse(info.isMissingCoreCaptureInfo)
        XCTAssertTrue(info.needsRecovery, "Batch scanning still checks additional fields.")

        for field in [\PhotoInfo.iso, \.seconds, \.aperture, \.focalLength] {
            var incomplete = info
            incomplete[keyPath: field] = nil
            XCTAssertTrue(incomplete.isMissingCoreCaptureInfo, "Missing \(field)")
        }
        info.focalLength = nil
        info.equivalent = 40
        XCTAssertFalse(info.isMissingCoreCaptureInfo)
        info.model = nil
        XCTAssertTrue(info.isMissingCoreCaptureInfo)
        info.place = nil
        info.apply(PhotoFields(model: "  ", place: " "))
        XCTAssertTrue(info.isMissingCoreCaptureInfo)
        XCTAssertNil(info.place)
    }

    func testPhotoRecoveryRejectsImpossibleTimesAndAllowsRepair() throws {
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images/info.jpg")
        var info = try PhotoInfo(url: fixture, live: false, pairedByteCount: nil)
        info.capturedAt = nil
        info.offset = nil
        let invalid = PhotoFields(capturedAt: "2025:02:29 18:14:56", offset: "+99:99")
        XCTAssertTrue(invalid.missing(in: info.fields, includeLocation: false).isEmpty)
        info.capturedAt = "0000:00:00 00:00:00"
        info.offset = "+26:01"
        XCTAssertTrue(info.needsRecovery)
        XCTAssertTrue(info.isMissingCoreCaptureInfo)
        info.apply(PhotoFields(capturedAt: "2024:02:29 18:14:56", offset: "+08:00"))
        XCTAssertEqual(info.capturedAt, "2024:02:29 18:14:56")
        XCTAssertEqual(info.offset, "+08:00")
    }

    func testPhotoRecoveryDigestAndMetadataValidation() throws {
        let partial = PhotoFields(offset: "+08:00", compensation: 0, latitude: 0, longitude: 0)
        let record = try JSONEncoder().encode(PhotoSupplement(version: 1, digest: sha256(Data()), fields: partial))
        XCTAssertEqual(try PhotoSupplement.fieldsForUpdate(record), partial)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let block = Data(repeating: 7, count: 8 * 1024 * 1024)
        let tail = Data([1, 2])
        try (block + tail).write(to: url)
        XCTAssertEqual(try PhotoSupplement.digest(url), sha256(Data((sha256(block) + sha256(tail)).utf8)))
        XCTAssertEqual(PhotoSupplement.filename("assets/e\u{301}.jpg"), PhotoSupplement.filename("assets/é.jpg"))
        var info = try PhotoInfo(url: url, live: false, pairedByteCount: nil)
        info.capturedAt = "2026:12:12 15:44:11"
        info.compensation = 0
        info.apply(PhotoFields(originalFilename: "../IMG.jpg", offset: "+08:00", aperture: -3,
                               compensation: 0.5, latitude: 0, longitude: 200))
        XCTAssertNil(info.originalFilename)
        XCTAssertEqual(info.offset, "+08:00")
        XCTAssertEqual(info.compensation, 0)
        XCTAssertNil(info.aperture)
        XCTAssertNil(info.latitude)
    }

    func testPhotoInfoReadsOriginalWithoutMutatingOldLinksOrAttachments() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let images = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images")
        let jpeg = try Data(contentsOf: images.appendingPathComponent("info.jpg"))
        let heic = try Data(contentsOf: images.appendingPathComponent("info.heic"))
        let dng = try Data(contentsOf: images.appendingPathComponent("gradient.dng"))
        try dng.write(to: vault.appendingPathComponent("assets/gradient.dng"))
        let raw = try await core.photoInfo(relativePath: "assets/gradient.dng", expectedBinding: binding)
        XCTAssertEqual(raw.format, "DNG")
        XCTAssertEqual(raw.model, "QA")
        XCTAssertNil(raw.width)
        XCTAssertEqual(raw.byteCount, dng.count)
        let path = "assets/旧图.jpg"
        let file = vault.appendingPathComponent(path)
        try jpeg.write(to: file)
        let resolved = try await core.noteImagePath(target: "../assets/旧图.jpg", sourcePath: "notes/原文.md", wiki: false, expectedBinding: binding)
        XCTAssertEqual(resolved, path)
        let old = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertEqual(old.filename, "旧图")
        XCTAssertEqual(old.model, "RICOH GR IIIx HDF")
        XCTAssertEqual(old.width, 96)
        XCTAssertEqual(old.height, 128)
        XCTAssertEqual(old.iso, 250)
        XCTAssertNil(old.latitude)
        XCTAssertNil(old.lens)
        XCTAssertEqual(try Data(contentsOf: file), jpeg)
        let imported = try await core.importAttachment(heic, noteID: nil, requestedPath: nil, expectedBinding: binding)
        let fresh = try await core.photoInfo(relativePath: imported.relativePath, expectedBinding: binding)
        XCTAssertNil(fresh.filename)
        XCTAssertEqual(fresh.make, "Apple")
        XCTAssertEqual(fresh.capturedAt, "2026:12:12 15:44:11")
        XCTAssertEqual(fresh.offset, "+08:00")
        XCTAssertEqual(fresh.compensation, 0)
        XCTAssertEqual(fresh.equivalent, 24)
        XCTAssertEqual(fresh.aperture, 1.78)
        XCTAssertEqual(fresh.latitude, -1.25)
        XCTAssertEqual(fresh.longitude, -2.5)
        try Data([0,1,2]).write(to: file)
        let replaced = try await core.photoInfo(relativePath: path, expectedBinding: binding)
        XCTAssertEqual(replaced.issue, "unreadable")
        XCTAssertNil(replaced.model)
        let dir = vault.appendingPathComponent("assets/sample.livephoto")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try jpeg.write(to: dir.appendingPathComponent("cover.jpg"))
        let original = dir.appendingPathComponent("original.heic")
        let cover = "assets/sample.livephoto/cover.jpg"
        try Data().write(to: dir.appendingPathComponent(".original.heic.icloud"))
        try Data().write(to: vault.appendingPathComponent("assets/.cloud.jpg.icloud"))
        for pending in [cover, "assets/cloud.jpg"] {
            do {
                _ = try await core.photoInfo(relativePath: pending, expectedBinding: binding)
                XCTFail("Must not display a derived cover while the original is pending")
            } catch let error as VaultError { XCTAssertEqual(error.code, "FILE_PENDING") }
        }
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".original.heic.icloud"))
        try heic.write(to: original)
        let live = try await core.photoInfo(relativePath: cover, expectedBinding: binding)
        XCTAssertTrue(live.live)
        XCTAssertEqual(live.format, "HEIF")
        XCTAssertEqual(live.byteCount, heic.count)
        XCTAssertNil(live.pairedByteCount)
        try Data([1,2,3,4]).write(to: dir.appendingPathComponent("paired.mov"))
        let paired = try await core.photoInfo(relativePath: cover, expectedBinding: binding)
        XCTAssertEqual(paired.pairedByteCount, 4)
        try FileManager.default.removeItem(at: original)
        try FileManager.default.createSymbolicLink(at: original, withDestinationURL: file)
        for blocked in [cover, "assets/../file.jpg", "assets/.private/a.jpg", "assets/file.md"] {
            do {
                _ = try await core.photoInfo(relativePath: blocked, expectedBinding: binding)
                XCTFail("Unexpected access")
            } catch let error as VaultError { XCTAssertTrue(["PATH_NOT_ALLOWED", "SYMLINK_NOT_ALLOWED"].contains(error.code)) }
        }
    }

    func testNoteImageAspectRatioUsesOrientedDimensions() async throws {
        let core = try await store()
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 40, bitsPerComponent: 8,
            bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for (name, orientation) in [("wide", 1), ("rotated", 6)] {
            let url = vault.appendingPathComponent("assets/\(name).jpg")
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
        }
        let initialScans = await core.scanCount
        let wide = try await core.noteImageAspectRatio(target: "../assets/wide.jpg", sourcePath: "notes/Note.md",
                                                      wiki: false, expectedBinding: binding)
        let rotated = try await core.noteImageAspectRatio(target: "../assets/rotated.jpg", sourcePath: "notes/Note.md",
                                                         wiki: false, expectedBinding: binding)
        let scansAfterReading = await core.scanCount
        XCTAssertEqual(try XCTUnwrap(wide), 3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(rotated), 1.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(scansAfterReading, initialScans)
    }

    @MainActor
    func testNoteImageReusesCardThumbnailAndOnlyUpgradesWhenNeeded() async throws {
        _ = try await store()
        let cache = temporary.appendingPathComponent("thumbnails")
        let core = try VaultStore(localDataURL: local, cardThumbnailCacheURL: cache)
        let binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let context = try XCTUnwrap(CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8,
            bytesPerRow: 3600, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try (bytes as Data).write(to: vault.appendingPathComponent("assets/Cover.png"))
        try (bytes as Data).write(to: vault.appendingPathComponent("assets/Cold.png"))

        let cover = try await core.cardThumbnail(target: "../assets/Cover.png", sourcePath: "notes/Note.md",
                                                  wiki: false, maxPixels: 600, expectedBinding: binding)
        XCTAssertEqual(cover?.width, 600)
        _ = try await persistedThumbnail(in: cache, width: 600)
        let small = try await core.noteImage(target: "../assets/Cover.png", sourcePath: "notes/Note.md",
                                             wiki: false, maxPixels: 384, expectedBinding: binding) { _ in
            XCTFail("A sufficient card thumbnail is the final image.")
        }
        XCTAssertEqual(small?.width, 600)

        var previewWidths: [Int] = []
        let large = try await core.noteImage(target: "../assets/Cover.png", sourcePath: "notes/Note.md",
                                             wiki: false, maxPixels: 768, expectedBinding: binding) { preview in
            previewWidths.append(preview.width)
        }
        XCTAssertEqual(previewWidths, [600])
        XCTAssertEqual(large?.width, 768)

        let cold = try await core.noteImage(target: "../assets/Cold.png", sourcePath: "notes/Note.md",
                                            wiki: false, maxPixels: 384, expectedBinding: binding) { _ in
            XCTFail("A cold load should go directly to the requested size.")
        }
        XCTAssertEqual(cold?.width, 384)
        _ = try await persistedThumbnail(in: cache, width: 768)
        _ = try await persistedThumbnail(in: cache, width: 384)

        let webPreview = try await core.webCardPreview(relativePath: "assets/Cover.png", expectedBinding: binding)
        let webSource = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(webPreview) as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(webSource) as String?, UTType.png.identifier)
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(webSource, 0, nil)?.width, 40)
        _ = try await persistedThumbnail(in: cache, width: 40)
        let dimensions = try await core.webCoverDimensions(relativePath: "assets/Cover.png", expectedBinding: binding)
        XCTAssertEqual(dimensions, ["width": 900, "height": 600])
        for (edge, width) in [(320, 320), (640, 640), (1920, 900)] {
            let result = try await core.webCardThumbnail(relativePath: "assets/Cover.png", maxPixels: edge, expectedBinding: binding)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(result?.data) as CFData, nil))
            let thumbnail = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(thumbnail.width, width)
            XCTAssertEqual(result?.mime, "image/png")
        }
        await expectCode("PATH_NOT_ALLOWED") {
            _ = try await core.webCardPreview(relativePath: "assets/../Cover.png", expectedBinding: binding)
        }
        await expectCode("UNAUTHORIZED") {
            _ = try await core.webCardPreview(relativePath: "assets/Cover.png", expectedBinding: UUID())
        }
    }

    func testLargeJPEGPreviewsStayWithinBudgetWithoutServingOriginal() async throws {
        _ = try await store()
        let binding = UUID()
        let core = try VaultStore(localDataURL: local, cardThumbnailCacheURL: temporary.appendingPathComponent("previews"))
        try await core.open(url: vault, create: false, binding: binding)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let path = "assets/large.jpeg"
        let url = vault.appendingPathComponent(path)
        let original = try Data(contentsOf: root.appendingPathComponent("tests/fixtures/images/large-baseline.jpg"))
        try original.write(to: url)
        let info = try await core.webCoverDimensions(relativePath: path, forBody: true, expectedBinding: binding)
        XCTAssertEqual(info["width"], 8736)
        XCTAssertEqual(info["height"], 11648)
        XCTAssertEqual(info["maxWidth"], 1920)
        XCTAssertEqual(info["previewOnly"], 1)
        for (edge, body, crop, width, height) in [
            (40, false, nil as CGSize?, 30, 40),
            (640, false, CGSize(width: 640, height: 640), 640, 640),
            (320, true, nil, 320, 426), (1920, true, nil, 1920, 2560), (2560, false, nil, 1920, 2560)
        ] {
            let result = try await core.webCardThumbnail(relativePath: path, maxPixels: edge, crop: crop,
                                                         fitWidth: body, expectedBinding: binding)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(result?.data) as CFData, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, width, accuracy: 1)
            XCTAssertEqual(image.height, height, accuracy: 1)
        }
        await expectCode("INVALID_ATTACHMENT") {
            _ = try await core.webCoverOriginal(relativePath: path, forViewer: true, expectedBinding: binding)
        }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testWebCoversCropTheOrientedCenterAndCacheEachShapeSeparately() async throws {
        _ = try await store()
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1800, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1800, height: 900))
        context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 450, y: 0, width: 900, height: 900))
        let image = try XCTUnwrap(context.makeImage())

        for orientation in [1, 6] {
            // NSCache can evict a crop under memory pressure. Exercise the persistent cache as well.
            let cache = temporary.appendingPathComponent("thumbnails-\(orientation)")
            let core = try VaultStore(localDataURL: local, cardThumbnailCacheURL: cache)
            let binding = UUID()
            try await core.open(url: vault, create: false, binding: binding)
            let path = "assets/crop-\(orientation).jpg"
            let url = vault.appendingPathComponent(path)
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))

            let requested = [CGSize(width: 640, height: 640), CGSize(width: 320, height: 160)]
            let cold = try await core.webCoverDimensions(relativePath: path, crops: requested, expectedBinding: binding)
            XCTAssertEqual(cold["cachedMask"], 0)
            for (w, h, cornerIsGreen) in [(640, 640, true), (640, 320, orientation == 6), (320, 640, orientation == 1), (640, 640, true), (1920, 1920, true)] {
                let result = try await core.webCardThumbnail(relativePath: path, maxPixels: max(w, h),
                    crop: CGSize(width: w, height: h), expectedBinding: binding)
                let data = try XCTUnwrap(result?.data)
                XCTAssertEqual(result?.mime, "image/jpeg")
                let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
                let crop = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
                XCTAssertEqual(crop.width, min(w, 900))
                XCTAssertEqual(crop.height, min(h, 900))
                let sample = try XCTUnwrap(crop.cropping(to: CGRect(x: 8, y: 8, width: 1, height: 1)))
                let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                pixel.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let channels = try XCTUnwrap(pixel.data).assumingMemoryBound(to: UInt8.self)
                XCTAssertGreaterThan(channels[cornerIsGreen ? 1 : 0], 220)
                XCTAssertGreaterThan(Int(channels[cornerIsGreen ? 1 : 0]) - Int(channels[cornerIsGreen ? 0 : 1]), 180)
            }
            let bodyInfo = try await core.webCoverDimensions(relativePath: path, forBody: true, expectedBinding: binding)
            let verified = try await core.webImageVersion(relativePath: path, expectedBinding: binding)
            XCTAssertEqual(bodyInfo["version"], verified)
            let viewerOriginal = try await core.webCoverOriginal(relativePath: path, forViewer: true, expectedBinding: binding)
            XCTAssertEqual(viewerOriginal.0, try Data(contentsOf: url))
            XCTAssertEqual(bodyInfo["maxWidth"], orientation == 1 ? 1800 : 900)
            let body = try await core.webCardThumbnail(relativePath: path, maxPixels: 640, fitWidth: true, expectedBinding: binding)
            let bodySource = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(body?.data) as CFData, nil))
            let whole = try XCTUnwrap(CGImageSourceCreateImageAtIndex(bodySource, 0, nil))
            XCTAssertEqual(whole.width, 640)
            XCTAssertEqual(whole.height, orientation == 1 ? 320 : 1280)
            _ = try await persistedThumbnail(in: cache, width: 640)
            let hot = try await core.webCoverDimensions(relativePath: path, crops: requested, expectedBinding: binding)
            XCTAssertEqual(hot["cachedMask"], 1)
            let allowed = try await core.webCoverOriginal(relativePath: path, expectedBinding: binding)
            XCTAssertEqual(allowed.1, "image/jpeg")
            // A 1-bit 45 MP PNG takes only a few KiB on disk; the decoded raster exceeds the budget.
            let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let large = package.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/images/large-monochrome.png")
            try Data(contentsOf: large).write(to: url, options: .atomic)
            let replaced = try await core.webImageVersion(relativePath: path, expectedBinding: binding)
            XCTAssertNotEqual(replaced, verified)
            await expectCode("INVALID_ATTACHMENT") {
                _ = try await core.webCoverOriginal(relativePath: path, forViewer: true, expectedBinding: binding)
            }
            let changed = try await core.webCoverDimensions(relativePath: path, crops: requested, expectedBinding: binding)
            XCTAssertEqual(changed["cachedMask"], 0)
            XCTAssertEqual(changed["width"], 9000)
            // The replacement is a PNG despite the JPEG filename. Never opt it into JPEG subsampling.
            let blockedInfo = try await core.webCoverDimensions(relativePath: path, forBody: true, expectedBinding: binding)
            XCTAssertEqual(blockedInfo["maxWidth"], 0)
            XCTAssertEqual(blockedInfo["overBudget"], 1)
            let blocked = try await core.webCardThumbnail(relativePath: path, maxPixels: 640, crop: requested[0], expectedBinding: binding)
            XCTAssertNil(blocked)
            await expectCode("INVALID_ATTACHMENT") {
                _ = try await core.webCoverOriginal(relativePath: path, expectedBinding: binding)
            }
        }
    }

    private func persistedThumbnail(in cache: URL, width: Int) async throws -> URL {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        repeat {
            let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? []
            if let file = files.first(where: {
                $0.pathExtension == "thumbnail" && CardThumbnailDiskCache.image(at: $0, maxPixels: width)?.width == width
            }) {
                return file
            }
            try await Task.sleep(for: .milliseconds(10))
        } while clock.now < deadline
        return try XCTUnwrap(nil, "Expected a persisted \(width)-pixel thumbnail.")
    }

    func testCoordinatedProviderCoversReuseDiskUntilContentOrCropChanges() throws {
        let file = temporary.appendingPathComponent("provider-source")
        let cache = temporary.appendingPathComponent("thumbnails")
        try Data([1, 2, 3]).write(to: file)
        let date = try XCTUnwrap(file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        var renders = 0
        func read(width: Int) throws -> CGImage? {
            try CardThumbnailDiskCache.providerCover(file: file, directory: cache, scope: "vault", path: "cover.png",
                pixels: 64, crop: CGSize(width: width, height: 64)) {
                renders += 1
                return CGContext(data: nil, width: width, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
            }
        }
        XCTAssertEqual(try read(width: 64)?.width, 64)
        XCTAssertEqual(try read(width: 64)?.width, 64)
        XCTAssertEqual(renders, 1)
        XCTAssertEqual(try read(width: 32)?.width, 32)
        XCTAssertEqual(renders, 2)
        try Data([4, 5, 6]).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        XCTAssertEqual(try read(width: 64)?.width, 64)
        XCTAssertEqual(renders, 3)
    }

    func testCardThumbnailDiskCacheSurvivesReopenAndInvalidatesChangedSource() async throws {
        _ = try await store()
        let cache = temporary.appendingPathComponent("thumbnails")
        let attachment = vault.appendingPathComponent("assets/Cover.png")
        func png(width: Int) throws -> Data {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let bytes = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return bytes as Data
        }
        func thumbnail(pixels: Int = 64) async throws -> CGImage {
            // A new store and binding model a process restart without memory or in-flight requests.
            let core = try VaultStore(localDataURL: local, cardThumbnailCacheURL: cache)
            let binding = UUID()
            try await core.open(url: vault, create: false, binding: binding)
            let image = try await core.cardThumbnail(target: "../assets/Cover.png", sourcePath: "notes/Note.md", wiki: false,
                                                     maxPixels: pixels, expectedBinding: binding)
            return try XCTUnwrap(image)
        }
        try png(width: 32).write(to: attachment, options: .atomic)
        let original = try await thumbnail()
        XCTAssertEqual(original.width, 32)
        let cached = try await persistedThumbnail(in: cache, width: 32)

        // A distinct, valid cached rendition proves the next store reads the disk entry.
        try png(width: 24).write(to: cached, options: .atomic)
        let reopened = try await thumbnail()
        XCTAssertEqual(reopened.width, 24)
        let smaller = try await thumbnail(pixels: 8)
        XCTAssertEqual(smaller.width, 8)
        _ = try await persistedThumbnail(in: cache, width: 8)

        try Data("corrupt thumbnail".utf8).write(to: cached, options: .atomic)
        let repaired = try await thumbnail()
        XCTAssertEqual(repaired.width, 32)
        let repairedFile = try await persistedThumbnail(in: cache, width: 32)
        XCTAssertEqual(repairedFile, cached)

        let modificationDate = try XCTUnwrap(attachment.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        try png(width: 48).write(to: attachment, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: modificationDate], ofItemAtPath: attachment.path)
        let replacement = try await thumbnail()
        XCTAssertEqual(replacement.width, 48)
        let replacementFile = try await persistedThumbnail(in: cache, width: 48)
        XCTAssertNotEqual(replacementFile, cached)
    }

    func testImportedImageReferenceResolvesFromCurrentNestedNotePath() async throws {
        let store = try await store()
        let binding = UUID()
        try await store.open(url: vault, create: false, binding: binding)
        let id = UUID().uuidString.lowercased()
        let original = try writeNote(id: id)
        let nested = vault.appendingPathComponent("notes/folder/deeper/moved.md")
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: original, to: nested)
        let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM3sAAAAASUVORK5CYII="
        let result = try await call(store, "importAttachment", ["name": "pixel.png", "base64": base64, "noteId": id])
        let markdownPath = try XCTUnwrap(result["markdownPath"] as? String)
        let assetPath = try XCTUnwrap(result["relativePath"] as? String)
        XCTAssertEqual(result["notePath"] as? String, "notes/folder/deeper/moved.md")
        XCTAssertEqual(markdownPath, "../../../" + assetPath)
        let resolved = nested.deletingLastPathComponent().appendingPathComponent(markdownPath).standardizedFileURL
        XCTAssertEqual(resolved, vault.appendingPathComponent(assetPath))
        XCTAssertEqual(try Data(contentsOf: resolved), Data(base64Encoded: base64))
        for (target, wiki) in [(markdownPath, false), (assetPath, true), (resolved.lastPathComponent, true)] {
            let path = try await store.noteImagePath(target: target, sourcePath: "notes/folder/deeper/moved.md", wiki: wiki, expectedBinding: binding)
            XCTAssertEqual(path, assetPath)
        }
        let newNote = try await call(store, "importAttachment", ["name": "pixel.png", "base64": base64,
            "noteId": UUID().uuidString.lowercased()])
        XCTAssertEqual(newNote["markdownPath"] as? String, "../" + (newNote["relativePath"] as! String))
    }

    func testAttachmentRejectsAmbiguousAndIncompleteNoteLocationBeforeWriting() async throws {
        let store = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id)
        let duplicate = try writeNote(id: id, filename: "duplicate")
        let params: [String: Any] = ["name": "pixel.png", "noteId": id,
            "base64": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM3sAAAAASUVORK5CYII="]
        await expectCode("DUPLICATE_ID") { _ = try await self.call(store, "importAttachment", params) }
        try FileManager.default.removeItem(at: duplicate)
        _ = try writeNote(id: "broken-id", filename: "broken")
        await expectCode("SCAN_INCOMPLETE") { _ = try await self.call(store, "importAttachment", params) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("assets").path).isEmpty)
    }

    func testUnassignedAttachmentDoesNotWaitForTheNoteIndex() async throws {
        let core = try await store()
        let gate = IndexingTestGate()
        await core.setIndexingCheckpoint { phase in
            if phase == "reading" { await gate.wait() }
            if phase == "waiting" {
                XCTFail("An attachment in the default note directory has no note ID to resolve.")
                await gate.release()
            }
        }
        _ = try await call(core, "getStatus", ["background": true])
        let result = try await call(core, "importAttachment", ["name": "pixel.png",
            "base64": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM3sAAAAASUVORK5CYII="])
        await gate.release()
        let path = try XCTUnwrap(result["relativePath"] as? String)
        XCTAssertEqual(result["markdownPath"] as? String, "../" + path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vault.appendingPathComponent(path).path))
        await core.close()
    }

    func testValidTIFFRejectedBeforeWritingUnsupportedAttachment() async throws {
        let store = try await store()
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        await expectCode("UNSUPPORTED_ATTACHMENT") {
            _ = try await self.call(store, "importAttachment", ["name": "valid.tiff", "base64": (bytes as Data).base64EncodedString()])
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("assets").path).isEmpty)
    }

    func testPathEscapesAndSymlinksAreRejectedWithoutReadingTheirTargets() async throws {
        let store = try await store()
        await expectCode("INVALID_ID") { _ = try await self.save(store, id: "../../escape") }
        await expectCode("PATH_NOT_ALLOWED") { _ = try await store.asset(relativePath: "assets/../.memocard/vault.json") }
        let outside = temporary.appendingPathComponent("outside.txt")
        try Data("private".utf8).write(to: outside)
        let link = vault.appendingPathComponent("assets/link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        await expectCode("SYMLINK_NOT_ALLOWED") { _ = try await store.asset(relativePath: "assets/link.png") }
        let noteLink = vault.appendingPathComponent("notes/link.md")
        try FileManager.default.createSymbolicLink(at: noteLink, withDestinationURL: outside)
        let status = try await call(store, "getStatus")
        XCTAssertEqual((status["coverage"] as? [String: Any])?["complete"] as? Bool, false)
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "private")
    }

    func testCloseAndFailedOpenDoNotServePreviousVault() async throws {
        let store = try await store()
        await store.close()
        let closedStatus = try await call(store, "getStatus")
        XCTAssertEqual(closedStatus["connected"] as? Bool, false)
        XCTAssertTrue(closedStatus["vaultId"] is NSNull)
        XCTAssertTrue((closedStatus["coverage"] as? [String: Any])?["indexedAt"] is NSNull)
        try await store.open(url: vault, create: false)
        let bad = temporary.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: bad.appendingPathComponent(".memocard"), withIntermediateDirectories: false)
        try Data("invalid".utf8).write(to: bad.appendingPathComponent(".memocard/vault.json"))
        await expectCode("INVALID_VAULT") { try await store.open(url: bad, create: false) }
        let failedStatus = try await call(store, "getStatus")
        XCTAssertEqual(failedStatus["connected"] as? Bool, false)
    }

    func testMCPRejectsDirectoryReplacedAtSamePathWithCopiedVaultIdentity() async throws {
        let core = try await store(), binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let scope = try await core.homeIndexScope(expectedBinding: binding)
        let original = temporary.appendingPathComponent("original")
        try FileManager.default.moveItem(at: vault, to: original)
        try FileManager.default.copyItem(at: original, to: vault)
        for operation in ["getStatus", "queryNotes", "createNote"] {
            await expectCode("VAULT_CHANGED") {
                _ = try await core.perform(operation: operation, params: Data(#"{"body":"wrong copy"}"#.utf8),
                    expectedBinding: binding, mcpDirectoryScope: scope)
            }
        }
        let reopened = try VaultStore(localDataURL: local)
        await expectCode("VAULT_CHANGED") {
            try await reopened.open(url: self.vault, create: false, expectedDirectoryScope: scope)
        }
        let status = try await call(reopened, "getStatus")
        XCTAssertEqual(status["connected"] as? Bool, false)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: vault.appendingPathComponent("notes").path).isEmpty)
    }

    func testRevokedMCPWriteWaitingForIndexCannotMutateSharedWebStore() async throws {
        let core = try await store(), binding = UUID()
        try await core.open(url: vault, create: false, binding: binding)
        let scope = try await core.homeIndexScope(expectedBinding: binding)
        let gate = IndexingTestGate(), waiting = IndexingTestGate()
        await core.setIndexingCheckpoint { phase in
            if phase == "reading" { await gate.wait() }
            if phase == "waiting" { await waiting.release() }
        }
        _ = try await call(core, "getStatus", ["background": true])
        let write = Task {
            try await core.perform(operation: "createNote", params: Data(#"{"body":"revoked"}"#.utf8),
                                   expectedBinding: binding, mcpDirectoryScope: scope)
        }
        await waiting.wait()
        write.cancel()
        await gate.release()
        await expectCode("VAULT_CHANGED") { _ = try await write.value }
        let page = try await call(core, "queryNotes")
        XCTAssertEqual((page["notes"] as? [Any])?.count, 0)
        _ = try await save(core, body: "Web still works")
    }

    func testStaleWebBindingCannotWriteOrReadRestoredVaultWithSameIdentity() async throws {
        let store = try VaultStore(localDataURL: local)
        let oldBinding = UUID(), newBinding = UUID()
        _ = try await self.store() // Explicit legacy fixture.
        try await store.open(url: vault, create: true, binding: oldBinding)
        let saved = try await save(store, body: "Original")
        let id = try XCTUnwrap(saved["id"] as? String)
        let restored = temporary.appendingPathComponent("restored")
        try FileManager.default.copyItem(at: vault, to: restored)
        let newAsset = Data("Only in restored directory".utf8)
        try newAsset.write(to: restored.appendingPathComponent("assets/pixel.png"))
        let originalManifest = try Data(contentsOf: vault.appendingPathComponent(".memocard/vault.json"))
        XCTAssertEqual(try Data(contentsOf: restored.appendingPathComponent(".memocard/vault.json")), originalManifest)
        try await store.open(url: restored, create: false, binding: newBinding)
        let noteURL = restored.appendingPathComponent(saved["relativePath"] as! String)
        let before = try Data(contentsOf: noteURL)
        let input = try JSONSerialization.data(withJSONObject: ["id": id, "body": "Must not write", "tags": [], "baseHash": saved["contentHash"]!])
        for operation in ["createNote", "updateNote", "saveNote", "saveDraft", "importAttachment", "getStatus"] {
            await expectCode("UNAUTHORIZED") {
                _ = try await store.perform(operation: operation, params: input, expectedBinding: oldBinding)
            }
        }
        await expectCode("UNAUTHORIZED") { _ = try await store.asset(relativePath: "assets/pixel.png", expectedBinding: oldBinding) }
        XCTAssertEqual(try Data(contentsOf: noteURL), before)
        let drafts = try await call(store, "getDrafts")
        XCTAssertEqual((drafts["drafts"] as? [Any])?.count, 0)
        let image = try await store.asset(relativePath: "assets/pixel.png", expectedBinding: newBinding)
        XCTAssertEqual(image, newAsset)
        _ = try await store.perform(operation: "saveNote", params: input, expectedBinding: newBinding)
        let nativeRead = try await call(store, "getNote", ["id": id])
        XCTAssertEqual(nativeRead["body"] as? String, "Must not write")
    }

    func testCloseAndFailedOpenRevokeExpectedBindingBeforeDispatch() async throws {
        let store = try VaultStore(localDataURL: local)
        let oldBinding = UUID(), reopenedBinding = UUID()
        _ = try await self.store() // Explicit legacy fixture.
        try await store.open(url: vault, create: true, binding: oldBinding)
        await store.close()
        await expectCode("UNAUTHORIZED") {
            _ = try await store.perform(operation: "getStatus", params: Data("{}".utf8), expectedBinding: oldBinding)
        }
        try await store.open(url: vault, create: false, binding: reopenedBinding)
        let invalid = temporary.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: invalid.appendingPathComponent(".memocard"), withIntermediateDirectories: false)
        try Data("invalid".utf8).write(to: invalid.appendingPathComponent(".memocard/vault.json"))
        await expectCode("INVALID_VAULT") { try await store.open(url: invalid, create: false) }
        await expectCode("UNAUTHORIZED") {
            _ = try await store.perform(operation: "getStatus", params: Data("{}".utf8), expectedBinding: reopenedBinding)
        }
        let nativeStatus = try await call(store, "getStatus")
        XCTAssertEqual(nativeStatus["connected"] as? Bool, false)
    }

    func testDeletedNotesExcludedByDefaultAndUnsupportedOperationsFail() async throws {
        let store = try await store()
        _ = try writeNote(id: UUID().uuidString.lowercased(), extra: "deletedAt: \"2026-09-03T00:00:00Z\"\n")
        let active = try await call(store, "queryNotes")
        let deleted = try await call(store, "queryNotes", ["deleted": true])
        XCTAssertEqual((active["notes"] as? [Any])?.count, 0)
        XCTAssertEqual((deleted["notes"] as? [Any])?.count, 1)
        await expectCode("UNSUPPORTED_OPERATION") { _ = try await self.call(store, "restoreBackup") }
    }
}

extension VaultStoreTests {
    func testObsidianSharedFolderPreservesSourceAndTracksRename() async throws {
        let header = "---\r\nid: my-own-id\r\ncreatedAt: yesterday\r\n# Keep this comment\r\naliases: [Example]\r\ntags: [work]\r\n---\r\n"
        let original = vault.appendingPathComponent("Example.md")
        try Data((header + "Original #inline/topic\r\n").utf8).write(to: original)
        let plain = vault.appendingPathComponent("Plain.md")
        try Data("No properties".utf8).write(to: plain)
        let core = try await store(create: false)
        let page = try await call(core, "queryNotes")
        let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
        XCTAssertEqual((page["coverage"] as? [String: Any])?["complete"] as? Bool, true)
        let note = try XCTUnwrap(notes.first { $0["relativePath"] as? String == "Example.md" })
        let id = try XCTUnwrap(note["id"] as? String)
        XCTAssertEqual(note["tags"] as? [String], ["work", "inline/topic"])
        let saved = try await save(core, id: id, body: "Updated #inline/topic\r\n", tags: ["work", "inline/topic"], hash: note["contentHash"] as? String)
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), header + "Updated #inline/topic\r\n")
        let folder = vault.appendingPathComponent("Projects")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let moved = folder.appendingPathComponent("Renamed.md")
        try FileManager.default.moveItem(at: original, to: moved)
        let reopened = try await store(create: false)
        let fetched = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(fetched["relativePath"] as? String, "Projects/Renamed.md")
        try Data((header + "External").utf8).write(to: moved)
        await expectCode("HASH_CONFLICT") { _ = try await self.save(reopened, id: id, body: "Stale", hash: saved["contentHash"] as? String) }
        XCTAssertEqual(try String(contentsOf: moved, encoding: .utf8), header + "External")
        let plainNote = try XCTUnwrap(notes.first { $0["relativePath"] as? String == "Plain.md" })
        _ = try await save(reopened, id: plainNote["id"] as! String, body: "Still plain", hash: plainNote["contentHash"] as? String)
        XCTAssertEqual(try String(contentsOf: plain, encoding: .utf8), "Still plain")
        let link = try await call(reopened, "resolveLink", ["target": "Renamed", "sourcePath": "Plain.md", "wiki": true])
        XCTAssertEqual(link["id"] as? String, id)
        await expectCode("PATH_NOT_ALLOWED") { _ = try await reopened.asset(relativePath: ".obsidian/secret.png") }
    }
}

extension VaultStoreTests {
    func testNewVaultUsesPlainReadableMarkdownAndPreservesEditedProperties() async throws {
        let core = try VaultStore(localDataURL: local)
        try await core.open(url: vault, create: true)
        let id = "11111111-1111-4111-8111-111111111111"
        let saved = try await save(core, id: id, body: "# 我的记录\n\n正文")
        XCTAssertEqual(saved["title"] as? String, "新内容")
        XCTAssertEqual(saved["relativePath"] as? String, "新内容.md")
        let duplicate = try await save(core, body: "另一条正文")
        XCTAssertEqual(duplicate["title"] as? String, "新内容 (2)")
        let editedDuplicate = try await call(core, "saveNote", ["id": duplicate["id"]!, "title": duplicate["title"]!, "body": "继续写另一条正文", "tags": [], "baseHash": duplicate["contentHash"]!])
        XCTAssertEqual(editedDuplicate["relativePath"] as? String, "新内容 (2).md")
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("新内容.md"), encoding: .utf8), "# 我的记录\n\n正文")
        let edited = try await save(core, id: id, body: "修改正文", hash: saved["contentHash"] as? String)
        XCTAssertEqual(edited["relativePath"] as? String, "新内容.md")
        let reopened = try await store(create: false)
        let fetched = try await call(reopened, "getNote", ["id": id])
        XCTAssertEqual(fetched["title"] as? String, "新内容")
        let renamed = try await call(reopened, "saveNote", ["id": id, "title": "手动标题", "body": "修改正文", "tags": [], "baseHash": fetched["contentHash"]!])
        XCTAssertEqual(renamed["relativePath"] as? String, "手动标题.md")
        let editedAgain = try await save(reopened, id: id, body: "再次修改正文", hash: renamed["contentHash"] as? String)
        XCTAssertEqual(editedAgain["title"] as? String, "手动标题")
        XCTAssertEqual(editedAgain["relativePath"] as? String, "手动标题.md")
        let url = vault.appendingPathComponent("Tags.md")
        try Data("---\r\n# header\r\ntags: [old]\r\ncustom: \"keep spelling\"\r\n---\r\nBody #inline".utf8).write(to: url)
        let page = try await call(core, "queryNotes")
        let note = try XCTUnwrap((page["notes"] as? [[String: Any]])?.first { $0["relativePath"] as? String == "Tags.md" })
        _ = try await save(core, id: note["id"] as! String, body: "Body #inline", tags: ["new", "inline"], hash: note["contentHash"] as? String)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "---\r\n# header\r\ntags: [old]\r\ncustom: \"keep spelling\"\r\n---\r\nBody #inline")
    }
}

extension VaultStoreTests {
    func testTagsPropertyIsIndexedWithoutChangingClosingDelimiterOrBody() throws {
        let source = "---\ntags:\n- old\n---\nBody"
        let identity = FileIdentity(id: UUID().uuidString.lowercased(), path: "A.md", hash: "", createdAt: timestamp())
        let parsed = try parseObsidianNote(Data(source.utf8), relativePath: "A.md", vaultID: UUID().uuidString, identity: identity, modified: Date())
        XCTAssertEqual(parsed.note.tags, ["old"])
        let bytes = encodedObsidianNote(parsed, body: "Body", displayTitle: nil)
        XCTAssertEqual(String(data: bytes, encoding: .utf8), source)
    }
}

extension VaultStoreTests {
    func testLiteralTitlesInPlainVault() async throws {
        try await assertLiteralTitles(in: store(create: false), directory: "")
    }

    func testLiteralTitlesInLegacyVault() async throws {
        try await assertLiteralTitles(in: store(), directory: "notes/")
    }

    private func assertLiteralTitles(in core: VaultStore, directory: String) async throws {
        let symbols = "[]*\\/:?\"<>|#^"
        let initial = try await call(core, "createNote", ["title": symbols, "body": "正文"])
        XCTAssertEqual(initial["title"] as? String, symbols)
        XCTAssertEqual(initial["relativePath"] as? String, directory + "新内容.md")
        let another = try await call(core, "createNote", ["title": "*", "body": ""])
        XCTAssertEqual(another["title"] as? String, "*")
        XCTAssertEqual(another["relativePath"] as? String, directory + "新内容 (2).md")

        let id = try XCTUnwrap(initial["id"] as? String)
        let renamed = try await call(core, "updateNote", ["id": id, "title": "计划: 100% (v2) + & @ {草稿} 🚀", "body": "正文", "baseHash": initial["contentHash"]!])
        let path = directory + "计划  100% (v2) + & @ {草稿} 🚀.md"
        XCTAssertEqual(renamed["relativePath"] as? String, path)
        let title = "计划/ 100% (v2) + & @ {草稿} 🚀"
        let edited = try await call(core, "updateNote", ["id": id, "title": title, "body": "正文", "baseHash": renamed["contentHash"]!])
        XCTAssertEqual(edited["title"] as? String, title)
        XCTAssertEqual(edited["relativePath"] as? String, path)
        XCTAssertNotEqual(edited["contentHash"] as? String, renamed["contentHash"] as? String)

        let property = try await call(core, "updateNoteProperty", ["id": id, "name": "title", "type": "text", "value": "YAML title", "create": true, "baseHash": edited["contentHash"]!])
        let reopened = try await store(create: false)
        let saved = try await save(reopened, id: id, body: "修改正文", hash: property["contentHash"] as? String)
        XCTAssertEqual(saved["title"] as? String, title)
        XCTAssertEqual(saved["relativePath"] as? String, path)
        XCTAssertEqual(saved["body"] as? String, "修改正文")
        let reread = try await call(reopened, "getNote", ["id": another["id"]!])
        XCTAssertEqual(reread["title"] as? String, "*")
        let matches = try await call(reopened, "queryNotes", ["query": "计划/"])
        XCTAssertEqual((matches["notes"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [id])
        let deviceName = try await call(reopened, "createNote", ["title": "COM¹", "body": ""])
        XCTAssertEqual(deviceName["title"] as? String, "COM¹")
        XCTAssertEqual(deviceName["relativePath"] as? String, directory + "_COM¹.md")
    }

    func testRenameUpdatesReferencesPreservesPropertiesAndStableIdentity() async throws {
        let core = try await store(create: false)
        let original = "---\r\ntitle: independent\r\ncustom: keep\r\n---\r\n# Heading\n[[Old]]"
        try Data(original.utf8).write(to: vault.appendingPathComponent("Old.md"))
        try Data("occupied".utf8).write(to: vault.appendingPathComponent("New.md"))
        try Data("[[Old#Heading|alias]] [text](Old.md) `[[Old]]`".utf8).write(to: vault.appendingPathComponent("Ref.md"))
        let page = try await call(core, "queryNotes")
        let note = try XCTUnwrap((page["notes"] as? [[String: Any]])?.first { $0["title"] as? String == "Old" })
        let saved = try await call(core, "saveNote", ["id": note["id"]!, "title": "New", "body": note["body"]!, "tags": [], "baseHash": note["contentHash"]!])
        XCTAssertEqual(saved["relativePath"] as? String, "New (2).md")
        XCTAssertEqual(saved["title"] as? String, "New")
        let expected = original.replacingOccurrences(of: "# Heading", with: "<!-- memocard:title=New -->\r\n# Heading")
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("New (2).md"), encoding: .utf8), expected.replacingOccurrences(of: "[[Old]]", with: "[[New (2)]]"))
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("Ref.md"), encoding: .utf8), "[[New (2)#Heading|alias]] [text](New%20%282%29.md) `[[Old]]`")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("Old.md").path))
        let reopened = try await store(create: false)
        let reread = try await call(reopened, "getNote", ["id": note["id"]!])
        XCTAssertEqual(reread["relativePath"] as? String, "New (2).md")
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "saveNote", ["id": note["id"]!, "title": "Stale", "body": "stale", "tags": [], "baseHash": note["contentHash"]!]) }
    }

    func testOldFileTitleAndYAMLTitleMigrationPreserveSource() async throws {
        let oldPath = "Old [draft].md"
        let old = vault.appendingPathComponent(oldPath)
        let previous = vault.appendingPathComponent("Previous.md")
        let oldHeader = "\u{FEFF}---\r\n# keep\r\ntitle: Existing property\r\n---\r\n"
        try Data((oldHeader + "# Body").utf8).write(to: old)
        try Data("---\n# memocard:title=Previous%2A\ntitle: Custom property\n---\n# Body".utf8).write(to: previous)
        let core = try await store(create: false)
        let page = try await call(core, "queryNotes")
        let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
        let oldNote = try XCTUnwrap(notes.first { $0["relativePath"] as? String == oldPath })
        XCTAssertEqual(oldNote["title"] as? String, "Old [draft]")
        XCTAssertEqual(oldNote["body"] as? String, "# Body")
        let saved = try await call(core, "updateNote", ["id": oldNote["id"]!, "title": oldNote["title"]!, "body": "# Edited", "baseHash": oldNote["contentHash"]!])
        XCTAssertEqual(saved["relativePath"] as? String, oldPath)
        XCTAssertEqual(try Data(contentsOf: old), Data((oldHeader + "# Edited").utf8))

        let previousNote = try XCTUnwrap(notes.first { $0["relativePath"] as? String == "Previous.md" })
        XCTAssertEqual(previousNote["title"] as? String, "Previous*")
        XCTAssertEqual(previousNote["body"] as? String, "# Body")
        _ = try await save(core, id: previousNote["id"] as! String, body: "# Edited", hash: previousNote["contentHash"] as? String)
        let migrated = try String(contentsOf: previous, encoding: .utf8)
        XCTAssertEqual(migrated, "---\ntitle: Custom property\n---\n<!-- memocard:title=Previous%2A -->\n# Edited")
        try Data(migrated.replacingOccurrences(of: "title: Custom property", with: "title: Revised\ntags: [work]").utf8).write(to: previous, options: .atomic)
        let reopened = try await store(create: false)
        let reread = try await call(reopened, "getNote", ["id": previousNote["id"]!])
        XCTAssertEqual(reread["title"] as? String, "Previous*")
        XCTAssertEqual(reread["body"] as? String, "# Edited")
        XCTAssertEqual(reread["tags"] as? [String], ["work"])
    }

    func testRenameLinksResolveWhenFilenameStemEndsInMarkdownExtension() async throws {
        let folder = vault.appendingPathComponent("Folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("# Heading\n[[Folder/Old|self]]".utf8).write(to: folder.appendingPathComponent("Old.md"))
        try Data("Other note".utf8).write(to: folder.appendingPathComponent("Spec 100%.md"))
        try Data("Also different".utf8).write(to: folder.appendingPathComponent("Spec 100%.md.md.md"))
        let ref = vault.appendingPathComponent("Ref.md")
        try Data("[[Folder/Old#Heading|alias]] [label](Folder/Old#Heading) `[[Folder/Old]]`".utf8).write(to: ref)
        let core = try await store(create: false)
        let page = try await call(core, "queryNotes")
        let notes = try XCTUnwrap(page["notes"] as? [[String: Any]])
        let note = try XCTUnwrap(notes.first { $0["relativePath"] as? String == "Folder/Old.md" })
        let saved = try await call(core, "updateNote", ["id": note["id"]!, "title": "Spec 100%.md*", "body": note["body"]!, "baseHash": note["contentHash"]!])
        XCTAssertEqual(saved["title"] as? String, "Spec 100%.md*")
        XCTAssertEqual(saved["relativePath"] as? String, "Folder/Spec 100%.md.md")
        XCTAssertEqual(saved["body"] as? String, "# Heading\n[[Folder/Spec 100%.md.md|self]]")
        XCTAssertEqual(try String(contentsOf: ref, encoding: .utf8), "[[Folder/Spec 100%.md.md#Heading|alias]] [label](Folder/Spec%20100%25.md.md#Heading) `[[Folder/Old]]`")
        for (target, wiki) in [("Folder/Spec 100%.md.md#Heading", true), ("Folder/Spec%20100%25.md.md#Heading", false)] {
            let result = try await call(core, "resolveLink", ["target": target, "sourcePath": "Ref.md", "wiki": wiki])
            XCTAssertEqual(result["id"] as? String, note["id"] as? String)
            XCTAssertEqual(result["path"] as? String, saved["relativePath"] as? String)
        }
    }

    func testInterruptedRenameRecoveryAndExternalEditProtection() async throws {
        let core = try await store()
        let note = try await save(core, body: "Original")
        let path = note["relativePath"] as! String, before = try Data(contentsOf: vault.appendingPathComponent(path))
        let journal = await core.identityURL.appendingPathExtension("rename.json")
        let changes: [[String: Any]] = [["path": "notes/New.md", "after": before.base64EncodedString()], ["path": path, "before": before.base64EncodedString()]]
        let encoded = try JSONSerialization.data(withJSONObject: ["root": vault.path, "changes": changes, "identities": []])
        try before.write(to: vault.appendingPathComponent("notes/New.md")); try encoded.write(to: journal)
        _ = try await call(core, "queryNotes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.appendingPathComponent("notes/New.md").path))
        XCTAssertEqual(try Data(contentsOf: vault.appendingPathComponent(path)), before)
        try Data("external".utf8).write(to: vault.appendingPathComponent("notes/New.md")); try encoded.write(to: journal)
        await expectCode("RENAME_RECOVERY_REQUIRED") { _ = try await self.call(core, "queryNotes") }
        XCTAssertEqual(try String(contentsOf: vault.appendingPathComponent("notes/New.md"), encoding: .utf8), "external")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
    }
}

extension VaultStoreTests {
    func testChoicePropertiesPersistOptionsColorsAndEmptyTypesAcrossBodySaveAndRename() async throws {
        let core = try await store()
        let id = UUID().uuidString.lowercased()
        _ = try writeNote(id: id, body: "Body #keep\n")
        var note = try await call(core, "getNote", ["id": id])
        let options = [["name": "设计", "color": "blue"], ["name": "AI Design", "color": "purple"]]
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "阶段", "type": "select", "value": "", "options": options, "create": true])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "领域", "type": "multiSelect", "value": [String](), "options": options, "create": true])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "阶段", "type": "select", "value": "设计"])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "领域", "type": "multiSelect", "value": ["设计", "AI Design"]])
        await expectCode("HASH_CONFLICT") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": "stale", "name": "阶段", "type": "select", "value": "设计"]) }
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "阶段", "type": "select", "value": "未知"]) }
        await expectCode("INVALID_PROPERTY") { _ = try await self.call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "领域", "type": "multiSelect", "value": ["设计", "设计"]]) }
        note = try await save(core, id: id, body: "Updated #keep\n", hash: note["contentHash"] as? String)
        note = try await call(core, "saveNote", ["id": id, "baseHash": note["contentHash"]!, "title": "Choice renamed", "body": "Updated #keep\n", "tags": []])
        var properties = try await call(core, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
        XCTAssertEqual(properties.map { $0["type"] as! String }, ["select", "multiSelect"])
        XCTAssertEqual(properties[1]["value"] as? [String], ["设计", "AI Design"])
        XCTAssertEqual(properties[1]["options"] as? [[String: String]], options)
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "阶段", "type": "select", "value": ""])
        note = try await call(core, "updateNoteProperty", ["id": id, "baseHash": note["contentHash"]!, "name": "领域", "type": "multiSelect", "value": [String]()])
        let reopened = try await store(create: false)
        note = try await save(reopened, id: id, body: "Empty choices #keep\n", hash: note["contentHash"] as? String)
        properties = try await call(reopened, "getNoteProperties", ["id": id])["properties"] as! [[String: Any]]
        XCTAssertEqual(properties.map { $0["type"] as! String }, ["select", "multiSelect"])
        XCTAssertEqual(properties[0]["value"] as? String, "")
        XCTAssertEqual(properties[1]["value"] as? [String], [])
        XCTAssertEqual(properties[0]["options"] as? [[String: String]], options)
        let raw = try String(contentsOf: vault.appendingPathComponent(note["relativePath"] as! String), encoding: .utf8)
        XCTAssertTrue(raw.contains("memocard:choice="))
        XCTAssertTrue(raw.hasSuffix("Empty choices #keep\n"))
    }
    func testQuotedChoiceNamesDoNotBecomeYAMLSyntaxOrMetadata() throws {
        let name = "AI !important # memocard:choice=literal"
        let options = [["name": name, "color": "blue"]]
        let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": "id", "baseHash": "hash", "name": "choice", "type": "select", "value": name, "options": options, "create": true]))
        let data = try patchNoteProperty(Data("Body".utf8), change: change)
        let property = try readNoteProperties(data).properties[0]
        XCTAssertEqual(property.type, "select")
        XCTAssertTrue(property.editable)
        XCTAssertEqual(property.options?.first?.name, name)
    }
    func testChoiceMetadataRejectsCorruptionAndInvalidDefinitions() throws {
        let source = "---\nchoice: \"a\" # memocard:choice={bad}\n---\nBody"
        let properties = try readNoteProperties(Data(source.utf8))
        XCTAssertEqual(properties.properties[0].type, "unsupported")
        XCTAssertFalse(properties.properties[0].editable)
        for options in [[["name": "a", "color": "invalid"]], [["name": "a", "color": "blue"], ["name": "a", "color": "red"]]] {
            let change = try JSONDecoder().decode(PropertyChange.self, from: JSONSerialization.data(withJSONObject: ["id": "id", "baseHash": "hash", "name": "choice", "type": "select", "value": "", "options": options, "create": true]))
            XCTAssertThrowsError(try patchNoteProperty(Data("Body".utf8), change: change))
        }
    }
}

private actor IndexingTestGate {
    private var open = false
    private var skip: Int
    init(skip: Int = 0) { self.skip = skip }
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async {
        if skip > 0 { skip -= 1; return }
        if open { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        open = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }
}
