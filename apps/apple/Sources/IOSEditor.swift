import struct Markdown.Document
import struct Markdown.Paragraph
import MemoCardCore
import PhotosUI
import SwiftUI

private struct PickedPhoto: Transferable {
    let bytes: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            PickedPhoto(bytes: try Data(contentsOf: file.file, options: .alwaysMapped))
        }
    }
}

@MainActor @Observable
final class PendingCapturePhoto: Identifiable {
    let id = UUID()
    let item: PhotosPickerItem
    var thumbnail: UIImage?
    @ObservationIgnored fileprivate var cancelImport: (() -> Void)?

    init(_ item: PhotosPickerItem) { self.item = item }

    fileprivate func read() async throws -> PickedPhoto? {
        guard let photo = try await item.loadTransferable(type: PickedPhoto.self) else { return nil }
        if let image = await NativeAssetImage.thumbnail(from: photo.bytes, maxPixels: 240) {
            thumbnail = UIImage(cgImage: image)
        }
        return photo
    }
}

@MainActor @Observable
final class IOSEditSession: Identifiable {
    let id: String
    let vault: IOSVault
    let draftKey: String
    let document = IOSNoteBlocks()
    let bodyHistory: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        manager.levelsOfUndo = 100
        return manager
    }()
    var holdsBodyFocus = false
    @ObservationIgnored var isEditingContent = false
    var formatMenu: IOSFormatMenu?
    var pendingFormatCommand: String?
    struct TagSuggestion: Equatable { let query: String; let caret: CGRect }
    var tagSuggestion: TagSuggestion?
    @ObservationIgnored weak var titleInput: UITextView?
    @ObservationIgnored weak var bodyInput: IOSBodyTextView?
    var imageLed = false
    var openingPhoto: IOSNoteOpeningPhoto?
    var preparingOpeningImages = false
    var coverImages: [String] = []
    private(set) var photoOrder: [String] = []
    private(set) var imagePaths: [String: String] = [:]
    private var leadingImageLayout: (path: String, images: [String], ratio: CGFloat)?
    var title: String { didSet { if oldValue != title { changed() } } }
    var body: String { didSet { if oldValue != body && !applyingSavedContent { changed() } } }
    var inheritedTags: [String] = [] { didSet { if oldValue != inheritedTags { changed() } } }
    struct Attachment: Codable, Equatable {
        var id = UUID()
        let path, markdown: String
        var thumbnail: UIImage?
        enum CodingKeys: String, CodingKey { case path, markdown }
    }
    enum CapturePhoto: Identifiable, Equatable {
        case pending(PendingCapturePhoto)
        case ready(Attachment)

        var id: UUID {
            switch self {
            case .pending(let photo): photo.id
            case .ready(let photo): photo.id
            }
        }
        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case let (.pending(a), .pending(b)): a === b
            case let (.ready(a), .ready(b)): a == b
            default: false
            }
        }
        var attachment: Attachment? { if case .ready(let photo) = self { photo } else { nil } }
        var pending: PendingCapturePhoto? { if case .pending(let photo) = self { photo } else { nil } }
    }
    fileprivate(set) var photos: [CapturePhoto] = [] {
        didSet { if oldValue.compactMap(\.attachment) != attachments { changed() } }
    }
    var attachments: [Attachment] { photos.compactMap(\.attachment) }
    fileprivate var nextPendingPhoto: PendingCapturePhoto? { photos.lazy.compactMap(\.pending).first }

    func movePhoto(_ id: UUID, to destination: UUID) {
        guard id != destination, let from = photos.firstIndex(where: { $0.id == id }),
              let to = photos.firstIndex(where: { $0.id == destination }) else { return }
        photos.move(fromOffsets: IndexSet(integer: from), toOffset: from < to ? to + 1 : to)
    }

    func removeAttachment(at path: String) {
        photos.removeAll { $0.attachment?.path == path }
    }
    var photoImportTask: Task<Bool, Never>?
    var isImportingPhotos: Bool { photoImportTask != nil }
    var hash: String?
    let openedHash: String?
    var hasLocalEdits: Bool { dirty || version != 0 || hash != openedHash }
    var path: String? {
        didSet { if path != oldValue { imagePaths.removeAll() } }
    }
    var failure: String?
    var autoCommit: Bool
    private var usesCaptureTitle: Bool
    private var hadContent = false
    private var dirty = false
    private var version = 0
    private var protectedVersion = -1
    private var recoveredFrom: [String: Any]?
    private var pendingProperties: [[String: Any]] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var writing: Task<Void, Error>?

    struct PreparedNote: Sendable {
        let body: IOSNoteBlocks.Parsed
        let imageLed: Bool

        init(_ note: IOSNote) {
            body = IOSNoteBlocks.parse(note.body)
            imageLed = note.isImageNote
        }
    }

    /// Reopen with the prepared content, but a fresh draft, selection and undo history.
    @MainActor struct RecentDetail {
        let note: IOSNote
        let prepared: PreparedNote
        private let imageRevision: Int
        private let paths: [String: String]
        private let layout: (path: String, images: [String], ratio: CGFloat)?

        init(note: IOSNote, prepared: PreparedNote, session: IOSEditSession, imageRevision: Int) {
            self.note = note
            self.prepared = prepared
            self.imageRevision = imageRevision
            paths = session.imagePaths
            layout = session.leadingImageLayout
        }

        func open(in vault: IOSVault, revision: Int) -> IOSEditSession {
            let session = IOSEditSession(vault: vault, note: note, prepared: prepared)
            if revision == imageRevision {
                session.imagePaths = paths
                session.leadingImageLayout = layout
            }
            return session
        }
    }

    init(
        vault: IOSVault, note: IOSNote? = nil, draft: [String: Any]? = nil, autoCommit: Bool = true,
        resumingCapture: Bool = false, prepared: PreparedNote? = nil
    ) {
        self.vault = vault
        let id = note?.id ?? draft?["id"] as? String ?? UUID().uuidString.lowercased()
        self.id = id
        draftKey = (resumingCapture ? draft?["draftKey"] as? String : nil) ?? UUID().uuidString.lowercased() + ":" + id
        title = resumingCapture ? "" : draft?["title"] as? String ?? note?.title ?? ""
        let captureSource = resumingCapture ? draft?["captureSource"] as? String : nil
        body = captureSource ?? draft?["body"] as? String ?? note?.body ?? ""
        path = draft?["relativePath"] as? String ?? note?.relativePath
        openedHash = draft?["baseHash"] as? String ?? note?.contentHash
        hash = openedHash
        self.autoCommit = autoCommit
        usesCaptureTitle = !autoCommit
        if let draft {
            inheritedTags = draft["inheritedTags"] as? [String] ?? []
            pendingProperties = draft["pendingProperties"] as? [[String: Any]] ?? []
            recoveredFrom = resumingCapture ? nil : recoverySource(draft)
            if resumingCapture, let bytes = UserDefaults.standard.data(forKey: "ios.capture.images." + draftKey),
                let images = try? JSONDecoder().decode([Attachment].self, from: bytes), !images.isEmpty
            {
                let suffix = images.map(\.markdown).joined(separator: "\n\n")
                if body == suffix {
                    body = ""
                    photos = images.map(CapturePhoto.ready)
                } else if body.hasSuffix("\n\n" + suffix) {
                    body.removeLast(suffix.count + 2)
                    photos = images.map(CapturePhoto.ready)
                }
            }
            dirty = true
            protectedVersion = captureSource != nil ? version : -1
        }
        if autoCommit {
            document.load(body, parsed: prepared?.body)
            if let note {
                photoOrder = note.photoOrder ?? []
                coverImages = note.cardPreview?.images ?? []
                imageLed = prepared?.imageLed ?? note.isImageNote
            }
        }
        if openedHash == nil { hadContent = hasNoteContent }
    }
    private var markdown: String {
        markdown(with: body)
    }
    private func markdown(with text: String) -> String {
        ([text] + attachments.map(\.markdown)).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    private var contentForSaving: (title: String, body: String) {
        guard usesCaptureTitle, title.isEmpty else { return (title, body) }
        let source = body as NSString
        var remainingTags = editableInlineTags(in: body).filter { $0.name != nil }[...]
        // Leave structural Markdown intact when deriving a title from the first text paragraph.
        var paragraphLines = IndexSet()
        for case let paragraph as Paragraph in Document(parsing: body).children {
            if let range = paragraph.range {
                paragraphLines.insert(integersIn: range.lowerBound.line...range.upperBound.line)
            }
        }
        for (index, line) in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let range = NSRange(line.startIndex..<line.endIndex, in: body)
            let tags = remainingTags.prefix { $0.range.location < NSMaxRange(range) }
            remainingTags = remainingTags.dropFirst(tags.count)
            guard paragraphLines.contains(index + 1) else { continue }
            if line.contains("![") || line.localizedCaseInsensitiveContains("<img"),
               ReadingBlock.parse(String(line)).contains(where: { !$0.images.isEmpty }) { continue }
            let text = NSMutableString(string: String(line))
            for tag in tags.reversed() {
                text.deleteCharacters(in: NSRange(location: tag.range.location - range.location, length: tag.range.length))
            }
            let heading = (text as String).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !heading.isEmpty else { continue }
            if !tags.isEmpty {
                let labels = tags.map { source.substring(with: $0.range) }.joined(separator: " ")
                return (heading, source.replacingCharacters(in: range, with: labels))
            }
            let before = body[..<line.startIndex], after = body[line.endIndex...]
            if before.allSatisfy(\.isWhitespace) { return (heading, String(after.drop(while: \.isNewline))) }
            return (heading, String(before + after.dropFirst()))
        }
        return (title, body)
    }
    func reorderPhotos(_ original: [String], to ordered: [String]) async throws {
        try await flush()
        let layout = document.imageLayout(imageNote: imageLed, covers: coverImages, paths: imagePaths, order: photoOrder)
        let groups = ([layout.gallery] + layout.rows.map(\.pictures)).map { $0.map(\.orderID) }
        guard let hash, groups.contains(original), original.count == ordered.count, Set(original) == Set(ordered) else {
            throw VaultError(code: "PHOTOS_CHANGED", message: "图片已更改，请重新打开排序。")
        }
        let order = groups.flatMap { $0 == original ? ordered : $0 }
        let updated: IOSNote = try await vault.read("updateNoteProperty", [
            "id": id, "baseHash": hash, "name": NotePhotoOrder.propertyKey, "type": "list", "value": order
        ])
        self.hash = updated.contentHash
        photoOrder = order
    }

    private(set) var deletingPhoto = false

    func deletePhoto(_ photoID: String) async throws -> String? {
        let changed = VaultError(code: "PHOTOS_CHANGED", message: "图片已更改，请重新打开笔记。")
        guard !deletingPhoto else { throw changed }
        deletingPhoto = true
        defer { deletingPhoto = false }
        try await flush()
        let layout = document.imageLayout(imageNote: imageLed, covers: coverImages, paths: imagePaths, order: photoOrder)
        let groups = imageLed ? [layout.gallery] : layout.rows.map(\.pictures)
        guard let hash, document.source == body, let group = groups.first(where: { $0.contains { $0.orderID == photoID } }),
              let index = group.firstIndex(where: { $0.orderID == photoID }) else { throw changed }
        let photo = group[index]
        func matches(_ target: String) -> Bool {
            if imageLed { return (imagePaths[target] ?? target) == (imagePaths[photo.target] ?? photo.target) }
            return target == photo.target
        }
        let occurrence = group.filter { $0.blockID == photo.blockID && $0.target == photo.target && $0.occurrence < photo.occurrence }.count
        let newBody = document.removingPhotoReferences(matching: matches, blockID: imageLed ? nil : photo.blockID, occurrenceInBlock: occurrence)
        let covers = imageLed ? Set(coverImages.filter(matches)) : []
        guard newBody != body || !covers.isEmpty else { throw changed }
        let order = photoOrder.isEmpty ? nil : groups.flatMap { $0.compactMap { $0.afterRemoving(photo)?.orderID } }
        let task = Task { @MainActor in
            defer { writing = nil }
            self.hash = try await vault.core.removePhotoFromNote(id: id, baseHash: hash, body: newBody, covers: covers,
                                                                 remainingOrder: order, expectedBinding: vault.binding)
            applyingSavedContent = true
            body = newBody
            applyingSavedContent = false
            document.load(newBody)
            coverImages.removeAll { covers.contains($0) }
            if let order { photoOrder = order }
        }
        writing = task
        try await task.value
        let remaining = group.compactMap { $0.afterRemoving(photo) }
        return remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].orderID
    }

    func prepareLeadingImage() async {
        guard imageLed, let path else { return }
        let candidates = document.imageLayout(imageNote: true, covers: coverImages, paths: [:], order: photoOrder).gallery.map(\.target)
        await resolveImagePaths(for: candidates)
        var seen = Set<String>()
        let images = candidates.filter { seen.insert(imagePaths[$0] ?? $0).inserted }
        guard !images.isEmpty else { return }
        let ratio = await IOSNoteImages.measuredAspectRatio(for: images, path: path, vault: vault)
        if !Task.isCancelled { leadingImageLayout = (path, images, ratio) }
    }
    func resolveImagePaths(for targets: [String]) async {
        guard targets.count > 1, let path else { return }
        var resolved: [String: String] = [:]
        for target in targets where imagePaths[target] == nil {
            guard !Task.isCancelled else { return }
            let link = MarkdownTarget.link(target)
            resolved[target] = try? await vault.core.noteImagePath(target: link.target, sourcePath: path, wiki: link.wiki, expectedBinding: vault.binding)
        }
        if !resolved.isEmpty, self.path == path, !Task.isCancelled { imagePaths.merge(resolved) { _, new in new } }
    }
    func preparedAspectRatio(for images: [String]) -> CGFloat? {
        guard let leadingImageLayout, leadingImageLayout.path == path, leadingImageLayout.images == images else { return nil }
        return leadingImageLayout.ratio
    }
    func openingPhoto(in targets: [String]) -> IOSNoteOpeningPhoto? {
        guard let photo = openingPhoto else { return nil }
        if targets.contains(photo.target) { return photo }
        guard let path = imagePaths[photo.target], let target = targets.first(where: { imagePaths[$0] == path }) else { return nil }
        return IOSNoteOpeningPhoto(target: target, thumbnail: photo.thumbnail, aspectRatio: photo.aspectRatio, aboveTitle: photo.aboveTitle)
    }
    private var hasNoteContent: Bool {
        !attachments.isEmpty || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var nonempty: Bool { hasNoteContent || !pendingProperties.isEmpty }
    var captureTags: [String] { inlineTags(body) }
    var canRecord: Bool {
        !isImportingPhotos && (!attachments.isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    private var applyingSavedContent = false
    func acceptTagEdit(_ note: IOSNote, previousHash: String) {
        guard note.id == id, hash == previousHash, !dirty else { return }
        applyingSavedContent = true
        body = note.body
        hash = note.contentHash
        applyingSavedContent = false
    }

    func applyNewProperty(_ change: [String: Any]) async throws {
        pendingProperties.append(change)
        changed()
        try await flush()
    }
    func selectFolder(_ folder: String?) {
        guard hash == nil else { return }
        path = folder.map { ($0.isEmpty ? "" : $0 + "/") + id + ".md" }
        changed()
    }
    func keepDraft() async throws {
        timer?.cancel()
        autoCommit = false
        try await protect()
    }
    func continueCaptureAsPage() {
        let content = contentForSaving
        title = content.title
        body = markdown(with: content.body)
        photos = []
        usesCaptureTitle = false
        autoCommit = true
    }
    func changed() {
        if openedHash == nil, !hadContent { hadContent = hasNoteContent }
        dirty = true
        version += 1
        timer?.cancel()
        timer = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
                guard let self else { return }
                try await protect()
                try await Task.sleep(for: .milliseconds(550))
                if autoCommit { try await flush() }
            } catch is CancellationError {} catch { self?.failure = error.localizedDescription }
        }
    }
    func protect() async throws { try await serialize(commit: false) }
    func flush() async throws { try await serialize(commit: true) }

    func flushOnExit() async throws -> Bool {
        try await serialize(commit: true, discardClearedNote: true)
        return openedHash == nil && hadContent && hash == nil
    }
    private var clearedNewNote: Bool { openedHash == nil && hadContent && !nonempty && hash != nil }

    private func hasSavedMetadata() async throws -> Bool {
        let note: IOSNote = try await vault.read("getNote", ["id": id])
        if !note.tags.isEmpty || note.contentTypeOverride != nil { return true }
        let fields = try await vault.object("getNoteProperties", ["id": id])
        guard let properties = fields["properties"] as? [[String: Any]] else { return true }
        return properties.contains { field in
            if field["type"] as? String == "unsupported" { return true }
            switch field["value"] {
            case let value as String: return !value.isEmpty
            case let value as [String]: return !value.isEmpty
            case let value as Bool: return value
            default: return true
            }
        }
    }

    private func serialize(commit: Bool, discardClearedNote: Bool = false) async throws {
        while let writing { try await writing.value }
        guard (dirty && (commit || protectedVersion != version)) || (discardClearedNote && clearedNewNote) else { return }
        let task = Task { @MainActor in
            defer { writing = nil }
            do {
                repeat {
                    if dirty { try await write(commit: commit) }
                    if discardClearedNote, !dirty, clearedNewNote, let hash, try await !hasSavedMetadata(), !dirty {
                        _ = try await vault.object("deleteNote", ["id": id, "baseHash": hash])
                        self.hash = nil
                        protectedVersion = -1
                    }
                } while commit && dirty
                failure = nil
            } catch {
                failure = error.localizedDescription
                throw error
            }
        }
        writing = task
        try await task.value
    }
    private func write(commit: Bool) async throws {
        let before = version
        let content = contentForSaving
        var request: [String: Any] = [
            "id": id, "title": content.title, "body": markdown(with: content.body), "tags": [] as [String], "draftKey": draftKey,
            "inheritedTags": hash == nil ? inheritedTags : [],
        ]
        request["baseHash"] = hash
        request["relativePath"] = path
        request["recoveredFrom"] = recoveredFrom
        request["pendingProperties"] = pendingProperties
        if hash == nil && !nonempty {
            if protectedVersion >= 0 || recoveredFrom != nil {
                let empty = try await vault.object("saveDraft", request)
                _ = try await vault.object("deleteDraft", recoverySource(empty).merging(["id": id]) { $1 })
            }
            dirty = before != version
            return
        }
        if protectedVersion != before {
            var draft = request
            if content.body != body { draft["captureSource"] = markdown }
            let savedAttachments = attachments
            _ = try await vault.object("saveDraft", draft)
            if !autoCommit {
                let storageKey = "ios.capture.images." + draftKey
                if savedAttachments.isEmpty {
                    UserDefaults.standard.removeObject(forKey: storageKey)
                } else {
                    UserDefaults.standard.set(try JSONEncoder().encode(savedAttachments), forKey: storageKey)
                }
            }
            protectedVersion = before
        }
        guard commit else { return }
        let note: IOSNote = try await vault.read("saveNote", request)
        hash = note.contentHash
        path = note.relativePath
        if !pendingProperties.isEmpty {
            request["baseHash"] = hash
            request["relativePath"] = path
            _ = try await vault.object("saveDraft", request)
            while var change = pendingProperties.first {
                change["id"] = id
                change["baseHash"] = hash
                let result = try await vault.object("updateNoteProperty", change)
                hash = result["contentHash"] as? String ?? hash
                pendingProperties.removeFirst()
                request["pendingProperties"] = pendingProperties
                request["baseHash"] = hash
                let draft = try await vault.object("saveDraft", request)
                if pendingProperties.isEmpty {
                    _ = try await vault.object("deleteDraft", recoverySource(draft).merging(["id": id]) { $1 })
                }
            }
        }
        recoveredFrom = nil
        protectedVersion = -1
        dirty = version != before
    }
    func importPhoto(_ item: PhotosPickerItem, preview: PendingCapturePhoto? = nil) async throws -> VaultStore.ImportedAttachment {
        // A new quick capture uses the vault's default note directory. There is no saved note to locate.
        let noteID = preview != nil && path == nil && hash == nil ? nil : id
        async let capturePhoto = preview?.read()
        if let live = try await item.loadTransferable(type: PHLivePhoto.self) {
            try Task.checkCancellation()
            let directory = try await IOSLivePhotoImport.prepare(live)
            defer { try? FileManager.default.removeItem(at: directory) }
            try Task.checkCancellation()
            let imported = try await vault.core.importLivePhoto(from: directory, noteID: noteID, requestedPath: path, expectedBinding: vault.binding)
            if preview == nil { IOSPhotoLink.remember(item, root: vault.url, path: imported.relativePath) }
            return imported
        }
        let still = preview == nil ? try await item.loadTransferable(type: PickedPhoto.self) : try await capturePhoto
        try Task.checkCancellation()
        guard let photo = still else {
            throw VaultError(code: "INVALID_ATTACHMENT", message: "未能从相册读取这张图片，请重新选择。")
        }
        let imported = try await vault.core.importAttachment(photo.bytes, noteID: noteID, requestedPath: path, expectedBinding: vault.binding)
        if preview == nil { IOSPhotoLink.remember(item, root: vault.url, path: imported.relativePath) }
        return imported
    }
    func cancelPhoto(_ photo: PendingCapturePhoto) {
        photos.removeAll { $0.pending === photo }
        photo.cancelImport?()
        photo.cancelImport = nil
    }

    fileprivate func attach(_ photo: PendingCapturePhoto) async throws {
        // Photos can finish a transfer after cancellation. Release the queue as soon as the user removes its tile.
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let task = Task { @MainActor in
                do {
                    try Task.checkCancellation()
                    let imported = try await importPhoto(photo.item, preview: photo)
                    if Task.isCancelled {
                        do { try await vault.core.discardUnattachedImport(imported, expectedBinding: vault.binding) }
                        catch { failure = error.localizedDescription }
                        return
                    }
                    if let index = photos.firstIndex(where: { $0.id == photo.id }) {
                        IOSPhotoLink.remember(photo.item, root: vault.url, path: imported.relativePath)
                        photos[index] = .ready(Attachment(id: photo.id, path: imported.relativePath,
                                                         markdown: "![](" + imported.markdownPath + ")", thumbnail: photo.thumbnail))
                    }
                    done.resume()
                } catch {
                    if !Task.isCancelled { done.resume(throwing: error) }
                }
                photo.cancelImport = nil
                photos.removeAll { $0.pending === photo }
            }
            photo.cancelImport = {
                task.cancel()
                done.resume()
            }
        }
    }
}
func recoverySource(_ draft: [String: Any]) -> [String: Any] {
    var source = draft.filter { ["draftKey", "revision", "unscoped"].contains($0.key) }
    source["scope"] = draft["recoveryScope"]
    return source
}

