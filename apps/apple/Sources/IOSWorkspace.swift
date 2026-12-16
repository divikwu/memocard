import MemoCardCore
import SwiftUI
import UniformTypeIdentifiers

enum LibraryPage: String {
    case home = "主页"
    case notes = "记录"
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

struct IOSNoteFilters: Hashable {
    var tags: [String] = []
    var features: Set<String> = []
    var contentType: ContentType?
    var properties: [String: Set<String>] = [:]

    var sheetSelectionCount: Int {
        tags.count + features.count + properties.values.reduce(0) { $0 + $1.count }
    }
}

enum IOSCollectionQuery: Hashable {
    case home(pinned: Bool)
    case notes(IOSNoteFilters, scopeTag: String? = nil)

    static let allNotes = Self.notes(IOSNoteFilters())

    var parameters: [String: Any] {
        switch self {
        case .home(let pinned):
            return ["sort": pinned ? "pinnedAt" : "updatedAt"]
        case .notes(let filters, let scopeTag):
            var params: [String: Any] = ["tags": filters.tags.sorted(), "tagMatch": "any", "exactTags": true]
            params["scopeTag"] = scopeTag
            if !filters.features.isEmpty { params["quickFilters"] = filters.features.sorted() }
            params["contentType"] = filters.contentType?.rawValue
            if !filters.properties.isEmpty { params["propertyFilters"] = filters.properties.mapValues { $0.sorted() } }
            return params
        }
    }
}

enum IOSCollectionLoad { case selection, refresh, more }

struct IOSCollectionFailure: Equatable {
    let operation: IOSCollectionLoad
    let message: String
}

@MainActor
struct IOSNoteOpeningPhoto {
    let target: String
    let thumbnail: UIImage?
    let aspectRatio: CGFloat?
    let aboveTitle: Bool
}

@MainActor
final class IOSLibraryEditorRoute: Hashable {
    let summary: IOSNote
    var noteID: String { summary.id }
    let cardState: IOSLibraryCardState
    var transitionSource: IOSLibraryTransitionSource {
        IOSLibraryTransitionSource(noteID: noteID, cellID: cardState.displayedCellID)
    }
    var detailPhotoFrame: CGRect?
    private var cardShowsDetailPhoto = true
    var sourcePhotoView: IOSCardPhotoView? { cardShowsDetailPhoto ? cardState.photoView : nil }

    func selectDetailPhoto(_ target: String) {
        let paths = session?.imagePaths ?? [:]
        let images = cardState.images
        let index = images.firstIndex(of: target) ?? paths[target].flatMap { path in
            images.firstIndex { paths[$0] == path }
        }
        if photo?.aboveTitle == true, let index { cardState.slide = index }
        cardShowsDetailPhoto = index == (photo?.aboveTitle == true ? cardState.slide : 0)
    }

    let photo: IOSNoteOpeningPhoto?
    let libraryChrome: NativeSurface?
    var session: IOSEditSession?

