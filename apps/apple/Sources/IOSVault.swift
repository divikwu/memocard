import UIKit
import MemoCardCore

struct IOSNote: Codable, Identifiable {
    let id, body, relativePath, contentHash, createdAt, updatedAt: String
    let title: String?
    let tags: [String]
    let cardPreview: Preview?
    let contentTypeOverride: String?
    var photoOrder: [String]? = nil
    var indexedCardContent: IOSCardContent? = nil
    struct Preview: Codable, Equatable {
        let images: [String]
        let text: String?
    }
    var displayTitle: String { title?.isEmpty == false ? title! : "新内容" }
    var isImageNote: Bool { contentTypeOverride.map { $0 == "image" } ?? IOSCardContent.read(self).imageLed }

    var cardSummary: Self {
        Self(id: id, body: "", relativePath: relativePath, contentHash: contentHash, createdAt: createdAt,
             updatedAt: updatedAt, title: title, tags: tags, cardPreview: nil, contentTypeOverride: contentTypeOverride,
             indexedCardContent: indexedCardContent ?? IOSCardContent.read(self))
    }
}

struct IOSPage: Decodable {
    var notes: [IOSNote] = []
    var nextCursor: String?
    var filterCounts: [String: Int] = [:]
    var quickFilterTagCounts: [String: Int] = [:]
}

struct IOSFilterProperty: Decodable {
    struct Option: Decodable { let name, color: String }
    let name, type: String
    let options: [Option]?
    var label: String?
    static func choiceIcon(for type: String) -> String { type == "multiSelect" ? "checklist" : "layers" }
    var icon: String { Self.choiceIcon(for: type) }
    var categoryID: String { "property:" + name }
    func optionID(_ option: String) -> String { "choice:\(name.utf8.count):\(name):\(option)" }
}

struct IOSStatus: Codable {
    let vaultId, vaultName: String
    struct Coverage: Codable {
        let complete: Bool
        let indexed, pending, issues: Int
        let indexedAt: String?
    }
    let coverage: Coverage
}

struct IOSHomeIndex: Codable {
    let scope: String
    let status: IOSStatus
    let notes: [IOSNote]
    var allNotes: [IOSNote]?

    static func location(scope: String) -> URL {
        URL.cachesDirectory.appending(path: "MemoCardHomeIndex-v1", directoryHint: .isDirectory)
            .appendingPathComponent(scope).appendingPathExtension("json")
    }

    static func load(scope: String, expectedVaultID: String) -> Self? {
        guard let data = try? Data(contentsOf: location(scope: scope)),
              let index = try? JSONDecoder().decode(Self.self, from: data),
              index.scope == scope, index.status.vaultId == expectedVaultID, index.status.coverage.complete,
              valid(index.notes), index.allNotes.map(valid) ?? true else { return nil }
        return index
    }

    private static func valid(_ notes: [IOSNote]) -> Bool {
        notes.count <= 50 && Set(notes.map(\.id)).count == notes.count && notes.allSatisfy {
            UUID(uuidString: $0.id) != nil && !$0.relativePath.isEmpty && $0.body.isEmpty && $0.indexedCardContent != nil
        }
    }

    static func encode(scope: String, status: IOSStatus, page: IOSPage, allNotes: IOSPage? = nil) -> Data? {
        try? JSONEncoder().encode(Self(scope: scope, status: status, notes: page.notes.map(\.cardSummary),
                                       allNotes: allNotes?.notes.map(\.cardSummary)))
    }
}