private extension NativeHost {
    func importPhotos(_ items: [PhotosPickerItem], into session: IOSEditSession) {
        guard !items.isEmpty, !busy, capture === session, vault === session.vault else { return }
        session.photos.append(contentsOf: items.map { .pending(PendingCapturePhoto($0)) })
        guard !session.isImportingPhotos else { return }
        session.photoImportTask = Task { @MainActor in
            defer {
                session.photos.removeAll { $0.pending != nil }
                session.photoImportTask = nil
                self.render()
            }
            var errors: [String] = []
            var index = 0
            repeat {
                while let photo = session.nextPendingPhoto {
                    guard self.vault === session.vault, self.capture === session else { return false }
                    index += 1
                    do { try await session.attach(photo) }
                    catch { errors.append("第 \(index) 张：\(error.localizedDescription)") }
                    self.render()
                }
                do { try await session.protect() }
                catch { errors.append(error.localizedDescription) }
            } while session.nextPendingPhoto != nil
            if !errors.isEmpty { self.problem = errors.joined(separator: "\n") }
            return errors.isEmpty
        }
        render()
    }
}

struct IOSPhotoButton: View {
    let session: IOSEditSession
    let host: NativeHost
    @State private var photos: [PhotosPickerItem] = []
    var body: some View {
        PhotosPicker(selection: $photos, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
            Image("Sidebar-tag-image").renderingMode(.template).resizable().scaledToFit().frame(width: 20, height: 20).frame(
                width: 44, height: 44)
        }
        .accessibilityLabel("添加图片")
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            host.importPhotos(items, into: session)
        }
    }
}

