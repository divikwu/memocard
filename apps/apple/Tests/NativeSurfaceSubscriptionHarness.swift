import Combine
import CoreImage
import MemoCardCore
import Darwin
import SwiftUI
import UIKit
import WebKit

// This entry point is built with the production app sources in a temporary project.
// The preview initializer isolates the native surface store from the file system.
@main
struct NativeSurfaceSubscriptionHarness: App {
    init() {
        setbuf(stdout, nil)
        print("NATIVE_SURFACE_PROBE_STAGE app-init")
    }

    var body: some Scene {
        WindowGroup {
            Color.clear.task {
                let started = ProcessInfo.processInfo.systemUptime
                print("NATIVE_SURFACE_PROBE_STAGE app-task-start")
                let passed = await NativeSurfaceSubscriptionProbe.run()
                print("NATIVE_SURFACE_PROBE_TIMING assertionSeconds=\(ProcessInfo.processInfo.systemUptime - started)")
                print("NATIVE_SURFACE_PROBE_STAGE app-task-complete passed=\(passed)")
                exit(passed ? 0 : 1)
            }
        }
    }
}

@MainActor
enum NativeSurfaceSubscriptionProbe {
    static func run() async -> Bool {
        var results: [[String: Any]] = []
        for scenario in ["navigation-replay", "navigation-large-replay", "search-update", "chrome-update", "stale-remove", "valid-remove"] {
            var initial: [[String: Any]] = [
                ["id": "chrome", "instance": "chrome-1", "kind": "chrome", "title": "Home"],
                ["id": "navigation", "instance": "navigation-1", "kind": "list", "title": "Navigation", "presented": true],
                ["id": "sheet", "instance": "sheet-1", "kind": "list", "title": "Settings", "presented": true],
                ["id": "search", "instance": "search-1", "kind": "search", "title": "Search", "presented": true],
            ]
            let tagCount = scenario == "navigation-large-replay" ? 1000 : 0
            if tagCount > 0 {
                initial[1]["sections"] = [["id": "tags", "actions": (0..<tagCount).map { index in
                    ["id": "tag:\(index)", "title": "Tag \(index)", "path": "Group \(index / 10)/Tag \(index)", "badge": index % 5] as [String: Any]
                }]]
            }
            let surfaces = initial.map { try! JSONDecoder().decode(NativeSurface.self, from: JSONSerialization.data(withJSONObject: $0)) }
            let host = NativeHost(previewSurfaces: Dictionary(uniqueKeysWithValues: surfaces.map { ($0.id, $0) }))
            var counts = ["navigation": 0, "chrome": 0, "sheet": 0, "search": 0, "host": 0]
            var subscriptions: [AnyCancellable] = []
            subscriptions.append(host.objectWillChange.sink { counts["host", default: 0] += 1 })
            for scope in ["navigation", "chrome", "sheet", "search"] {
                #if SURFACE_SUBSCRIPTION_BASELINE
                subscriptions.append(host.objectWillChange.sink { counts[scope, default: 0] += 1 })
                #else
                subscriptions.append(host.nativeSurfaceStore.state(for: scope).objectWillChange.sink { counts[scope, default: 0] += 1 })
                #endif
            }
            #if !SURFACE_SUBSCRIPTION_BASELINE
            counts["presentation"] = 0; counts["appearance"] = 0
            subscriptions.append(host.nativeSurfaceStore.presentation.objectWillChange.sink { counts["presentation", default: 0] += 1 })
            subscriptions.append(host.nativeSurfaceStore.appearance.objectWillChange.sink { counts["appearance", default: 0] += 1 })
            #endif
            let updates = scenario.hasSuffix("remove") ? 1 : tagCount > 0 ? 20 : 100
            let started = ContinuousClock.now
            for index in 0..<updates {
                var params: [String: Any]
                switch scenario {
                case "navigation-replay", "navigation-large-replay": params = initial[1]
                case "search-update":
                    params = initial[3]
                    params["title"] = "Search \(index)"
                case "chrome-update":
                    params = initial[0]
                    params["title"] = "Home \(index)"
                default:
                    params = ["id": "navigation", "instance": scenario == "stale-remove" ? "stale" : "navigation-1", "remove": true]
                }
                await update(host, params)
            }
            let elapsed = started.duration(to: .now)
            withExtendedLifetime(subscriptions) {}
            #if !SURFACE_SUBSCRIPTION_BASELINE
            let expected: [String: Int]
            switch scenario {
            case "search-update": expected = ["search": 100]
            case "chrome-update": expected = ["chrome": 100]
            case "valid-remove": expected = ["navigation": 1, "presentation": 1]
            default: expected = [:]
            }
            for (scope, count) in counts { precondition(count == expected[scope, default: 0], "Unexpected \(scenario) \(scope) notification count: \(count)") }
            #endif
            results.append(["scenario": scenario, "updates": updates, "tagCount": tagCount, "notifications": counts,
                            "elapsedMilliseconds": Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15,
                            "navigationPresent": host.nativeSurfaces["navigation"] != nil])
        }
        print("NATIVE_SURFACE_PROBE_STAGE publishers-complete")
        #if !SURFACE_SUBSCRIPTION_BASELINE
        verifyCollectionUpdates()
        verifyFilteredCardTransitionSource()
        verifyBodySourceEdits()
        verifyPhotoNoteGallery()
        verifyRecoveryCandidates()
        guard try! await verifyBodyFocusScheduling() else { return false }
        guard try! await verifyLibraryLoading() else { return false }
        try! await verifyCardImageRefresh()
        let fieldChanges = await verifyFieldsAndLifecycle()
        print("NATIVE_SURFACE_PROBE_STAGE fields-complete count=\(fieldChanges)")
        await verifyPresentation()
        print("NATIVE_SURFACE_PROBE_STAGE presentation-complete")
        guard let inputInteractions = await verifyNativeInputAcknowledgement() else { return false }
        let previewGuards = await verifyPreviewGuardsAndCancellation()
        guard let previewResults = await verifyInteractivePreviews() else { return false }
        let (previewInteractions, previewKeystrokes) = previewResults
        guard let chromePreviewChecks = await verifyChromePreviews() else { return false }
        #else
        let fieldChanges = 0
        let inputInteractions = 0
        let previewGuards = 0
        let previewInteractions = 0
        let previewKeystrokes = 0
        let chromePreviewChecks = 0
        #endif
        let data = try! JSONSerialization.data(withJSONObject: ["measurement": "native-surface-subscriptions", "results": results, "fieldChangesVerified": fieldChanges, "inputInteractionsVerified": inputInteractions, "previewGuardChecksVerified": previewGuards, "previewInteractionsVerified": previewInteractions, "previewKeystrokesVerified": previewKeystrokes, "chromePreviewChecksVerified": chromePreviewChecks], options: [.sortedKeys])
        print("SURFACE_SUBSCRIPTION_RESULT " + String(decoding: data, as: UTF8.self))
        return true
    }

    private static func update(_ host: NativeHost, _ params: [String: Any]) async {
        #if SURFACE_SUBSCRIPTION_BASELINE
        let result = await host.handle(["version": 1, "requestId": "probe", "operation": "updateNativeSurface", "params": params])
        precondition(result["ok"] as? Bool == true, "Production bridge rejected probe update")
        #else
        if params["remove"] as? Bool == true {
            let removed = host.nativeSurfaceStore.remove(id:params["id"] as! String,instance:params["instance"] as! String)
            if let removed { host.nativeSearchPosition.removeValue(forKey:removed.instance) }
        } else {
            let surface = try! JSONDecoder().decode(NativeSurface.self,from:JSONSerialization.data(withJSONObject:params))
            host.nativeSurfaceStore.update(surface)
        }
        #endif
    }

    #if !SURFACE_SUBSCRIPTION_BASELINE
    private static func verifyRecoveryCandidates() {
        var candidates = IOSPhotoCandidates()
        for i in 0..<8 { candidates.consider("weak-\(i)", linked: false, match: .review) }
        candidates.consider("strong", linked: false, match: .strong)
        candidates.consider("linked", linked: true, match: nil)
        candidates.consider("other", linked: false, match: nil)
        precondition(candidates.ids == ["linked", "strong", "weak-0", "weak-1", "weak-2"])
    }

    private static func verifyPhotoNoteGallery() {
        let document = IOSNoteBlocks()
        let source = """
        开头说明

        <figure><img src="../assets/a.png" data-image-caption="第一张"><img src="../assets/b.png"><figcaption>图组</figcaption></figure>


        文字与 ![行内](c.jpg) 同行

        ![](b.png)

        `![示例](code.png)`
        """
        document.load(source)
        let paths = ["cover-a.png": "assets/a.png", "../assets/a.png": "assets/a.png", "b.png": "assets/b.png", "../assets/b.png": "assets/b.png"]
        let photos = document.imageLayout(imageNote: true, covers: ["cover-a.png", "cover-only.png"], paths: paths)
        precondition(photos.gallery.map(\.target) == ["cover-a.png", "cover-only.png", "../assets/b.png", "c.jpg"])
        precondition(photos.gallery.map(\.caption) == ["第一张", nil, "图组", nil])
        precondition(photos.rows.allSatisfy { $0.pictures.isEmpty })
        precondition(photos.rows.contains { $0.block.source.contains("同行") })
        let text = document.imageLayout(imageNote: false, covers: ["cover-only.png"], paths: paths)
        precondition(text.gallery.isEmpty && text.rows.flatMap(\.pictures).count == 3)
        precondition(document.serialize() == source)
        let note = IOSNote(id: "photo", body: source, relativePath: "photo.md", contentHash: "", createdAt: "", updatedAt: "",
                           title: nil, tags: [], cardPreview: nil, contentTypeOverride: nil)
        precondition(IOSEditSession.PreparedNote(note).imageLed)

        let references = """
        ![引用][photo]

        <p>正文<img src="embedded.png" data-image-caption="内嵌">继续</p>

        | 图片 |
        | --- |
        | ![](table.png) |

        ```md
        ![示例](example.png)
        ```

        [photo]: reference.png
        """
        document.load(references)
        let mixed = document.imageLayout(imageNote: true, covers: [], paths: [:])
        precondition(mixed.gallery.map(\.target) == ["reference.png", "embedded.png", "table.png"])
        precondition(mixed.gallery[1].caption == "内嵌" && mixed.rows.contains { $0.block.kind == .table })
        precondition(document.serialize() == references)

        let codeExample = "示例 `开始\n![示例](example.png)\n结束`。\n\n![](photo.png)"
        document.load(codeExample)
        let example = document.imageLayout(imageNote: true, covers: [], paths: [:])
        precondition(example.gallery.map(\.target) == ["photo.png"], "A multiline code span must not add a gallery page")
        precondition(example.rows.contains { $0.block.source.contains("![示例](example.png)") })
    }