struct IOSTag: Decodable, Identifiable {
    let name: String
    let count: Int
    var id: String { name }
    var sortKey: String {
        (name.applyingTransform(.toLatin, reverse: false) ?? name)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "zh_CN"))
    }
    func matches(_ query: String) -> Bool {
        query.isEmpty || searchRank(query, includeLatinAliases: true) != nil
    }
    func searchRank(_ query: String, includeLatinAliases: Bool = false) -> Int? {
        if name.caseInsensitiveCompare(query) == .orderedSame { return 0 }
        guard includeLatinAliases || name.unicodeScalars.contains(where: { $0.properties.isIdeographic }) else {
            return name.localizedCaseInsensitiveContains(query) ? 2 : nil
        }
        let words = sortKey.split { $0 == " " || $0 == "/" }
        let full = words.joined()
        let initials = String(words.compactMap(\.first))
        let needle = query.filter { !$0.isWhitespace && $0 != "/" }.lowercased()
        if !needle.isEmpty && (full == needle || initials == needle) { return 1 }
        if name.localizedCaseInsensitiveContains(query) || (!needle.isEmpty && (full.contains(needle) || initials.contains(needle))) { return 2 }
        return nil
    }
}
struct IOSTags: Decodable { let tags: [IOSTag] }
struct IOSGroup: Codable, Identifiable {
    let id: String
    var name: String
    var tags: [String]
    var icon, description, color: String?
}
struct IOSTagPreferences: Codable {
    var pinned: [String] = []
    var icons: [String: String] = [:]
    var groups: [IOSGroup] = []
    var labels: [String: String] = [:]
    var contentHash = ""
}
struct IOSPins: Decodable {
    var pins: [String: String] = [:]
    var contentHash = ""
}
struct IOSBookmark: Codable, Identifiable {
    let id, name: String
    let data: Data
}

/// Each session has an immutable core binding. Views and edits retain the session they read.
final class IOSVault {
    private final class CardImage {
        let image: UIImage?
        let revision: Int
        let validated: Bool
        init(_ image: UIImage?, revision: Int, validated: Bool) {
            self.image = image
            self.revision = revision
            self.validated = validated
        }
    }

    let core: VaultStore
    let binding = UUID()
    let url: URL
    private let cardImages: NSCache<NSString, CardImage> = {
        let cache = NSCache<NSString, CardImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 256
        return cache
    }()
    @MainActor var homeIndexScope: String?
    @MainActor var startupReconciliation: Task<IOSStatus, Error>?
    @MainActor var pendingFileChange: UUID?
    private let scoped: Bool
    private var presenter: VaultPresenter?

    init(url: URL, local: URL) throws {
        self.url = url
        let cache = URL.cachesDirectory.appending(path: "MemoCardCardThumbnails-v1", directoryHint: .isDirectory)
        core = try VaultStore(localDataURL: local, cardThumbnailCacheURL: cache)
        scoped = url.startAccessingSecurityScopedResource()
    }
    deinit {
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        if scoped { url.stopAccessingSecurityScopedResource() }
    }
    func watch(_ changed: @escaping () -> Void) {
        let presenter = VaultPresenter(url: url, changed: changed)
        self.presenter = presenter
        NSFileCoordinator.addFilePresenter(presenter)
    }
    @MainActor func startHomeReconciliation() {
        startupReconciliation = Task(priority: .utility) { [core, binding] in
            let data = try await core.reconcileHomeIndex(expectedBinding: binding)
            return try JSONDecoder().decode(IOSStatus.self, from: data)
        }
    }

    func read<T: Decodable>(_ operation: String, _ params: [String: Any] = [:], as: T.Type = T.self) async throws -> T {
        _ = try await startupReconciliation?.value
        let data = try await core.perform(
            operation: operation, params: JSONSerialization.data(withJSONObject: params), expectedBinding: binding)
        return try JSONDecoder().decode(T.self, from: data)
    }
    func libraryNote(id: String) async throws -> IOSNote {
        if await startupReconciliation != nil, let data = try await core.readStartupNote(id: id, expectedBinding: binding, includeCardPreview: true) {
            return try JSONDecoder().decode(IOSNote.self, from: data)
        }
        return try await read("getNote", ["id": id, "includeCardPreview": true])
    }

    func notePage(_ filters: [String: Any], prepareCards: Bool = true) async throws -> IOSPage {
        var params = filters
        params["limit"] = params["limit"] ?? 50
        params["includeCardPreview"] = true
        var page: IOSPage = try await read("queryNotes", params)
        if prepareCards {
            for index in page.notes.indices {
                try Task.checkCancellation()
                page.notes[index] = page.notes[index].cardSummary
            }
        }
        return page
    }