private func noteAppearanceKey(vaultID: String?, noteID: String) -> String {
    "ios.note.font." + (vaultID ?? "") + "." + noteID
}

private func noteAppearanceOverrides(for key: String) -> [String: String] {
    UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
}

private struct IOSDetailTitle: View {
    let appearance: IOSAppearance
    @Binding var title: String
    let imageAboveTitle: Bool
    var onCreate: ((UITextView) -> Void)?
    var onFocus: (Bool) -> Void = { _ in }
    var onReturn: ((String) -> Void)?
    @ScaledMetric(relativeTo: .title) private var size: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 28 : 32

    var body: some View {
        let font = IOSTypography.noteFont(appearance["headingFont"], size: size, bold: true)
        TitleInput(title: $title, font: font, color: appearance.foreground.text, onCreate: onCreate, onFocus: onFocus, onReturn: onReturn)
            .padding(.top, imageAboveTitle ? 16 - size * 5 / 28 : 0)
    }

    private struct TitleInput: UIViewRepresentable {
        @Binding var title: String
        let font: UIFont
        let color: UIColor
        let onCreate: ((UITextView) -> Void)?
        let onFocus: (Bool) -> Void
        let onReturn: ((String) -> Void)?

        final class Input: UITextView, UITextViewDelegate {
            var onEdit: ((String) -> Void)?
            var onFocus: ((Bool) -> Void)?
            var onReturn: ((String) -> Void)?

