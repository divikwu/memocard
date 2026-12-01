import MemoCardCore
import SwiftUI
import UniformTypeIdentifiers

enum LibraryPage: String {
    case home = "主页"
    case notes = "所有笔记"
    case tags = "标签"
    case calendar = "日历"
    case settings = "设置"
    case trash = "回收站"
    case drafts = "草稿"
}

enum IOSSearchScope: String, CaseIterable {
    case all = "全部"
    case notes = "笔记"
    case tags = "标签"

    var prompt: String {
        switch self {
        case .all: "搜索笔记或标签"
        case .notes: "搜索笔记"
        case .tags: "搜索标签"
        }
    }
}

enum IOSCollectionQuery: Hashable {
    case home(pinned: Bool)
    case notes(tags: [String], filter: String?)

    var parameters: [String: Any] {
        switch self {
        case .home(let pinned):
            return ["sort": pinned ? "pinnedAt" : "updatedAt"]
        case .notes(let tags, let filter):
            var params: [String: Any] = ["tags": tags, "tagMatch": "any", "exactTags": true]
            params["quickFilter"] = filter
            return params
        }
    }
}

@MainActor
final class IOSLibraryEditorRoute: Hashable {
    let noteID: String
    let showsImagePlaceholder: Bool
    let libraryChrome: NativeSurface?
    var session: IOSEditSession?

    init(noteID: String, showsImagePlaceholder: Bool, libraryChrome: NativeSurface?) {
        self.noteID = noteID
        self.showsImagePlaceholder = showsImagePlaceholder
        self.libraryChrome = libraryChrome
    }

    nonisolated static func == (lhs: IOSLibraryEditorRoute, rhs: IOSLibraryEditorRoute) -> Bool { lhs === rhs }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

@MainActor
final class NativeHost: ObservableObject {
    let nativeSurfaceStore = NativeSurfaceStore()
    var nativeSurfaces: [String: NativeSurface] { nativeSurfaceStore.values }
    var nativeSearchPosition: [String: String] = [:]
    var keyWindow: UIWindow? { UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first }
    #if DEBUG
        var isPreview = false
        var previewAssets: [String: Data] = [:]
        var previewAction: ((NativeSurface, String, String?) -> Void)?
        init(previewSurfaces: [String: NativeSurface]) {
            isPreview = true
            layoutDefaults = nil
            for item in previewSurfaces.values { nativeSurfaceStore.update(item) }
        }
    #endif

    @Published private(set) var vault: IOSVault?
    @Published var status: IOSStatus?
    private(set) var overflowPage: LibraryPage = .tags
    @Published var page: LibraryPage = .home
    private(set) var collectionResultVersion = 0
    @Published var result = IOSPage() {
        didSet { collectionResultVersion &+= 1 }
    }
    private(set) var resultQuery: IOSCollectionQuery?
    private var recentPages: [(query: IOSCollectionQuery, page: IOSPage)] = []
    @Published private var collectionSkeletonSince: ContinuousClock.Instant?
    var showCollectionSkeleton: Bool { collectionSkeletonSince != nil }

    private var homeScroll = IOSCollectionScrollPosition()
    private var notesScroll = IOSCollectionScrollPosition()
    var collectionScroll: IOSCollectionScrollPosition { page == .home ? homeScroll : notesScroll }
    var departingHeaderOffset: CGFloat {
        // Keep the outgoing header at its screen position when the other tab restores its scroll.
        let previous = page == .home ? notesScroll : homeScroll
        return collectionScroll.distanceFromTop - previous.distanceFromTop
    }

    var collectionQuery: IOSCollectionQuery? {
        switch page {
        case .home: .home(pinned: homePinned)
        case .notes: .notes(tags: selectedTags.sorted(), filter: quickFilter)
        default: nil
        }
    }