    func noteWindow(_ filters: [String: Any], firstPage: IOSPage?, minimumCount: Int) async throws -> IOSPage {
        var page: IOSPage
        if let firstPage { page = firstPage }
        else { page = try await notePage(filters) }
        while page.notes.count < minimumCount, let cursor = page.nextCursor {
            try Task.checkCancellation()
            var params = filters
            params["cursor"] = cursor
            let next = try await notePage(params)
            page.notes.append(contentsOf: next.notes)
            page.nextCursor = next.nextCursor
        }
        return page
    }

    private func cardImageKey(path: String, target: String) -> NSString {
        "\(path)\u{0}\(target)" as NSString
    }

    // Keep the last rendition visible while a new revision validates the attachment.
    @MainActor func cachedCardImage(path: String, target: String, revision: Int? = nil) -> UIImage? {
        guard let cached = cardImages.object(forKey: cardImageKey(path: path, target: target)),
              revision == nil || (cached.revision == revision && cached.validated) else { return nil }
        return cached.image
    }

    @MainActor func cardImage(path: String, target: String, revision: Int, priority: TaskPriority) async -> UIImage? {
        let link = MarkdownTarget.link(target)
        return await cardImage(path: path, target: target, revision: revision) {
            try await core.cardThumbnail(target: link.target, sourcePath: path, wiki: link.wiki,
                                         maxPixels: 600, expectedBinding: binding, priority: priority)
        }
    }

    // Keep cache ordering independent of the asynchronous attachment reader.
    @MainActor func cardImage(path: String, target: String, revision: Int,
                              load: () async throws -> CGImage?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let key = cardImageKey(path: path, target: target)
        if let cached = cardImages.object(forKey: key),
           cached.revision > revision || (cached.revision == revision && cached.validated && cached.image != nil) {
            return cached.image
        }
        let image: CGImage?
        var retryableFailure = false
        do { image = try await load() }
        catch is CancellationError {
            image = nil
            retryableFailure = true
        }
        catch let error as VaultError where error.retryable {
            image = nil
            retryableFailure = true
        } catch { image = nil }
        guard !Task.isCancelled else { return nil }
        let cached = cardImages.object(forKey: key)
        // An older prefetch must not replace a newer refresh that finished first.
        if let cached, cached.revision > revision { return cached.image }
        let decoded = retryableFailure ? cached?.image : image.map { image in
            if let previous = cached?.image, previous.cgImage === image { return previous }
            return UIImage(cgImage: image)
        }
        // An iCloud download still in progress is not an attachment deletion. Keep the
        // rendition, but leave this revision retryable and reject older completions.
        cardImages.setObject(CardImage(decoded, revision: revision, validated: !retryableFailure), forKey: key,
                             cost: decoded?.cgImage.map { $0.bytesPerRow * $0.height } ?? 1)
        return decoded
    }

    func directoryDetails() async throws -> (tags: [IOSTag], preferences: IOSTagPreferences, pins: IOSPins) {
        let indexed: IOSTags = try await read("listTags", ["flat": true])
        let preferences: IOSTagPreferences = try await read("getTagPreferences")
        let pins: IOSPins = try await read("getNotePins")
        return (indexed.tags, preferences, pins)
    }

    func filterProperties() async throws -> [IOSFilterProperty] {
        struct Schema: Decodable { let properties: [IOSFilterProperty] }
        struct Labels: Decodable { let labels: [String: String] }
        let schema: Schema = try await read("getNoteProperties")
        let labels: Labels = try await read("getPropertyLabels")
        return schema.properties.filter { $0.type == "select" || $0.type == "multiSelect" }.map {
            var field = $0
            field.label = labels.labels[field.categoryID] ?? field.name
            return field
        }
    }

    func object(_ operation: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        // An editor opened during startup can already protect its changes in the device-local recovery store.
        if operation != "saveDraft" { _ = try await startupReconciliation?.value }
        let data = try await core.perform(
            operation: operation, params: JSONSerialization.data(withJSONObject: params), expectedBinding: binding)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        return result
    }
}