            override func draw(_ rect: CGRect) {
                super.draw(rect)
                guard !hasText, let font else { return }
                ("标题" as NSString).draw(at: .zero, withAttributes: [.font: font, .foregroundColor: UIColor.placeholderText])
            }

            func textViewDidChange(_ view: UITextView) {
                setNeedsDisplay()
                if markedTextRange == nil { onEdit?(text) }
            }
            func textViewDidBeginEditing(_ view: UITextView) { onFocus?(true) }
            func textViewDidEndEditing(_ view: UITextView) {
                textViewDidChange(view)
                onFocus?(false)
            }
            func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
                guard replacement == "\n" || replacement == "\r", markedTextRange == nil, let onReturn else { return true }
                let source = text as NSString
                if range.location < source.length {
                    text = source.substring(to: range.location)
                    textViewDidChange(view)
                }
                // Let the paragraph take first responder directly so UIKit keeps the keyboard onscreen.
                onReturn(source.substring(from: NSMaxRange(range)))
                return false
            }
        }

        func makeUIView(context: Context) -> Input {
            let view = Input()
            view.delegate = view
            view.backgroundColor = .clear
            view.textContainerInset = .zero
            view.textContainer.lineFragmentPadding = 0
            view.isScrollEnabled = false
            view.returnKeyType = .default
            view.accessibilityLabel = "标题"
            view.accessibilityIdentifier = "editor-title"
            onCreate?(view)
            return view
        }
        func updateUIView(_ view: Input, context: Context) {
            view.onEdit = { title = $0 }
            view.onFocus = onFocus
            view.onReturn = onReturn
            if view.isEditable != (onReturn != nil) { view.isEditable = onReturn != nil }
            if view.font != font { view.font = font; view.setNeedsDisplay() }
            if view.textColor != color { view.textColor = color }
            if view.markedTextRange == nil, view.text != title { view.text = title; view.setNeedsDisplay() }
        }
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: Input, context: Context) -> CGSize? {
            guard let width = proposal.width, width > 0 else { return nil }
            let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
            return CGSize(width: width, height: max(height, font.lineHeight))
        }
    }
}

struct IOSNoteOpeningPreview: View {
    let host: NativeHost
    let route: IOSLibraryEditorRoute
    let showsBodySkeleton: Bool
    @State private var loadedThumbnail: UIImage?

    var body: some View {
        let photo = route.photo
        let image = photo?.thumbnail ?? loadedThumbnail
        let aboveTitle = photo?.aboveTitle == true && image != nil
        let key = noteAppearanceKey(vaultID: host.status?.vaultId, noteID: route.noteID)
        let appearance = host.appearance.applyingNoteOverrides(noteAppearanceOverrides(for: key))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if aboveTitle, let image { cover(image) }
                IOSDetailTitle(appearance: appearance, title: .constant(route.summary.displayTitle),
                               imageAboveTitle: aboveTitle)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(route.summary.displayTitle)
                    .accessibilityAddTraits(.isHeader)
                if !aboveTitle, let image { cover(image).padding(.top, 16) }
                if showsBodySkeleton {
                    GeometryReader { geometry in
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach([0.96, 0.88, 0.59], id: \.self) { fraction in
                                RoundedRectangle(cornerRadius: host.appearance.corners.compact)
                                    .fill(Color(uiColor: IOSSemanticColors.fillSubtle))
                                    .frame(width: geometry.size.width * fraction, height: 12)
                            }
                        }
                    }
                    .frame(height: 60)
                    .padding(.top, 16)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("正在加载正文")
                }
            }
            .padding(.horizontal, appearance.bodyMargin)
            .frame(maxWidth: IOSTypography.bodyColumnWidth)
            .frame(maxWidth: .infinity).padding(.top, 12)
        }
        .task(id: route) {
            guard let vault = host.vault, let photo, photo.thumbnail == nil else { return }
            let thumbnail = await vault.cardImage(path: route.summary.relativePath, target: photo.target, revision: host.revision, priority: .userInitiated)
            if !Task.isCancelled { loadedThumbnail = thumbnail }
        }
    }

    private func cover(_ image: UIImage) -> some View {
        let ratio = route.photo?.aspectRatio ?? max(IOSNoteImages.minimumAspectRatio, image.size.width / image.size.height)
        return Color.clear.aspectRatio(ratio, contentMode: .fit)
            .overlay { IOSDetailWidthImage(image: image) }
            .background(Color(uiColor: IOSSemanticColors.fillSubtle))
            .detailPhotoTransition(route, corners: host.appearance.corners)
            .accessibilityHidden(true)
    }
}

@MainActor @Observable
private final class WholeBodyDraft: Identifiable {
    let original: String
    var text: String
    var selection: NSRange
    var composing = false
    var conflict = false

    init(_ source: String, selection: NSRange) {
        original = source
        text = source
        self.selection = selection
    }
}

private struct WholeBodyInput: UIViewRepresentable {
    let draft: WholeBodyDraft
    let appearance: IOSAppearance
    @ScaledMetric(relativeTo: .body) private var size = IOSTypography.fontSize

    final class Input: UITextView, UITextViewDelegate {
        var draft: WholeBodyDraft?
        var initialSelection: NSRange?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, let selection = initialSelection else { return }
            initialSelection = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.becomeFirstResponder()
                self.selectedRange = selection
            }
        }
        func textViewDidChange(_ view: UITextView) {
            draft?.composing = markedTextRange != nil
            if markedTextRange == nil { draft?.text = text }
        }
        override func unmarkText() {
            super.unmarkText()
            textViewDidChange(self)
        }
        func textViewDidChangeSelection(_ view: UITextView) { draft?.selection = selectedRange }
    }
    func makeUIView(context: Context) -> Input {
        let view = Input()
        if #available(iOS 26.0, *) { view.topEdgeEffect.style = .soft }
        view.hideScrollIndicators()
        view.text = draft.text
        view.draft = draft
        view.delegate = view
        view.initialSelection = draft.selection
        view.textContainer.lineFragmentPadding = 0
        view.textContainerInset = UIEdgeInsets(top: 16, left: 0, bottom: 16, right: 0)
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.smartInsertDeleteType = .no
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.accessibilityIdentifier = "editor-whole-body"
        view.accessibilityLabel = "正文 Markdown"
        return view
    }
    func updateUIView(_ view: Input, context: Context) {
        guard view.markedTextRange == nil else { return }
        let font = IOSTypography.noteFont(appearance["bodyFont"], size: size)
        var attributes = appearance.bodyTextAttributes(for: font)
        attributes[.foregroundColor] = appearance.foreground.text
        guard !(view.typingAttributes as NSDictionary).isEqual(to: attributes) else { return }
        view.textStorage.addAttributes(attributes, range: NSRange(location: 0, length: view.textStorage.length))
        view.typingAttributes = attributes
    }
}