    var collectionMatchesSelection: Bool { resultQuery == collectionQuery }
    @Published var tags: [IOSTag] = []
    @Published var preferences = IOSTagPreferences()
    @Published var pins = IOSPins()
    @Published var homePinned = false
    @Published var groupTab = false
    @Published var selectedTags: [String] = []
    @Published var quickFilter: String?
    @Published private(set) var isOpeningVault = false
    @Published var busy = false
    @Published var loading = false
    @Published var problem: String?
    @Published var editor: IOSEditSession?
    @Published private(set) var libraryEditor: IOSLibraryEditorRoute?
    @Published var capture: IOSEditSession?
    @Published var overlay: String?
    @Published var showPicker = false
    private var creatingVault = false
    let pickerTypes: [UTType] = [.folder]
    @Published var appearance = IOSAppearance()
    private var layoutDefaults: UserDefaults? = .standard
    @Published var layout = UserDefaults.standard.string(forKey: "ios.collection.layout") ?? "cards"
    @Published var gridColumns = UserDefaults.standard.integer(forKey: "ios.collection.gridColumns") == 1 ? 1 : 2 {
        didSet { layoutDefaults?.set(gridColumns, forKey: "ios.collection.gridColumns") }
    }
    @Published var adaptiveGridHeight = UserDefaults.standard.bool(forKey: "ios.collection.adaptiveGridHeight") {
        didSet { layoutDefaults?.set(adaptiveGridHeight, forKey: "ios.collection.adaptiveGridHeight") }
    }
    @Published var revision = 0
    var tagChangeAttempts: [String: Set<String>] = [:]
    var changingTag = false
    var filterQuery = ""
    private(set) var searchScope = IOSSearchScope.all
    var searchQuery = ""
    var searchPage = IOSPage()
    var searchIndex = 0
    var searchLoading = false
    var searchError: String?
    private var editorTrail: [IOSEditSession] = []
    private var searchInstance: String?
    private var editRequest = UUID()
    var returnToSearch = false
    var returnToNavigation = false
    var overlayInstance = UUID().uuidString
    var pendingURL: URL?
    private var started = false
    private var listRequest = UUID()
    private var searchRequest = UUID()
    private var pendingSearch: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var allNotesWarmup: Task<IOSPage, Error>?
    private var homeIndexWrite: Task<Void, Never>?
    private var refreshID = UUID()
    var bookmarks: [IOSBookmark] {
        guard let data = UserDefaults.standard.data(forKey: "ios.vault.bookmarks") else { return [] }
        return (try? JSONDecoder().decode([IOSBookmark].self, from: data)) ?? []
    }
    init() { render() }

    func restoreBookmarkOnLaunch() {
        guard !started else { return }
        started = true
        guard let data = UserDefaults.standard.data(forKey: "vaultBookmark") else { return }
        let expected = UserDefaults.standard.string(forKey: "ios.vault.id")
        isOpeningVault = true
        let resolution = Task.detached(priority: .userInitiated) { try Self.resolveBookmark(data) }
        Task {
            let result = await resolution.result
            guard !busy, vault == nil else { return }
            await finishBookmarkRestore(result, expected: expected, useHomeIndex: true)
            if !busy { isOpeningVault = false }
        }
    }

    func restore(_ bookmark: Data, expected: String?) async {
        await finishBookmarkRestore(Result { try Self.resolveBookmark(bookmark) }, expected: expected, useHomeIndex: false)
    }

    private nonisolated static func resolveBookmark(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }

    private func finishBookmarkRestore(_ resolution: Result<(url: URL, stale: Bool), Error>,
                                       expected: String?, useHomeIndex: Bool) async {
        do {
            let (url, stale) = try resolution.get()
            try await connect(url, expected: expected, useHomeIndex: useHomeIndex && !stale)
        } catch { problem = "请重新选择笔记库文件夹。\n" + error.localizedDescription }
    }

    func pickVault(create: Bool = false) {
        creatingVault = create
        showPicker = true
    }

    func finishPicker(_ result: Result<URL, Error>) {
        showPicker = false
        switch result {
        case .success(let url):
            let create = creatingVault
            if overlay == "vault" { present(nil) }
            run { try await self.connect(url, expected: nil, create: create) }
        case .failure(let error): if (error as NSError).code != NSUserCancelledError { problem = error.localizedDescription }
        }
    }