    private static func verifyBodySourceEdits() {
        let document = IOSNoteBlocks()
        for (original, expected) in [
            ("<p class=\"lead\">一</p>", "<p class=\"lead\">一二</p>"),
            ("## 一 ##", "## 一二 ##"),
            ("一\r\n=", "一二\r\n="),
        ] {
            document.load(original + "\r\n\r\n二", reparse: true)
            let join = NSMaxRange(document.blocks[0].textRange)
            precondition(document.mergePrevious(document.blocks[1].id))
            precondition(document.serialize() == expected && document.caret == NSRange(location: join, length: 0))
            precondition(IOSNoteBlocks.parse(expected).blocks.first?.payload == "一二")
        }
        document.load("<p>一二</p>")
        document.split(document.blocks[0].id, at: NSRange(location: 4, length: 0))
        precondition(document.blocks[1].source == "<p>二</p>" && document.caret.location == document.blocks[1].textRange.location)

        func layout(_ source: String, pipeCell: Bool = false) -> BlockTextLayout {
            BlockTextLayout(source, font: .systemFont(ofSize: 16), height: 24, color: .label,
                            alignment: .natural, literal: false, codeBlock: false, sourceBreaks: nil, pipeCell: pipeCell)
        }
        for lineBreak in ["\n", "\r\n", "\r"] {
            let source = "前😀" + lineBreak + "  **后**"
            let field = layout(source)
            precondition(field.output.string == "前😀" + lineBreak + "  后")
            let selected = field.range((field.output.string as NSString).range(of: "后"))
            precondition(field.inline.toggle(.bold, at: selected)?.source == "前😀" + lineBreak + "  后")
        }
        let address = "https://example.org/$topic$"
        let link = layout("[阅读](<" + address + ">)")
        precondition(link.inline.link(at: link.range(NSRange(location: 0, length: 1)))?.wrap.trait == .link(address, wiki: false))
        let code = layout("<code>[[原文]] **字面** $x$</code>")
        precondition(code.output.string == "[[原文]] **字面** $x$" && code.inline.spans.count == 1)
        let marks = IOSInlineMarkup("**重点** [[章节.md|阅读]] `<示例>`")
        let html = marks.htmlField(at: marks.source.range(of: "阅读"))
        precondition(html.source == "<strong>重点</strong> <a data-wiki-target=\"章节.md\">阅读</a> <code>&lt;示例&gt;</code>")
        precondition((html.source as NSString).substring(with: html.selection) == "阅读")
        let attributes = #"<a title='an href="elsewhere"' href="a&amp;b&quot;c&#x3c;d">"#
        precondition(MarkdownTarget.attribute("href", in: attributes) == "a&b\"c<d")
        for pipeCell in [false, true] {
            let field = layout("见 [[计划]]", pipeCell: pipeCell)
            let (source, caret) = field.replacing(NSRange(location: 2, length: 1), with: "规")
            let edited = layout(source, pipeCell: pipeCell)
            precondition(source == "见 [[计划" + (pipeCell ? "\\|" : "|") + "规划]]")
            precondition(edited.output.string == "见 规划" && edited.visible(NSRange(location: caret, length: 0)).location == 3)
        }
    }

    private static func verifyLibraryLoading() async throws -> Bool {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let defaults = UserDefaults.standard
        let keys = ["vaultBookmark", "ios.vault.id", "ios.vault.bookmarks"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<120 {
            let body = index.isMultiple(of: 4) ? "![Cover](cover-\(index).jpg)" : "Library fixture"
            try body.write(to: folder.appending(path: "Launch-\(index).md"), atomically: true, encoding: .utf8)
        }
        let bookmark = try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(bookmark, forKey: "vaultBookmark")
        defaults.removeObject(forKey: "ios.vault.id")

        let host = NativeHost()
        host.layout = "list"
        host.restoreBookmarkOnLaunch()
        host.nativeAction(host.nativeSurfaces["chrome"]!, "notes")
        precondition(host.isOpeningVault && host.page == .notes && host.nativeSurfaces["chrome"]?.title == LibraryPage.notes.rawValue)
        guard await waitForUI("opening the library", until: { host.busy && host.isOpeningVault }) else { return false }
        host.present("search")
        precondition(host.searchSurface.loading == true && host.searchSurface.searchResultQuery == nil)
        host.nativeAction(host.searchSurface, "query", value: "cover")
        precondition(host.searchSurface.sections?.first?.fields?.first?.value == "cover")
        host.nativeAction(host.searchSurface, "query", value: "")
        host.nativeAction(host.searchSurface, "close")
        precondition(host.overlay == nil)
        host.nativeAction(host.nativeSurfaces["chrome"]!, "home")
        guard host.page == .home else {
            print("LIBRARY_LOADING_FAILED ignored a tab while opening")
            return false
        }
        host.nativeAction(host.nativeSurfaces["chrome"]!, "notes")
        guard await waitForUI("last opening tab", until: { !host.isOpeningVault && !host.loading && host.collectionMatchesSelection }),
              host.page == .notes, host.result.notes.count == 50, let vault = host.vault, let status = host.status else { return false }

        host.present("search")
        precondition(host.searchPage.notes.count == 30)
        guard await waitForUI("recent search first page", until: { !host.searchLoading && host.searchPage.nextCursor != nil }),
              host.searchPage.notes.count == 30 else { return false }
        await host.loadSearch(more: true)
        precondition(Set(host.searchPage.notes.map(\.id)).count == 60)
        let recent = host.searchSurface.sections?.filter { $0.title != nil }
        precondition(host.searchSurface.searchResultQuery == "" && recent?.isEmpty == false)
        host.updateSearchQuery("Library fixture")
        host.updateSearchQuery("cover-40.jpg")
        precondition(host.searchSurface.sections?.filter { $0.title != nil } == recent)
        guard await waitForUI("latest query replaces the recent list", until: {
            !host.searchLoading && host.searchPageQuery == "cover-40.jpg" && host.searchPage.notes.count == 1
        }) else { return false }
        let matches = host.searchSurface.sections?.first { $0.id == "results" }
        host.updateSearchQuery("no-such-note")
        precondition(host.searchSurface.sections?.first { $0.id == "results" } == matches)
        guard await waitForUI("completed empty search", until: {
            !host.searchLoading && host.searchSurface.message == "没有找到相关笔记或标签"
        }) else { return false }
        host.updateSearchQuery("")
        host.present(nil)

        await host.loadNotes(more: true)
        guard host.result.notes.count == 100, let oldCursor = host.result.nextCursor,
              try await withLibraryViewport(host, check: { view, layout in
                  try await verifyLibraryViewport(host, folder: folder, view: view, layout: layout)
              }) else { return false }
        host.navigate(.home)
        await host.refreshData()
        host.navigate(.notes, keepNotesFilters: true)
        guard await waitForUI("offscreen page depth", until: { !host.loading && host.result.notes.count == 100 }) else { return false }
        // The file changes above invalidated this cursor. One tap still appends the last page.
        host.result.nextCursor = oldCursor
        await host.loadNotes(more: true)
        guard Set(host.result.notes.map(\.id)).count == 120, host.result.nextCursor == nil else { return false }

        vault.startupReconciliation = Task { try await Task.sleep(for: .milliseconds(700)); return status }
        host.selectNoteFeatures(["images"])
        host.openLibraryNote(host.result.notes[0], from: IOSLibraryCardState())
        guard host.isAwaitingCollectionData, !host.collectionMatchesSelection, host.result.notes.count == 120,
              host.libraryEditor == nil,
              await waitForUI("image results", until: { !host.loading && host.collectionMatchesSelection }),
              host.result.notes.count == 30 else { return false }
        vault.startupReconciliation = Task { try await Task.sleep(for: .milliseconds(100)); return status }
        host.selectNoteFeatures(["links"])
        guard host.isAwaitingCollectionData, await waitForUI("empty filter", until: { !host.loading && host.collectionMatchesSelection }),
              host.result.notes.isEmpty else { return false }
        vault.startupReconciliation = Task { try await Task.sleep(for: .milliseconds(700)); return status }
        host.selectNoteFeatures(["untagged"])
        host.selectNoteFeatures(["images"])
        guard !host.loading, host.collectionMatchesSelection, host.result.notes.count == 30 else { return false }
        _ = try await vault.startupReconciliation?.value
        vault.startupReconciliation = nil
        guard !host.isAwaitingCollectionData, host.result.notes.count == 30 else { return false }
        host.selectNoteFeatures(["links"])
        guard !host.loading, host.collectionMatchesSelection, host.result.notes.isEmpty else { return false }
        vault.startupReconciliation = Task { throw CocoaError(.fileReadNoPermission) }
        host.selectNoteFeatures(["untagged"])
        guard await waitForUI("inline selection error", until: { !host.loading && host.collectionFailure?.operation == .selection }),
              !host.isAwaitingCollectionData, !host.collectionMatchesSelection else { return false }
        vault.startupReconciliation = nil
        host.retryCollection()
        guard await waitForUI("retry selection", until: { !host.loading && host.result.notes.count == 50 }) else { return false }
        guard try await verifyLibraryReopen(host, note: host.result.notes[0]),
              try await verifyStartupDraft(in: vault, id: host.result.notes[0].id) else { return false }
        vault.startupReconciliation = Task { throw CocoaError(.fileReadNoPermission) }
        await host.loadNotes(more: true)
        guard host.collectionFailure?.operation == .more, host.result.notes.count == 50, host.collectionMatchesSelection else { return false }
        vault.startupReconciliation = nil
        host.retryCollection()
        guard await waitForUI("retry pagination", until: { !host.loading && host.result.notes.count == 100 }) else { return false }
        host.selectNoteFeatures(["images"])
        guard await waitForUI("image cards ready", until: { !host.loading && host.collectionMatchesSelection }),
              try await verifyLatePortrait(host, folder: folder),
              try await verifyScrolledPortrait(host, folder: folder),
              try await verifyAdaptiveCovers(host, folder: folder) else { return false }
        host.selectNoteFeatures(["untagged"])
        guard await waitForUI("restore paginated notes", until: { !host.loading && host.result.notes.count == 100 }),
              try await verifyFailedLibrarySwitch(host, folder: folder),
              let scope = vault.homeIndexScope else { return false }
        // Recently editing an older note puts it on Home, outside the first page by creation time.
        let older = host.result.notes[75]
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: folder.appending(path: older.relativePath).path)
        await host.refreshData()
        let defaultPage = try await vault.notePage(IOSCollectionQuery.allNotes.parameters)
        let savedIDs = defaultPage.notes.map(\.id)
        guard !savedIDs.contains(older.id), let removed = defaultPage.notes.first,
              await waitForUI("both first pages saved in their own order", until: {
                  let index = IOSHomeIndex.load(scope: scope, expectedVaultID: status.vaultId)
                  return index?.notes.first?.id == older.id && index?.allNotes?.map(\.id) == savedIDs
              }) else { return false }
        try await host.removeBookmark(status.vaultId)
        // Offline edits can make the new byte-limited first page shorter than the saved 50-card preview.
        try FileManager.default.removeItem(at: folder.appending(path: removed.relativePath))
        let longBody = Data(String(repeating: "large updated note ", count: 65_000).utf8)
        for name in ["Offline-A.md", "Offline-B.md", "Offline-C.md"] { try longBody.write(to: folder.appending(path: name)) }
        defaults.set(bookmark, forKey: "vaultBookmark")
        defaults.set(status.vaultId, forKey: "ios.vault.id")
        let relaunched = NativeHost()
        relaunched.restoreBookmarkOnLaunch()
        relaunched.navigate(.notes)
        guard await waitForUI("saved All Notes visible during reconciliation", until: {
            relaunched.vault?.startupReconciliation != nil && relaunched.collectionMatchesSelection && relaunched.result.notes.map(\.id) == savedIDs
        }), relaunched.result.nextCursor == nil else { return false }
        relaunched.selectNoteFeatures(["images"])
        guard relaunched.isAwaitingCollectionData, !relaunched.collectionMatchesSelection else { return false }
        relaunched.selectNoteFeatures([])
        guard relaunched.collectionMatchesSelection, relaunched.result.notes.map(\.id) == savedIDs else { return false }
        guard await waitForUI("offscreen home reconciled", until: {
            relaunched.revision >= 2 && relaunched.vault?.startupReconciliation == nil && !relaunched.loading && relaunched.collectionMatchesSelection
        }), let reopened = relaunched.vault else { return false }
        let current = try await reopened.notePage(IOSCollectionQuery.allNotes.parameters)
        guard current.nextCursor != nil, current.notes.count < 50, !current.notes.contains(where: { $0.id == removed.id }),
              relaunched.result.notes.map(\.id) == current.notes.map(\.id), relaunched.result.nextCursor == current.nextCursor else { return false }
        func savedFirstPageIsCurrent() -> Bool {
            IOSHomeIndex.load(scope: scope, expectedVaultID: status.vaultId)?.allNotes?.map(\.id) == current.notes.map(\.id)
        }
        guard await waitForUI("updated launch preview", until: savedFirstPageIsCurrent) else { return false }
        await relaunched.loadNotes(more: true)
        let count = relaunched.result.notes.count
        guard count > current.notes.count, count <= 50, Set(relaunched.result.notes.map(\.id)).count == count else { return false }
        try FileManager.default.removeItem(at: IOSHomeIndex.location(scope: scope))
        await relaunched.refreshData()
        guard relaunched.result.notes.count == count,
              await waitForUI("persisted first page excludes appended notes", until: savedFirstPageIsCurrent) else { return false }
        let fresh = try await reopened.notePage(IOSCollectionQuery.home(pinned: false).parameters)
        relaunched.navigate(.home)
        guard fresh.notes.count < 50, fresh.nextCursor != nil, relaunched.result.nextCursor == fresh.nextCursor,
              relaunched.result.notes.map(\.contentHash) == fresh.notes.map(\.contentHash) else { return false }
        await relaunched.loadNotes(more: true)
        guard relaunched.result.notes.count > fresh.notes.count else { return false }
        guard try await verifyReopenedVersion(relaunched, note: relaunched.result.notes[0]) else { return false }
        relaunched.navigate(.notes, tag: "old")
        relaunched.navigate(.tags)
        relaunched.openTag("old")
        try await relaunched.changeTag("old", to: "renamed")
        guard relaunched.directoryTag == "renamed" else { return false }
        relaunched.collectionFilters.tags = ["keep", "renamed"]
        try await relaunched.changeTag("renamed", to: nil)
        guard relaunched.directoryTag == nil, relaunched.collectionFilters.tags == ["keep"] else { return false }
        relaunched.navigate(.notes, keepNotesFilters: true)
        guard relaunched.collectionFilters.tags.isEmpty else { return false }
        try await relaunched.removeBookmark(status.vaultId)
        defaults.set(Data("invalid bookmark".utf8), forKey: "vaultBookmark")
        let failedLaunch = NativeHost()
        failedLaunch.restoreBookmarkOnLaunch()
        failedLaunch.nativeAction(failedLaunch.nativeSurfaces["chrome"]!, "notes")
        guard failedLaunch.page == .notes, await waitForUI("failed opening discards its pending tab", until: {
            !failedLaunch.isOpeningVault && failedLaunch.problem != nil && failedLaunch.page == .home && !failedLaunch.isAwaitingCollectionData
        }) else { return false }
        print("NATIVE_SURFACE_PROBE_STAGE library-loading-complete")
        return true
    }