struct IOSEditor<Placeholder: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let host: NativeHost
    let session: IOSEditSession?
    let showsBackButton: Bool
    @ViewBuilder let placeholder: () -> Placeholder
    @ObservedObject private var chromeState: NativeSurfaceState
    @State private var typography = false
    @State private var properties = false
    @State private var folders: [String]?
    @State private var showsFinishButton = false
    @State private var finishing = false
    @State private var finishRequest = 0

    init(host: NativeHost, session: IOSEditSession?, showsBackButton: Bool = false,
         @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.host = host
        self.session = session
        self.showsBackButton = showsBackButton
        self.placeholder = placeholder
        chromeState = host.nativeSurfaceStore.state(for: "chrome")
    }

    var body: some View {
        // Keep the stack's navigation bar visible when navigating between the collection and detail.
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if colorScheme == .light { Color.white.ignoresSafeArea() }
            }
            .toolbar { editorToolbar }
            .disabled(session?.deletingPhoto == true)
    }

    @ToolbarContentBuilder private var editorToolbar: some ToolbarContent {
        if showsBackButton {
            ToolbarItem(placement: .topBarLeading) { backButton }
        }
        if let chrome = chromeState.surface {
            ToolbarItem(placement: .topBarTrailing) {
                NativeToolbarButtonPair(appearance: host.appearance) {
                    Button(action: openProperties) {
                        Image("Editor-Profile").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 20, height: 20)
                            .foregroundStyle(host.appearance.primaryIcon)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("查看属性")
                    .disabled(session == nil)
                    .accessibilityHidden(session == nil)
                    pageMenu(chrome)
                }
            }
        }
        if showsFinishButton {
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) { finishButton }
        }
    }

    private var content: some View {
        // Keep one toolbar host when the loading placeholder is replaced by the editor.
        ZStack {
            if let session {
                IOSEditorContent(host: host, session: session, typography: $typography, properties: $properties,
                                 showsFinishButton: $showsFinishButton, finishing: $finishing,
                                 finishRequest: finishRequest).id(session.draftKey)
            } else {
                placeholder()
            }
        }
        .confirmationDialog(
            "选择保存目录", isPresented: Binding(get: { folders != nil }, set: { if !$0 { folders = nil } }), presenting: folders
        ) { paths in
            Button("笔记库默认目录") { session?.selectFolder(nil) }
            ForEach(paths.filter { !$0.isEmpty }, id: \.self) { folder in Button(folder) { session?.selectFolder(folder) } }
        }
        .onChange(of: session?.draftKey) { _, _ in
            typography = false
            properties = false
            folders = nil
            showsFinishButton = false
            finishing = false
        }
    }

    private var backButton: some View {
        Button(action: closeEditor) {
            Image(systemName: "chevron.left").foregroundStyle(host.appearance.primaryIcon)
        }
        .accessibilityLabel("返回")
    }

    private func closeEditor() {
        host.run { try await host.closeEditor() }
    }

    private func openProperties() {
        guard let session else { return }
        host.keyWindow?.endEditing(true)
        host.run {
            try await session.flush()
            if host.editor === session { properties = true }
        }
    }

    private func pageMenu(_ chrome: NativeSurface) -> some View {
        NativePageMenu(host: host, chrome: chrome, hitSize: 44) {
            if let session, session.hash == nil {
                Button {
                    host.run {
                        let paths = try await session.vault.object("listFolders")["folders"] as? [String] ?? []
                        if host.editor === session { folders = paths }
                    }
                } label: {
                    Label("选择保存目录", image: "Editor-Folder01")
                }
            }
            Button { typography = true } label: {
                Label("外观和布局", image: "Editor-SlidersHorizontal")
            }
            Divider()
        }
        .allowsHitTesting(session != nil)
        .accessibilityHidden(session == nil)
    }

    private var finishButton: some View {
        Button { finishRequest += 1 } label: {
            Image(decorative: IOSEditorIcon.tick.rawValue)
                .resizable().scaledToFit().frame(width: 24, height: 24)
                .foregroundStyle(host.appearance.primaryIcon)
        }
        .disabled(finishing)
        .accessibilityLabel("保存并完成编辑")
        .accessibilityIdentifier("editor-finish")
    }
}

private struct IOSNoteTypographySheet: View {
    @Environment(\.colorScheme) private var colorScheme
    let appearance: IOSAppearance
    @Binding var overrides: [String: String]

    private let inherited = NativeAction(id: "", title: "跟随全局设置")

    private func selection(for field: NativeField) -> Binding<String> {
        Binding(get: { field.options?.first { $0.id == overrides[field.id] }?.id ?? inherited.id },
                set: { overrides[field.id] = $0 == inherited.id ? nil : $0 })
    }

    var body: some View {
        let fonts = appearance.fields(typography: false).filter { $0.id == "headingFont" || $0.id == "bodyFont" }
        IOSGroupedSheet(appearance: appearance, title: "外观和布局") {
            IOSGroupedSheetList(spacing: appearance.usesMinimalTheme(in: colorScheme) ? 32 : 24) {
                IOSGroupedSection(heading: "字体") {
                    rows(fonts)
                }
                IOSGroupedSection(heading: "内容风格") {
                    rows(appearance.fields(typography: true))
                }
            }
        }
    }

    private func rows(_ fields: [NativeField]) -> some View {
        IOSGroupedRows(items: fields, dividerInset: IOSGroupedList.categoryTextInset) { item in
            IOSChoiceMenuRow(title: item.title, options: [inherited] + (item.options ?? []),
                             selection: selection(for: item)) {
                IOSGroupedRowLabel(title: item.title) {
                    if let asset = NativeSettingsPage.rowIcons[item.id] {
                        Image(asset).renderingMode(.template).resizable().scaledToFit()
                            .frame(width: IOSGroupedList.iconSize, height: IOSGroupedList.iconSize)
                    }
                }
            }
        }
    }
}

private struct IOSEditorContent: View {
    let host: NativeHost
    @Bindable var session: IOSEditSession
    @Binding var typography: Bool
    @Binding var properties: Bool
    @Binding var showsFinishButton: Bool
    @Binding var finishing: Bool
    let finishRequest: Int
    private var document: IOSNoteBlocks { session.document }
    @ScaledMetric(relativeTo: .body) private var codeToolbarIconSize: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var titleFocused = false
    @State private var outlineTarget: UUID?
    @State private var bodyScrollTarget: UUID?
    @State private var bodyViewportWidth: CGFloat = 0
    @State private var pendingBodyTag: String?
    @State private var wholeBody: WholeBodyDraft?
    @State private var choosingPhoto = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var table = false
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var returnAnchor: IOSBodyAnchor?
    @State private var photoAnchor: IOSBodyAnchor?
    @State private var linkSheet: LinkSheet?
    @State private var failedBatch: PhotoBatch?
    private struct LinkSheet: Identifiable {
        let id = UUID()
        let anchor: IOSBodyAnchor
        let existing: Bool
        let target, label: String
        let wiki: Bool
    }
    private struct PhotoBatch {
        let anchor: IOSBodyAnchor?
        let items: [PhotosPickerItem]
        var paths: [Int: String] = [:]
        var errors: [String] = []
    }
    @State private var noteOverrides: [String: String] = [:]
    private var appearanceKey: String { noteAppearanceKey(vaultID: host.status?.vaultId, noteID: session.id) }
    private var noteAppearance: IOSAppearance { host.appearance.applyingNoteOverrides(noteOverrides) }
    private static let saveCommand = "保存笔记"
    private var editing: Bool { !session.holdsBodyFocus && (titleFocused || document.focused != nil) }
    private var editingContent: Bool {
        editing || session.holdsBodyFocus || properties || wholeBody != nil || linkSheet != nil || table || choosingPhoto || host.busy
    }

    init(host: NativeHost, session: IOSEditSession, typography: Binding<Bool>, properties: Binding<Bool>,
         showsFinishButton: Binding<Bool>, finishing: Binding<Bool>, finishRequest: Int) {
        self.host = host
        self.session = session
        _typography = typography
        _properties = properties
        _showsFinishButton = showsFinishButton
        _finishing = finishing
        self.finishRequest = finishRequest
    }