    private func connect(_ url: URL, expected: String?, create: Bool = false, useHomeIndex: Bool = false) async throws {
        guard !busy else { return }
        busy = true
        isOpeningVault = true
        defer {
            isOpeningVault = false
            busy = false
            render()
        }
        if let editor { try await editor.flush() }
        if let capture { try await capture.protect() }
        let local = URL.applicationSupportDirectory.appending(path: "MemoCard", directoryHint: .isDirectory)
        let candidate = try IOSVault(url: url, local: local)
        try await candidate.core.open(url: url, create: create, binding: candidate.binding, expectedVaultID: expected)
        let scope = try? await candidate.core.homeIndexScope(expectedBinding: candidate.binding)
        candidate.homeIndexScope = scope
        var changedDuringOpen = false
        candidate.watch { [weak self, weak candidate] in
            Task { @MainActor in
                guard let self, let candidate else { return }
                if self.vault !== candidate { changedDuringOpen = true }
                else if candidate.startupReconciliation != nil { candidate.changedDuringStartupReconciliation = true }
                else { self.refresh(debounce: true) }
            }
        }
        if useHomeIndex, let expected, let scope,
           let index = await Task.detached(priority: .userInitiated, operation: {
               IOSHomeIndex.load(scope: scope, expectedVaultID: expected)
           }).value {
            resetLibraryViews()
            vault = candidate
            status = IOSStatus(vaultId: expected, vaultName: url.lastPathComponent, coverage: index.status.coverage)
            showRecentHomePage(IOSPage(notes: index.notes))
            revision += 1
            candidate.changedDuringStartupReconciliation = changedDuringOpen
            candidate.startHomeReconciliation()
            refresh()
            deliverPendingURL()
            return
        }
        let info: IOSStatus = try await candidate.read("getStatus")
        let details = try await candidate.directoryDetails()
        let firstPage = try await candidate.notePage(["sort": "updatedAt"])
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        var entries = bookmarks.filter { $0.id != info.vaultId }
        entries.append(IOSBookmark(id: info.vaultId, name: info.vaultName, data: data))
        UserDefaults.standard.set(try JSONEncoder().encode(entries), forKey: "ios.vault.bookmarks")
        UserDefaults.standard.set(data, forKey: "vaultBookmark")
        UserDefaults.standard.set(info.vaultId, forKey: "ios.vault.id")
        resetLibraryViews()
        vault = candidate
        status = info
        tags = details.tags
        preferences = details.preferences
        pins = details.pins
        showRecentHomePage(firstPage)
        revision += 1
        warmAllNotes(in: candidate)
        persistHomeIndex(in: candidate, status: info, page: firstPage)
        if changedDuringOpen { refresh(debounce: true) }
        try await restorePendingCapture(in: candidate)
        deliverPendingURL()
    }

    private func restorePendingCapture(in candidate: IOSVault) async throws {
        if let draftKey = UserDefaults.standard.string(forKey: captureKey) {
            let recovered = try await candidate.object("getDrafts")
            guard vault === candidate, capture == nil else { return }
            if let draft = (recovered["drafts"] as? [[String: Any]])?.first(where: { $0["draftKey"] as? String == draftKey }) {
                capture = IOSEditSession(vault: candidate, draft: draft, autoCommit: false, resumingCapture: true)
            }
        }
    }

    func removeBookmark(_ id: String) async throws {
        let entries = bookmarks
        guard !busy, let entry = entries.first(where: { $0.id == id }) else { return }
        busy = true
        defer { busy = false; render() }
        let active = status?.vaultId == id
        if active {
            try await editor?.flush()
            try await capture?.protect()
        }
        let remaining = try JSONEncoder().encode(entries.filter { $0.id != id })
        let defaults = UserDefaults.standard
        if active || defaults.string(forKey: "ios.vault.id") == id || defaults.data(forKey: "vaultBookmark") == entry.data {
            defaults.removeObject(forKey: "vaultBookmark")
            defaults.removeObject(forKey: "ios.vault.id")
        }
        defaults.set(remaining, forKey: "ios.vault.bookmarks")
        if active {
            let previous = vault
            vault = nil
            status = nil
            resetLibraryViews()
            await previous?.core.close()
        }
    }

