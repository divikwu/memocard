import UIKit
import MemoCardCore

struct IOSNote: Codable, Identifiable {
    let id, body, relativePath, contentHash, createdAt, updatedAt: String
    let title: String?
    let tags: [String]
    let cardPreview: Preview?
    let contentTypeOverride: String?
    var indexedCardContent: IOSCardContent? = nil
    struct Preview: Codable, Equatable {
        let images: [String]
        let text: String?
    }
    var displayTitle: String { title?.isEmpty == false ? title! : "新内容" }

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

    static func location(scope: String) -> URL {
        URL.cachesDirectory.appending(path: "MemoCardHomeIndex-v1", directoryHint: .isDirectory)
            .appendingPathComponent(scope).appendingPathExtension("json")
    }

    static func load(scope: String, expectedVaultID: String) -> Self? {
        guard let data = try? Data(contentsOf: location(scope: scope)),
              let index = try? JSONDecoder().decode(Self.self, from: data),
              index.scope == scope, index.status.vaultId == expectedVaultID, index.status.coverage.complete,
              index.notes.count <= 50, Set(index.notes.map(\.id)).count == index.notes.count,
              index.notes.allSatisfy({
                  UUID(uuidString: $0.id) != nil && !$0.relativePath.isEmpty && $0.body.isEmpty && $0.indexedCardContent != nil
              }) else { return nil }
        return index
    }

    static func encode(scope: String, status: IOSStatus, page: IOSPage) -> Data? {
        try? JSONEncoder().encode(Self(scope: scope, status: status, notes: page.notes.map(\.cardSummary)))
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
    let core: VaultStore
    let binding = UUID()
    let url: URL
    private let cardImages: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    @MainActor var homeIndexScope: String?
    @MainActor var startupReconciliation: Task<IOSStatus, Error>?
    @MainActor var changedDuringStartupReconciliation = false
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
    func notePage(_ filters: [String: Any], prepareCards: Bool = true) async throws -> IOSPage {
        var params = filters
        params["limit"] = 50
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

    private func cardImageKey(path: String, target: String, revision: Int) -> NSString {
        "\(revision)\u{0}\(path)\u{0}\(target)" as NSString
    }

    func cachedCardImage(path: String, target: String, revision: Int) -> UIImage? {
        cardImages.object(forKey: cardImageKey(path: path, target: target, revision: revision))
    }

    func cardImage(path: String, target: String, revision: Int, priority: TaskPriority) async -> UIImage? {
        if let cached = cachedCardImage(path: path, target: target, revision: revision) { return cached }
        let link = MarkdownTarget.link(target)
        guard let image = try? await core.cardThumbnail(target: link.target, sourcePath: path, wiki: link.wiki,
                                                       maxPixels: 600, expectedBinding: binding, priority: priority),
              !Task.isCancelled else { return nil }
        let decoded = UIImage(cgImage: image)
        cardImages.setObject(decoded, forKey: cardImageKey(path: path, target: target, revision: revision),
                             cost: image.bytesPerRow * image.height)
        return decoded
    }

    func directoryDetails() async throws -> (tags: [IOSTag], preferences: IOSTagPreferences, pins: IOSPins) {
        let indexed: IOSTags = try await read("listTags", ["flat": true])
        let preferences: IOSTagPreferences = try await read("getTagPreferences")
        let pins: IOSPins = try await read("getNotePins")
        return (indexed.tags, preferences, pins)
    }

    func object(_ operation: String, _ params: [String: Any] = [:]) async throws -> [String: Any] {
        _ = try await startupReconciliation?.value
        let data = try await core.perform(
            operation: operation, params: JSONSerialization.data(withJSONObject: params), expectedBinding: binding)
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        return result
    }
}