    init(summary: IOSNote, cardState: IOSLibraryCardState, photo: IOSNoteOpeningPhoto?, libraryChrome: NativeSurface?) {
        self.summary = summary
        self.cardState = cardState
        self.photo = photo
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
    private enum CachedPageState { case launchPreview, loaded, needsRefresh }
    private var recentPages: [(query: IOSCollectionQuery, page: IOSPage, state: CachedPageState)] = []
    private var recentDetails: [IOSEditSession.RecentDetail] = []
    @Published private(set) var collectionLoad: IOSCollectionLoad?
    @Published private(set) var collectionFailure: IOSCollectionFailure?
    var loading: Bool { collectionLoad != nil }
    var isAwaitingCollectionData: Bool { isOpeningVault || (loading && !collectionMatchesSelection) }

    private var homeScroll = IOSCollectionScrollPosition()
    private var notesScroll = IOSCollectionScrollPosition()
    private var tagScroll = IOSCollectionScrollPosition()
    @Published private(set) var directoryTag: String?
    var collectionScroll: IOSCollectionScrollPosition {
        switch page {
        case .home: homeScroll
        case .tags: tagScroll
        default: notesScroll
        }
    }
    var collectionQuery: IOSCollectionQuery? {
        switch page {
        case .home: .home(pinned: homePinned)
        case .notes: .notes(notesFilters)
        case .tags: directoryTag.map { .notes(tagFilters, scopeTag: $0) }
        default: nil
        }
    }

    var collectionTags: [String] {
        switch page {
        case .notes: notesFilters.tags
        case .tags: directoryTag.map { [$0] + tagFilters.tags } ?? []
        default: []
        }
    }

    var collectionMatchesSelection: Bool { !isOpeningVault && resultQuery != nil && resultQuery == collectionQuery }
    @Published var tags: [IOSTag] = []
    @Published var preferences = IOSTagPreferences()
    @Published var pins = IOSPins()
    @Published var homePinned = false
    @Published var groupTab = false
    @Published private var notesFilters = IOSNoteFilters()
    @Published private var tagFilters = IOSNoteFilters()
    var collectionFilters: IOSNoteFilters {
        get { page == .tags ? tagFilters : notesFilters }
        set {
            if page == .tags { tagFilters = newValue }
            else { notesFilters = newValue }
        }
    }
    var filterProperties: [IOSFilterProperty] = []
    var filterPropertiesError: String?
    private var filterPropertiesRequest = UUID()
    @Published private(set) var isOpeningVault = false
    @Published var busy = false
    @Published var problem: String?
    @Published var editor: IOSEditSession?
    @Published private(set) var libraryEditor: IOSLibraryEditorRoute?
    @Published var capture: IOSEditSession?
    @Published var overlay: String?
    @Published var showPicker = false
    private var creatingVault = false
    let pickerTypes: [UTType] = [.folder]
    @Published var appearance = IOSAppearance()
    // UIKit exposes the selected alternate icon only after the app has launched.
    private(set) lazy var appIcon = IOSAppIconSelection()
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
    private static let searchPageSize = 30
    private(set) var searchScope = IOSSearchScope.all
    var searchQuery = ""
    var searchPage = IOSPage()
    private(set) var searchPageQuery: String?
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
    private var listTask: Task<Void, Never>?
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
        let previous = (page, homePinned, notesFilters)
        beginOpeningVault()
        let resolution = Task.detached(priority: .userInitiated) { try Self.resolveBookmark(data) }
        Task {
            let result = await resolution.result
            guard !busy, vault == nil else { return }
            await finishBookmarkRestore(result, expected: expected, atLaunch: true)
            if vault == nil && !busy {
                (page, homePinned, notesFilters) = previous
                isOpeningVault = false
                reloadCollectionSelection()
                if overlay == "search" && searchLoading { restartSearch(debounce: false) }
            }
        }
    }

    func restore(_ bookmark: Data, expected: String?) async {
        await finishBookmarkRestore(Result { try Self.resolveBookmark(bookmark) }, expected: expected, atLaunch: false)
    }

    private nonisolated static func resolveBookmark(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        return (url, stale)
    }