    private func resetLibraryViews() {
        refreshTask?.cancel()
        homeIndexWrite?.cancel()
        allNotesWarmup?.cancel()
        allNotesWarmup = nil
        vault?.startupReconciliation?.cancel()
        pendingSearch?.cancel()
        listRequest = UUID()
        resultQuery = nil
        homeScroll = IOSCollectionScrollPosition()
        notesScroll = IOSCollectionScrollPosition()
        recentPages.removeAll()
        collectionSkeletonSince = nil
        editRequest = UUID()
        loading = false
        editorTrail = []
        editor = nil
        libraryEditor = nil
        capture = nil
        overlay = nil
        returnToNavigation = false
        returnToSearch = false
        nativeSearchPosition.removeAll()
        searchInstance = nil
        selectedTags = []
        quickFilter = nil
        result = IOSPage()
        searchPage = IOSPage()
        searchQuery = ""
        searchError = nil
        searchIndex = 0
        searchLoading = false
        tags = []
        preferences = IOSTagPreferences()
        pins = IOSPins()
        tagChangeAttempts = [:]
        groupTab = false
        homePinned = false
        page = .home
        problem = nil
    }

    func refresh(debounce: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task {
            if debounce { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            await refreshData()
        }
    }

    func refreshData() async {
        guard let vault else { return }
        let request = UUID()
        refreshID = request
        let startup = vault.startupReconciliation
        defer {
            if startup != nil, self.vault === vault, refreshID == request, !Task.isCancelled {
                vault.startupReconciliation = nil
                if vault.changedDuringStartupReconciliation {
                    vault.changedDuringStartupReconciliation = false
                    refresh(debounce: true)
                }
            }
        }
        do {
            var reconciled: IOSStatus?
            if let startup {
                do { reconciled = try await startup.value }
                catch {
                    guard self.vault === vault, refreshID == request, !Task.isCancelled else { return }
                    vault.startupReconciliation = nil
                }
            }
            guard self.vault === vault, refreshID == request, !Task.isCancelled else { return }
            let info: IOSStatus
            if let reconciled { info = reconciled }
            else {
                await vault.core.invalidateSnapshot()
                info = try await vault.read("getStatus")
            }
            let details = try await vault.directoryDetails()
            let firstPage = try await vault.notePage(IOSCollectionQuery.home(pinned: false).parameters)
            guard self.vault === vault, refreshID == request, !Task.isCancelled else { return }
            status = info
            tags = details.tags
            preferences = details.preferences
            pins = details.pins
            revision += 1
            allNotesWarmup?.cancel()
            allNotesWarmup = nil
            // Startup collection reads already wait for this reconciliation.
            let reuseStartupPages = reconciled != nil && !vault.changedDuringStartupReconciliation
            if !reuseStartupPages { recentPages.removeAll() }
            if collectionQuery == .home(pinned: false) { showRecentHomePage(firstPage) }
            else {
                rememberPage(firstPage, for: .home(pinned: false))
                if !reuseStartupPages || (!collectionMatchesSelection && !loading) {
                    await loadNotes()
                }
            }
            guard self.vault === vault, refreshID == request, !Task.isCancelled else { return }
            warmAllNotes(in: vault)
            persistHomeIndex(in: vault, status: info, page: firstPage)
            if startup != nil { try await restorePendingCapture(in: vault) }
            if overlay == "search" { await loadSearch() }
            render()
        } catch {
            if self.vault === vault && refreshID == request && !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func showRecentHomePage(_ page: IOSPage) {
        let query = IOSCollectionQuery.home(pinned: false)
        homeScroll.select(query)
        listRequest = UUID()
        loading = false
        collectionSkeletonSince = nil
        rememberPage(page, for: query)
        resultQuery = query
        result = page
    }

    private func persistHomeIndex(in candidate: IOSVault, status: IOSStatus, page: IOSPage) {
        guard let scope = candidate.homeIndexScope else { return }
        homeIndexWrite?.cancel()
        let url = IOSHomeIndex.location(scope: scope)
        guard status.coverage.complete else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        homeIndexWrite = Task(priority: .utility) { [weak self, weak candidate] in
            let data = await Task.detached(priority: .utility) {
                IOSHomeIndex.encode(scope: scope, status: status, page: page)
            }.value
            guard let candidate, self?.vault === candidate, !Task.isCancelled, let data else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
    private func warmAllNotes(in vault: IOSVault) {
        let query = IOSCollectionQuery.notes(tags: [], filter: nil)
        guard collectionQuery != query, !recentPages.contains(where: { $0.query == query }) else { return }
        let generation = revision
        allNotesWarmup = Task(priority: .utility) {
            defer {
                if self.vault === vault && revision == generation { allNotesWarmup = nil }
            }
            let page = try await vault.notePage(query.parameters)
            try Task.checkCancellation()
            if self.vault === vault && revision == generation {
                rememberPage(page, for: query)
                if layout != "list" {
                    Task(priority: .utility) {
                        for note in page.notes.prefix(3 * gridColumns) {
                            guard self.vault === vault, revision == generation else { return }
                            if let cover = note.indexedCardContent?.images.first {
                                _ = await vault.cardImage(path: note.relativePath, target: cover, revision: generation, priority: .utility)
                            }
                        }
                    }
                }
            }
            return page
        }
    }

    private func rememberPage(_ page: IOSPage, for query: IOSCollectionQuery) {
        recentPages.removeAll { $0.query == query }
        recentPages.append((query, page))
        if recentPages.count > 8 { recentPages.removeFirst() }
    }

    func removeDeletedNoteFromLists(_ id: String) {
        allNotesWarmup?.cancel()
        allNotesWarmup = nil
        listRequest = UUID()
        loading = false
        collectionSkeletonSince = nil
        recentPages.removeAll()
        result.notes.removeAll { $0.id == id }
        searchPage.notes.removeAll { $0.id == id }
    }

    func reloadCollectionSelection(keepingResults: Bool = false) {
        let selection = UUID()
        listRequest = selection
        collectionSkeletonSince = nil
        if let query = collectionQuery, vault != nil {
            collectionScroll.select(query)
            if let cached = recentPages.first(where: { $0.query == query }) {
                resultQuery = query
                result = cached.page
                loading = false
                render()
                return
            }
            if !keepingResults {
                resultQuery = nil
                result = IOSPage()
            }
            loading = true
            Task {
                guard listRequest == selection else { return }
                await loadNotes()
            }
        } else {
            loading = false
        }
        render()
    }

    func loadNotes(more: Bool = false) async {
        guard let vault, let query = collectionQuery else { return }
        var params = query.parameters
        if more {
            guard !loading, resultQuery == query, let cursor = result.nextCursor else { return }
            params["cursor"] = cursor
        }
        let request = UUID()
        listRequest = request
        loading = true
        let skeletonDelay = resultQuery == query || !result.notes.isEmpty ? nil : Task {
            try await Task.sleep(for: .milliseconds(200))
            if listRequest == request, collectionQuery == query, collectionSkeletonSince == nil {
                collectionSkeletonSince = .now
            }
        }
        defer {
            skeletonDelay?.cancel()
            if listRequest == request {
                loading = false
                collectionSkeletonSince = nil
            }
        }
        do {
            var next: IOSPage
            if !more, query == .notes(tags: [], filter: nil), let warmup = allNotesWarmup {
                next = try await warmup.value
            } else {
                next = try await vault.notePage(params)
            }
            skeletonDelay?.cancel()
            if listRequest == request, let shownAt = collectionSkeletonSince {
                try await Task.sleep(until: shownAt.advanced(by: .milliseconds(180)), clock: .continuous)
            }
            try Task.checkCancellation()
            guard self.vault === vault, request == listRequest, collectionQuery == query else { return }
            if more { next.notes = result.notes + next.notes }
            rememberPage(next, for: query)
            resultQuery = query
            result = next
            render()
        } catch is CancellationError {
            return
        } catch let e as VaultError where more && e.code == "STALE_CURSOR" {
            if !Task.isCancelled, listRequest == request { await loadNotes() }
        } catch {
            if !Task.isCancelled, self.vault === vault, listRequest == request, collectionQuery == query {
                problem = error.localizedDescription
            }
        }
    }
    func updateSearchQuery(_ value: String) {
        guard searchQuery != value else { return }
        searchQuery = value
        restartSearch(debounce: true)
    }

    func selectSearchScope(_ scope: IOSSearchScope) {
        guard scope != searchScope else { return }
        searchScope = scope
        restartSearch(debounce: false)
    }

    private func restartSearch(debounce: Bool) {
        pendingSearch?.cancel()
        searchRequest = UUID()
        searchPage = IOSPage()
        searchIndex = 0
        searchError = nil
        searchLoading = searchScope != .tags
        render()
        guard searchLoading else { return }
        pendingSearch = Task {
            if debounce {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await loadSearch()
        }
    }

    func loadSearch(more: Bool = false) async {
        guard let vault, overlay == "search", searchScope != .tags else { return }
        let request = UUID()
        let query = searchQuery
        searchRequest = request
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: [String: Any] = ["limit": 30, "sort": trimmed.isEmpty ? "updatedAt" : "relevance", "query": trimmed]
        if more {
            guard let cursor = searchPage.nextCursor else { return }
            params["cursor"] = cursor
        }
        searchLoading = true
        render()
        do {
            var next = try await vault.notePage(params, prepareCards: false)
            guard self.vault === vault, overlay == "search", request == searchRequest, searchQuery == query else { return }
            if more { next.notes = searchPage.notes + next.notes }
            searchPage = next
            searchLoading = false
            searchError = nil
            render()
        } catch {
            if request == searchRequest && self.vault === vault && overlay == "search" && searchQuery == query {
                searchLoading = false
                searchError = error.localizedDescription
                render()
            }
        }
    }
    func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { do { try await work() } catch { problem = error.localizedDescription } }
    }
    func navigate(_ next: LibraryPage, tag: String? = nil, keepNotesFilters: Bool = false) {
        let changingPage = page != next
        let switchingTabs = changingPage && collectionQuery != nil && (next == .home || next == .notes)
        let origins = switchingTabs && tag == nil && vault != nil && collectionMatchesSelection && !UIAccessibility.isReduceMotionEnabled
            ? collectionScroll.departureFrames() : nil
        if changingPage, collectionQuery != nil { collectionScroll.capture() }
        if overlay == nil { editRequest = UUID() }
        else { present(nil) }
        if [.tags, .calendar, .settings].contains(next) { overflowPage = next }
        page = next
        if next == .notes && !keepNotesFilters {
            selectedTags = tag.map { [$0] } ?? []
            quickFilter = nil
        }
        reloadCollectionSelection()
        if changingPage, collectionQuery != nil { collectionScroll.prepareArrival(from: origins) }
    }
    func present(_ id: String?) {
        editRequest = UUID()
        if overlay == "search" && id != "search" {
            pendingSearch?.cancel()
            searchRequest = UUID()
            if !returnToSearch {
                nativeSearchPosition[overlayInstance] = nil
                searchInstance = nil
            }
        }
        if overlay != id {
            if id == "search", searchInstance == nil {
                searchScope = page == .tags ? .tags : .all
                searchIndex = 0
                searchPage = IOSPage()
                searchError = nil
            }
            overlayInstance = id == "search" ? searchInstance ?? UUID().uuidString : UUID().uuidString
            if id == "search" { searchInstance = overlayInstance }
        }
        overlay = id
        if id == "search" { searchLoading = searchScope != .tags }
        if id == "collection-filters" { filterQuery = "" }
        render()
        if id == "search", searchScope != .tags { Task { await loadSearch() } }
    }
    func openLibraryNote(_ note: IOSNote, imageLed: Bool? = nil) {
        guard vault != nil else { pickVault(); return }
        guard editor == nil, libraryEditor == nil else { return }
        returnToSearch = overlay == "search"
        present(nil)
        let showsImage = imageLed ?? note.indexedCardContent?.imageLed ?? (note.contentTypeOverride == "image")
        libraryEditor = IOSLibraryEditorRoute(noteID: note.id, showsImagePlaceholder: showsImage,
                                              libraryChrome: nativeSurfaces["chrome"])
    }

    func loadLibraryEditor(_ route: IOSLibraryEditorRoute) async throws {
        guard let vault, libraryEditor === route, editor == nil else { return }
        let request = editRequest
        func isCurrent() -> Bool {
            !Task.isCancelled && self.vault === vault && libraryEditor === route && editRequest == request && editor == nil
        }

        do {
            let note: IOSNote = try await vault.read("getNote", ["id": route.noteID])
            guard isCurrent() else { return }
            let preparation = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return IOSEditSession.PreparedNote(note)
            }
            let prepared = try await withTaskCancellationHandler {
                try await preparation.value
            } onCancel: { preparation.cancel() }
            guard isCurrent() else { return }
            let session = IOSEditSession(vault: vault, note: note, prepared: prepared)
            await session.prepareLeadingImage()
            guard isCurrent() else { return }
            route.session = session
            editor = session
            render()
        } catch {
            if isCurrent() { throw error }
        }
    }

    func edit(_ id: String? = nil) async throws {
        guard let vault else {
            pickVault()
            return
        }
        if editor == nil, libraryEditor != nil { exitEditor() }
        let request = UUID()
        editRequest = request
        if let editor { try await editor.flush() }
        let note: IOSNote? = if let id { try await vault.read("getNote", ["id": id]) } else { nil }
        guard self.vault === vault, editRequest == request else { return }
        let session = IOSEditSession(vault: vault, note: note)
        await session.prepareLeadingImage()
        guard self.vault === vault, editRequest == request else { return }
        if note == nil && page == .notes { session.inheritedTags = selectedTags }
        if let editor { editorTrail.append(editor) } else { returnToSearch = overlay == "search" }
        present(nil)
        editor = session
        render()
    }
    func closeEditor() async throws {
        guard let editor else {
            if libraryEditor != nil { exitEditor() }
            return
        }
        try await editor.flush()
        guard self.editor === editor else { return }
        exitEditor()
    }
    func exitEditor() {
        if let previous = editorTrail.popLast() {
            self.editor = previous
            render()
            return
        }
        let needsRefresh = editor != nil
        self.editor = nil
        libraryEditor = nil
        present(returnToSearch ? "search" : nil)
        returnToSearch = false
        if needsRefresh { refresh() }
    }

    func dismissLibraryEditor() {
        guard let route = libraryEditor else { return }
        guard let editor else { exitEditor(); return }
        let trail = editorTrail
        editorTrail.removeAll()
        self.editor = nil
        libraryEditor = nil
        present(nil)
        let request = editRequest
        run {
            do {
                try await editor.flush()
                if self.vault === editor.vault { self.refresh() }
            } catch {
                if self.vault === editor.vault, self.editRequest == request, self.editor == nil {
                    self.editorTrail = trail
                    self.editor = editor
                    self.libraryEditor = route
                    self.render()
                }
                throw error
            }
        }
    }
    var captureKey: String { "ios.capture.draft." + (status?.vaultId ?? "") }
    func finishCapture() {
        if let capture { UserDefaults.standard.removeObject(forKey: "ios.capture.images." + capture.draftKey) }
        capture = nil
        UserDefaults.standard.removeObject(forKey: captureKey)
    }
    func protectEdits() {
        let current = editor
        let quick = capture
        run {
            try await current?.protect()
            try await quick?.protect()
        }
    }
    func openNote(_ url: URL) {
        pendingURL = url
        deliverPendingURL()
    }
    func deliverPendingURL() {
        guard let url = pendingURL, let status else { return }
        pendingURL = nil
        guard url.scheme == "memocard", url.host == "note", let id = url.pathComponents.last, UUID(uuidString: id) != nil else {
            return
        }
        if let requested = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
            $0.name == "vault"
        })?.value, requested != status.vaultId {
            problem = "这条笔记属于另一个笔记库。"
            return
        }
        run { try await self.edit(id) }
    }
    func setPinned(_ id: String) {
        guard let vault else { return }
        let params: [String: Any] = ["id": id, "pinned": pins.pins[id] == nil, "baseHash": pins.contentHash]
        run {
            let changed: IOSPins = try await vault.read("setNotePinned", params)
            guard self.vault === vault else { return }
            self.pins = changed
            self.render()
            self.refresh()
        }
    }
    func changePreferences(_ update: (inout IOSTagPreferences) -> Void) async throws {
        guard let vault else { return }
        var next = preferences
        update(&next)
        var params = try JSONSerialization.jsonObject(with: JSONEncoder().encode(next)) as! [String: Any]
        params["baseHash"] = next.contentHash
        let saved: IOSTagPreferences = try await vault.read("setTagPreferences", params)
        guard self.vault === vault else { return }
        preferences = saved
        render()
        refresh()
    }
}