    private static func verifyLibraryReopen(_ host: NativeHost, note: IOSNote) async throws -> Bool {
        let state = IOSLibraryCardState()
        host.openLibraryNote(note, from: state)
        guard let dismissed = host.libraryEditor, host.editor == nil, dismissed.summary.displayTitle == note.displayTitle else { return false }
        try await host.closeEditor()
        host.openLibraryNote(note, from: state)
        guard let firstRoute = host.libraryEditor, firstRoute !== dismissed else { return false }
        try await host.loadLibraryEditor(dismissed)
        guard host.editor == nil else { return false }
        try await host.loadLibraryEditor(firstRoute)
        guard let first = host.editor, !first.body.isEmpty else { return false }
        let revision = host.collectionResultVersion
        try await host.closeEditor()
        host.openLibraryNote(note, from: state)
        guard let route = host.libraryEditor, let restored = host.editor, restored !== first,
              restored.body == first.body, restored.document.blocks.map(\.source) == first.document.blocks.map(\.source)
        else { print("LIBRARY_REOPEN_FAILED missing immediate detail"); return false }
        try await host.loadLibraryEditor(route)
        guard host.editor === restored else { return false }
        host.dismissLibraryEditor()
        try await Task.sleep(for: .milliseconds(500))
        guard host.collectionResultVersion == revision else { print("LIBRARY_REOPEN_FAILED read-only return refreshed cards"); return false }
        return true
    }

    private static func verifyReopenedVersion(_ host: NativeHost, note: IOSNote) async throws -> Bool {
        guard let vault = host.vault else { return false }
        let file = vault.url.appending(path: note.relativePath)
        let state = IOSLibraryCardState()
        host.openLibraryNote(note, from: state)
        guard let first = host.libraryEditor else { return false }
        try await host.loadLibraryEditor(first)
        try await host.closeEditor()
        host.openLibraryNote(note, from: state)
        guard let route = host.libraryEditor, let cached = host.editor else { return false }
        var bytes = try Data(contentsOf: file)
        bytes.append(contentsOf: "\nExternal update one".utf8)
        try await changeLibraryFile(file, data: bytes)
        await vault.core.invalidateSnapshot()
        try await host.loadLibraryEditor(route)
        guard let current = host.editor, current !== cached, current.body.contains("External update one") else { return false }
        current.title = "Local draft in progress"
        try await current.keepDraft()
        bytes.append(contentsOf: "\nExternal update two".utf8)
        try await changeLibraryFile(file, data: bytes)
        await vault.core.invalidateSnapshot()
        try await host.loadLibraryEditor(route)
        guard host.editor === current, current.title == "Local draft in progress", current.failure != nil,
              let drafts = try await vault.object("getDrafts")["drafts"] as? [[String: Any]],
              drafts.contains(where: { $0["draftKey"] as? String == current.draftKey && $0["title"] as? String == current.title })
        else { return false }
        host.exitEditor()
        return true
    }

    private static func verifyStartupDraft(in vault: IOSVault, id: String) async throws -> Bool {
        vault.startupReconciliation = Task { throw CocoaError(.fileReadNoPermission) }
        defer { vault.startupReconciliation = nil }
        let note = try await vault.libraryNote(id: id)
        let editor = IOSEditSession(vault: vault, note: note, autoCommit: false)
        editor.body = "Typed before startup verification finished"
        try await editor.protect()
        do {
            try await editor.flush()
            return false
        } catch let error as CocoaError where error.code == .fileReadNoPermission {}
        vault.startupReconciliation = nil
        let recovered = try await vault.object("getDrafts")["drafts"] as? [[String: Any]]
        let source = try await vault.libraryNote(id: id)
        return source.contentHash == note.contentHash && recovered?.contains {
            $0["draftKey"] as? String == editor.draftKey && $0["body"] as? String == editor.body && $0["baseHash"] as? String == note.contentHash
        } == true
    }

    private static func withLibraryViewport(_ host: NativeHost, waitForMeasurement: Bool = true,
                                            check: (IOSLibraryCollectionView, IOSLibraryCollectionLayout) async throws -> Bool) async rethrows -> Bool {
        guard let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?.keyWindow?.rootViewController else { return false }
        let controller = UIHostingController(rootView: NativeChrome(host: host))
        root.addChild(controller)
        controller.view.frame = root.view.bounds
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.view.addSubview(controller.view)
        controller.didMove(toParent: root)
        defer {
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        func collection(in view: UIView) -> IOSLibraryCollectionView? {
            if let view = view as? IOSLibraryCollectionView { return view }
            return view.subviews.lazy.compactMap { collection(in: $0) }.first
        }
        var found: IOSLibraryCollectionView?
        guard await waitForUI("rendered note collection", until: {
            found = collection(in: controller.view)
            return found?.numberOfItems(inSection: 0) == host.result.notes.count && found?.visibleCells.isEmpty == false
                && (!waitForMeasurement || (found?.collectionViewLayout as? IOSLibraryCollectionLayout)?.showsSkeleton == false)
        }), let view = found, let layout = view.collectionViewLayout as? IOSLibraryCollectionLayout else { return false }
        return try await check(view, layout)
    }

    private static func verifyLibraryViewport(_ host: NativeHost, folder: URL, view: IOSLibraryCollectionView,
                                              layout: IOSLibraryCollectionLayout) async throws -> Bool {
        let note = host.result.notes[75]
        func scroll(to id: String) {
            view.contentOffset.y = layout.frame(for: id)!.minY + 8 - view.adjustedContentInset.top
            view.layoutIfNeeded()
        }
        func offset(of id: String) -> CGFloat? {
            layout.frame(for: id).map { $0.minY - view.contentOffset.y - view.adjustedContentInset.top }
        }
        func kept(_ anchor: IOSLibraryScrollAnchor) -> Bool {
            guard !host.loading, layout.ids.count == 100, let offset = offset(of: anchor.id) else { return false }
            return abs(offset - anchor.offset) <= 2
        }
        scroll(to: note.id)
        guard let anchor = view.readingAnchors().first, anchor.id == note.id else { return false }
        let revision = host.revision
        view.refreshControl?.sendActions(for: .valueChanged)
        guard await waitForUI("deep viewport after refresh control", until: { host.revision > revision && kept(anchor) }) else { return false }

        // Insert before the viewport, then scroll while the presenter's debounced refresh is pending.
        let original = folder.appending(path: note.relativePath)
        let inserted = "Inserted-during-reading.md"
        scroll(to: host.result.notes[65].id)
        try await changeLibraryFile(folder.appending(path: inserted), data: Data(contentsOf: original))
        scroll(to: note.id)
        guard await waitForUI("deep viewport after external insertion", until: {
            host.result.notes.contains { $0.relativePath == inserted } && layout.ids == host.result.notes.map(\.id) && kept(anchor)
        }) else { return false }
        guard let neighbor = view.readingAnchors().dropFirst().first else { return false }
        try await changeLibraryFile(original, data: nil)
        guard await waitForUI("nearest surviving anchor after external deletion", until: {
            !layout.ids.contains(note.id) && kept(neighbor)
        }) else { return false }
        print("NATIVE_SURFACE_PROBE_STAGE deep-refresh-anchors-complete")
        guard let vault = host.vault, let status = host.status else { return false }
        host.navigate(.home)
        guard await waitForUI("cached home cards", until: { !host.loading && !view.visibleCells.isEmpty }) else { return false }
        vault.startupReconciliation = Task { try await Task.sleep(for: .milliseconds(700)); return status }
        host.homePinned = true
        host.reloadCollectionSelection()
        guard host.isAwaitingCollectionData, await waitForUI("skeleton replaces only the cards", until: {
            layout.showsSkeleton && layout.ids.isEmpty && !view.visibleSupplementaryViews(ofKind: IOSLibraryCollectionLayout.header).isEmpty
                && !view.visibleSupplementaryViews(ofKind: IOSLibraryCollectionLayout.skeleton).isEmpty
        }), await waitForUI("empty pinned result", until: { !host.loading && host.collectionMatchesSelection && host.result.notes.isEmpty }) else { return false }
        vault.startupReconciliation = nil
        host.homePinned = false
        host.reloadCollectionSelection()
        let (stream, gate) = AsyncStream<Void>.makeStream()
        vault.startupReconciliation = Task { for await _ in stream { break }; return status }
        defer { gate.finish(); vault.startupReconciliation = nil }
        host.navigate(.notes, keepNotesFilters: true)
        host.selectNoteFeatures(["images"])
        host.navigate(.home)
        host.navigate(.notes, keepNotesFilters: true)
        guard host.isAwaitingCollectionData, await waitForUI("cold tab shows its own header and skeleton", until: {
            layout.page == .notes && layout.showsSkeleton && layout.ids.isEmpty && view.visibleCells.isEmpty
        }) else { return false }
        host.selectNoteFeatures(["links"])
        guard host.isAwaitingCollectionData, layout.showsSkeleton,
              await verifyGridSkeletons(host, view: view, layout: layout) else { return false }
        host.selectNoteFeatures([])
        guard !host.isAwaitingCollectionData, host.collectionMatchesSelection,
              await waitForUI("cached viewport ready", until: { !layout.showsSkeleton && !view.visibleCells.isEmpty }) else { return false }
        print("NATIVE_SURFACE_PROBE_STAGE collection-placeholders-complete reduceMotion=\(UIAccessibility.isReduceMotionEnabled)")
        return true
    }

    private static func verifyGridSkeletons(_ host: NativeHost, view: IOSLibraryCollectionView,
                                            layout: IOSLibraryCollectionLayout) async -> Bool {
        let previous = (host.layout, host.gridColumns, host.adaptiveGridHeight)
        defer { (host.layout, host.gridColumns, host.adaptiveGridHeight) = previous }
        let context = CIContext()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        host.layout = "cards"
        host.adaptiveGridHeight = false
        for mode in [IOSLibraryLayoutMode.singleColumn, .twoColumns(adaptive: false)] {
            host.gridColumns = mode.columns
            guard await waitForUI("skeleton matches \(mode) with a saved fixed height", until: {
                view.layoutIfNeeded()
                guard layout.mode == mode,
                      let overlay = view.visibleSupplementaryViews(ofKind: IOSLibraryCollectionLayout.skeleton).first else { return false }
                let bounds = overlay.bounds
                guard bounds.width > 0, bounds.height > 0 else { return false }
                let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                    overlay.drawHierarchy(in: bounds, afterScreenUpdates: true)
                }
                guard let cgImage = image.cgImage else { return false }
                let ink = CIImage(cgImage: cgImage)
                func filled(_ x: CGFloat, _ y: CGFloat) -> Bool {
                    let sample = CGRect(x: floor(x), y: ink.extent.height - 1 - floor(y), width: 1, height: 1)
                    var pixel = [UInt8](repeating: 0, count: 4)
                    context.render(ink, toBitmap: &pixel, rowBytes: 4, bounds: sample, format: .RGBA8, colorSpace: nil)
                    return pixel[3] > 128
                }
                let width = layout.columnWidth, gap = mode.gap
                let height: CGFloat
                if mode == .singleColumn {
                    guard let end = stride(from: CGFloat(1), to: min(width, bounds.height), by: 1)
                        .first(where: { !filled(width / 2, $0) }) else { return false }
                    height = end
                } else {
                    height = width
                }
                let y = min(height, bounds.height) / 2
                guard filled(2, y), filled(bounds.width - 3, y),
                      mode == .singleColumn || !filled(width + gap / 2, y) else { return false }
                for top in stride(from: CGFloat.zero, to: bounds.height, by: height + gap) {
                    guard filled(width / 2, (top + min(top + height, bounds.height)) / 2) else { return false }
                    if top + height + gap < bounds.height && filled(width / 2, top + height + gap / 2) { return false }
                }
                return true
            }) else { return false }
        }
        return true
    }