    private var editorContent: some View {
        let appearance = noteAppearance
        let bodyPadding = appearance.bodyMargin
        let bodyMaxWidth = IOSTypography.bodyColumnWidth
        let tableScrollInset = bodyPadding + max(0, (bodyViewportWidth - bodyMaxWidth) / 2)
        let headings = editing || session.holdsBodyFocus ? [] : document.blocks.filter {
            $0.level != nil && !$0.payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return ScrollViewReader { proxy in
            ScrollView {
                IOSBlockEditor(host: host, session: session, document: document,
                               tableScrollInset: tableScrollInset, editingContent: editingContent, selection: $selection) { imageAboveTitle in
                    header(imageAboveTitle: imageAboveTitle, appearance: appearance)
                }
                .environment(\.iosAppearance, appearance)
                .padding(.horizontal, bodyPadding).padding(.bottom, 32)
                .frame(maxWidth: bodyMaxWidth)
                .frame(maxWidth: .infinity).padding(.top, 12)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { bodyViewportWidth = $0 }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: bodyScrollTarget) { _, id in
                if let id {
                    proxy.scrollTo(id, anchor: .center)
                    bodyScrollTarget = nil
                }
            }
            .onChange(of: outlineTarget) { _, id in
                if let id {
                    proxy.scrollTo(id, anchor: .top)
                    outlineTarget = nil
                }
            }
        }
        .overlayPreferenceValue(CaptureCaretAnchor.self) { caret in
            if let caret, let query = session.tagSuggestion?.query, session.formatMenu == nil, !session.holdsBodyFocus {
                GeometryReader { geometry in
                    InlineTagSuggestions(host: host, identifier: "body-tag-suggestions", choose: insertTag,
                        dismiss: { session.tagSuggestion = nil }, tags: host.tags, query: query,
                        caret: geometry[caret], size: geometry.size, cardTop: 0, toolbarHeight: 0)
                }
            }
        }
        .overlay {
            if let menu = session.formatMenu {
                IOSFormatMenuPanel(menu: menu, select: { title in
                    session.formatMenu = nil
                    format(title, at: menu.anchor)
                }, dismiss: { session.formatMenu = nil })
                .id(menu.id)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let pending = session.pendingFormatCommand {
                    Text("选字后执行「" + pending + "」").font(.footnote)
                        .padding(.horizontal, 12).padding(.vertical, 4).background(.regularMaterial, in: Capsule())
                        .accessibilityIdentifier("editor-format-pending")
                }
                bodyAccessory
                if !headings.isEmpty {
                    outlineMenu(headings)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, bodyPadding)
                        .frame(maxWidth: bodyMaxWidth)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                }
            }
        }
    }