    private func finishBookmarkRestore(_ resolution: Result<(url: URL, stale: Bool), Error>,
                                       expected: String?, atLaunch: Bool) async {
        do {
            let (url, stale) = try resolution.get()
            try await connect(url, expected: expected, atLaunch: atLaunch, staleBookmark: stale)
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

    private func connect(_ url: URL, expected: String?, create: Bool = false, atLaunch: Bool = false, staleBookmark: Bool = false) async throws {
        guard !busy else { return }
        let previous = (page, homePinned, notesFilters)
        busy = true
        beginOpeningVault()
        if !atLaunch {
            page = .home
            homePinned = false
            notesFilters = IOSNoteFilters()
        }
        render()
        var connected = false
        defer {
            if !connected && !atLaunch { (page, homePinned, notesFilters) = previous }
            isOpeningVault = false
            busy = false
            reloadCollectionSelection()
            if overlay == "search" && searchLoading {
                if searchPageQuery == nil { resetSearchResults() }
                restartSearch(debounce: false)
            }
            refreshDeferredFileChanges()
        }
        if let editor { try await editor.flush() }
        if let task = capture?.photoImportTask, await !task.value { return }
        if let capture { try await capture.protect() }
        let local = URL.applicationSupportDirectory.appending(path: "MemoCard", directoryHint: .isDirectory)
        let candidate = try IOSVault(url: url, local: local)
        try await candidate.core.open(url: url, create: create, binding: candidate.binding, expectedVaultID: expected)
        let scope = try? await candidate.core.homeIndexScope(expectedBinding: candidate.binding)
        candidate.homeIndexScope = scope
        candidate.watch { [weak self, weak candidate] in
            Task { @MainActor in
                guard let self, let candidate else { return }
                candidate.pendingFileChange = UUID()
                if self.vault === candidate { self.refreshDeferredFileChanges() }
            }
        }
        if atLaunch, !staleBookmark, let expected, let scope,
           let index = await Task.detached(priority: .userInitiated, operation: {
               IOSHomeIndex.load(scope: scope, expectedVaultID: expected)
           }).value {
            vault = candidate
            status = IOSStatus(vaultId: expected, vaultName: url.lastPathComponent, coverage: index.status.coverage)
            revision += 1
            candidate.startHomeReconciliation()
            rememberPage(IOSPage(notes: index.notes), for: .home(pinned: false), state: .launchPreview)
            if let notes = index.allNotes {
                rememberPage(IOSPage(notes: notes), for: .allNotes, state: .launchPreview)
            }
            connected = true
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
        if !atLaunch { resetLibraryViews(page: page, pinned: homePinned, filters: notesFilters) }
        vault = candidate
        status = info
        tags = details.tags
        preferences = details.preferences
        pins = details.pins
        rememberPage(firstPage, for: .home(pinned: false))
        connected = true
        revision += 1
        let allNotes = warmAllNotes(in: candidate)
        persistHomeIndex(in: candidate, status: info, page: firstPage, allNotes: allNotes)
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
            if let task = capture?.photoImportTask, await !task.value { return }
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

    private func beginOpeningVault() {
        guard !isOpeningVault else { return }
        if collectionQuery != nil { collectionScroll.capture() }
        cancelCollectionRead()
        isOpeningVault = true
    }

    private func resetLibraryViews(page destination: LibraryPage = .home, pinned: Bool = false, filters: IOSNoteFilters = IOSNoteFilters()) {
        refreshTask?.cancel()
        homeIndexWrite?.cancel()
        allNotesWarmup?.cancel()
        allNotesWarmup = nil
        vault?.startupReconciliation?.cancel()
        pendingSearch?.cancel()
        cancelCollectionRead()
        resultQuery = nil
        homeScroll = IOSCollectionScrollPosition()
        notesScroll = IOSCollectionScrollPosition()
        directoryTag = nil
        tagScroll = IOSCollectionScrollPosition()
        recentPages.removeAll()
        recentDetails.removeAll()
        editRequest = UUID()
        editorTrail = []
        editor = nil
        libraryEditor = nil
        capture = nil
        overlay = nil
        returnToNavigation = false
        returnToSearch = false
        nativeSearchPosition.removeAll()
        searchInstance = nil
        notesFilters = filters
        tagFilters = IOSNoteFilters()
        filterProperties = []
        filterPropertiesError = nil
        result = IOSPage()
        searchPage = IOSPage()
        searchPageQuery = nil
        searchQuery = ""
        searchError = nil
        searchIndex = 0
        searchLoading = false
        tags = []
        preferences = IOSTagPreferences()
        pins = IOSPins()
        tagChangeAttempts = [:]
        groupTab = false
        homePinned = pinned
        page = destination
        problem = nil
    }

    private func refreshDeferredFileChanges() {
        guard let vault, vault.pendingFileChange != nil, !isOpeningVault, vault.startupReconciliation == nil else { return }
        refresh(debounce: true)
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
        guard let vault, !isOpeningVault else { return }
        let request = UUID()
        refreshID = request
        let initialQuery = collectionQuery
        let startup = vault.startupReconciliation
        let fileChange = vault.pendingFileChange
        defer {
            if startup != nil, self.vault === vault, refreshID == request, !Task.isCancelled {
                vault.startupReconciliation = nil
                refreshDeferredFileChanges()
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
            guard self.vault === vault, !isOpeningVault, refreshID == request, !Task.isCancelled else { return }
            status = info
            tags = details.tags
            preferences = details.preferences
            pins = details.pins
            revision += 1
            if overlay == "collection-filters" || !collectionFilters.properties.isEmpty {
                await loadFilterProperties()
                guard self.vault === vault, refreshID == request, !Task.isCancelled else { return }
            }
            allNotesWarmup?.cancel()
            allNotesWarmup = nil
            // Startup collection reads already wait for this reconciliation.
            let reuseStartupPages = reconciled != nil && vault.pendingFileChange == nil
            if !reuseStartupPages {
                for index in recentPages.indices where recentPages[index].state == .loaded {
                    recentPages[index].state = .needsRefresh
                }
            }
            let recent = IOSCollectionQuery.home(pinned: false)
            // Finish the user's pending append before deciding how far to refresh.
            if collectionLoad == .more {
                await listTask?.value
                guard self.vault === vault, !isOpeningVault, refreshID == request, !Task.isCancelled else { return }
            }
            let homeCache = recentPages.first { $0.query == recent }
            if homeCache?.state == .launchPreview || firstPage.nextCursor == nil || (homeCache?.page.notes.count ?? 0) <= firstPage.notes.count {
                rememberPage(firstPage, for: recent)
            }
            let allNotes = warmAllNotes(in: vault)
            let showingPreview = recentPages.contains { $0.query == collectionQuery && $0.state == .launchPreview }
            if collectionQuery == recent || showingPreview || !reuseStartupPages || (!collectionMatchesSelection && !loading) {
                await startCollectionRead(.refresh, firstPage: collectionQuery == recent ? firstPage : nil)?.value
            }
            guard self.vault === vault, !isOpeningVault, refreshID == request, !Task.isCancelled else { return }
            // Only consume the notification covered by this read. A newer change still needs its own refresh.
            if startup == nil && vault.pendingFileChange == fileChange { vault.pendingFileChange = nil }
            persistHomeIndex(in: vault, status: info, page: firstPage, allNotes: allNotes)
            if startup != nil { try await restorePendingCapture(in: vault) }
            if overlay == "search" { await loadSearch() }
            render()
        } catch {
            if self.vault === vault && !isOpeningVault && refreshID == request && !Task.isCancelled {
                if let initialQuery, collectionQuery == initialQuery {
                    collectionFailure = IOSCollectionFailure(operation: .refresh, message: error.localizedDescription)
                } else if collectionQuery == nil { problem = error.localizedDescription }
            }
        }
    }

    private func persistHomeIndex(in candidate: IOSVault, status: IOSStatus, page: IOSPage, allNotes: Task<IOSPage, Error>) {
        guard let scope = candidate.homeIndexScope else { return }
        homeIndexWrite?.cancel()
        let url = IOSHomeIndex.location(scope: scope)
        guard status.coverage.complete else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        homeIndexWrite = Task(priority: .utility) { [weak self, weak candidate] in
            let notesPage = try? await allNotes.value
            guard !Task.isCancelled else { return }
            let data = await Task.detached(priority: .utility) {
                IOSHomeIndex.encode(scope: scope, status: status, page: page, allNotes: notesPage)
            }.value
            guard let candidate, self?.vault === candidate, !Task.isCancelled, let data else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
    private func warmAllNotes(in vault: IOSVault) -> Task<IOSPage, Error> {
        let query = IOSCollectionQuery.allNotes
        let generation = revision
        let task = Task(priority: .utility) {
            defer {
                if self.vault === vault && revision == generation { allNotesWarmup = nil }
            }
            let page = try await vault.notePage(query.parameters)
            try Task.checkCancellation()
            if self.vault === vault, revision == generation, collectionQuery != query,
               !recentPages.contains(where: { $0.query == query && $0.state != .launchPreview }) {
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
        allNotesWarmup = task
        return task
    }

    private func rememberPage(_ page: IOSPage, for query: IOSCollectionQuery, state: CachedPageState = .loaded) {
        recentPages.removeAll { $0.query == query }
        recentPages.append((query, page, state))
        if recentPages.count > 8, let index = recentPages.firstIndex(where: { $0.query != homeScroll.query && $0.query != notesScroll.query }) {
            recentPages.remove(at: index)
        }
    }

    private func cancelCollectionRead() {
        listRequest = UUID()
        listTask?.cancel()
        listTask = nil
        if collectionLoad != nil { collectionLoad = nil }
        if collectionFailure != nil { collectionFailure = nil }
    }

    func removeDeletedNoteFromLists(_ id: String) {
        recentDetails.removeAll { $0.note.id == id }
        allNotesWarmup?.cancel()
        allNotesWarmup = nil
        cancelCollectionRead()
        for index in recentPages.indices {
            recentPages[index].page.notes.removeAll { $0.id == id }
            if recentPages[index].state == .loaded { recentPages[index].state = .needsRefresh }
        }
        result.notes.removeAll { $0.id == id }
        searchPage.notes.removeAll { $0.id == id }
    }

    func selectNotesContentType(_ type: ContentType?) {
        guard collectionFilters.contentType != type else { return }
        collectionFilters.contentType = type
        reloadCollectionSelection()
    }

    private func loadFilterProperties() async {
        guard let vault else { return }
        let request = UUID()
        filterPropertiesRequest = request
        do {
            let fields = try await vault.filterProperties()
            guard self.vault === vault, filterPropertiesRequest == request, !Task.isCancelled else { return }
            filterProperties = fields
            filterPropertiesError = nil
            if status?.coverage.complete == true {
                var valid: [String: Set<String>] = [:]
                for field in fields {
                    guard let values = collectionFilters.properties[field.name] else { continue }
                    let options = (field.options ?? []).map(\.name).filter(values.contains)
                    if !options.isEmpty { valid[field.name] = Set(options) }
                }
                if valid != collectionFilters.properties {
                    collectionFilters.properties = valid
                    reloadCollectionSelection()
                    return
                }
            }
        } catch {
            guard self.vault === vault, filterPropertiesRequest == request, !Task.isCancelled else { return }
            filterPropertiesError = error.localizedDescription
        }
        render()
    }

    func reloadCollectionSelection() {
        defer { render() }
        guard !isOpeningVault else { return }
        guard let query = collectionQuery, vault != nil else {
            cancelCollectionRead()
            return
        }
        collectionScroll.select(query)
        if let cached = recentPages.first(where: { $0.query == query }) {
            cancelCollectionRead()
            resultQuery = query
            result = cached.page
            let canRefreshPreview = vault?.startupReconciliation == nil || (query == .allNotes && allNotesWarmup != nil)
            if cached.state == .needsRefresh || (cached.state == .launchPreview && canRefreshPreview) {
                startCollectionRead(.refresh)
            }
        } else {
            startCollectionRead(.selection)
        }
    }

    func loadNotes(more: Bool = false) async {
        await startCollectionRead(more ? .more : .refresh)?.value
    }

    func retryCollection() {
        switch collectionFailure?.operation {
        case .more: startCollectionRead(.more)
        case .refresh: refresh()
        default: reloadCollectionSelection()
        }
    }

    @discardableResult
    private func startCollectionRead(_ operation: IOSCollectionLoad, firstPage: IOSPage? = nil) -> Task<Void, Never>? {
        guard let vault, !isOpeningVault, let query = collectionQuery else { return nil }
        let previous = result
        if operation == .more && (loading || !collectionMatchesSelection || previous.nextCursor == nil) { return nil }
        let cached = recentPages.first { $0.query == query }
        let depth = collectionMatchesSelection && cached?.state != .launchPreview ? (cached?.page.notes.count ?? previous.notes.count) : 0
        let warmup = operation != .more && query == .allNotes ? allNotesWarmup : nil
        cancelCollectionRead()
        let request = listRequest
        collectionLoad = operation
        listTask = Task {
            defer {
                if listRequest == request {
                    listTask = nil
                    collectionLoad = nil
                }
            }
            do {
                try Task.checkCancellation()
                var next: IOSPage
                do {
                    if operation == .more, let cursor = previous.nextCursor {
                        var params = query.parameters
                        params["cursor"] = cursor
                        next = try await vault.notePage(params)
                        next.notes = previous.notes + next.notes
                    } else {
                        let first = try await warmup?.value ?? firstPage
                        next = try await vault.noteWindow(query.parameters, firstPage: first, minimumCount: depth)
                    }
                } catch let error as VaultError where error.code == "STALE_CURSOR" {
                    try Task.checkCancellation()
                    let minimum = operation == .more ? depth + 1 : depth
                    next = try await vault.noteWindow(query.parameters, firstPage: nil, minimumCount: minimum)
                }
                try Task.checkCancellation()
                guard self.vault === vault, listRequest == request, collectionQuery == query else { return }
                rememberPage(next, for: query)
                resultQuery = query
                result = next
                render()
            } catch {
                if !Task.isCancelled, self.vault === vault, listRequest == request, collectionQuery == query {
                    collectionFailure = IOSCollectionFailure(operation: operation, message: error.localizedDescription)
                }
            }
        }
        return listTask
    }

    func updateSearchQuery(_ value: String) {
        guard searchQuery != value else { return }
        searchQuery = value
        restartSearch(debounce: true)
    }

    func selectSearchScope(_ scope: IOSSearchScope) {
        guard scope != searchScope else { return }
        let switchedTagList = scope == .tags || searchScope == .tags
        searchScope = scope
        if switchedTagList { resetSearchResults() }
        searchIndex = 0
        restartSearch(debounce: false)
    }

    private func resetSearchResults() {
        searchIndex = 0
        searchPage = IOSPage()
        searchPageQuery = nil
        if searchScope != .tags, searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let recent = recentPages.first(where: { $0.query == .home(pinned: false) }),
           !recent.page.notes.isEmpty || recent.state == .loaded {
            // The search read supplies its own pagination cursor.
            searchPage.notes = Array(recent.page.notes.prefix(Self.searchPageSize))
            searchPageQuery = ""
        }
    }

    private func restartSearch(debounce: Bool) {
        pendingSearch?.cancel()
        searchRequest = UUID()
        if searchScope == .tags { searchIndex = 0 }
        searchError = nil
        searchLoading = searchScope != .tags && (vault != nil || isOpeningVault)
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
        guard let vault, !isOpeningVault, overlay == "search", searchScope != .tags else { return }
        let request = UUID()
        let query = searchQuery
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var params: [String: Any] = ["limit": Self.searchPageSize, "sort": trimmed.isEmpty ? "updatedAt" : "relevance", "query": trimmed]
        if more {
            guard !searchLoading, searchPageQuery == trimmed, let cursor = searchPage.nextCursor else { return }
            params["cursor"] = cursor
        }
        searchRequest = request
        searchLoading = true
        render()
        do {
            var next = try await vault.notePage(params, prepareCards: false)
            guard self.vault === vault, overlay == "search", request == searchRequest, searchQuery == query else { return }
            if more { next.notes = searchPage.notes + next.notes }
            if searchPageQuery != trimmed { searchIndex = 0 }
            searchPage = next
            searchPageQuery = trimmed
            searchLoading = false
            searchError = nil
            render()
        } catch {
            if request == searchRequest && self.vault === vault && overlay == "search" && searchQuery == query {
                if searchPageQuery != trimmed {
                    searchPage = IOSPage()
                    searchPageQuery = nil
                    searchIndex = 0
                }
                searchLoading = false
                searchError = error.localizedDescription
                render()
            }
        }
    }
    func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { do { try await work() } catch { problem = error.localizedDescription } }
    }

    func openTag(_ tag: String) {
        guard page == .tags else {
            navigate(.notes, tag: tag)
            return
        }
        present(nil)
        guard directoryTag != tag else { return }
        directoryTag = tag
        tagFilters = IOSNoteFilters()
        tagScroll = IOSCollectionScrollPosition()
        reloadCollectionSelection()
    }

    func updateTagSelection(_ source: String, to destination: String?) {
        let previous = collectionQuery
        if directoryTag == source { directoryTag = destination }
        if notesFilters.tags.contains(source) { notesFilters.tags = replacingTag(source, with: destination, in: notesFilters.tags) }
        if tagFilters.tags.contains(source) { tagFilters.tags = replacingTag(source, with: destination, in: tagFilters.tags) }
        if previous != collectionQuery { reloadCollectionSelection() }
    }

    func navigate(_ next: LibraryPage, tag: String? = nil, keepNotesFilters: Bool = false) {
        let changingPage = page != next
        let previousQuery = collectionQuery
        if changingPage, collectionQuery != nil { collectionScroll.capture() }
        if overlay == nil { editRequest = UUID() }
        else { present(nil) }
        if [.tags, .calendar, .settings].contains(next) { overflowPage = next }
        directoryTag = nil
        page = next
        if next == .notes && !keepNotesFilters {
            notesFilters = IOSNoteFilters(tags: tag.map { [$0] } ?? [])
        }
        if changingPage || previousQuery != collectionQuery { reloadCollectionSelection() }
        else { render() }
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
                resetSearchResults()
                searchError = nil
            }
            overlayInstance = id == "search" ? searchInstance ?? UUID().uuidString : UUID().uuidString
            if id == "search" { searchInstance = overlayInstance }
        }
        overlay = id
        if id == "search" {
            restartSearch(debounce: false)
            return
        }
        if id == "collection-filters" { Task { await loadFilterProperties() } }
        render()
    }
    func openLibraryNote(_ note: IOSNote, from cardState: IOSLibraryCardState, photoIndex: Int = 0, thumbnail: UIImage? = nil) {
        guard let vault, !busy, collectionMatchesSelection, editor == nil, libraryEditor == nil,
              let summary = result.notes.first(where: { $0.id == note.id }) else { return }
        returnToSearch = overlay == "search"
        present(nil)
        let photo: IOSNoteOpeningPhoto?
        if let content = note.indexedCardContent, content.images.indices.contains(photoIndex) {
            let target = content.images[photoIndex]
            let image = thumbnail ?? vault.cachedCardImage(path: note.relativePath, target: target)
            let ratios = content.images.compactMap { key -> CGFloat? in
                let cached = key == target ? image : vault.cachedCardImage(path: note.relativePath, target: key)
                guard let size = cached?.size, size.height > 0 else { return nil }
                return size.width / size.height
            }
            photo = IOSNoteOpeningPhoto(target: target, thumbnail: image,
                                        aspectRatio: ratios.min().map { max(IOSNoteImages.minimumAspectRatio, $0) },
                                        aboveTitle: content.imageLed)
        } else { photo = nil }
        let route = IOSLibraryEditorRoute(summary: note, cardState: cardState, photo: photo, libraryChrome: nativeSurfaces["chrome"])
        if let index = recentDetails.firstIndex(where: { $0.note.id == summary.id }) {
            let detail = recentDetails.remove(at: index)
            if detail.note.contentHash == summary.contentHash, detail.note.relativePath == summary.relativePath {
                recentDetails.append(detail)
                route.session = detail.open(in: vault, revision: revision)
                if note.contentHash == summary.contentHash { route.session?.openingPhoto = photo }
            }
        }
        libraryEditor = route
        if let session = route.session { editor = session; render() }
    }

    func loadLibraryEditor(_ route: IOSLibraryEditorRoute) async throws {
        guard let vault, libraryEditor === route, editor === route.session else { return }
        let initial = editor
        let startingHash = initial?.hash
        let request = editRequest
        func isCurrent() -> Bool {
            !Task.isCancelled && self.vault === vault && libraryEditor === route && editRequest == request && editor === initial
        }

        do {
            let note = try await vault.libraryNote(id: route.noteID)
            guard isCurrent() else { return }
            if let initial, initial.hash == note.contentHash, initial.path == note.relativePath,
               initial.coverImages == (note.cardPreview?.images ?? []) { return }
            let preparation = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return IOSEditSession.PreparedNote(note)
            }
            let prepared = try await withTaskCancellationHandler {
                try await preparation.value
            } onCancel: { preparation.cancel() }
            guard isCurrent() else { return }
            let session = IOSEditSession(vault: vault, note: note, prepared: prepared)
            guard initial?.hash == startingHash else { return }
            if let initial, initial.hasLocalEdits || initial.isEditingContent {
                initial.failure = "笔记已在其他位置修改。当前编辑已保留。"
                return
            }
            if note.contentHash == route.summary.contentHash, note.relativePath == route.summary.relativePath { session.openingPhoto = route.photo }
            session.preparingOpeningImages = session.imageLed
            recentDetails.removeAll { $0.note.id == note.id }
            recentDetails.append(.init(note: note, prepared: prepared, session: session, imageRevision: revision))
            if recentDetails.count > 8 { recentDetails.removeFirst() }
            route.session = session
            editor = session
            render()
            if session.preparingOpeningImages {
                defer { session.preparingOpeningImages = false }
                let imageRevision = revision
                await session.prepareLeadingImage()
                if !Task.isCancelled, self.vault === vault, editor === session, !session.hasLocalEdits, revision == imageRevision,
                   let index = recentDetails.firstIndex(where: { $0.note.id == note.id && $0.note.contentHash == note.contentHash }) {
                    recentDetails[index] = .init(note: note, prepared: prepared, session: session, imageRevision: imageRevision)
                }
            }
        } catch {
            guard isCurrent() else { return }
            if let initial {
                if (error as? VaultError)?.code == "NOTE_NOT_FOUND" {
                    recentDetails.removeAll { $0.note.id == route.noteID }
                    if !initial.hasLocalEdits && !initial.isEditingContent {
                        route.session = nil
                        editor = nil
                        throw error
                    }
                }
                if initial.hasLocalEdits { initial.failure = error.localizedDescription }
                else { problem = error.localizedDescription }
            } else { throw error }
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
        let note: IOSNote? = if let id { try await vault.libraryNote(id: id) } else { nil }
        guard self.vault === vault, editRequest == request else { return }
        let session = IOSEditSession(vault: vault, note: note)
        await session.prepareLeadingImage()
        guard self.vault === vault, editRequest == request else { return }
        if note == nil { session.inheritedTags = collectionTags }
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
        let discarded = try await editor.flushOnExit()
        if discarded, vault === editor.vault { removeDeletedNoteFromLists(editor.id) }
        guard self.editor === editor else { return }
        exitEditor(deleted: discarded)
    }
    func exitEditor(deleted: Bool = false) {
        if let editor, editor.hasLocalEdits { recentDetails.removeAll { $0.note.id == editor.id } }
        if deleted || editor?.hash != editor?.openedHash { refresh() }
        if let previous = editorTrail.popLast() {
            self.editor = previous
            render()
            return
        }
        self.editor = nil
        libraryEditor = nil
        present(returnToSearch ? "search" : nil)
        returnToSearch = false
    }

    func dismissLibraryEditor() {
        guard let route = libraryEditor else { return }
        guard let editor else { exitEditor(); return }
        if editor.hasLocalEdits { recentDetails.removeAll { $0.note.id == editor.id } }
        let trail = editorTrail
        editorTrail.removeAll()
        self.editor = nil
        libraryEditor = nil
        present(nil)
        let request = editRequest
        run {
            do {
                let discarded = try await editor.flushOnExit()
                if self.vault === editor.vault {
                    if discarded { self.removeDeletedNoteFromLists(editor.id) }
                    if discarded || editor.hash != editor.openedHash { self.refresh() }
                }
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