    private static func changeLibraryFile(_ url: URL, data: Data?) async throws {
        try await Task.detached {
            var coordinationError: NSError?
            var fileError: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: data == nil ? .forDeleting : .forReplacing, error: &coordinationError) { target in
                do {
                    if let data { try data.write(to: target) }
                    else { try FileManager.default.removeItem(at: target) }
                } catch { fileError = error }
            }
            if let error = coordinationError ?? fileError { throw error }
        }.value
    }

    // Hold a coordinated read until the test has observed the intermediate UI.
    private static func holdFile(_ url: URL) async throws -> DispatchSemaphore {
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &error) { _ in
                entered.signal()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        let acquired = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: entered.wait(timeout: .now() + 5) == .success) }
        }
        guard acquired else {
            throw CocoaError(.fileReadUnknown)
        }
        return release
    }

    private static func verifyLatePortrait(_ host: NativeHost, folder: URL) async throws -> Bool {
        guard let vault = host.vault, let cover = host.result.notes.first, let target = cover.indexedCardContent?.images.first,
              let known = host.result.notes.dropFirst().first, let knownTarget = known.indexedCardContent?.images.first else { return false }
        let size = CGSize(width: 90, height: 220)
        let image = UIGraphicsImageRenderer(size: size).image { $0.fill(CGRect(origin: .zero, size: size)) }
        let url = folder.appending(path: target)
        guard let bytes = image.jpegData(compressionQuality: 0.8) else { return false }
        try bytes.write(to: url)
        try bytes.write(to: folder.appending(path: knownTarget))
        guard await vault.cardImage(path: known.relativePath, target: knownTarget, revision: host.revision, priority: .userInitiated) != nil else { return false }
        let release = try await holdFile(url)
        defer { release.signal() }
        let previous = (host.layout, host.gridColumns, host.adaptiveGridHeight)
        defer { (host.layout, host.gridColumns, host.adaptiveGridHeight) = previous }
        (host.layout, host.gridColumns, host.adaptiveGridHeight) = ("cards", 2, true)
        return await withLibraryViewport(host, waitForMeasurement: false) { view, layout in
            guard layout.showsSkeleton, vault.cachedCardImage(path: cover.relativePath, target: target) == nil else { return false }
            release.signal()
            guard await waitForUI("cold and cached portrait sizes", until: {
                view.layoutIfNeeded()
                return !layout.showsSkeleton && [cover, known].allSatisfy { note in
                    guard let frame = layout.frame(for: note.id) else { return false }
                    return abs(frame.height - frame.width * 16 / 9) < 1
                }
            }) else { return false }
            let visible = view.indexPathsForVisibleItems.map { layout.ids[$0.item] }
            let frames = visible.map { layout.frame(for: $0) }
            guard await waitForUI("late portrait decoded", until: { vault.cachedCardImage(path: cover.relativePath, target: target) != nil }) else { return false }
            view.layoutIfNeeded()
            return !layout.showsSkeleton && visible.map { layout.frame(for: $0) } == frames
                && view.visibleCells.allSatisfy { cell in
                    guard let path = view.indexPath(for: cell) else { return false }
                    return layout.frame(for: layout.ids[path.item]) == cell.frame
                }
        }
    }

    private static func verifyScrolledPortrait(_ host: NativeHost, folder: URL) async throws -> Bool {
        let index = 18
        guard host.result.notes.indices.contains(index) else { return false }
        let note = host.result.notes[index]
        guard let vault = host.vault, let target = note.indexedCardContent?.images.first else { return false }
        let size = CGSize(width: 180, height: 360)
        let image = UIGraphicsImageRenderer(size: size).image { $0.fill(CGRect(origin: .zero, size: size)) }
        let url = folder.appending(path: target)
        guard let data = image.jpegData(compressionQuality: 0.8) else { return false }
        try data.write(to: url)
        let previous = (host.layout, host.gridColumns, host.adaptiveGridHeight)
        defer { (host.layout, host.gridColumns, host.adaptiveGridHeight) = previous }
        (host.layout, host.gridColumns, host.adaptiveGridHeight) = ("cards", 2, true)
        return try await withLibraryViewport(host) { view, layout in
            let path = IndexPath(item: index, section: 0)
            let release = try await holdFile(url)
            view.scrollToItem(at: path, at: .centeredVertically, animated: false)
            view.layoutIfNeeded()
            let pendingCell = view.cellForItem(at: path)
            let cold = vault.cachedCardImage(path: note.relativePath, target: target) == nil
            release.signal()
            guard let cell = pendingCell, !layout.showsSkeleton, cold else { return false }
            guard await waitForUI("scrolled portrait and its neighbors settle after decoding", until: {
                view.layoutIfNeeded()
                guard vault.cachedCardImage(path: note.relativePath, target: target) != nil,
                      view.indexPath(for: cell) == path, abs(cell.frame.height - cell.frame.width * 16 / 9) < 1 else { return false }
                return view.visibleCells.allSatisfy { visible in
                    guard let path = view.indexPath(for: visible) else { return false }
                    return visible.frame == layout.frame(for: layout.ids[path.item])
                }
            }) else { return false }
            return verifyWaterfallInvalidation(view, layout: layout)
        }
    }

    private static func verifyWaterfallInvalidation(_ view: UICollectionView, layout: IOSLibraryCollectionLayout) -> Bool {
        let before = layout.cards(in: view.bounds)
        guard let original = before.first(where: { upper in
            before.contains { $0.frame.minX == upper.frame.minX && $0.frame.minY > upper.frame.minY }
        }), let cell = view.cellForItem(at: original.indexPath) else { return false }
        // Drive UIKit's preferred-size path with a larger hosted view, without depending on image I/O timing.
        cell.contentConfiguration = UIHostingConfiguration {
            Color.clear.frame(height: original.size.height + 40)
        }.margins(.all, 0)
        let preferred = cell.preferredLayoutAttributesFitting(original)
        guard preferred.size.height > original.size.height else { return false }
        let context = layout.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        let moved = before.filter { $0.frame.origin != layout.layoutAttributesForItem(at: $0.indexPath)?.frame.origin }
        let invalidated = Set(context.invalidatedItemIndexPaths ?? [])
        guard !moved.isEmpty, invalidated.contains(original.indexPath),
              moved.allSatisfy({ invalidated.contains($0.indexPath) }) else {
            print("WATERFALL_FAILED moved=\(moved.map(\.indexPath)) invalidated=\(invalidated)")
            return false
        }
        layout.invalidateLayout(with: context)
        return true
    }

    private static func verifyAdaptiveCovers(_ host: NativeHost, folder: URL) async throws -> Bool {
        let notes = Array(host.result.notes.dropFirst(2).prefix(4))
        let sizes = [CGSize(width: 240, height: 60), CGSize(width: 120, height: 90), CGSize(width: 90, height: 200)]
        guard let vault = host.vault, notes.count == 4 else { return false }
        for (note, size) in zip(notes, sizes) {
            guard let target = note.indexedCardContent?.images.first,
                  vault.cachedCardImage(path: note.relativePath, target: target) == nil else { return false }
            let image = UIGraphicsImageRenderer(size: size).image { $0.fill(CGRect(origin: .zero, size: size)) }
            guard let bytes = image.jpegData(compressionQuality: 0.8) else { return false }
            try bytes.write(to: folder.appending(path: target))
        }
        let previous = (host.layout, host.gridColumns, host.adaptiveGridHeight)
        defer { (host.layout, host.gridColumns, host.adaptiveGridHeight) = previous }
        host.layout = "cards"
        host.adaptiveGridHeight = true
        // The fourth note points to an absent image and must still be readable.
        let expected: [CGFloat] = [9.0 / 16, 0.75, 200.0 / 90, 9.0 / 16]
        for columns in [2, 1] {
            host.gridColumns = columns
            let matches = await withLibraryViewport(host) { view, layout in
                let width = (view.bounds.width - 24 - CGFloat(columns - 1) * IOSLibraryView.twoColumnSpacing) / CGFloat(columns)
                for (note, ratio) in zip(notes, expected) {
                    guard let index = layout.ids.firstIndex(of: note.id) else { return false }
                    view.scrollToItem(at: IndexPath(item: index, section: 0), at: .top, animated: false)
                    guard await waitForUI("\(columns)-column cover at height/width \(ratio)", until: {
                        view.layoutIfNeeded()
                        guard !layout.showsSkeleton, let frame = layout.frame(for: note.id),
                              let cell = view.cellForItem(at: IndexPath(item: index, section: 0)) else { return false }
                        let expectedRatio = columns == 2 ? min(ratio, 16 / 9) : ratio
                        return abs(frame.width - width) < 1 && abs(frame.height - width * expectedRatio) < 1 && cell.frame == frame
                    }) else { return false }
                }
                return true
            }
            if !matches { return false }
        }
        return true
    }

    private static func verifyFailedLibrarySwitch(_ host: NativeHost, folder: URL) async throws -> Bool {
        guard let vault = host.vault else { return false }
        let other = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let metadata = other.appending(path: ".memocard")
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let manifest = metadata.appending(path: "vault.json")
        try JSONSerialization.data(withJSONObject: ["formatVersion": 2, "vaultId": UUID().uuidString.lowercased()]).write(to: manifest)
        let bookmark = try other.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let release = try await holdFile(manifest)
        defer { release.signal() }
        let switching = Task { await host.restore(bookmark, expected: UUID().uuidString) }
        guard await waitForUI("opening second library", until: { host.isOpeningVault }) else { return false }
        let before = host.revision
        let name = "Added-while-switching.md"
        try await changeLibraryFile(folder.appending(path: name), data: Data("New external note".utf8))
        guard await waitForUI("original library observed external write", until: { vault.pendingFileChange != nil }) else { return false }
        release.signal()
        await switching.value
        return await waitForUI("failed switch restores and refreshes the original reading window", until: {
            host.vault === vault && host.collectionFilters.features == ["untagged"] && host.collectionMatchesSelection && host.problem != nil
                && host.revision > before && !host.loading && host.result.notes.count == 100 && host.result.notes.contains { $0.relativePath == name }
        })
    }

    private static func verifyBodyFocusScheduling() async throws -> Bool {
        var root: UIViewController?
        guard await waitForUI("body focus window", until: {
            root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
            return root?.view.window?.windowScene?.activationState == .foregroundActive
        }), let root else { return false }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = try IOSVault(url: folder, local: folder.appending(path: "local"))
        let session = IOSEditSession(vault: vault, autoCommit: false)
        let source = "**bold** plain"
        let font = UIFont.systemFont(ofSize: 16)
        let layout = BlockTextLayout(source, font: font, height: 24, color: .label, alignment: .natural,
                                     literal: false, codeBlock: false, sourceBreaks: nil, pipeCell: false, editing: true)
        var updatingView = false
        var synchronousSelection = false
        var selections: [NSRange] = []
        func field(editing: Bool, caret: NSRange = NSRange(location: 0, length: 0), tap: CGPoint? = nil) -> IOSBlockText {
            IOSBlockText(value: source, font: font, height: 24, color: .label, alignment: .natural,
                         inlineRadius: 0, tags: [:], literal: false, codeLineNumberColor: nil, sourceBreaks: nil,
                         pipeCell: false, editing: editing, caret: caret, focusRevision: 0, session: session, tap: tap,
                         change: { _, _, _ in }, encode: { $0 }, format: { _ in nil }, select: {
                             synchronousSelection = synchronousSelection || updatingView
                             selections.append($0)
                         }, enter: nil, merge: { false }, begin: { _, _, _ in }, finish: {})
        }
        let controller = UIHostingController(rootView: field(editing: false))
        guard let previousWindow = root.view.window, let scene = previousWindow.windowScene else { return false }
        let container = UIViewController()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.addChild(controller)
        controller.view.frame = CGRect(x: 0, y: 80, width: 300, height: 80)
        container.view.addSubview(controller.view)
        controller.didMove(toParent: container)
        defer {
            controller.view.endEditing(true)
            controller.willMove(toParent: nil)
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            window.isHidden = true
            previousWindow.makeKey()
        }
        var input: IOSBodyTextView?
        guard await waitForUI("body focus field", until: {
            controller.view.layoutIfNeeded()
            input = textView(in: controller.view) as? IOSBodyTextView
            return input?.window != nil && input?.text == layout.output.string
        }), let input, let coordinator = input.delegate as? IOSBlockText.Coordinator else { return false }
        func render(_ next: IOSBlockText) {
            updatingView = true
            defer { updatingView = false }
            controller.rootView = next
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
        }
        func drainFocusRequests() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        // Activating an attached field must not write its tapped selection from updateUIView.
        let tap = CGPoint(x: 70, y: 12)
        render(field(editing: true, tap: tap))
        guard await waitForUI("deferred body tap", until: { input.isFirstResponder && !selections.isEmpty }) else { return false }
        guard !synchronousSelection else {
            print("BODY_FOCUS_FAILED selection was published during view update")
            return false
        }
        guard let position = input.closestPosition(to: tap) else { return false }
        let visible = NSRange(location: input.offset(from: input.beginningOfDocument, to: position), length: 0)
        precondition(visible.location > 0 && input.selectedRange == visible)
        precondition(selections.last == layout.range(visible), "Tapped caret lost its Markdown source mapping")

        // Actual user selection changes still propagate immediately.
        input.selectedRange = NSRange(location: 1, length: 2)
        precondition(selections.last == layout.range(input.selectedRange))

        // An outgoing block must not reclaim focus after a newer view update.
        input.resignFirstResponder()
        coordinator.focus(input)
        render(field(editing: false))
        await drainFocusRequests()
        precondition(!input.isFirstResponder, "An inactive block reclaimed focus")

        let caret = NSRange(location: 3, length: 0)
        render(field(editing: true, caret: caret))
        guard await waitForUI("restored body caret", until: { input.isFirstResponder && input.selectedRange == layout.visible(caret) }) else { return false }
        precondition(!synchronousSelection)
        input.resignFirstResponder()
        coordinator.focus(input)
        session.holdsBodyFocus = true
        await drainFocusRequests()
        precondition(!input.isFirstResponder, "A pending focus stole focus from the format menu")
        session.holdsBodyFocus = false
        coordinator.focus(input)
        controller.view.removeFromSuperview()
        await drainFocusRequests()
        precondition(!input.isFirstResponder, "A detached field received focus")
        print("NATIVE_SURFACE_PROBE_STAGE body-focus-complete")
        return true
    }

    private static func verifyCardImageRefresh() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let root = folder.appending(path: "vault", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = try IOSVault(url: root, local: folder.appending(path: "local"))
        try await vault.core.open(url: root, create: true, binding: vault.binding)
        let source = "Note.md", target = "Cover.png"
        try "![cover](Cover.png)".write(to: root.appending(path: source), atomically: true, encoding: .utf8)
        let attachment = root.appending(path: target)
        func writeImage(_ size: CGSize, color: UIColor) throws {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
            try data.write(to: attachment, options: .atomic)
        }
        try writeImage(CGSize(width: 24, height: 32), color: .red)
        let original = await vault.cardImage(path: source, target: target, revision: 1, priority: .userInitiated)
        precondition(original?.size == CGSize(width: 24, height: 32))
        await vault.core.invalidateSnapshot()
        precondition(vault.cachedCardImage(path: source, target: target) === original,
                     "Refreshing must keep the previous image available to newly mounted cards")
        let unchanged = await vault.cardImage(path: source, target: target, revision: 2, priority: .userInitiated)
        precondition(unchanged === original, "Unchanged attachments must reuse the displayed UIImage")
        precondition(vault.cachedCardImage(path: "other/Note.md", target: target) == nil)
        precondition(vault.cachedCardImage(path: source, target: "Other.png") == nil)

        try writeImage(CGSize(width: 48, height: 24), color: .blue)
        precondition(vault.cachedCardImage(path: source, target: target) === original)
        let replacement = await vault.cardImage(path: source, target: target, revision: 3, priority: .userInitiated)
        precondition(replacement?.size == CGSize(width: 48, height: 24) && replacement !== original,
                     "Keeping a placeholder must not skip validation of a replaced attachment")
        let latePrefetch = await vault.cardImage(path: source, target: target, revision: 2, priority: .utility)
        precondition(latePrefetch === replacement, "Older requests must not roll back a newer rendition")
        let cancelled = Task { await vault.cardImage(path: source, target: target, revision: 4, priority: .utility) }
        cancelled.cancel()
        _ = await cancelled.value
        precondition(vault.cachedCardImage(path: source, target: target) === replacement)

        let reopened = try IOSVault(url: root, local: folder.appending(path: "other-local"))
        precondition(reopened.cachedCardImage(path: source, target: target) == nil,
                     "Images must stay scoped to their vault session")
        try FileManager.default.removeItem(at: attachment)
        await vault.core.invalidateSnapshot()
        let removed = await vault.cardImage(path: source, target: target, revision: 5, priority: .userInitiated)
        precondition(removed == nil && vault.cachedCardImage(path: source, target: target) == nil,
                     "A missing attachment must not keep displaying an old image after validation")
        let obsolete = await vault.cardImage(path: source, target: target, revision: 3, priority: .utility)
        precondition(obsolete == nil)

        // Controlled readers exercise completion ordering, not just sequential cache hits.
        let pendingTarget = "Pending.png"
        let cached = await vault.cardImage(path: source, target: pendingTarget, revision: 1) { original?.cgImage }
        let pending = await vault.cardImage(path: source, target: pendingTarget, revision: 2) {
            throw VaultError(code: "FILE_PENDING", message: "Not downloaded", retryable: true)
        }
        precondition(pending === cached && vault.cachedCardImage(path: source, target: pendingTarget) === cached,
                     "A pending download must retain the last displayed image")
        let retry = await vault.cardImage(path: source, target: pendingTarget, revision: 2) { replacement?.cgImage }
        precondition(retry?.size == replacement?.size && retry !== cached,
                     "A transient failure must not mark the revision as validated")

        for deletion in [false, true] {
            let oldRevision = deletion ? 5 : 3
            let newRevision = oldRevision + 1
            var completion: CheckedContinuation<CGImage?, Never>?
            let older = Task {
                await vault.cardImage(path: source, target: pendingTarget, revision: oldRevision) {
                    await withCheckedContinuation { completion = $0 }
                }
            }
            let started = await waitForUI("older thumbnail request", until: { completion != nil })
            precondition(started)
            let newer = await vault.cardImage(path: source, target: pendingTarget, revision: newRevision) {
                if deletion { return nil }
                throw VaultError(code: "FILE_PENDING", message: "Not downloaded", retryable: true)
            }
            completion?.resume(returning: original?.cgImage)
            let late = await older.value
            precondition(late === newer && vault.cachedCardImage(path: source, target: pendingTarget) === newer,
                         "An in-flight older request must not overwrite a newer result or retryable placeholder")
            if deletion { precondition(newer == nil) }
            else {
                precondition(newer === retry)
                let recovered = await vault.cardImage(path: source, target: pendingTarget, revision: newRevision) { replacement?.cgImage }
                precondition(recovered === retry)
            }
        }
        await vault.core.close()
        print("NATIVE_SURFACE_PROBE_STAGE card-image-refresh-complete")
    }

    private static func verifyFilteredCardTransitionSource() {
        let beforeFilter = UICollectionViewCell()
        let afterFilter = UICollectionViewCell()
        let state = IOSLibraryCardState()
        let note = IOSNote(id: "callout", body: "", relativePath: "callout.md", contentHash: "v1", createdAt: "", updatedAt: "",
                           title: "Callout 配色", tags: [], cardPreview: nil, contentTypeOverride: nil)
        let route = IOSLibraryEditorRoute(summary: note, cardState: state, photo: nil, libraryChrome: nil)
        state.display(in: beforeFilter)
        let oldSource = route.transitionSource
        state.display(in: afterFilter)
        state.endDisplay(in: beforeFilter)
        precondition(route.transitionSource != oldSource)
        precondition(route.transitionSource == IOSLibraryTransitionSource(noteID: "callout", cellID: ObjectIdentifier(afterFilter)))
        state.endDisplay(in: afterFilter)
        precondition(route.transitionSource.cellID == nil)
    }

    private static func verifyCollectionUpdates() {
        let layout = IOSLibraryCollectionLayout()
        let view = UICollectionView(frame: CGRect(x: 0, y: 0, width: 390, height: 800), collectionViewLayout: layout)
        let ids = (0..<2_000).map(String.init)
        func update(_ items: [String], mode: IOSLibraryLayoutMode = .twoColumns(adaptive: true), inset: CGFloat = 0) {
            layout.update(ids: items, changed: [], page: .notes, headerHeight: 60, footer: false,
                          mode: mode, listInset: inset, reset: false)
            layout.prepare()
        }
        update(ids)
        precondition(layout.cards(in: view.bounds).count > 2)
        update(["17", "1"])
        precondition(layout.cards(in: view.bounds).map(\.indexPath.item) == [0, 1])
        update([])
        precondition(layout.cards(in: view.bounds).isEmpty)
        for mode in [IOSLibraryLayoutMode.list, .singleColumn, .twoColumns(adaptive: false), .twoColumns(adaptive: true)] {
            let inset: CGFloat = mode == .list ? 8 : 0
            update(ids, mode: mode, inset: inset)
            let first = layout.frame(for: "0")!, second = layout.frame(for: "1")!
            precondition(first.minX == 12 + inset && first.width == (366 - 2 * inset - mode.gap * CGFloat(mode.columns - 1)) / CGFloat(mode.columns))
            if mode.columns == 1 {
                precondition(second.minX == first.minX && second.minY == first.maxY + mode.gap)
            } else {
                precondition(second.minX == first.maxX + mode.gap && second.minY == first.minY)
            }
            if mode.fixedSquares { precondition(first.height == first.width) }
            let deep = CGRect(x: 0, y: layout.frame(for: "1800")!.minY, width: 390, height: 800)
            let visible = layout.cards(in: deep)
            precondition((1..<32).contains(visible.count) && visible.contains { $0.indexPath.item == 1800 })
            precondition(visible.allSatisfy { $0.frame.intersects(deep) })
        }

        let note = IOSNote(id: "image-note", body: "![cover](cover.jpg)\n\nSome text", relativePath: "note.md",
                           contentHash: "hash", createdAt: "", updatedAt: "", title: "Cover", tags: [],
                           cardPreview: nil, contentTypeOverride: "image")
        let summary = note.cardSummary
        precondition(summary.body.isEmpty && summary.cardPreview == nil && summary.contentHash == note.contentHash)
        precondition(summary.indexedCardContent == IOSCardContent.read(note) && summary.indexedCardContent?.images == ["cover.jpg"])
        precondition(summary.cardSummary.indexedCardContent == summary.indexedCardContent)
    }

    private static func verifyFieldsAndLifecycle() async -> Int {
        let host = NativeHost(previewSurfaces: [:])
        let slot = host.nativeSurfaceStore.state(for: "probe")
        var notifications = 0
        let subscription = slot.objectWillChange.sink { notifications += 1 }
        let base: [String: Any] = ["id": "probe", "instance": "probe-1", "kind": "list", "title": "Probe"]
        let action: [String: Any] = ["id": "action", "title": "Action"]
        let field: [String: Any] = ["id": "field", "title": "Field", "value": "Value"]
        var mutations: [(before: [String: Any], after: [String: Any])] = []
        for (key, value) in [
            "instance": "probe-2", "kind": "search", "title": "Changed", "presented": true,
            "busy": true, "loading": true, "message": "Message", "error": "Error", "resetKey": "reset",
            "rowRadius": 12.0, "theme": "dark", "summary": "Summary", "palette": ["sidebar": [1.0, 2.0, 3.0, 255.0]],
            "sections": [["id": "section", "title": "Section"]], "primary": action, "leading": action,
            "pin": action, "menu": [action], "titleMenu": [action], "bottom": [action],
        ] as [String: Any] {
            var changed = base; changed[key] = value; mutations.append((base, changed))
        }
        for (key, value) in [
            "id": "action-2", "title": "Changed", "icon": "house", "path": "tag/child", "emoji": "📘",
            "badge": 2, "subtitle": "Subtitle", "imagePath": "image.png", "color": "red", "disabled": true,
            "destructive": true, "selected": true,
        ] as [String: Any] {
            var changedAction = action; changedAction[key] = value
            var before = base; before["primary"] = action
            var changed = base; changed["primary"] = changedAction; mutations.append((before, changed))
        }
        for (key, value) in ["id": "field-2", "title": "Changed", "value": "Typed", "kind": "multiline", "disabled": true] as [String: Any] {
            var changedField = field; changedField[key] = value
            var before = base; before["sections"] = [["id": "section", "fields": [field]]]
            var changed = base; changed["sections"] = [["id": "section", "fields": [changedField]]]; mutations.append((before, changed))
        }
        for (key, value) in ["id": "section-2", "title": "Changed", "message": "Message", "actions": [action], "fields": [field]] as [String: Any] {
            var section: [String: Any] = ["id": "section"]; section[key] = value
            var before = base; before["sections"] = [["id": "section"]]
            var changed = base; changed["sections"] = [section]; mutations.append((before, changed))
        }
        // Each optional field is compared against the same surface with that field absent,
        // so a missing Equatable field cannot hide behind another changed property.
        for (before, changed) in mutations {
            await update(host, before)
            let previous = notifications
            await update(host, changed)
            precondition(notifications == previous + 1, "Changed bridge field did not publish")
            await update(host, changed)
            precondition(notifications == previous + 1, "Identical bridge field replay published")
        }

        await update(host, base)
        var distinctID = base; distinctID["id"] = "another"
        let previousForID = notifications
        await update(host, distinctID)
        precondition(host.nativeSurfaces["another"] != nil && notifications == previousForID)
        host.nativeSearchPosition["probe-1"] = "saved"
        let previous = notifications
        await update(host, ["id": "probe", "instance": "stale", "remove": true])
        precondition(notifications == previous && host.nativeSearchPosition["probe-1"] == "saved")
        var replacement = base; replacement["instance"] = "probe-2"
        await update(host, replacement)
        precondition(host.nativeSurfaceStore.state(for: "probe") === slot && slot.surface?.instance == "probe-2")
        await update(host, ["id": "probe", "instance": "probe-1", "remove": true])
        precondition(slot.surface?.instance == "probe-2")
        host.nativeSearchPosition["probe-2"] = "latest"
        await update(host, ["id": "probe", "instance": "probe-2", "remove": true])
        precondition(slot.surface == nil && host.nativeSearchPosition["probe-2"] == nil)
        await update(host, base)
        host.nativeSurfaceStore.removeAll()
        host.nativeSearchPosition.removeAll()
        precondition(host.nativeSurfaces.isEmpty && slot.surface == nil && host.nativeSearchPosition.isEmpty)
        precondition(host.nativeSurfaceStore.state(for: "probe") === slot)
        await update(host, base)
        precondition(slot.surface?.instance == "probe-1")

        var pickerNotifications = 0
        let pickerSubscription = host.objectWillChange.sink { pickerNotifications += 1 }
        host.showPicker = true
        host.finishPicker(.failure(CocoaError(.userCancelled)))
        precondition(pickerNotifications == 2 && !host.showPicker, "Host picker observation was lost")
        withExtendedLifetime([subscription, pickerSubscription]) {}
        return mutations.count
    }

    private static func verifyPresentation() async {
        let host = NativeHost(previewSurfaces: [:])
        let state = host.nativeSurfaceStore.presentation
        let appearance = host.nativeSurfaceStore.appearance
        let chrome: [String: Any] = ["id": "chrome", "instance": "chrome-1", "kind": "chrome", "title": "Home", "leading": ["id": "navigation", "title": "Navigation"]]
        await update(host, chrome)
        precondition(state.value.canOpenNavigation && !state.value.navigationOpen)
        var editor: [String: Any] = ["id": "tag-editor", "instance": "editor-1", "kind": "web-dialog", "title": "编辑标签", "presented": true]
        await update(host, editor)
        precondition(state.value.webDialogOpen && !state.value.canOpenNavigation && state.value.sheet == nil)
        editor["presented"] = false
        await update(host, editor)
        precondition(!state.value.webDialogOpen && state.value.canOpenNavigation)
        var filters: [String: Any] = ["id": "collection-filters", "instance": "filters-1", "kind": "list", "title": "筛选笔记", "presented": true]
        await update(host, filters)
        precondition(state.value.sheet?.id == "collection-filters" && !state.value.webDialogOpen && !state.value.canOpenNavigation)
        filters["presented"] = false
        await update(host, filters)
        precondition(state.value.sheet == nil && state.value.canOpenNavigation)
        var themed = chrome; themed["theme"] = "dark"; themed["palette"] = ["sidebar": [1.0, 2.0, 3.0, 255.0]]
        await update(host, themed)
        precondition(appearance.value.theme == "dark" && appearance.value.palette?["sidebar"] == [1, 2, 3, 255])
        await update(host, ["id": "navigation", "instance": "nav-1", "kind": "list", "title": "Navigation", "presented": true])
        precondition(state.value.navigationOpen && state.value.canOpenNavigation)
        var search: [String: Any] = ["id": "search", "instance": "search-1", "kind": "search", "title": "Search", "presented": true]
        await update(host, search)
        precondition(!state.value.canOpenNavigation && state.value.search?.instance == "search-1")
        let searchPresentation = state.value
        search["title"] = "Results"; search["loading"] = true
        await update(host, search)
        precondition(state.value == searchPresentation, "Search content invalidated the presentation projection")
        search["instance"] = "search-2"
        await update(host, search)
        precondition(state.value.search?.instance == "search-2")
        search["presented"] = false
        await update(host, search)
        precondition(state.value.search == nil && state.value.canOpenNavigation)

        var capture: [String: Any] = ["id": "capture", "instance": "capture-1", "kind": "capture", "title": "Capture", "presented": true, "busy": true, "summary": "Draft"]
        await update(host, capture)
        precondition(state.value.capture?.instance == "capture-1" && state.value.captureBusy == true && state.value.captureSummary == "Draft")
        capture["busy"] = false; capture["summary"] = "Saved"
        await update(host, capture)
        precondition(state.value.captureBusy == false && state.value.captureSummary == "Saved")
        await update(host, ["id": "z-sheet", "instance": "z-1", "kind": "form", "title": "Z", "presented": true])
        await update(host, ["id": "a-sheet", "instance": "a-1", "kind": "form", "title": "A", "presented": true])
        precondition(state.value.sheet?.id == "a-sheet", "Sheet selection order changed")
        let sheetPresentation = state.value
        await update(host, ["id": "a-sheet", "instance": "a-1", "kind": "form", "title": "Changed", "presented": true])
        precondition(state.value == sheetPresentation, "Sheet content invalidated the presentation projection")
        await update(host, ["id": "a-sheet", "instance": "a-2", "kind": "form", "title": "Changed", "presented": true])
        precondition(state.value.sheet?.instance == "a-2")
        var alert: [String: Any] = ["id": "alert", "instance": "alert-1", "kind": "alert", "title": "Warning", "presented": true]
        await update(host, alert)
        alert["message"] = "Changed warning"
        await update(host, alert)
        precondition(state.value.alert?.message == "Changed warning")
        host.nativeSurfaceStore.removeAll()
        host.nativeSearchPosition.removeAll()
        precondition(state.value == NativeSurfacePresentation([:]) && appearance.value == NativeSurfaceAppearance(nil))
    }

    private static func verifyNativeInputAcknowledgement() async -> Int? {
        print("NATIVE_SURFACE_PROBE_STAGE window-wait-start")
        var root: UIViewController?
        guard await waitForUI("probe window", until: {
            root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
            return root?.view.window?.windowScene?.activationState == .foregroundActive
        }), let root else { return nil }
        print("NATIVE_SURFACE_PROBE_STAGE window-ready")
        for event in ["return", "end-editing", "pending-edit"] {
            print("NATIVE_SURFACE_PROBE_STAGE ui-case-start event=\(event)")
            let host = NativeHost(previewSurfaces: [:])
            func model(_ value: String, title: String = "Tag query") -> [String: Any] {
                ["id": "search", "instance": "input-\(event)", "kind": "search", "title": "Search", "presented": true,
                 "resetKey": "unchanged-reset", "sections": [["id": "query", "fields": [["id": "tag-query", "title": title, "value": value]]]]]
            }
            await update(host, model("A"))
            // This production search branch and the capture tag popover share the
            // actual NativeSearchInput coordinator and NativeDesignedPanel binding.
            let controller = UIHostingController(rootView: NativeDesignedPanel(host: host, id: "search", instance: "input-\(event)"))
            root.addChild(controller)
            controller.view.frame = root.view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.view.addSubview(controller.view)
            controller.didMove(toParent: root)
            print("NATIVE_SURFACE_PROBE_STAGE ui-case-hosted event=\(event)")
            defer {
                print("NATIVE_SURFACE_PROBE_STAGE ui-case-cleanup-start event=\(event)")
                controller.view.endEditing(true)
                controller.willMove(toParent: nil)
                controller.view.removeFromSuperview()
                controller.removeFromParent()
                print("NATIVE_SURFACE_PROBE_STAGE ui-case-cleanup-complete event=\(event)")
            }
            var field: UITextField?
            guard await waitForUI("\(event) initial field", until: {
                controller.view.layoutIfNeeded()
                field = textField(in: controller.view)
                guard let field, field.window?.isKeyWindow == true, field.text == "A" else { return false }
                // Start each delegate interaction with an active input, as after a user tap.
                // The interactive search preview checks automatic focus separately.
                if !field.isFirstResponder { field.becomeFirstResponder() }
                return field.isFirstResponder
            }) else {
                print("NATIVE_INPUT_INTERACTION_ACTUAL event=\(event) text=\(field?.text ?? "nil") focused=\(field?.isFirstResponder == true) keyWindow=\(field?.window?.isKeyWindow == true)")
                return nil
            }
            guard let field, let delegate = field.delegate else { return nil }
            print("NATIVE_SURFACE_PROBE_STAGE ui-case-ready event=\(event)")

            print("NATIVE_SURFACE_PROBE_STAGE ui-case-action-start event=\(event)")
            if event == "pending-edit" {
                field.text = "B"
                field.sendActions(for: .editingChanged)
            } else if event == "return" {
                guard delegate.textFieldShouldReturn?(field) != nil else { return nil }
            } else {
                delegate.textFieldDidEndEditing?(field)
            }
            print("NATIVE_SURFACE_PROBE_STAGE ui-case-action-complete event=\(event)")
            await update(host, ["id": "navigation", "instance": "nav-\(event)", "kind": "list", "title": "Unrelated update", "presented": false])
            print("NATIVE_SURFACE_PROBE_STAGE navigation-update-complete event=\(event)")
            if event == "pending-edit" {
                // A changed placeholder proves the SwiftUI update reached the real
                // UIKit field; checking B immediately after assigning it would not.
                await update(host, model("A", title: "Unacknowledged A"))
                print("NATIVE_SURFACE_PROBE_STAGE old-echo-update-complete event=\(event)")
                guard await waitForUI("pending value survives unrelated update and old echo", until: {
                    controller.view.layoutIfNeeded()
                    return field.placeholder == "Unacknowledged A" && field.text == "B"
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE pending-value-preserved event=\(event)")
                await update(host, model("B", title: "Acknowledged B"))
                print("NATIVE_SURFACE_PROBE_STAGE acknowledgement-update-complete event=\(event)")
                guard await waitForUI("native input acknowledgement", until: {
                    controller.view.layoutIfNeeded()
                    return field.placeholder == "Acknowledged B" && field.text == "B"
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE acknowledgement-visible event=\(event)")
                await update(host, model("C", title: "External C"))
                print("NATIVE_SURFACE_PROBE_STAGE external-update-complete event=\(event)")
                guard await waitForUI("acknowledgement releases the native override", until: {
                    controller.view.layoutIfNeeded()
                    return field.placeholder == "External C" && field.text == "C"
                }) else { return nil }
            } else {
                await update(host, model("", title: "Cleared query"))
                print("NATIVE_SURFACE_PROBE_STAGE clear-query-update-complete event=\(event)")
                guard await waitForUI("\(event) unchanged input accepts same-instance reset", until: {
                    controller.view.layoutIfNeeded()
                    return field.placeholder == "Cleared query" && field.text == ""
                }) else {
                    print("NATIVE_INPUT_INTERACTION_ACTUAL event=\(event) text=\(field.text ?? "nil") placeholder=\(field.placeholder ?? "nil")")
                    return nil
                }
            }
            print("NATIVE_INPUT_INTERACTION_PASSED \(event)")
        }
        return 3
    }

    private static func verifyPreviewGuardsAndCancellation() async -> Int {
        print("NATIVE_SURFACE_PROBE_STAGE preview-guards-start")
        var surface = NativeSurface(id: "guard", instance: "guard-1", kind: "search", title: "Guards", presented: true,
            sections: [NativeSection(id: "controls", actions: [NativeAction(id: "enabled", title: "Enabled"), NativeAction(id: "disabled", title: "Disabled", disabled: true)],
                fields: [NativeField(id: "field", title: "Field", value: ""), NativeField(id: "disabled-field", title: "Disabled", value: "", disabled: true)])])
        let host = NativeHost(previewSurfaces: [surface.id: surface])
        var actions: [String] = []
        host.previewAction = { _, action, _ in actions.append(action) }
        host.nativeAction(surface, "unknown")
        host.nativeAction(surface, "unknown-field", value: "A")
        host.nativeAction(surface, "disabled")
        host.nativeAction(surface, "disabled-field", value: "A")
        host.nativeAction(NativeSurface(id: "guard", instance: "stale", kind: "search", title: "Stale"), "close")
        host.nativeAction(NativeSurface(id: "missing", instance: "missing", kind: "search", title: "Missing"), "close")
        surface.presented = false; host.nativeSurfaceStore.update(surface)
        host.nativeAction(surface, "enabled")
        host.nativeAction(surface, "field", value: "A")
        precondition(actions.isEmpty, "Preview callback bypassed a production nativeAction guard")
        host.nativeAction(surface, "close")
        surface.presented = true; host.nativeSurfaceStore.update(surface)
        host.nativeAction(surface, "field", value: "中文")
        host.nativeAction(surface, "enabled")
        precondition(actions == ["close", "field", "enabled"], "Valid preview actions did not reach the guarded feedback path")

        let capture = NativeSurfacePreviewModel(kind: .capture, scenario: .populated)
        capture.host.nativeAction(capture.surface, "record")
        let beforeReset = capture.pendingWork
        capture.select(.defaultState)
        await beforeReset?.value
        precondition(capture.surface.presented == true && capture.surface.busy == false && capture.surface.primary?.disabled == true,
                     "A pending save overwrote the reset preview")
        capture.select(.populated)
        capture.host.nativeAction(capture.surface, "record")
        let beforeDispose = capture.pendingWork, frozen = capture.surface, feedback = capture.feedback
        capture.dispose()
        await beforeDispose?.value
        precondition(capture.surface == frozen && capture.feedback == feedback, "Disposed preview received a stale save completion")
        capture.select(.populated)
        capture.host.nativeAction(capture.surface, "record")
        let beforeReopen = capture.pendingWork
        capture.reopen()
        let reopened = capture.surface
        await beforeReopen?.value
        precondition(capture.surface == reopened && capture.surface.presented == true && capture.surface.busy == false,
                     "Pending save closed the reopened preview")
        capture.host.nativeAction(capture.surface, "tag-query", value: "新标签")
        capture.host.nativeAction(capture.surface, "new-tag")
        capture.host.nativeAction(capture.surface, "tag-query", value: "新标签")
        let beforeDuplicate = capture.acceptedActions
        capture.host.nativeAction(capture.surface, "new-tag")
        precondition(capture.acceptedActions == beforeDuplicate && capture.surface.sections?.first(where: { $0.id == "selected-tags" })?.actions?.filter { $0.title == "新标签" }.count == 1,
                     "The preview offered duplicate new-tag actions")

        let search = NativeSurfacePreviewModel(kind: .search)
        search.host.nativeAction(search.surface, "query", value: "产品")
        let beforeSearchReset = search.pendingWork
        search.select(.recent)
        await beforeSearchReset?.value
        precondition(search.surface.loading == false && search.surface.sections?.first?.fields?.first?.value == "",
                     "Cancelled search overwrote the current scenario")
        search.select(.errorRetry)
        let beforeErrorNavigation = search.acceptedActions, searchError = search.surface.error
        search.host.nativeAction(search.surface, "down")
        precondition(search.acceptedActions == beforeErrorNavigation && search.surface.error == searchError,
                     "ErrorRetry exposed keyboard result navigation without displayed results")
        precondition(host.isPreview && capture.host.previewAssets["unknown.png"] == nil)
        precondition(capture.host.previewAssets["preview-note.png"].flatMap { UIImage(data: $0) }?.size == CGSize(width: 128, height: 96))
        print("NATIVE_SURFACE_PROBE_STAGE preview-guards-complete count=15")
        return 15
    }

    private static func verifyInteractivePreviews() async -> (Int, Int)? {
        var keystrokes = 0
        guard let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return nil }
        for kind in [NativeSurfacePreviewModel.Kind.search, .capture] {
            print("NATIVE_SURFACE_PROBE_STAGE preview-ui-start kind=\(kind.rawValue)")
            let model = NativeSurfacePreviewModel(kind: kind, scenario: kind == .search ? .results : .defaultState)
            let controller = UIHostingController(rootView: NativeSurfacePreviewCanvas(model: model, showControls: false))
            root.addChild(controller); controller.view.frame = root.view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            root.view.addSubview(controller.view); controller.didMove(toParent: root)
            defer {
                print("NATIVE_SURFACE_PROBE_STAGE preview-ui-cleanup-start kind=\(kind.rawValue)")
                controller.view.endEditing(true); controller.willMove(toParent: nil)
                controller.view.removeFromSuperview(); controller.removeFromParent(); model.dispose()
                print("NATIVE_SURFACE_PROBE_STAGE preview-ui-cleanup-complete kind=\(kind.rawValue)")
            }
            if kind == .search {
                var field: UITextField?
                guard await waitForUI("preview search field ready", until: {
                    controller.view.layoutIfNeeded(); field = textField(in: controller.view)
                    return field?.text == "产品" && field?.isFirstResponder == true
                }), let field, let delegate = field.delegate else { return nil }
                field.text = "侧栏"; field.sendActions(for: .editingChanged)
                await model.pendingWork?.value
                guard await waitForUI("preview search setter acknowledgement", until: {
                    field.text == "侧栏" && model.surface.sections?.first?.fields?.first?.value == "侧栏" && model.surface.loading == false
                }) else { return nil }
                guard delegate.textFieldShouldClear?(field) == true else { return nil }
                await model.pendingWork?.value
                guard await waitForUI("preview search clear acknowledgement", until: {
                    field.text == "" && model.surface.sections?.first?.fields?.first?.value == ""
                }) else { return nil }
                guard let down = field.keyCommands?.last(where: { $0.input == UIKeyCommand.inputDownArrow }), let action = down.action else { return nil }
                _ = UIApplication.shared.sendAction(action, to: field, from: down, for: nil)
                guard await waitForUI("preview second result selected", until: {
                    model.surface.sections?.flatMap { $0.actions ?? [] }.first(where: { $0.selected == true })?.id == "note:plan"
                }) else { return nil }
                guard delegate.textFieldShouldReturn?(field) != nil else { return nil }
                guard await waitForUI("preview selected note closes actual overlay", until: {
                    model.surface.presented == false && textField(in: controller.view) == nil && model.feedback.contains("产品计划与标签整理")
                }) else {
                    print("NATIVE_PREVIEW_CLOSE_ACTUAL presented=\(model.surface.presented ?? false) field=\(textField(in: controller.view)?.text ?? "nil") feedback=\(model.feedback)")
                    return nil
                }
                model.reopen()
                guard await waitForUI("preview search reopens", until: { textField(in: controller.view)?.text == "" }) else { return nil }
                model.select(.errorRetry)
                model.host.nativeAction(model.surface, "retry")
                await model.pendingWork?.value
                guard await waitForUI("preview search retry reaches actual field", until: {
                    model.surface.error == nil && textField(in: controller.view)?.text == "产品"
                }) else { return nil }
                model.select(.pagination)
                precondition(model.surface.sections?.first(where: { $0.id == "results" })?.actions?.count == 1)
                model.host.nativeAction(model.surface, "more")
                await model.pendingWork?.value
                precondition(model.surface.sections?.first(where: { $0.id == "results" })?.actions?.count == 2)
                model.select(.empty)
                guard await waitForUI("preview empty query reaches actual field", until: {
                    textField(in: controller.view)?.text == "未匹配的词" && model.surface.message == "没有找到相关笔记"
                }) else {
                    print("NATIVE_PREVIEW_EMPTY_ACTUAL text=\(textField(in: controller.view)?.text ?? "nil") message=\(model.surface.message ?? "nil")")
                    return nil
                }
            } else {
                var editor: UITextView?
                guard await waitForUI("preview capture editor ready", until: {
                    controller.view.layoutIfNeeded(); editor = textView(in: controller.view)
                    return editor?.isFirstResponder == true && editor?.text.isEmpty == true
                }), let editor, let delegate = editor.delegate else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE capture-editor-ready")
                var expected = ""
                for character in "preview" {
                    expected.append(character)
                    editor.insertText(String(character))
                    var stableChecks = 0
                    guard await waitForUI("capture insertText \(expected)", until: {
                        controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
                        let matches = editor.text == expected && model.surface.sections?.first?.fields?.first?.value == expected
                            && editor.selectedRange == NSRange(location: expected.utf16.count, length: 0)
                        // Recheck after another main-loop poll; the synchronous setter's
                        // immediate value alone does not prove the SwiftUI ACK settled.
                        stableChecks = matches ? stableChecks + 1 : 0
                        return stableChecks >= 2
                    }) else {
                        print("NATIVE_PREVIEW_KEY_INPUT_FAILED expected=\(expected) actual=\(editor.text ?? "nil") ack=\(model.surface.sections?.first?.fields?.first?.value ?? "nil") selection=\(editor.selectedRange)")
                        return nil
                    }
                    keystrokes += 1
                    print("NATIVE_PREVIEW_KEY_INPUT_PASSED text=\(expected) selection=\(editor.selectedRange.location)")
                }
                print("NATIVE_SURFACE_PROBE_STAGE capture-setter-start")
                editor.text = "中文记录"; delegate.textViewDidChange?(editor)
                print("NATIVE_SURFACE_PROBE_STAGE capture-setter-sent")
                guard await waitForUI("preview capture setter acknowledgement", until: {
                    model.surface.sections?.first?.fields?.first?.value == "中文记录" && model.surface.primary?.disabled == false
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE capture-setter-acknowledged")
                model.host.nativeAction(model.surface, "tag-query", value: "预览标签")
                print("NATIVE_SURFACE_PROBE_STAGE capture-tag-query-sent")
                model.host.nativeAction(model.surface, "new-tag")
                print("NATIVE_SURFACE_PROBE_STAGE capture-new-tag-sent")
                model.host.nativeAction(model.surface, "image")
                print("NATIVE_SURFACE_PROBE_STAGE capture-image-sent")
                precondition(model.surface.sections?.first(where: { $0.id == "selected-tags" })?.actions?.first?.title == "预览标签")
                precondition(model.surface.sections?.first(where: { $0.id == "images" })?.actions?.count == 2)
                model.failNextSave = true
                model.host.nativeAction(model.surface, "record")
                print("NATIVE_SURFACE_PROBE_STAGE capture-failed-save-start")
                model.host.nativeAction(model.surface, "close")
                precondition(model.surface.presented == true && model.surface.busy == true)
                await model.pendingWork?.value
                print("NATIVE_SURFACE_PROBE_STAGE capture-failed-save-complete")
                guard await waitForUI("preview failed save preserves capture and enables actual editor", until: {
                    model.surface.error != nil && editor.text == "中文记录" && editor.isEditable
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE capture-failed-save-preserved")
                let oldReset = model.surface.resetKey
                model.host.nativeAction(model.surface, "record")
                print("NATIVE_SURFACE_PROBE_STAGE capture-retry-save-start")
                await model.pendingWork?.value
                print("NATIVE_SURFACE_PROBE_STAGE capture-retry-save-complete")
                guard await waitForUI("preview successful save closes actual overlay", until: {
                    model.surface.presented == false && textView(in: controller.view) == nil && model.feedback == "记录成功（仅预览）"
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE capture-retry-save-closed")
                precondition(model.surface.resetKey != oldReset)
                model.reopen()
                print("NATIVE_SURFACE_PROBE_STAGE capture-reopen-sent")
                guard await waitForUI("preview success resets actual editor", until: {
                    textView(in: controller.view)?.text.isEmpty == true && model.surface.primary?.disabled == true
                }) else { return nil }
                print("NATIVE_SURFACE_PROBE_STAGE capture-reopen-empty")
            }
            print("NATIVE_SURFACE_PROBE_STAGE preview-ui-complete kind=\(kind.rawValue)")
        }
        return (2, keystrokes)
    }

    private static func verifyChromePreviews() async -> Int? {
        var checks = 0
        let model = NativeMainChromePreviewModel()
        precondition(model.surface.titleMenu?.first(where: { $0.selected == true })?.id == "list")
        model.host.nativeAction(model.surface, "cards")
        precondition(model.layout == "cards" && model.host.layout == "cards"
                     && model.surface.titleMenu?.first(where: { $0.selected == true })?.id == "cards")
        let defaults = UserDefaults.standard
        let savedColumns = defaults.integer(forKey: "ios.collection.gridColumns")
        let savedAdaptive = defaults.bool(forKey: "ios.collection.adaptiveGridHeight")
        model.host.gridColumns = savedColumns == 1 ? 2 : 1
        model.host.adaptiveGridHeight = !savedAdaptive
        precondition(defaults.integer(forKey: "ios.collection.gridColumns") == savedColumns
                     && defaults.bool(forKey: "ios.collection.adaptiveGridHeight") == savedAdaptive)
        checks += 1
        model.openNote()
        precondition(model.isDetail && model.surface.leading?.id == "back" && model.surface.titleMenu == nil && model.layout == "cards")
        checks += 1
        model.host.nativeAction(model.surface, "pin")
        precondition(model.isPinned && model.surface.pin?.title == "取消固定")
        model.host.nativeAction(model.surface, "pin")
        precondition(!model.isPinned && model.surface.pin?.title == "固定到主页")
        checks += 1
        let detailActions = model.acceptedActions
        for action in ["vault", "drafts", "unknown"] { model.host.nativeAction(model.surface, action) }
        precondition(model.acceptedActions == detailActions, "Detail preview bypassed disabled/unknown native chrome actions")
        checks += 1
        model.host.nativeAction(model.surface, "back")
        precondition(!model.isDetail && model.surface.leading?.id == "navigation" && model.layout == "cards")
        checks += 1
        let beforeMenu = model.acceptedActions
        for action in ["refresh", "settings", "search", "capture", "new"] { model.host.nativeAction(model.surface, action) }
        precondition(model.acceptedActions == beforeMenu + 5 && !model.isDetail && model.surface.pin == nil && model.surface.menu?.contains(where: { $0.id == "delete" }) == false,
                     "A callback-only preview menu action fabricated an unsaved editor state")
        checks += 1
        let stale = model.surface
        model.select(.busy)
        let beforeBlocked = model.acceptedActions
        model.host.nativeAction(stale, "pin")
        for action in ["pin", "new", "refresh", "vault", "drafts", "delete"] { model.host.nativeAction(model.surface, action) }
        precondition(model.acceptedActions == beforeBlocked && model.surface.busy == true, "Busy/stale preview actions reached the callback")
        checks += 1
        model.host.nativeAction(model.surface, "back")
        precondition(!model.isDetail && model.surface.busy == false, "Busy preview changed the production back action contract")
        checks += 1

        guard let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return nil }
        // The default preview-host path must also remain isolated without injected content.
        for scenario in [NativeMainChromePreviewModel.Scenario.collection, .detail, .busy, nil] {
            let fixture = NativeMainChromePreviewModel(scenario: scenario ?? .collection)
            let view = scenario == nil ? AnyView(NativeChrome(host: fixture.host)) : AnyView(NativeMainChromePreviewCanvas(model: fixture, showControls: false))
            let controller = UIHostingController(rootView: view)
            root.addChild(controller); controller.view.frame = root.view.bounds
            root.view.addSubview(controller.view); controller.didMove(toParent: root)
            defer {
                controller.willMove(toParent: nil); controller.view.removeFromSuperview(); controller.removeFromParent()
            }
            guard await waitForUI("native chrome preview navigation", until: {
                controller.view.layoutIfNeeded()
                return containsView(UINavigationBar.self, in: controller.view)
            }) else { return nil }
            precondition(fixture.host.isPreview && !containsView(WKWebView.self, in: controller.view),
                         "Native chrome preview constructed the production WebView")
            checks += 1
        }
        print("NATIVE_SURFACE_PROBE_STAGE chrome-previews-complete count=\(checks)")
        return checks
    }

    private static func containsView<T: UIView>(_ type: T.Type, in view: UIView) -> Bool {
        view is T || view.subviews.contains { containsView(type, in: $0) }
    }

    private static func textView(in view: UIView) -> UITextView? {
        if let editor = view as? UITextView { return editor }
        return view.subviews.lazy.compactMap { textView(in: $0) }.first
    }

    private static func textField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField, field.accessibilityLabel == "搜索笔记" { return field }
        return view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    private static func waitForUI(_ description: String, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        // A busy main actor can resume the observer after the deadline even though
        // UIKit already applied the update. Sample once on waking before timing out.
        while !condition() {
            let now = ContinuousClock.now
            guard now < deadline else {
                print("NATIVE_INPUT_INTERACTION_FAILED \(description)")
                return false
            }
            do { try await Task.sleep(until: min(now + .milliseconds(10), deadline), clock: .continuous) }
            catch { return false }
        }
        return true
    }
    #endif
}