    private var editorSurface: some View {
        editorContent
        .onChange(of: document.focused) { _, _ in session.formatMenu = nil }
        .onChange(of: document.caret) { _, _ in session.formatMenu = nil }
        .onChange(of: titleFocused) { _, focused in
            if !focused, session.pendingFormatCommand == Self.saveCommand { session.pendingFormatCommand = nil }
        }
        .onChange(of: editingContent, initial: true) { _, active in session.isEditingContent = active }
        .onChange(of: editing, initial: true) { _, editing in
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.24)) {
                showsFinishButton = editing
            }
        }
        .onChange(of: finishRequest) { _, _ in finishEditing() }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification))) { notice in
            guard titleFocused, session.pendingFormatCommand == Self.saveCommand,
                  let input = notice.object as? (UIView & UITextInput), input.isFirstResponder, input.markedTextRange == nil else { return }
            DispatchQueue.main.async { finishEditing() }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            if UserDefaults.standard.bool(forKey: "qa.observeEditorKeyboard") { EditorKeyboardDismissals() }
        }
        #endif
    }

    var body: some View {
        editorSurface
        .photosPicker(isPresented: $choosingPhoto, selection: $photos, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            importBatch(PhotoBatch(anchor: photoAnchor, items: items))
        }
        .onChange(of: choosingPhoto) { _, open in if !open { resumeEditing() } }
        .alert("部分图片导入失败", isPresented: Binding(get: { failedBatch != nil }, set: { if !$0 { failedBatch = nil } }), presenting: failedBatch) { batch in
            Button("重试失败项") { importBatch(batch) }
            if !batch.paths.isEmpty { Button("插入已导入的图片") { placePhotos(batch) } }
            Button("取消", role: .cancel) {}
        } message: { batch in Text(batch.errors.joined(separator: "\n")) }
        .sheet(item: $linkSheet, onDismiss: resumeEditing) { sheet in
            IOSLinkComposer(vault: session.vault, existing: sheet.existing, wiki: sheet.wiki, target: sheet.target, label: sheet.label,
                            apply: { target, label, wiki in applyLink(sheet.anchor, target: target, label: label, wiki: wiki) },
                            remove: { applyLink(sheet.anchor, target: nil, label: sheet.label, wiki: sheet.wiki) })
        }
        .sheet(isPresented: $table, onDismiss: resumeEditing) {
            IOSTableComposer {
                if let anchor = returnAnchor, session.insertBlock($0, kind: .table, at: anchor) {
                    returnAnchor = nil
                } else { host.problem = "正文已变化，请重新选择插入位置。" }
                table = false
            }
        }
        .sheet(isPresented: $properties, onDismiss: locatePendingBodyTag) {
            IOSProperties(host: host, session: session) { name in
                pendingBodyTag = name
                properties = false
            }
        }
        .sheet(item: $wholeBody, onDismiss: resumeEditing) { draft in
            IOSSheetNavigationStack {
                let appearance = noteAppearance
                WholeBodyInput(draft: draft, appearance: appearance)
                    .padding(.horizontal, appearance.bodyMargin)
                    .frame(maxWidth: IOSTypography.bodyColumnWidth)
                    .navigationTitle("正文全文（Markdown）").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { wholeBody = nil } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") {
                                guard session.body == draft.original else { draft.conflict = true; return }
                                if draft.text != draft.original {
                                    session.editBody("编辑全文") {
                                        document.load(draft.text)
                                        let range = NSRange(location: min(NSMaxRange(draft.selection), draft.text.utf16.count), length: 0)
                                        if !focusSource(range), let first = document.blocks.first, let field = first.formatField(0) {
                                            document.focus(first.id, part: 0, at: NSRange(location: field.location, length: 0))
                                        }
                                        selection = range
                                    }
                                    returnAnchor = nil
                                }
                                wholeBody = nil
                            }.disabled(draft.composing)
                        }
                    }
                    .alert("正文已变化", isPresented: Bindable(draft).conflict) {
                        Button("好") { }
                    } message: { Text("请复制要保留的修改，关闭后重新打开全文。") }
            }.interactiveDismissDisabled(draft.text != draft.original)
        }
        .sheet(isPresented: $typography) {
            IOSNoteTypographySheet(appearance: host.appearance, overrides: Binding(
                get: { noteOverrides },
                set: { updated in
                    noteOverrides = updated
                    UserDefaults.standard.set(updated, forKey: appearanceKey)
                }))
        }
        .onChange(of: appearanceKey, initial: true) { _, key in
            noteOverrides = noteAppearanceOverrides(for: key)
        }
        .onChange(of: session.hash) { host.render() }
    }

    @ViewBuilder private func outlineMenu(_ headings: [IOSNoteBlock]) -> some View {
        let menu = IOSNativeOutlineMenu(headings: headings, iconColor: host.appearance.primaryIcon) { outlineTarget = $0 }
            .frame(width: 44, height: 44)

        if #available(iOS 26.0, *) {
            menu.glassEffect(.regular.interactive(), in: Circle())
        } else {
            menu.background(.regularMaterial, in: Circle())
        }
    }

    @ViewBuilder private var bodyAccessory: some View {
        if let id = document.focused, let i = document.index(id), document.blocks[i].kind == .code {
            HStack(spacing: 16) {
                Button {
                    UIPasteboard.general.string = document.blocks[i].codeText
                } label: {
                    Label {
                        Text("复制代码")
                    } icon: {
                        Image(decorative: IOSEditorIcon.copy.rawValue)
                            .resizable().scaledToFit().frame(width: codeToolbarIconSize, height: codeToolbarIconSize)
                    }
                }
                Button("转为正文") { format("正文") }
            }.padding(.horizontal, 16).frame(minHeight: 44).editorGlass(in: Capsule()).padding(.vertical, 3)
        } else if let id = document.focused, let i = document.index(id), let anchor {
            IOSFormatToolbar(session: session, anchor: anchor, paragraph: document.blocks[i].paragraphStyle,
                             perform: { format($0, at: $1) })
                .opacity(session.holdsBodyFocus ? 0 : 1)
                .allowsHitTesting(!session.holdsBodyFocus)
                .accessibilityHidden(session.holdsBodyFocus)
        }
    }

    private func header(imageAboveTitle: Bool, appearance: IOSAppearance) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            IOSDetailTitle(appearance: appearance, title: $session.title, imageAboveTitle: imageAboveTitle,
                           onCreate: { session.titleInput = $0 },
                           onFocus: { titleFocused = $0 }, onReturn: beginBodyParagraph)
            if let error = session.failure {
                Text(error).foregroundStyle(host.appearance.errorText).padding(.top, 8)
                HStack {
                    if session.hash != nil {
                        Button("读取磁盘版本") {
                            host.run {
                                try await session.protect()
                                let note = try await session.vault.libraryNote(id: session.id)
                                guard host.editor === session else { return }
                                try await session.keepDraft()
                                let replacement = IOSEditSession(vault: session.vault, note: note)
                                await replacement.prepareLeadingImage()
                                guard host.editor === session else { return }
                                host.editor = replacement
                                host.render()
                            }
                        }
                    }
                    Button("重试保存") { host.run { try await session.flush() } }
                    Button("保留草稿并返回") {
                        host.run {
                            try await session.protect()
                            host.exitEditor()
                        }
                    }
                }.padding(.top, 8)
            }
        }
        .padding(.bottom, session.failure == nil ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var anchor: IOSBodyAnchor? { IOSBodyAnchor(document, fallback: selection) }

    private func beginBodyParagraph(_ text: String) {
        session.editBody("添加段落") { document.beginBodyParagraph(with: text) }
        selection = NSRange(location: document.offset(of: 0), length: 0)
    }

    private func finishEditing() {
        guard editing, !finishing, !deferSaveForComposition() else { return }
        if session.pendingFormatCommand == Self.saveCommand { session.pendingFormatCommand = nil }
        finishing = true
        Task {
            defer { if host.editor === session { finishing = false } }
            do { try await session.flush() }
            catch {
                // The session shows the save error with retry actions beside the title.
                return
            }
            guard host.editor === session, editing, !deferSaveForComposition() else { return }
            host.keyWindow?.endEditing(true)
        }
    }

    private func deferSaveForComposition() -> Bool {
        if let input = session.bodyInput, input.markedTextRange != nil {
            session.pendingFormatCommand = Self.saveCommand
            input.afterComposition = { finishEditing() }
            return true
        }
        if titleFocused, let window = host.keyWindow, hasMarkedText(in: window) {
            session.pendingFormatCommand = Self.saveCommand
            return true
        }
        return false
    }

    private func hasMarkedText(in view: UIView) -> Bool {
        if view.isFirstResponder, let input = view as? UITextInput { return input.markedTextRange != nil }
        return view.subviews.contains(where: hasMarkedText(in:))
    }

    private func insertTag(_ name: String) {
        if let input = session.bodyInput, input.markedTextRange != nil {
            session.pendingFormatCommand = "插入标签"
            input.afterComposition = { insertTag(name) }
            return
        }
        session.bodyInput?.syncSelection?()
        guard let anchor else { insert("#" + name + " "); return }
        let source = anchor.field as NSString
        let active = InlineTagInsertion.active(in: editableInlineTags(in: anchor.field), at: anchor.selected)
        let edit = InlineTagInsertion(in: source, at: anchor.selected, completing: active, name: name)
        let updated = source.replacingCharacters(in: edit.range, with: edit.replacement)
        session.replaceField(anchor, with: .init(source: updated, selection: NSRange(location: edit.caret, length: 0)), name: "插入标签")
        session.tagSuggestion = nil
    }

    private func suspendEditing(_ anchor: IOSBodyAnchor?) {
        returnAnchor = anchor
        session.holdsBodyFocus = true
        session.bodyInput?.resignFirstResponder()
    }

    private func locatePendingBodyTag() {
        guard let tag = pendingBodyTag else { return }
        pendingBodyTag = nil
        locateTag(tag)
    }

    private func locateTag(_ name: String) {
        guard let tag = editableInlineTags(in: session.body).first(where: { $0.name == name }) else { return }
        let range = NSRange(location: tag.range.location + 1, length: tag.range.length - 1)
        if !focusSource(range) {
            suspendEditing(anchor)
            wholeBody = WholeBodyDraft(session.body, selection: range)
        }
    }

    @discardableResult private func focusSource(_ range: NSRange) -> Bool {
        var end = 0
        for block in document.blocks {
            let start = end + block.before.utf16.count
            end = start + block.source.utf16.count
            guard range.location >= start, NSMaxRange(range) <= end else { continue }
            let local = NSRange(location: range.location - start, length: range.length)
            guard let part = block.formatParts.first(where: {
                guard let field = block.formatField($0) else { return false }
                return local.location >= field.location && NSMaxRange(local) <= NSMaxRange(field)
            }) else { return false }
            document.focus(block.id, part: part, at: local)
            bodyScrollTarget = block.id
            return true
        }
        return false
    }
    private func resumeEditing() {
        session.holdsBodyFocus = false
        if let anchor = returnAnchor, anchor.resolve(document) != nil { anchor.focus(document) }
        else if document.focused != nil { document.focusRevision &+= 1 }
        returnAnchor = nil
    }
    private func insert(_ replacement: String, in selected: NSRange? = nil, caret: Int? = nil) {
        let range = selected ?? selection
        let original = session.body as NSString
        guard NSMaxRange(range) <= original.length else { return }
        session.editBody("插入") {
            document.load(original.replacingCharacters(in: range, with: replacement))
            selection = NSRange(location: range.location + (caret ?? replacement.utf16.count), length: 0)
            if let i = document.blocks.indices.last(where: { document.offset(of: $0) <= selection.location }) {
                let block = document.blocks[i]
                document.focus(block.kind == .image || block.kind == .divider ? nil : block.id, part: 0,
                               at: NSRange(location: min(block.source.utf16.count, selection.location - document.offset(of: i)), length: 0))
            }
        }
    }
    private func format(_ name: String, at displayed: IOSBodyAnchor? = nil) {
        if let input = session.bodyInput, input.markedTextRange != nil {
            session.pendingFormatCommand = name
            input.afterComposition = { format(name) }
            return
        }
        // Dismissing the system selection menu may move UIKit's caret during the tap.
        if displayed == nil { session.bodyInput?.syncSelection?() }
        let target = displayed ?? anchor
        if name == "选择本段" {
            if let a = target, let (_, field) = a.resolve(document) { document.focus(a.block, part: a.part, at: field) }
            return
        }
        if name == "选择全文" {
            suspendEditing(target)
            wholeBody = WholeBodyDraft(session.body, selection: NSRange(location: 0, length: session.body.utf16.count))
            return
        }
        if name == "撤销" { if session.bodyHistory.canUndo { session.bodyHistory.undo() }; return }
        if name == "重做" { if session.bodyHistory.canRedo { session.bodyHistory.redo() }; return }
        if name == "添加图片" {
            guard !host.busy else { return }
            photoAnchor = target.flatMap { saved in
                guard document.focused != nil, let (i, _) = saved.resolve(document),
                      document.blocks[i].kind == .paragraph || document.blocks[i].level != nil else { return nil }
                return saved
            }
            suspendEditing(document.focused == nil ? nil : target)
            choosingPhoto = true
            return
        }
        guard let a = target, let (i, range) = a.resolve(document) else { return }
        let block = document.blocks[i]
        let model = IOSInlineMarkup(a.field, pipeTable: block.kind == .table && !block.usesHTMLFields)
        if name == "链接" || name == "双链" {
            let link = model.link(at: a.selected)
            var target = "", wiki = name == "双链"
            if let link, case let .link(value, isWiki) = link.wrap.trait { target = value; wiki = isWiki }
            let labelRange = link?.inner ?? a.selected
            let label = model.pieces.compactMap { piece -> String? in
                let r = NSIntersectionRange(piece.range, labelRange)
                return r.length > 0 ? model.source.substring(with: r) : nil
            }.joined()
            suspendEditing(a)
            linkSheet = LinkSheet(anchor: a, existing: link != nil, target: target, label: label, wiki: wiki)
        } else if let style = IOSInlineStyle(rawValue: name), a.selected.length == 0 {
            let point = range.location + a.selected.location
            let next = document.nextFormat
            var styles = next?.block == a.block && next?.location == point ? next?.styles ?? [:] : [:]
            let wasOn = styles[style] ?? (model.state(style, at: a.selected) == 1)
            let conflict = style.oppositeBaseline.map { styles[$0] ?? (model.state($0, at: a.selected) == 1) } ?? false
            styles[style] = !wasOn || conflict
            if styles[style] == true, let opposite = style.oppositeBaseline { styles[opposite] = false }
            a.focus(document)
            document.nextFormat = .init(block: a.block, location: point, styles: styles, html: block.usesHTMLFields)
        } else if IOSInlineStyle(rawValue: name) != nil || name == "清除文字样式" {
            if let edit = model.toggle(IOSInlineStyle(rawValue: name), at: a.selected, html: block.usesHTMLFields) {
                session.replaceField(a, with: edit, name: name)
            }
        } else if name == "插入表格" {
            suspendEditing(a)
            table = true
        } else if name == "行内公式" {
            let raw = model.source.substring(with: a.selected)
            let text = model.source.replacingCharacters(in: a.selected, with: "$" + raw + "$")
            session.replaceField(a, with: .init(source: text, selection: NSRange(location: a.selected.location + 1, length: raw.utf16.count)), name: name)
        } else if name == "分隔线" {
            session.insertBlock("---", kind: .divider, at: a)
        } else { session.changeParagraph(name == "转为正文" ? "正文" : name, at: a) }
    }

    private func applyLink(_ a: IOSBodyAnchor, target: String?, label: String, wiki: Bool) {
        guard let (i, _) = a.resolve(document) else { host.problem = "正文已变化，请重新选择链接文字。"; return }
        let block = document.blocks[i]
        let model = IOSInlineMarkup(a.field, pipeTable: block.kind == .table && !block.usesHTMLFields)
        let selected = model.link(at: a.selected)?.inner ?? a.selected
        let wrap = target.map { target -> IOSInlineMarkup.Wrap in
            if document.blocks[i].usesHTMLFields {
                let key = wiki ? "data-wiki-target" : "href"
                let escaped = MarkdownTarget.escapedHTML(target)
                return .init(.link(target, wiki: wiki), "<a " + key + "=\"" + escaped + "\">", "</a>")
            }
            if wiki {
                let separator = document.blocks[i].kind == .table ? "\\|" : "|"
                return .init(.link(target, wiki: true), "[[" + target + separator, "]]")
            }
            let href = target.replacingOccurrences(of: ">", with: "%3E").replacingOccurrences(of: "<", with: "%3C")
                .replacingOccurrences(of: "|", with: "%7C")
            return .init(.link(target, wiki: false), "[", "](<" + href + ">)")
        }
        let edit: IOSInlineMarkup.Edit?
        if selected.length == 0, let wrap {
            var display = label
            if document.blocks[i].usesHTMLFields {
                display = MarkdownTarget.escapedHTML(display)
            } else if !wiki {
                for symbol in ["\\", "[", "]", "*", "_", "`"] {
                    display = display.replacingOccurrences(of: symbol, with: "\\" + symbol)
                }
                if document.blocks[i].kind == .table { display = display.replacingOccurrences(of: "|", with: "&#124;") }
            }
            let inserted = wrap.opening + display + wrap.closing
            edit = .init(source: model.source.replacingCharacters(in: selected, with: inserted),
                         selection: NSRange(location: selected.location + inserted.utf16.count, length: 0))
        } else {
            edit = model.rewriting(selected) { wraps in
                var result = wraps.filter { if case .link = $0.trait { return false }; return true }
                if let wrap { result.append(wrap) }
                return result
            }
        }
        if let edit, session.replaceField(a, with: edit, name: "编辑链接") { returnAnchor = nil }
    }

    private func importBatch(_ initial: PhotoBatch) {
        guard !host.busy else { return }
        if let anchor = initial.anchor, anchor.resolve(document) == nil {
            host.problem = "原段落已变化，请重新选择插图位置。"
            return
        }
        host.busy = true
        host.render()
        host.run {
            defer { host.busy = false; host.render() }
            var batch = initial
            batch.errors = []
            for (index, item) in batch.items.enumerated() where batch.paths[index] == nil {
                guard host.editor === session, host.vault === session.vault else { return }
                do { batch.paths[index] = try await session.importPhoto(item).markdownPath }
                catch { batch.errors.append("第 \(index + 1) 张：\(error.localizedDescription)") }
            }
            guard host.editor === session, host.vault === session.vault else { return }
            if batch.errors.isEmpty { placePhotos(batch) } else { failedBatch = batch }
        }
    }
    private func placePhotos(_ batch: PhotoBatch) {
        let paths = batch.paths.sorted { $0.key < $1.key }.map(\.value)
        guard !paths.isEmpty else { return }
        if let anchor = batch.anchor {
            if session.insertImages(paths, at: anchor) { bodyScrollTarget = document.focused }
            else { host.problem = "原段落已变化，请重新选择插图位置。" }
        } else {
            let images = paths.map { "![](" + $0 + ")" }.joined(separator: "\n\n")
            insert((session.body.isEmpty ? "" : "\n\n") + images, in: NSRange(location: session.body.utf16.count, length: 0))
        }
    }
}

private struct IOSNativeOutlineMenu: UIViewRepresentable {
    let headings: [IOSNoteBlock]
    let iconColor: Color
    let select: (UUID) -> Void

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.accessibilityLabel = "大纲"
        button.accessibilityIdentifier = "editor-outline"
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        button.setImage(IOSEditorIcon.outline.image(size: 24, traits: button.traitCollection), for: .normal)
        button.tintColor = UIColor(iconColor)

        let baseLevel = headings.compactMap(\.level).min() ?? 1
        let actions = headings.map { heading in
            let indent = String(repeating: "\u{2003}", count: (heading.level ?? baseLevel) - baseLevel)
            let label = heading.payload.split(whereSeparator: \.isNewline).joined(separator: " ")
            let title = visibleTitle(indent + label, traits: button.traitCollection)
            let action = UIAction(title: title) { _ in select(heading.id) }
            action.accessibilityLabel = heading.payload
            return action
        }
        let menu = UIMenu(title: "", children: actions)
        if #available(iOS 17.4, *) {
            let preferences = UIMenuDisplayPreferences()
            preferences.maximumNumberOfTitleLines = 1
            menu.displayPreferences = preferences
        }
        button.menu = menu
    }

    private func visibleTitle(_ title: String, traits: UITraitCollection) -> String {
        if #available(iOS 17.4, *) { return title }
        // Fit the text column of the compact menu on iOS 17.0–17.3.
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let availableWidth: CGFloat = 190
        guard (title as NSString).size(withAttributes: attributes).width > availableWidth else { return title }
        var prefix = ""
        for character in title {
            let candidate = prefix + String(character)
            guard ((candidate + "…") as NSString).size(withAttributes: attributes).width <= availableWidth else { break }
            prefix = candidate
        }
        return prefix + "…"
    }
}

#if DEBUG
private struct EditorKeyboardDismissals: View {
    @State private var count = 0

    var body: some View {
        Text(String(count))
            .font(.system(size: 1)).foregroundStyle(Color.clear).allowsHitTesting(false)
            .accessibilityIdentifier("qa-editor-keyboard-dismissals")
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in count += 1 }
    }
}
#endif

private struct IOSTableComposer: View {
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cells = [["", ""], ["", ""]]
    var body: some View {
        IOSSheetNavigationStack {
            IOSForm {
                ForEach(cells.indices, id: \.self) { row in
                    IOSFormSection(heading: row == 0 ? "表头" : "第 \(row) 行") {
                        ForEach(cells[row].indices, id: \.self) { col in
                            if col > 0 { IOSGroupedDivider() }
                            TextField("第 \(col + 1) 列", text: $cells[row][col])
                                .iosFormRow()
                        }
                    }
                }
                IOSFormSection {
                    Button("添加行") { cells.append(Array(repeating: "", count: cells[0].count)) }
                    IOSGroupedDivider()
                    Button("添加列") { for i in cells.indices { cells[i].append("") } }
                }
                .buttonStyle(IOSFormActionStyle())
            }.navigationTitle("插入表格")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("插入") {
                            var rows = cells.map { $0.map { $0.replacingOccurrences(of: "|", with: "\\|") } }
                            rows.insert(Array(repeating: "---", count: cells[0].count), at: 1)
                            insert(rows.map { "| " + $0.joined(separator: " | ") + " |" }.joined(separator: "\n"))
                        }
                    }
                }
        }
    }
}
