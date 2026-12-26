import Foundation
import Darwin
import ImageIO
import CoreImage
import UniformTypeIdentifiers
import Yams

/// File-backed M1 foundation. The host retains the picker security scope while this store is open.
public actor VaultStore {
    private var changeLog = ChangeLog()
    private let localDataURL: URL
    private let cardThumbnailCacheURL: URL?
    private let fm = FileManager.default
    private var root: URL?
    private var metadata: VaultMetadata?
    private var localScope: String?
    private var binding = UUID()
    private var compatible: Bool { metadata?.formatVersion == 2 }
    private var identities: [FileIdentity] = []
    private var refreshSnapshot: Snapshot?
    private var refreshSnapshotConsumers = Set<String>()
    private struct SourceStamp: Hashable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let mode: mode_t
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let changedSeconds: Int
        let changedNanos: Int

        static func supports(_ url: URL) -> Bool {
            var volume = statfs()
            guard statfs(url.path, &volume) == 0 else { return false }
            let filesystem = withUnsafeBytes(of: volume.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            // Other filesystems may have coarse clocks or cache remote attributes.
            return filesystem == "apfs" && volume.f_flags & UInt32(MNT_LOCAL) != 0
        }

        init?(_ url: URL, localAPFS: Bool) throws {
            guard localAPFS else { return nil }
            var value = stat()
            guard lstat(url.path, &value) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            device = value.st_dev; inode = value.st_ino; size = value.st_size; mode = value.st_mode
            modifiedSeconds = value.st_mtimespec.tv_sec; modifiedNanos = value.st_mtimespec.tv_nsec
            changedSeconds = value.st_ctimespec.tv_sec; changedNanos = value.st_ctimespec.tv_nsec
        }

        func thumbnailKey(scope: String, path: String, pixels: Int) -> String {
            let identity = "\(device):\(inode):\(size):\(mode)"
            let times = "\(modifiedSeconds):\(modifiedNanos):\(changedSeconds):\(changedNanos)"
            return sha256(Data("\(scope):\(pixels):\(identity):\(times):\(path)".utf8))
        }
    }
    private struct CardThumbnailRequest: Hashable {
        let binding: UUID
        let path: String
        let stamp: SourceStamp
        let pixels: Int
        var crop: CGSize? = nil
        var fitWidth = false
    }
    private final class CardThumbnailCacheKey: NSObject {
        let request: CardThumbnailRequest
        init(_ request: CardThumbnailRequest) { self.request = request }
        override var hash: Int { request.hashValue }
        override func isEqual(_ object: Any?) -> Bool { request == (object as? CardThumbnailCacheKey)?.request }
    }
    private let cardThumbnails: NSCache<CardThumbnailCacheKey, CGImage> = {
        let cache = NSCache<CardThumbnailCacheKey, CGImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()
    private var cardThumbnailLoads: [CardThumbnailRequest: Task<(image: CGImage?, generated: Bool), Error>] = [:]
    private struct ParsedCacheEntry {
        let hash: String
        let vaultID: String
        let identityID: String?
        let createdAt: String?
        let modified: Date?
        let parsed: ParsedNote
        var sourceStamp: SourceStamp?
        var propertyData: NoteProperties?
        var quickFilters: Set<NoteQuickFilter>?
        var inferredContentType: (covers: [String], type: ContentType)?
    }
    private struct DirectoryIndex {
        var stamp: SourceStamp
        var names: Set<String>
    }
    private var localIndex: (snapshot: Snapshot, directories: [String: DirectoryIndex])?
    private var initialScan: ScanState?
    private var sourceIndexTask: Task<Void, Never>?
    private var filterIndexTask: Task<Void, Never>?
    private var startupScanResult: Snapshot?
    private var backgroundIndexStarted = false
    private var indexing: IndexingProgress?
    private var indexFailure: VaultError?
    // Tests can hold a phase boundary without depending on machine speed.
    var indexingCheckpoint: (@Sendable (String) async -> Void)?

    func setIndexingCheckpoint(_ checkpoint: (@Sendable (String) async -> Void)?) {
        indexingCheckpoint = checkpoint
    }

    private func cancelIndexing() {
        sourceIndexTask?.cancel(); filterIndexTask?.cancel()
        sourceIndexTask = nil; filterIndexTask = nil; initialScan = nil
        startupScanResult = nil
        indexing = nil; indexFailure = nil; backgroundIndexStarted = false
    }

    private var parsedCache: [String: ParsedCacheEntry] = [:]
    var parseMissCount = 0
    var sourceReadCount = 0
    var scanCount = 0
    var propertyParseMissCount = 0

    public init(localDataURL: URL, cardThumbnailCacheURL: URL? = nil) throws {
        guard localDataURL.isFileURL else {
            throw VaultError(code: "INVALID_PATH", message: "本机数据目录必须是文件 URL。")
        }
        try FileManager.default.createDirectory(at: localDataURL, withIntermediateDirectories: true)
        self.localDataURL = localDataURL.standardizedFileURL.resolvingSymlinksInPath()
        self.cardThumbnailCacheURL = cardThumbnailCacheURL
    }

    public func close() {
        cancelIndexing()
        localIndex = nil
        invalidateSnapshot()
        parsedCache.removeAll()
        cardThumbnails.removeAllObjects()
        cardThumbnailLoads.removeAll()
        parseMissCount = 0
        sourceReadCount = 0; scanCount = 0; propertyParseMissCount = 0
        binding = UUID()
        root = nil
        metadata = nil
        localScope = nil
    }

    public func invalidateSnapshot() {
        // File-presenter notifications invalidate the batch, not the verified local index.
        // The next operation reconciles clocks and topology before reusing any entry.
        clearRefreshSnapshot()
    }

    private func clearRefreshSnapshot() {
        refreshSnapshot = nil
        refreshSnapshotConsumers.removeAll()
    }

    /// The host can serve attachments without exposing a general filesystem read operation.
    public func asset(relativePath: String, expectedBinding: UUID? = nil) throws -> Data {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let target = try attachmentURL(relativePath, root: root)
        return try coordinateRead(target, inside: root) { url in
            try self.requireReadableAttachment(url)
            return try Data(contentsOf: url)
        }
    }

    public func photoInfo(relativePath: String, expectedBinding: UUID) async throws -> PhotoInfo {
        try await readPhoto(relativePath, expectedBinding, recovery: false).info
    }

    public func photoRecoveryTarget(_ path: String, expectedBinding: UUID, missingOnly: Bool = false) async throws -> PhotoRecoveryTarget? {
        try await readPhoto(path, expectedBinding, recovery: true, missingOnly: missingOnly).target
    }

    private typealias PhotoRead = (info: PhotoInfo, target: PhotoRecoveryTarget?)

    private func readPhoto(_ path: String, _ expectedBinding: UUID, recovery: Bool, missingOnly: Bool = false) async throws -> PhotoRead {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let url = try attachmentURL(path, root: root)
        let record = root.appendingPathComponent(".memocard/" + PhotoSupplement.filename(path))
        do {
            var previous: Data?
            var unavailable = false
            do {
                try validate(record, inside: root)
                if try supplementExists(record) {
                    previous = try coordinateRead(record, inside: root) { try self.supplementBytes($0) }
                }
            } catch {
                if recovery { throw error }
                unavailable = true
            }
            let result = try await readPhotoInfo(url, inside: root, path: path, binding: expectedBinding,
                                                 previous: previous, recovery: recovery, missingOnly: missingOnly)
            try Task.checkCancellation()
            try requireBinding(expectedBinding)
            var info = result.info
            if unavailable { info.supplementUnavailable = true }
            return (info, result.target)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            throw VaultError(code: "FILE_MISSING", message: "照片文件不存在。", retryable: true)
        } catch let error as CocoaError where error.code == .fileReadNoPermission {
            throw VaultError(code: "NO_PERMISSION", message: "没有权限读取这张照片。", retryable: true)
        }
    }

    private func supplementExists(_ url: URL) throws -> Bool {
        let marker = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        if fm.fileExists(atPath: marker.path) {
            try? fm.startDownloadingUbiquitousItem(at: url)
            throw VaultError(code: "FILE_PENDING", message: "照片补全信息尚未下载。", retryable: true)
        }
        do { return try fileType(url) != nil }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return false }
    }

    private func supplementBytes(_ url: URL) throws -> Data? {
        guard try supplementExists(url) else { return nil }
        try requireNoConflict(url)
        try requireReadableAttachment(url)
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32768 else {
            throw VaultError(code: "INVALID_SUPPLEMENT", message: "照片补全信息无效。")
        }
        return try Data(contentsOf: url)
    }

    private nonisolated func readPhotoInfo(_ url: URL, inside root: URL, path: String, binding: UUID,
                                          previous: Data?, recovery: Bool, missingOnly: Bool) async throws -> PhotoRead {
        try Task.checkCancellation()
        let live = Self.isLivePhotoCover(path)
        try validate(url, inside: root)
        if !live, (try? fileType(url)) == nil {
            let marker = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
            if (try? fileType(marker)) == .typeRegular {
                if !missingOnly { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
                throw VaultError(code: "FILE_PENDING", message: "原片尚未下载。", retryable: true)
            }
        }
        return try coordinateRead(live ? url.deletingLastPathComponent() : url, inside: root) { item in
            try Task.checkCancellation()
            let (original, pairedSize) = try self.photoFiles(item, live: live, root: root)
            var info = try PhotoInfo(url: original, live: live, pairedByteCount: pairedSize)
            if previous == nil && (!recovery || (missingOnly && !info.needsRecovery)) { return (info, nil) }
            let digest = try PhotoSupplement.digest(original)
            if let previous {
                guard let saved = try? JSONDecoder().decode(PhotoSupplement.self, from: previous),
                      saved.version == 1, saved.digest == digest else {
                    if recovery { throw VaultError(code: "INVALID_SUPPLEMENT", message: "补全记录与当前照片不符，已保留原记录。") }
                    info.supplementUnavailable = true
                    return (info, nil)
                }
                info.apply(saved.fields)
                info.supplementHash = sha256(previous)
            }
            guard recovery, !missingOnly || info.needsRecovery else { return (info, nil) }
            let image = try PhotoFingerprint(url: original, width: info.width, height: info.height)
            return (info, PhotoRecoveryTarget(path: path, info: info, image: image, digest: digest,
                                              previous: previous, binding: binding))
        }
    }

    private nonisolated func photoFiles(_ item: URL, live: Bool, root: URL) throws -> (URL, Int?) {
        var original = item
        var pairedSize: Int?
        if live {
            let names = try FileManager.default.contentsOfDirectory(atPath: item.path)
            let name = Self.liveStillName(in: names)
            original = item.appendingPathComponent(name)
            try validate(original, inside: root)
            if !names.contains(name), names.contains("." + name + ".icloud") {
                try? FileManager.default.startDownloadingUbiquitousItem(at: original)
                throw VaultError(code: "FILE_PENDING", message: "原片尚未下载。", retryable: true)
            }
            let video = item.appendingPathComponent("paired.mov")
            if names.contains("paired.mov"), (try? validate(video, inside: root)) != nil,
               (try? fileType(video)) == .typeRegular {
                pairedSize = try? video.resourceValues(forKeys: [.fileSizeKey]).fileSize
            }
        }
        try requireReadableAttachment(original)
        return (original, pairedSize)
    }

    public func photoRecoveryPaths(expectedBinding: UUID) throws -> [String] {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let start = compatible ? root : root.appendingPathComponent("assets")
        try validate(start, inside: root)
        guard fm.fileExists(atPath: start.path) else { return [] }
        var paths = Set<String>()
        var folders = [start]
        while let folder = folders.popLast() {
            try Task.checkCancellation()
            try validate(folder, inside: root)
            for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isHiddenKey]) {
                try Task.checkCancellation()
                let name = url.lastPathComponent
                if name.hasPrefix(".") {
                    // Count cloud-only images as unavailable, without opening hidden files.
                    guard name.hasSuffix(".icloud"), name.count > 8, try fileType(url) == .typeRegular else { continue }
                    let original = folder.appendingPathComponent(String(name.dropFirst().dropLast(7)))
                    let path = relative(original, root: root)
                    if (try? attachmentURL(path, root: root)) != nil, !fm.fileExists(atPath: original.path) {
                        paths.insert(path)
                    }
                    continue
                }
                let type = try fileType(url)
                guard type != .typeSymbolicLink, try url.resourceValues(forKeys: [.isHiddenKey]).isHidden != true else { continue }
                if type == .typeDirectory {
                    if url.pathExtension == "livephoto" {
                        paths.insert(relative(url.appendingPathComponent("cover.jpg"), root: root))
                    } else { folders.append(url) }
                } else if type == .typeRegular {
                    let path = relative(url, root: root)
                    if (try? attachmentURL(path, root: root)) != nil { paths.insert(path) }
                }
            }
        }
        return paths.sorted()
    }

    public func recoverPhoto(_ target: PhotoRecoveryTarget, from original: PhotoOriginal, includeLocation: Bool) throws -> PhotoRecoveryChange {
        try requireBinding(target.binding)
        guard target.match(original) != nil else { throw VaultError(code: "PHOTO_MISMATCH", message: "原图与笔记中的照片不匹配。") }
        let changes = target.changes(from: original, includeLocation: includeLocation)
        guard !changes.isEmpty else { throw VaultError(code: "NOTHING_TO_ADD", message: "没有可补全的信息。") }
        var fields = try target.previous.map(PhotoSupplement.fieldsForUpdate) ?? PhotoFields()
        fields.add(changes)
        let data = try encode(PhotoSupplement(version: 1, digest: target.digest, fields: fields))
        try replaceSupplement(target.path, digest: target.digest, baseHash: target.info.supplementHash, data: data)
        return PhotoRecoveryChange(added: changes, path: target.path, digest: target.digest, previous: target.previous,
                                   hash: sha256(data), binding: target.binding)
    }

    public func undoPhotoRecovery(_ change: PhotoRecoveryChange) throws {
        try requireBinding(change.binding)
        try replaceSupplement(change.path, digest: change.digest, baseHash: change.hash, data: change.previous)
    }

    public func removePhotoSupplement(_ path: String, hash: String, expectedBinding: UUID) async throws {
        guard let target = try await photoRecoveryTarget(path, expectedBinding: expectedBinding),
              target.info.supplementHash == hash else { throw Self.photoChanged }
        try requireBinding(expectedBinding)
        try replaceSupplement(path, digest: target.digest, baseHash: hash, data: nil)
    }

    private static var photoChanged: VaultError {
        VaultError(code: "HASH_CONFLICT", message: "照片或补全信息已变化，请重新读取后再试。", retryable: true)
    }

    // Hold both coordinated URLs until the attachment digest and the previous record
    // have been verified and the atomic replacement (or undo) has completed.
    private func replaceSupplement(_ path: String, digest: String, baseHash: String?, data: Data?) throws {
        try Task.checkCancellation()
        let (root, _) = try active()
        let url = try attachmentURL(path, root: root)
        let live = Self.isLivePhotoCover(path)
        let record = root.appendingPathComponent(".memocard/" + PhotoSupplement.filename(path))
        try validate(url, inside: root)
        try validate(record, inside: root)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: live ? url.deletingLastPathComponent() : url, options: [],
                                       writingItemAt: record, options: data == nil ? .forDeleting : .forReplacing,
                                       error: &coordinationError) { item, destination in
            result = Result {
                try self.validate(item, inside: root)
                try self.validate(destination, inside: root)
                guard destination.standardizedFileURL == record.standardizedFileURL else { throw Self.photoChanged }
                let (original, _) = try self.photoFiles(item, live: live, root: root)
                try self.requireNoConflict(original)
                guard try PhotoSupplement.digest(original) == digest,
                      try self.supplementBytes(destination).map(sha256) == baseHash else { throw Self.photoChanged }
                try Task.checkCancellation()
                if let data { try data.write(to: destination, options: .atomic) }
                else { try self.fm.removeItem(at: destination) }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw Self.photoChanged }
        try result.get()
    }

    private static func liveStillName(in names: [String]) -> String {
        ["original.heic", "original.heif"].first { names.contains($0) || names.contains("." + $0 + ".icloud") } ?? "cover.jpg"
    }

    private func attachmentURL(_ relativePath: String, root: URL) throws -> URL {
        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, (compatible || (components.count >= 2 && components.first == "assets")),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
              !relativePath.contains("\\"), !relativePath.contains("\0"),
              !components.contains(where: { $0.hasPrefix(".") }),
              ["png", "jpg", "jpeg", "webp", "gif", "heic", "heif", "dng"].contains((relativePath as NSString).pathExtension.lowercased()) else {
            throw VaultError(code: "PATH_NOT_ALLOWED", message: "只允许读取 assets 目录中的附件。")
        }
        return root.appendingPathComponent(relativePath)
    }

    private nonisolated func requireReadableAttachment(_ url: URL) throws {
        guard try fileType(url) == .typeRegular else {
            throw VaultError(code: "PATH_NOT_ALLOWED", message: "附件必须是普通文件。")
        }
        guard try availability(of: url) != .pending else {
            throw VaultError(code: "FILE_PENDING", message: "附件尚未下载。", retryable: true)
        }
    }

    public func cardThumbnail(target: String, sourcePath: String, wiki: Bool, maxPixels: Int, expectedBinding: UUID,
                              priority: TaskPriority = .userInitiated) async throws -> CGImage? {
        try await thumbnail(target: target, sourcePath: sourcePath, wiki: wiki, maxPixels: maxPixels,
                            expectedBinding: expectedBinding, priority: priority, showPreview: nil)
    }

    public func noteImage(target: String, sourcePath: String, wiki: Bool, maxPixels: Int, expectedBinding: UUID,
                          showPreview: @escaping @MainActor @Sendable (CGImage) -> Void) async throws -> CGImage? {
        try await thumbnail(target: target, sourcePath: sourcePath, wiki: wiki, maxPixels: maxPixels,
                            expectedBinding: expectedBinding, priority: .userInitiated, showPreview: showPreview)
    }

    public func noteImageAspectRatio(target: String, sourcePath: String, wiki: Bool, expectedBinding: UUID) async throws -> Double? {
        try Task.checkCancellation()
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        guard let path = try imageAttachmentPath(target, sourcePath: sourcePath, wiki: wiki, root: root) else { return nil }
        let info = try await readImageGeometry(at: attachmentURL(path, root: root), inside: root)
        try Task.checkCancellation()
        try requireBinding(expectedBinding)
        return info.map { Double($0.width) / Double($0.height) }
    }

    public func noteImagePath(target: String, sourcePath: String, wiki: Bool, expectedBinding: UUID) throws -> String? {
        try requireBinding(expectedBinding)
        return try imageAttachmentPath(target, sourcePath: sourcePath, wiki: wiki, root: active().0)
    }

    // A file provider can hold a coordinated header read while the user opens another note or collection.
    private nonisolated func readImageGeometry(at url: URL, inside root: URL, withVersion: Bool = false) async throws -> (width: Int, height: Int, animated: Bool, plan: WebDecodePlan, previewOnly: Bool, version: Int)? {
        try requireReadableAttachment(url)
        return try coordinateRead(url, inside: root) { url in
            try Task.checkCancellation()
            try requireReadableAttachment(url)
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            let animated = ["png", "gif", "webp", "heic", "heif"].contains(url.pathExtension.lowercased()) && CGImageSourceGetCount(source) > 1
            let plan = WebDecodePlan(source, properties: properties, width: CGFloat(width), height: CGFloat(height))
            let version = withVersion ? try Self.imageVersion(at: url, root: root) : 0
            let bytes = withVersion ? try url.resourceValues(forKeys: [.fileSizeKey]).fileSize : nil
            let previewOnly = withVersion && (!plan.allowsOriginal(bytes: bytes ?? Int.max) || CGImageSourceGetCount(source) != 1)
            let rotated = (5...8).contains(orientation)
            return (rotated ? height : width, rotated ? width : height, animated, plan, previewOnly, version)
        }
    }

    private static func imageVersion(at file: URL, root: URL) throws -> Int {
        let generation = try file.resourceValues(forKeys: [.generationIdentifierKey]).generationIdentifier as? Data
        let value: Int
        if let stamp = try SourceStamp(file, localAPFS: SourceStamp.supports(root)) {
            var hash = Hasher()
            hash.combine(stamp)
            hash.combine(generation)
            value = hash.finalize()
        } else if let generation { value = generation.hashValue }
        else { value = sha256(try Data(contentsOf: file, options: .mappedIfSafe)).hashValue }
        return (value & 0x000F_FFFF_FFFF_FFFF) + 1
    }

    public func webImageVersion(relativePath: String, expectedBinding: UUID) throws -> Int {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let url = try attachmentURL(relativePath, root: root)
        try requireReadableAttachment(url)
        return try coordinateRead(url, inside: root) { file in
            try self.requireReadableAttachment(file)
            return try Self.imageVersion(at: file, root: root)
        }
    }

    private func thumbnail(target: String, sourcePath: String, wiki: Bool, maxPixels: Int, expectedBinding: UUID,
                           priority: TaskPriority, showPreview: (@MainActor @Sendable (CGImage) -> Void)?) async throws -> CGImage? {
        try Task.checkCancellation()
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        guard let path = try imageAttachmentPath(target, sourcePath: sourcePath, wiki: wiki, root: root) else { return nil }
        return try await thumbnail(relativePath: path, root: root, maxPixels: maxPixels, expectedBinding: expectedBinding,
                                   priority: priority, showPreview: showPreview)
    }

    public func webCoverDimensions(relativePath: String, crops: [CGSize] = [], forBody: Bool = false, expectedBinding: UUID) async throws -> [String: Int] {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let url = try attachmentURL(relativePath, root: root)
        let info = try await readImageGeometry(at: url, inside: root, withVersion: forBody)
        try requireBinding(expectedBinding)
        guard let info else { return [:] }
        var result = ["width": info.width, "height": info.height]
        if info.animated { result["animated"] = 1 }
        if forBody {
            result["version"] = info.version
            let size = info.plan.bodySize(width: CGFloat(info.width), height: CGFloat(info.height), requested: 1920)
            result["maxWidth"] = Int(size.width)
            if info.previewOnly { result["previewOnly"] = 1 }
            if size.width == 0 { result["overBudget"] = 1 }
        }
        guard !crops.isEmpty else { return result }
        let local = try SourceStamp.supports(root) && url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem != true
        guard let stamp = try SourceStamp(url, localAPFS: local) else {
            // A provider can require a full content hash. Go straight to its coordinated, versioned thumbnail lookup.
            result["skipPreview"] = 1
            return result
        }
        var mask = 0
        for (i, crop) in crops.prefix(5).enumerated() {
            let edge = Int(max(crop.width, crop.height))
            let request = CardThumbnailRequest(binding: expectedBinding, path: relativePath, stamp: stamp, pixels: edge, crop: crop)
            let disk = thumbnailCacheURL(path: relativePath, stamp: stamp, pixels: edge, crop: crop)
            if cardThumbnails.object(forKey: CardThumbnailCacheKey(request)) != nil || disk.map({ fm.fileExists(atPath: $0.path) }) == true {
                mask |= 1 << i
            }
        }
        result["cachedMask"] = mask
        return result
    }

    // Check the same bytes we send: a file can be replaced after the dimensions request.
    public func webCoverOriginal(relativePath: String, forBodyAnimation: Bool = false, forViewer: Bool = false, expectedBinding: UUID) throws -> (Data, String) {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let url = try attachmentURL(relativePath, root: root)
        try requireReadableAttachment(url)
        return try coordinateRead(url, inside: root) { url in
            try self.requireReadableAttachment(url)
            let error = VaultError(code: "INVALID_ATTACHMENT", message: "无法在封面预算内显示这张原图。")
            let limit = WebDecodePlan.originalByteLimit
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else { throw error }
            let bytes = try Data(contentsOf: url)
            guard bytes.count <= limit, let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let type = CGImageSourceGetType(source), let mime = UTType(type as String)?.preferredMIMEType,
                  ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/heif"].contains(mime),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Double,
                  let height = props[kCGImagePropertyPixelHeight] as? Double,
                  width > 0, height > 0 else { throw error }
            if forBodyAnimation {
                guard CGImageSourceGetCount(source) > 1,
                      24 * width * height + Double(bytes.count) <= 224 * 1024 * 1024 else { throw error }
            } else if forViewer {
                let plan = WebDecodePlan(source, properties: props, width: width, height: height)
                guard CGImageSourceGetCount(source) == 1, plan.allowsOriginal(bytes: bytes.count) else { throw error }
            } else if width * height > 4_000_000 { throw error }
            return (bytes, mime)
        }
    }

    public func webCardPreview(relativePath: String, expectedBinding: UUID) async throws -> Data? {
        try await webCardThumbnail(relativePath: relativePath, maxPixels: 40, expectedBinding: expectedBinding)?.data
    }

    public func webCardThumbnail(relativePath: String, maxPixels: Int, crop: CGSize? = nil, fitWidth: Bool = false, expectedBinding: UUID) async throws -> (data: Data, mime: String)? {
        try requireBinding(expectedBinding)
        if fitWidth && (crop != nil || ![320, 640, 960, 1280, 1920].contains(maxPixels)) { return nil }
        if let crop {
            guard crop.width >= 1, crop.height >= 1, max(crop.width, crop.height) == CGFloat(maxPixels),
                  maxPixels <= 1920, crop.width.rounded() == crop.width, crop.height.rounded() == crop.height else { return nil }
        }
        let (root, _) = try active()
        guard let image = try await thumbnail(relativePath: relativePath, root: root, maxPixels: maxPixels, crop: crop,
                                              expectedBinding: expectedBinding, priority: .userInitiated, showPreview: nil, cacheProviderCover: true, fitWidth: fitWidth) else { return nil }
        let bytes = NSMutableData()
        let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let jpeg = maxPixels > 40 && opaque && !((fitWidth || maxPixels == 2560) && relativePath.lowercased().hasSuffix(".png"))
        let type: UTType = jpeg ? .jpeg : .png
        guard let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else { return nil }
        let options = jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary : nil
        CGImageDestinationAddImage(destination, image, options)
        return CGImageDestinationFinalize(destination) ? (bytes as Data, jpeg ? "image/jpeg" : "image/png") : nil
    }

    private func thumbnail(relativePath path: String, root: URL, maxPixels: Int, crop: CGSize? = nil, expectedBinding: UUID,
                           priority: TaskPriority, showPreview: (@MainActor @Sendable (CGImage) -> Void)?,
                           cacheProviderCover: Bool = false, fitWidth: Bool = false) async throws -> CGImage? {
        try Task.checkCancellation()
        let url = try attachmentURL(path, root: root)
        try validate(url, inside: root)
        // Coordinating a dataless iCloud file may download it before the read accessor runs.
        if cacheProviderCover { try requireReadableAttachment(url) }
        // Coordinated reads remain authoritative for file providers without reliable local change stamps.
        let local = try SourceStamp.supports(root) && url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem != true
        let stamp = try SourceStamp(url, localAPFS: local)
        let request = stamp.map { CardThumbnailRequest(binding: expectedBinding, path: path, stamp: $0, pixels: maxPixels, crop: crop, fitWidth: fitWidth) }
        if let request, let cached = cardThumbnails.object(forKey: CardThumbnailCacheKey(request)) {
            return cached
        }
        if let request, let running = cardThumbnailLoads[request] {
            let result = try await running.value
            try requireBinding(expectedBinding)
            return result.image
        }
        try Task.checkCancellation()
        let diskURL = stamp.flatMap { thumbnailCacheURL(path: path, stamp: $0, pixels: maxPixels, crop: crop, fitWidth: fitWidth) }
        let providerCache = cacheProviderCover && stamp == nil ? cardThumbnailCacheURL : nil
        let scope = localScope.map { fitWidth ? $0 + ":body-width-v1" : $0 }
        let task = Task.detached(priority: priority) { () async throws -> (image: CGImage?, generated: Bool) in
            if let diskURL, let stamp,
               let image = CardThumbnailDiskCache.image(at: diskURL, maxPixels: fitWidth ? 16384 : maxPixels, maxArea: fitWidth ? 8_000_000 : .max),
               (try? SourceStamp(url, localAPFS: true)) == stamp {
                return (image, false)
            }
            if let showPreview, let stamp, maxPixels != 600,
               let preview = await self.cachedCardPreview(path: path, url: url, stamp: stamp, binding: expectedBinding) {
                if maxPixels < 600 { return (preview, false) }
                await showPreview(preview)
            }
            try await self.requireBinding(expectedBinding)
            let generate: @Sendable () throws -> CGImage? = {
                try self.coordinateRead(url, inside: root) { file -> CGImage? in
                    try self.requireReadableAttachment(file)
                    let render = { () -> CGImage? in
                        let options = cacheProviderCover ? [kCGImageSourceShouldCache: false] as CFDictionary : nil
                        guard let source = CGImageSourceCreateWithURL(file as CFURL, options) else { return nil }
                        if cacheProviderCover {
                            return Self.webThumbnail(source, edge: maxPixels, crop: crop, fitWidth: fitWidth)
                        }
                        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                            kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                    }
                    if let providerCache, let scope {
                        return try CardThumbnailDiskCache.providerCover(file: file, directory: providerCache,
                            scope: scope, path: path, pixels: maxPixels, crop: crop, fitWidth: fitWidth, render: render)
                    }
                    return render()
                }
            }
            let image: CGImage?
            if cacheProviderCover {
                image = try await withCheckedThrowingContinuation { continuation in
                    Self.webDecodeQueue.async { continuation.resume(with: Result { try generate() }) }
                }
            } else { image = try generate() }
            return (image, true)
        }
        if let request { cardThumbnailLoads[request] = task }
        defer {
            if let request, binding == expectedBinding { cardThumbnailLoads.removeValue(forKey: request) }
        }
        let result = try await task.value
        try requireBinding(expectedBinding)
        if let request, let image = result.image {
            guard (try? SourceStamp(url, localAPFS: true)) == request.stamp else {
                throw VaultError(code: "FILE_CHANGED", message: "附件已更新，请重新读取。", retryable: true)
            }
            cardThumbnails.setObject(image, forKey: CardThumbnailCacheKey(request), cost: image.bytesPerRow * image.height)
            if result.generated, let diskURL { CardThumbnailDiskCache.save(image, at: diskURL, lossless: (fitWidth || (cacheProviderCover && maxPixels == 2560)) && path.lowercased().hasSuffix(".png")) }
        }
        return result.image
    }

    private static let coverRenderer = CIContext(options: [.cacheIntermediates: false])

    // Drain ImageIO and Core Image temporaries between queued photos during long scrolls.
    private static let webDecodeQueue = DispatchQueue(label: "MemoCard.webCoverDecode", qos: .userInitiated,
                                                      autoreleaseFrequency: .workItem)

    // The metadata response and the actual render must agree on the largest safe raster.
    private struct WebDecodePlan {
        static let budget: CGFloat = 224 * 1024 * 1024
        static let originalByteLimit = 20 * 1024 * 1024
        let pixels: CGFloat
        let longest: CGFloat
        let highDepth: Bool
        let minimumFactor: Int
        let sourceBytes: CGFloat

        init(_ source: CGImageSource, properties: [CFString: Any], width: CGFloat, height: CGFloat) {
            pixels = width * height
            longest = max(width, height)
            let type = CGImageSourceGetType(source) as String?
            highDepth = (properties[kCGImagePropertyDepth] as? Int ?? 8) > 8 || type == "com.adobe.raw-image"
            let full = (highDepth ? 12 : 6) * pixels
            let jfif = properties[kCGImagePropertyJFIFDictionary] as? [CFString: Any]
            // Progressive scans can require coefficients for the whole frame even at a small output size.
            // Only use ImageIO's explicit JPEG subsampling for large, single-frame, 8-bit stills.
            if full + 8 * 8_000_000 > Self.budget, type == UTType.jpeg.identifier,
               !highDepth, CGImageSourceGetCount(source) == 1, jfif?[kCGImagePropertyJFIFIsProgressive] as? Bool != true {
                for factor in [2, 4, 8] {
                    let sampled = ceil(width / CGFloat(factor)) * ceil(height / CGFloat(factor))
                    // Allow both the decoded RGBA and its render surface, plus codec scratch.
                    let cost = 8 * sampled + 32 * 1024 * 1024
                    if cost + 8 * 8_000_000 <= Self.budget {
                        minimumFactor = factor
                        sourceBytes = cost
                        return
                    }
                }
            }
            minimumFactor = 1
            sourceBytes = full
        }

        func allowsOriginal(bytes: Int) -> Bool {
            bytes <= Self.originalByteLimit && longest <= 16384 &&
                (highDepth ? 16 : 8) * pixels + CGFloat(bytes) + 32_000_000 <= Self.budget
        }

        func bodySize(width: CGFloat, height: CGFloat, requested: Int) -> CGSize {
            let available = (Self.budget - sourceBytes) / 8
            guard available >= 1 else { return .zero }
            let scale = min(1 / CGFloat(minimumFactor), CGFloat(requested) / width,
                            sqrt(min(8_000_000, available) / pixels), 16384 / longest)
            return CGSize(width: max(1, floor(width * scale)), height: max(1, floor(height * scale)))
        }
    }

    private static func webThumbnail(_ source: CGImageSource, edge: Int, crop target: CGSize?, fitWidth: Bool) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = properties[kCGImagePropertyPixelHeight] as? CGFloat, w > 0, h > 0 else { return nil }
        let rotated = (5...8).contains(properties[kCGImagePropertyOrientation] as? Int ?? 1)
        let width = rotated ? h : w, height = rotated ? w : h
        let plan = WebDecodePlan(source, properties: properties, width: width, height: height)
        let size = fitWidth ? plan.bodySize(width: width, height: height, requested: edge) : CGSize(width: edge, height: edge)
        guard size.width > 0, plan.sourceBytes + 8 * size.width * size.height <= WebDecodePlan.budget else { return nil }
        if target == nil && plan.minimumFactor == 1 {
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(size.width, size.height)),
                kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                  image.width * image.height <= 8_000_000 else { return nil }
            return image
        }
        // Decode at the coarsest factor that still supplies the requested crop or complete frame.
        let desired = target.map { max($0.width / width, $0.height / height) } ?? max(size.width, size.height) / plan.longest
        let factor = max(plan.minimumFactor, [8, 4, 2].first { CGFloat($0) * desired <= 1 } ?? 1)
        var decode: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if factor > 1 { decode[kCGImageSourceSubsampleFactor] = factor }
        guard let original = CGImageSourceCreateImageAtIndex(source, 0, decode as CFDictionary) else { return nil }
        if plan.minimumFactor > 1, original.width > Int(ceil(w / CGFloat(factor))) ||
            original.height > Int(ceil(h / CGFloat(factor))) { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int32 ?? 1
        let image = CIImage(cgImage: original).oriented(forExifOrientation: orientation)
        let bounds = image.extent
        let target = target ?? (fitWidth ? size : CGSize(width: width * desired, height: height * desired))
        let sourceScale = min(bounds.width / target.width, bounds.height / target.height)
        let crop = CGRect(x: bounds.midX - target.width * sourceScale / 2,
                          y: bounds.midY - target.height * sourceScale / 2,
                          width: target.width * sourceScale, height: target.height * sourceScale)
        // Small attachments keep their available pixels. Translate before scaling so the output starts at zero.
        let output = CGSize(width: max(1, (target.width * min(1, sourceScale)).rounded()),
                            height: max(1, (target.height * min(1, sourceScale)).rounded()))
        let centered = image.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
        let resize = CGAffineTransform(scaleX: output.width / crop.width, y: output.height / crop.height)
        let scaled = centered.clampedToExtent().transformed(by: resize, highQualityDownsample: true)
        let opaque = [CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(original.alphaInfo)
        let colorSpace = original.colorSpace?.model == .rgb ? original.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)
        return coverRenderer.createCGImage(scaled, from: CGRect(origin: .zero, size: output), format: opaque ? .RGBX8 : .RGBA8,
                                           colorSpace: colorSpace, deferred: false)
    }

    private func thumbnailCacheURL(path: String, stamp: SourceStamp, pixels: Int, crop: CGSize? = nil, fitWidth: Bool = false) -> URL? {
        guard let cardThumbnailCacheURL, let localScope else { return nil }
        let scope = crop.map { "\(localScope):cover-\(Int($0.width))x\(Int($0.height))" } ?? (fitWidth ? localScope + ":body-width-v1" : localScope)
        return cardThumbnailCacheURL.appendingPathComponent(stamp.thumbnailKey(scope: scope, path: path, pixels: pixels))
            .appendingPathExtension("thumbnail")
    }

    private func cachedCardPreview(path: String, url: URL, stamp: SourceStamp, binding expectedBinding: UUID) async -> CGImage? {
        guard binding == expectedBinding else { return nil }
        let request = CardThumbnailRequest(binding: expectedBinding, path: path, stamp: stamp, pixels: 600)
        let key = CardThumbnailCacheKey(request)
        if let cached = cardThumbnails.object(forKey: key) { return cached }
        if let running = cardThumbnailLoads[request] {
            guard let image = try? await running.value.image, binding == expectedBinding,
                  (try? SourceStamp(url, localAPFS: true)) == stamp else { return nil }
            return image
        }
        guard let diskURL = thumbnailCacheURL(path: path, stamp: stamp, pixels: request.pixels) else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            CardThumbnailDiskCache.image(at: diskURL, maxPixels: request.pixels)
        }.value
        guard let image, binding == expectedBinding, (try? SourceStamp(url, localAPFS: true)) == stamp else { return nil }
        cardThumbnails.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    private func imageAttachmentPath(_ target: String, sourcePath: String, wiki: Bool, root: URL) throws -> String? {
        if let exact = try exactCardAttachment(target, sourcePath: sourcePath, wiki: wiki, root: root) { return exact }
        let resolved = try resolveLink(target, sourcePath: sourcePath, wiki: wiki)
        return resolved.kind == "image" ? resolved.path : nil
    }

    private func exactCardAttachment(_ target: String, sourcePath: String, wiki: Bool, root: URL) throws -> String? {
        guard let decoded = decodedLinkTarget(target, wiki: wiki),
              let exact = exactNoteLinkPaths(decoded, sourcePath: sourcePath, wiki: wiki).first,
              let url = try? attachmentURL(exact, root: root) else { return nil }
        try validate(url, inside: root)
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        // Exact link resolution is case-sensitive even on case-insensitive volumes.
        guard relative(URL(fileURLWithPath: String(cString: resolved)), root: root) == exact,
              try fileType(url) == .typeRegular else { return nil }
        return exact
    }

    /// Web image elements need a display rendition of DNG attachments.
    public func webImage(relativePath: String, expectedBinding: UUID? = nil) throws -> Data {
        if relativePath.hasSuffix(".livephoto/motion.mp4") {
            try requireBinding(expectedBinding)
            let (root, _) = try active()
            let cover = String(relativePath.dropLast("motion.mp4".count)) + "cover.jpg"
            let folder = try attachmentURL(cover, root: root).deletingLastPathComponent()
            return try coordinateRead(folder.appendingPathComponent("motion.mp4"), inside: root) { url in
                try self.requireReadableAttachment(url)
                return try Data(contentsOf: url, options: .mappedIfSafe)
            }
        }
        let data = try asset(relativePath: relativePath, expectedBinding: expectedBinding)
        guard relativePath.lowercased().hasSuffix(".dng") else { return data }
        let error = VaultError(code: "INVALID_ATTACHMENT", message: "无法生成这张 DNG 原片的预览。")
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 2560]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == "com.adobe.raw-image",
              let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source),
                                                              options as CFDictionary) else { throw error }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, UTType.jpeg.identifier as CFString, 1, nil) else { throw error }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw error }
        return jpeg as Data
    }

    public func open(url: URL, create: Bool, binding: UUID = UUID(), expectedVaultID: String? = nil, expectedDirectoryScope: String? = nil) throws {
        cancelIndexing()
        localIndex = nil
        invalidateSnapshot()
        parsedCache.removeAll()
        cardThumbnails.removeAllObjects()
        cardThumbnailLoads.removeAll()
        parseMissCount = 0
        sourceReadCount = 0; scanCount = 0; propertyParseMissCount = 0
        self.binding = binding
        // A failed selection must not silently continue serving a previously selected vault.
        root = nil
        metadata = nil
        localScope = nil
        guard url.isFileURL else { throw VaultError(code: "INVALID_PATH", message: "请选择本机文件目录。") }
        let selected = url.standardizedFileURL
        guard try fileType(selected) == .typeDirectory else {
            throw VaultError(code: "INVALID_PATH", message: "笔记库必须是实际目录，不能是符号链接。")
        }
        let candidate = selected.resolvingSymlinksInPath()
        let manifest = candidate.appendingPathComponent(".memocard/vault.json")
        try validate(manifest, inside: candidate)
        if expectedVaultID == nil, expectedDirectoryScope == nil, !fm.fileExists(atPath: manifest.path) {

            try coordinateWrite(candidate, inside: candidate) { coordinated in
                let contents = try self.fm.contentsOfDirectory(atPath: coordinated.path).filter { $0 != ".DS_Store" }
                guard !create || contents.isEmpty else {
                    throw VaultError(code: "VAULT_NOT_EMPTY", message: "请在空目录中创建笔记库。")
                }
                for name in [".memocard"] {
                    try self.fm.createDirectory(at: coordinated.appendingPathComponent(name), withIntermediateDirectories: true)
                }
                let value = VaultMetadata(formatVersion: 2, vaultId: UUID().uuidString.lowercased())
                try encode(value).write(to: coordinated.appendingPathComponent(".memocard/vault.json"), options: .atomic)
            }
        }
        let value: VaultMetadata
        do { value = try readMetadata(at: candidate) }
        catch let error as CocoaError where expectedVaultID != nil && [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
            throw VaultError(code: "VAULT_METADATA_MISSING", message: "缺少笔记库元数据 .memocard/vault.json。")
        }
        if let expectedVaultID, value.vaultId != expectedVaultID {
            throw VaultError(code: "VAULT_CHANGED", message: "文件夹内的笔记库身份已变化。")
        }
        for directory in value.formatVersion == 1 ? ["notes", "assets"] : [] {
            let path = candidate.appendingPathComponent(directory)
            try validate(path, inside: candidate)
            guard try fileType(path) == .typeDirectory else {
                throw VaultError(code: "INVALID_VAULT", message: "笔记库缺少 notes 或 assets 目录。")
            }
        }
        // Device-only data must never be placed inside the synchronized vault.
        guard !isInside(localDataURL, candidate), !isInside(candidate, localDataURL) else {
            throw VaultError(code: "INVALID_LOCAL_DATA", message: "本机草稿目录必须与同步笔记库分开。")
        }
        let scope = try directoryScope(candidate, vaultID: value.vaultId)
        if let expectedDirectoryScope, expectedDirectoryScope != scope {
            throw VaultError(code: "VAULT_CHANGED", message: "笔记库目录已变化，请重新授权。")
        }
        root = candidate
        metadata = value
        identities = []
        localScope = scope
        let oldScope = sha256(Data((candidate.path + ":" + value.vaultId).utf8))
        let oldIdentity = localDataURL.appendingPathComponent("identities-\(oldScope).json")
        do {
            for (old, next) in [(oldIdentity, identityURL), (oldIdentity.appendingPathExtension("rename.json"), renameJournalURL)] where fm.fileExists(atPath: old.path) && !fm.fileExists(atPath: next.path) {
                if old == oldIdentity {
                    try coordinateRead(old, inside: localDataURL) { bytes in
                        guard try self.fileType(bytes) == .typeRegular else { throw VaultError(code: "INVALID_LOCAL_DATA", message: "本机身份记录不是普通文件。") }
                        try Data(contentsOf: bytes).write(to: next, options: .withoutOverwriting)
                    }
                } else {
                    try coordinateWrite(old, inside: localDataURL, options: .forMoving) { try self.fm.moveItem(at: $0, to: next) }
                }
            }
        } catch { root = nil; metadata = nil; localScope = nil; throw error }
        try recoverRename()
        if compatible, fm.fileExists(atPath: identityURL.path) {
            do { identities = try JSONDecoder().decode([FileIdentity].self, from: Data(contentsOf: identityURL)) }
            catch { root = nil; metadata = nil; throw VaultError(code: "INVALID_LOCAL_DATA", message: "本机笔记身份记录无法读取，请保留草稿后恢复本机记录。") }
        }
    }

    // Directory identity survives a same-volume move, but is not copied with vault.json.
    private func directoryScope(_ candidate: URL, vaultID: String) throws -> String {
        var info = stat()
        guard lstat(candidate.path, &info) == 0,
              let volume = try candidate.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else {
            throw VaultError(code: "INVALID_LOCAL_DATA", message: "无法确认笔记库目录身份，本机恢复记录未绑定。")
        }
        return sha256(Data("\(vaultID):\(volume):\(info.st_ino):\(info.st_birthtimespec.tv_sec):\(info.st_birthtimespec.tv_nsec)".utf8))
    }

    /// Identifies a verified local vault directory independently of its session binding.
    public func homeIndexScope(expectedBinding: UUID) throws -> String {
        try requireBinding(expectedBinding)
        guard let localScope, root != nil, metadata != nil else {
            throw VaultError(code: "VAULT_NOT_OPEN", message: "请先选择笔记库。")
        }
        return localScope
    }

    /// Plain Markdown vaults assign identity by path. Read the selected source while the other files are being indexed.
    public func readStartupNote(id: String, expectedBinding: UUID, includeCardPreview: Bool = false) throws -> Data? {
        try requireBinding(expectedBinding)
        try Task.checkCancellation()
        let id = try canonicalID(id)
        let (root, metadata) = try active()
        guard compatible, !fm.fileExists(atPath: renameJournalURL.path), let identity = identities.first(where: { $0.id == id }),
              identities.filter({ $0.id == id || $0.path == identity.path }).count == 1 else { return nil }
        let url = root.appendingPathComponent(identity.path)
        guard url.pathExtension.lowercased() == "md", !identity.path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
              (try? validate(url, inside: root)) != nil, (try? fileType(url)) == .typeRegular,
              let available = try? availability(of: url), available != .pending else { return nil }
        // A moved, unavailable or conflicting file needs the normal lookup and its coverage checks.
        let item: ParsedNote? = try? coordinateRead(url, inside: root) { file in
            let values = try file.resourceValues(forKeys: [.canonicalPathKey, .contentModificationDateKey])
            guard let path = values.canonicalPath, URL(fileURLWithPath: path).standardizedFileURL.path == url.standardizedFileURL.path,
                  try fileType(file) == .typeRegular else { return nil }
            var entry = root
            for part in identity.path.split(separator: "/") {
                entry.appendPathComponent(String(part))
                guard try entry.resourceValues(forKeys: [.isHiddenKey]).isHidden == false else { return nil }
            }
            try requireNoConflict(file)
            let bytes = try readSource(file)
            let modified = values.contentModificationDate ?? Date(timeIntervalSince1970: 0)
            return try parseObsidianNote(bytes, relativePath: identity.path, vaultID: metadata.vaultId, identity: identity, modified: modified)
        }
        guard let item else { return nil }
        var note = item.note
        if includeCardPreview {
            guard let previews = try? cardPreviewProperties([item], in: nil) else { return nil }
            note.cardPreview = previews[id]
        }
        return try encode(note)
    }

    public func reconcileHomeIndex(expectedBinding: UUID) async throws -> Data {
        try requireBinding(expectedBinding)
        try Task.checkCancellation()
        try startBackgroundIndex(keepStartupSnapshot: true)
        await sourceIndexTask?.value
        try requireBinding(expectedBinding)
        await filterIndexTask?.value
        try requireBinding(expectedBinding)
        defer { startupScanResult = nil }
        try Task.checkCancellation()
        if let failure = indexFailure {
            indexFailure = nil
            throw failure
        }
        guard let startupScanResult else { throw CancellationError() }
        _ = try active()
        return try getStatus(using: startupScanResult)
    }

    public func validateDirectory(expectedBinding: UUID?, expectedDirectoryScope: String) throws {
        try requireBinding(expectedBinding)
        guard !Task.isCancelled, let root, let metadata, expectedDirectoryScope == localScope,
              try directoryScope(root, vaultID: metadata.vaultId) == expectedDirectoryScope else {
            throw VaultError(code: "VAULT_CHANGED", message: "笔记库目录或授权已变化。")
        }
        _ = try active()
    }

    public func perform(operation: String, params: Data, expectedBinding: UUID? = nil, mcpDirectoryScope: String? = nil, mcpPolicy: MCPPolicy? = nil) async throws -> Data {
        do {
            try requireBinding(expectedBinding)
            if mcpPolicy != nil && mcpDirectoryScope == nil { throw Self.mcpDenied }
            if ["listProposals", "submitProposal", "reviewProposal", "listHistory", "getRevision", "restoreRevision", "listNotes", "getNotes", "listChanges", "listProperties", "patchProperty", "getTagPreferences", "setTagPreferences", "getPropertyLayout", "setPropertyLayout", "getPropertyIcons", "setPropertyIcon", "getNoteProperties", "updateNoteProperty", "setNoteCreatedAt", "getPropertyLabels", "renamePropertyLabel", "listTags", "queryNotes", "getNote", "createNote", "updateNote", "saveNote", "saveDraft", "deleteDraft", "deleteNote", "getTrash", "getTrashedNote", "restoreNote", "permanentlyDeleteNote", "importAttachment"].contains(operation) {
                struct Scope: Decodable { var vaultId: String?; var vaultBinding: UUID? }
                let scope = try decode(Scope.self, params)
                try requireBinding(scope.vaultBinding)
                if let vaultId = scope.vaultId {
                    // MCP validates the physical directory below, before reading
                    // its manifest, including when the volume went offline.
                    let current = try mcpDirectoryScope == nil ? active().1.vaultId : metadata?.vaultId
                    guard vaultId == current else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换，请重新打开笔记。") }
                }
            }
            if operation == "getPhotoInfo" {
                struct Request: Decodable { let path: String; let vaultBinding: UUID }
                let request = try decode(Request.self, params)
                return try await encode(photoInfo(relativePath: request.path, expectedBinding: request.vaultBinding))
            }
            let operationBinding = binding
            if let task = sourceIndexTask {
                var wait = ["reviewProposal", "submitProposal", "restoreRevision", "patchProperty", "createNote", "updateNote", "saveNote", "updateNoteProperty", "setNoteCreatedAt", "getNoteProperties", "resolveLink", "deleteNote", "restoreNote"].contains(operation)
                if operation == "getNote", let id = (try? JSONSerialization.jsonObject(with: params)) as? [String: Any] {
                    let requestedID = id["id"] as? String
                    wait = id["includeCardPreview"] as? Bool == true || initialScan?.result.notes.contains(where: { $0.note.id == requestedID }) != true
                        || (compatible && !identities.contains(where: { $0.id == requestedID }))
                }
                if wait {
                    if ["saveNote", "updateNoteProperty", "setNoteCreatedAt", "getNoteProperties"].contains(operation),
                       let input = (try? JSONSerialization.jsonObject(with: params)) as? [String: Any], input["deferWhileIndexing"] as? Bool == true {
                        throw VaultError(code: "INDEXING", message: "正在完成首次校验，内容已保留在本机草稿，校验后会自动保存。", retryable: true)
                    }
                    await indexingCheckpoint?("waiting")
                    await task.value
                    guard operationBinding == binding else { throw VaultError(code: "UNAUTHORIZED", message: "笔记库授权已变化，请重新连接。") }
                    if let indexFailure { throw indexFailure }
                }
            }
            // A long-lived MCP grant can outlive the Web session. Recheck after
            // the indexing wait, before any recovery or mutation in this actor turn.
            if let mcpDirectoryScope {
                try validateDirectory(expectedBinding: expectedBinding, expectedDirectoryScope: mcpDirectoryScope)
            }
            // Source recovery must not block the independent device-only recovery store.
            if !["saveDraft", "getDrafts", "dismissDraftReminder", "deleteDraft", "importAttachment"].contains(operation) { try recoverRename() }
            // Check the same snapshot used by this request, including mutations.
            // Web and native clients retain their existing recursive folder view.
            let checked = try mcpDirectoryScope.map { scope in
                var snapshot = try independentVaultSnapshot()
                // A grant may have been revoked during a long scan.
                try validateDirectory(expectedBinding: expectedBinding, expectedDirectoryScope: scope)
                if let policy = mcpPolicy {
                    try protectMCP(&snapshot, policy: policy, operation: operation, params: params)
                }
                return snapshot
            }
            let scope = mcpPolicy?.generation.uuidString ?? operationBinding.uuidString
            switch operation {
            case "listProposals", "reviewProposal", "submitProposal":
                return try proposals(operation, params: params, using: checked ?? scan(), policy: mcpPolicy)
            case "listHistory", "getRevision", "restoreRevision":
                return try historyOperation(operation, params, using: checked ?? scan())
            case "listChanges":
                let snapshot = try checked ?? scan()
                return try encode(changeLog.page(params, notes: snapshot.notes.map(\.note).filter { $0.deletedAt == nil },
                                                 coverage: snapshot.coverage, scope: scope))
            case "listNotes", "getNotes", "listProperties":
                let snapshot = try checked ?? scan()
                var query = try decode(KnowledgeQuery.self, params)
                if operation == "getNotes" {
                    guard let ids = query.ids else { throw VaultError(code: "INVALID_PARAMS", message: "请提供笔记 ID。") }
                    query.ids = try ids.map(canonicalID)
                    query.includeBody = true
                } else { query.ids = nil }
                let selected = query.ids.map(Set.init)
                let active = snapshot.notes.filter { $0.note.deletedAt == nil && (selected?.contains($0.note.id) ?? true) }
                let rows = try active.sorted { $0.note.id < $1.note.id }.map { item in
                    try KnowledgeRow(item.note, properties: readablePropertyData(item), policy: mcpPolicy, includeBody: query.includeBody == true)
                }
                if operation == "listProperties" {
                    struct Catalog: Encodable { let fields: [String: [String]]; let allowedFields: [String]; let coverage: Coverage }
                    var types = MCPPolicy.fields.mapValues { Set([$0]) }
                    for row in rows { for (key, type) in row.types { types[key, default: []].insert(type) } }
                    let allowed = mcpPolicy?.canPatch == true ? mcpPolicy!.allowedFields.sorted() : []
                    return try encode(Catalog(fields: types.mapValues { $0.sorted() }, allowedFields: allowed, coverage: snapshot.coverage))
                }
                return try encode(KnowledgePage.read(query, rows: rows, coverage: snapshot.coverage, scope: scope))
            case "patchProperty":
                struct Patch: Decodable { let id, baseHash, name, value: String }
                let patch = try decode(Patch.self, params)
                guard let checked, let policy = mcpPolicy, policy.allowedFields.contains(patch.name),
                      let type = MCPPolicy.fields[patch.name], !patch.baseHash.isEmpty,
                      let item = checked.notes.first(where: { $0.note.id == patch.id.lowercased() }),
                      policy.access(item.note) == .write else { throw Self.mcpDenied }
                let property = try cachedNoteProperties(item).first { $0.name == patch.name }
                guard property == nil || (property?.editable == true && property?.type == type) else { throw Self.mcpDenied }
                let change = PropertyChange(id: item.note.id, baseHash: patch.baseHash, name: patch.name, type: type,
                                            value: .text(patch.value), remove: nil, create: property == nil)
                clearRefreshSnapshot()
                return try encode(updateNoteProperty(change, using: checked).note)
            case "getStatus":
                struct Request: Decodable { var background: Bool? }
                let request = try decode(Request.self, params)
                if mcpPolicy == nil, request.background == true, root != nil, !backgroundIndexStarted {
                    try startBackgroundIndex()
                }
                return try getStatus(using: checked)
            case "queryNotes": return try queryNotes(try decode(Query.self, params), using: checked)
            case "getNote":
                struct Request: Decodable { let id: String; var includeCardPreview: Bool? }
                let request = try decode(Request.self, params)
                return try encode(getNote(id: request.id, snapshot: checked ?? scan(), includeCardPreview: mcpPolicy == nil && request.includeCardPreview == true))
            case "createNote":
                struct Request: Decodable { let id: String?; let title: String?; let body: String }
                let request = try decode(Request.self, params)
                clearRefreshSnapshot()
                return try encode(saveNote(SaveRequest(title: request.title, id: request.id ?? UUID().uuidString.lowercased(), body: request.body, tags: [], inheritedTags: nil, baseHash: nil, relativePath: nil), using: checked))
            case "updateNote":
                struct Request: Decodable { let id: String; let title: String?; let body: String; let baseHash: String }
                let request = try decode(Request.self, params)
                guard !request.baseHash.isEmpty else { throw VaultError(code: "INVALID_ARGUMENT", message: "修改笔记必须提供读取时的内容版本。") }
                clearRefreshSnapshot()
                return try encode(saveNote(SaveRequest(title: request.title, id: request.id, body: request.body, tags: [], inheritedTags: nil, baseHash: request.baseHash, relativePath: nil), using: checked))
            case "saveNote":
                clearRefreshSnapshot()
                return try encode(saveNote(try decode(SaveRequest.self, params)))
            case "getNoteProperties":
                struct Request: Decodable { let id: String? }
                let (root, _) = try active()
                guard let id = try decode(Request.self, params).id else {
                    let config = try readPropertyDefinitions(root)
                    let properties = try inheritedProperties(libraryProperties(scan(), forDefaults: true), stored: config.values)
                    return try encode(NoteProperties(properties: properties, tagProperty: NoteProperty(name: "tags", type: "list", value: .list([]), editable: false), contentHash: "", writable: false, definitionHash: config.hash))
                }
                let snapshot = try scan()
                let note = try getNote(id: id, snapshot: snapshot)
                let data = try coordinateRead(root.appendingPathComponent(note.relativePath), inside: root) { try self.readSource($0) }
                return try encode(effectiveNoteProperties(data, snapshot: snapshot, config: readPropertyDefinitions(root)))
            case "getPropertyLabels": return try encode(readPropertyLabels())
            case "getPropertyLayout": return try encode(readPropertyLayout())
            case "getPropertyIcons": return try encode(propertyIcons())
            case "setPropertyIcon":
                struct Request: Decodable { let key: String; let icon: String?; let baseHash: String }
                let request = try decode(Request.self, params)
                return try encode(propertyIcons(change: (request.key, request.icon, request.baseHash)))
            case "setPropertyLayout":
                struct Request: Decodable { let order: [String]; let visibility: [String: String]; let baseHash: String }
                let request: Request
                do { request = try JSONDecoder().decode(Request.self, from: params) }
                catch { throw VaultError(code: "INVALID_PROPERTY_LAYOUT", message: "属性布局设置无效。") }
                return try encode(setPropertyLayout(PropertyLayoutValue(order: request.order, visibility: request.visibility), baseHash: request.baseHash))
            case "getTagPreferences": return try encode(readTagPreferences())
            case "setTagPreferences":
                struct Request: Decodable { let pinned: [String]; let icons: [String: String]; let groups: [TagGroup]?; let labels: [String: String]?; let baseHash: String }
                let request = try decode(Request.self, params)
                return try encode(setTagPreferences(TagPreferences(pinned: request.pinned, icons: request.icons, groups: request.groups, labels: request.labels), baseHash: request.baseHash))
            case "getNotePins": return try encode(readNotePins())
            case "setNotePinned":
                struct Request: Decodable { let id: String; let pinned: Bool; let baseHash: String; let vaultId: String? }
                let request = try decode(Request.self, params)
                if let vaultId = request.vaultId, vaultId != (try active()).1.vaultId { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换，请重新打开笔记。") }
                return try encode(setNotePinned(id: request.id, pinned: request.pinned, baseHash: request.baseHash))
            case "renamePropertyLabel":
                struct Request: Decodable { let key: String; let label: String; let baseHash: String }
                let request = try decode(Request.self, params)
                return try encode(renamePropertyLabel(key: request.key, label: request.label, baseHash: request.baseHash))
            case "setNoteCreatedAt":
                struct Request: Decodable { let id, baseHash, createdAt: String }
                let request = try decode(Request.self, params)
                let value = timestamp(try parseDate(request.createdAt))
                clearRefreshSnapshot()
                let change = PropertyChange(id: request.id, baseHash: request.baseHash,
                    name: compatible ? creationTimePropertyKey : "createdAt", type: "text", value: .text(value), remove: nil)
                return try encode(updateNoteProperty(change, editingCreationTime: true))
            case "updateNoteProperty":
                clearRefreshSnapshot()
                return try encode(updateNoteProperty(try decode(PropertyChange.self, params)))
            case "resolveLink":
                struct LinkRequest: Decodable { let target: String; let sourcePath: String; let wiki: Bool? }
                let link = try decode(LinkRequest.self, params)
                return try encode(resolveLink(link.target, sourcePath: link.sourcePath, wiki: link.wiki == true))
            case "listFolders":
                let snapshot = try snapshot(for: "listFolders")
                struct Folders: Encodable { let folders: [String]; let coverage: Coverage }
                return try encode(Folders(folders: snapshot.folders.sorted(), coverage: snapshot.coverage))
            case "listTags":
                struct Request: Decodable { let flat: Bool?; let includeRecent: Bool? }
                let request = try decode(Request.self, params)
                return try listTags(flat: request.flat == true, includeRecent: request.includeRecent == true, using: checked)
            case "getTrash": return try getTrash(policy: mcpPolicy)
            case "getTrashedNote":
                struct Request: Decodable { let trashKey: String }
                let key = try decode(Request.self, params).trashKey
                if mcpPolicy?.restricted == true {
                    guard let archived = try? readTrashedNote(key), mcpPolicy?.access(archived.note) != .hide else { throw Self.mcpMissing }
                    return try encode(archived)
                }
                return try encode(readTrashedNote(key))
            case "restoreNote":
                struct Request: Decodable { let trashKey: String; let baseHash: String }
                let input = try decode(Request.self, params)
                return try encode(restoreNote(input.trashKey, baseHash: input.baseHash, using: checked, policy: mcpPolicy))
            case "permanentlyDeleteNote":
                struct Request: Decodable { let trashKey: String; let baseHash: String }
                let input = try decode(Request.self,params)
                return try permanentlyDeleteNote(input.trashKey,baseHash:input.baseHash)
            case "deleteNote":
                struct Request: Decodable { let id: String; let baseHash: String }
                let input = try decode(Request.self, params)
                return try deleteNote(id: input.id, baseHash: input.baseHash, using: checked)
            case "saveDraft": return try saveDraft(try decode(SaveRequest.self, params))
            case "getDrafts": return try getDrafts()
            case "dismissDraftReminder", "deleteDraft":
                struct Request: Decodable { let id: String; let draftKey: String; let revision: String; let unscoped: Bool?; let scope: String? }
                let input = try decode(Request.self, params)
                let source = RecoverySource(draftKey: input.draftKey, revision: input.revision, unscoped: input.unscoped, scope: input.scope)
                return operation == "deleteDraft" ? try deleteDraft(id: input.id, source: source) : try dismissDraftReminder(id: input.id, source: source)
            case "importAttachment":
                struct Request: Decodable { let name: String; let base64: String; let noteId: String?; let notePath: String? }
                let request = try decode(Request.self, params)
                guard !request.name.isEmpty, request.name == (request.name as NSString).lastPathComponent,
                      !request.name.contains("\\"), let data = Data(base64Encoded: request.base64) else {
                    throw VaultError(code: "INVALID_ATTACHMENT", message: "附件必须是可识别的图片，文件名不能包含目录。")
                }
                return try await encode(importAttachment(data, noteID: request.noteId, requestedPath: request.notePath, expectedBinding: operationBinding))
            default: throw VaultError(code: "UNSUPPORTED_OPERATION", message: "M1 尚未实现此操作。")
            }
        } catch let error as VaultError { throw error }
        catch { throw VaultError(code: "IO_ERROR", message: "文件操作未完成，请检查目录权限和文件可用性。", retryable: true) }
    }

    // Validate inside the same actor turn as the operation: a queued request must not
    // write into a replacement vault, including restored directories with the same ID.
    private func requireBinding(_ expectedBinding: UUID?) throws {
        guard expectedBinding == nil || expectedBinding == binding else {
            throw VaultError(code: "UNAUTHORIZED", message: "笔记库授权已变化，请重新连接。")
        }
    }

    private static let mcpDenied = VaultError(code: "WRITE_DISABLED", message: "此范围未授权该修改。")
    private static let mcpMissing = VaultError(code: "NOTE_NOT_FOUND", message: "找不到笔记。")

    private func protectMCP(_ snapshot: inout Snapshot, policy: MCPPolicy, operation: String, params: Data) throws {
        snapshot.mcpScope = policy.generation.uuidString
        snapshot.notes.removeAll { $0.note.deletedAt != nil || policy.access($0.note) == .hide }
        snapshot.coverage.indexed = snapshot.notes.count
        if policy.restricted {
            // Do not expose even the number of inaccessible or malformed files.
            snapshot.coverage.issues = 0
            snapshot.coverage.pending = 0
            snapshot.duplicateIDs = []
        }
        struct Input: Decodable { var id, title, body, trashKey: String? }
        switch operation {
        case "listProposals", "submitProposal", "listHistory", "getStatus", "listNotes", "listProperties", "getNotes", "listChanges", "listTags", "getTrash", "getTrashedNote", "getNote": break
        case "queryNotes":
            let query = try decode(Query.self, params)
            guard query.deleted != true, query.includeCardPreview != true, query.pinned == nil, query.sort != "pinnedAt",
                  query.propertyFilters == nil else { throw VaultError(code: "INVALID_PARAMS", message: "此筛选不适用于 MCP。") }
        case "restoreNote":
            guard policy.writable else { throw Self.mcpDenied }
            if policy.restricted {
                let input = try decode(Input.self, params)
                guard let key = input.trashKey, let archive = try? readTrashedNote(key),
                      policy.access(archive.note) == .write, !identities.contains(where: { $0.id == archive.note.id }) else { throw Self.mcpDenied }
            }
        case "createNote", "updateNote", "deleteNote", "patchProperty":
            guard policy.writable else { throw Self.mcpDenied }
            let input = try decode(Input.self, params)
            if operation == "createNote" {
                guard !policy.restricted else { throw Self.mcpDenied }
            } else {
                guard let note = snapshot.notes.first(where: { $0.note.id == input.id?.lowercased() })?.note else { throw Self.mcpMissing }
                guard policy.access(note) == .write else { throw Self.mcpDenied }
                // A rename can rewrite inbound links in other notes.
                if policy.restricted, let title = input.title, title != note.title { throw Self.mcpDenied }
            }
        default: throw VaultError(code: "UNAUTHORIZED", message: "此操作不适用于 MCP。")
        }
    }

    private struct Snapshot {
        var mcpScope: String?
        var folders: [String] = ["notes"]
        var notes: [ParsedNote] = []
        var duplicateIDs = Set<String>()
        var coverage = Coverage(complete: true, indexed: 0, pending: 0, issues: 0, indexedAt: nil)
    }

    private func independentVaultSnapshot() throws -> Snapshot {
        // A nested vault can be closed or read-only even when its parent is
        // writable. Check its marker even if it has never been registered here.
        let snapshot = try scan()
        guard let root else { throw VaultError(code: "VAULT_NOT_OPEN", message: "请先选择笔记库。") }
        for folder in snapshot.folders where !folder.isEmpty {
            let marker = root.appendingPathComponent(folder).appendingPathComponent(".memocard/vault.json")
            if fm.fileExists(atPath: marker.path) {
                throw VaultError(code: "OVERLAPPING_VAULT", message: "此笔记库包含其他笔记库，请将笔记库存放在互不嵌套的目录中。")
            }
        }
        return snapshot
    }

    private func seedRefreshSnapshot(_ snapshot: Snapshot) {
        refreshSnapshot = snapshot
        refreshSnapshotConsumers = ["queryNotes", "listTags", "listFolders"]
    }

    private func snapshot(for consumer: String) throws -> Snapshot {
        guard let snapshot = refreshSnapshot, refreshSnapshotConsumers.remove(consumer) != nil else {
            return try scan()
        }
        _ = try active()
        if refreshSnapshotConsumers.isEmpty { clearRefreshSnapshot() }
        return snapshot
    }

    private func active() throws -> (URL, VaultMetadata) {
        guard let root, let metadata else {
            throw VaultError(code: "VAULT_NOT_OPEN", message: "请先选择笔记库。")
        }
        guard try readMetadata(at: root).vaultId == metadata.vaultId else {
            throw VaultError(code: "VAULT_CHANGED", message: "所选目录的笔记库已变化，请重新选择。")
        }
        return (root, metadata)
    }

    private func readMetadata(at root: URL) throws -> VaultMetadata {
        let path = root.appendingPathComponent(".memocard/vault.json")
        let data = try coordinateRead(path, inside: root) { try Data(contentsOf: $0) }
        let metadata: VaultMetadata
        do { metadata = try JSONDecoder().decode(VaultMetadata.self, from: data) }
        catch { throw VaultError(code: "INVALID_VAULT", message: "无法解析笔记库元文件。") }
        guard metadata.formatVersion == 1 || metadata.formatVersion == 2 else {
            throw VaultError(code: "UNSUPPORTED_FORMAT", message: "当前应用不支持此笔记库格式。")
        }
        _ = try canonicalID(metadata.vaultId)
        return metadata
    }

    // Local APFS clocks and directory entries let us reconcile an existing index without
    // re-enumerating the vault. Every known source is still checked, including unrelated
    // notes, so corruption or duplicate IDs cannot silently bypass the write barrier.
    private func reconcileLocalIndex(root: URL, metadata: VaultMetadata) throws -> Snapshot? {
        guard var index = localIndex else { return nil }
        for (path, directory) in index.directories {
            let url = root.appendingPathComponent(path)
            guard let stamp = try SourceStamp(url, localAPFS: true), stamp.device == directory.stamp.device,
                  stamp.inode == directory.stamp.inode, stamp.mode == directory.stamp.mode else { return nil }
            if stamp != directory.stamp {
                let names = Set(try fm.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") })
                guard names == directory.names else { return nil }
                index.directories[path]?.stamp = stamp
            }
        }
        var changed = false
        for position in index.snapshot.notes.indices {
            let existing = index.snapshot.notes[position], path = existing.note.relativePath
            let url = root.appendingPathComponent(path)
            guard let cached = parsedCache[path], let old = cached.sourceStamp,
                  let stamp = try SourceStamp(url, localAPFS: true) else { return nil }
            if stamp == old { continue }
            let value: ParsedNote? = try coordinateRead(url, inside: root) { coordinated in
                try self.requireNoConflict(coordinated)
                let data = try self.readSource(coordinated)
                guard stamp == (try? SourceStamp(coordinated, localAPFS: true)) else { return nil }
                let identity = FileIdentity(id: existing.note.id, path: path, hash: sha256(data), createdAt: existing.identityCreatedAt)
                let modified = try coordinated.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? Date(timeIntervalSince1970: 0)
                let parsed = try self.compatible ? parseObsidianNote(data, relativePath: path, vaultID: metadata.vaultId, identity: identity, modified: modified) : parseNote(data, relativePath: path, vaultID: metadata.vaultId)
                self.parseMissCount += 1
                self.parsedCache[path] = ParsedCacheEntry(hash: sha256(data), vaultID: metadata.vaultId,
                    identityID: self.compatible ? identity.id : nil, createdAt: self.compatible ? identity.createdAt : nil,
                    modified: self.compatible ? modified : nil, parsed: parsed, sourceStamp: stamp)
                return parsed
            }
            guard let value else { return nil }
            index.snapshot.notes[position] = value
            changed = true
        }
        guard Set(index.snapshot.notes.map { $0.note.id }).count == index.snapshot.notes.count else { return nil }
        // A directory changed during reconciliation: restart with a coordinated full scan.
        for (path, directory) in index.directories {
            guard directory.stamp == (try? SourceStamp(root.appendingPathComponent(path), localAPFS: true)) else { return nil }
        }
        if changed {
            index.snapshot.notes.sort { $0.createdDate == $1.createdDate ? $0.note.id < $1.note.id : $0.createdDate > $1.createdDate }
            if compatible {
                let byPath = Dictionary(uniqueKeysWithValues: index.snapshot.notes.map { ($0.note.relativePath, $0.note) })
                try persistIdentities(identities.map { previous in
                    guard let note = byPath[previous.path] else { return previous }
                    return FileIdentity(id: note.id, path: note.relativePath, hash: note.contentHash, createdAt: previous.createdAt)
                })
            }
        }
        index.snapshot.coverage.indexedAt = timestamp()
        localIndex = index
        return index.snapshot
    }

    private func partialSnapshot(_ state: ScanState) -> Snapshot {
        var snapshot = state.result
        if compatible {
            let durableIDs = Set(identities.map(\.id))
            snapshot.notes.removeAll { !durableIDs.contains($0.note.id) }
        }
        let groups = Dictionary(grouping: snapshot.notes, by: { $0.note.id })
        snapshot.duplicateIDs = Set(groups.filter { $0.value.count > 1 }.map(\.key))
        snapshot.notes.removeAll { snapshot.duplicateIDs.contains($0.note.id) }
        snapshot.notes.sort { $0.createdDate == $1.createdDate ? $0.note.id < $1.note.id : $0.createdDate > $1.createdDate }
        snapshot.coverage.complete = false
        snapshot.coverage.indexed = snapshot.notes.count
        snapshot.coverage.issues += groups.filter { $0.value.count > 1 }.reduce(0) { $0 + $1.value.count }
        return snapshot
    }

    private func startBackgroundIndex(keepStartupSnapshot: Bool = false) throws {
        let state = try beginScan(), expectedBinding = binding
        backgroundIndexStarted = true
        indexFailure = nil
        initialScan = state
        indexing = IndexingProgress(phase: "reading", processed: 0, total: nil)
        sourceIndexTask = Task { await self.readBackgroundIndex(state, expectedBinding: expectedBinding,
                                                               keepStartupSnapshot: keepStartupSnapshot) }
    }

    private func readBackgroundIndex(_ state: ScanState, expectedBinding: UUID, keepStartupSnapshot: Bool) async {
        do {
            while true {
                await indexingCheckpoint?("reading")
                guard !Task.isCancelled, expectedBinding == binding else { return }
                let done = try advanceScan(state, limit: 32)
                // Publish the first usable preview once. Rewriting all identities for
                // every read batch would turn startup into quadratic disk work.
                if !state.previewPublished && !state.unpublishedIdentities.isEmpty {
                    try persistIdentities(identities + state.unpublishedIdentities)
                    state.unpublishedIdentities.removeAll()
                    state.previewPublished = true
                }
                indexing?.processed = state.scannedPaths.count
                if done { break }
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            while try !advanceIdentities(state, limit: 32) {
                try await Task.sleep(nanoseconds: 1_000_000)
                guard !Task.isCancelled, expectedBinding == binding else { return }
            }
            let snapshot = try finishScan(state)
            if keepStartupSnapshot { startupScanResult = snapshot }
            initialScan = nil
            clearRefreshSnapshot()
            sourceIndexTask = nil
            indexing = IndexingProgress(phase: "indexing", processed: 0, total: snapshot.notes.count)
            filterIndexTask = Task { await self.buildBackgroundFilters(expectedBinding: expectedBinding) }
        } catch {
            guard expectedBinding == binding, !Task.isCancelled else { return }
            initialScan = nil; sourceIndexTask = nil; indexing = nil
            backgroundIndexStarted = false
            indexFailure = error as? VaultError ?? VaultError(code: "SCAN_FAILED", message: "读取笔记库未完成，草稿仍保存在本机，请重试。", retryable: true)
            clearRefreshSnapshot()
        }
    }

    private func buildBackgroundFilters(expectedBinding: UUID) async {
        while true {
            var paths = parsedCache.compactMap { $0.value.quickFilters == nil ? $0.key : nil }
            if paths.isEmpty { break }
            while !paths.isEmpty {
                await indexingCheckpoint?("indexing")
                guard !Task.isCancelled, expectedBinding == binding else { return }
                let started = DispatchTime.now().uptimeNanoseconds
                var processed = 0
                while let path = paths.popLast() {
                    if let entry = parsedCache[path], entry.quickFilters == nil {
                        parsedCache[path]?.quickFilters = noteQuickFilters(entry.parsed.note)
                    }
                    processed += 1
                    if processed >= 32 || DispatchTime.now().uptimeNanoseconds - started >= 12_000_000 { break }
                }
                let nextProcessed = min(indexing?.total ?? 0, (indexing?.processed ?? 0) + processed)
                indexing?.processed = nextProcessed
                do { try await Task.sleep(nanoseconds: 1_000_000) } catch { return }
            }
        }
        guard !Task.isCancelled, expectedBinding == binding else { return }
        indexing = nil; filterIndexTask = nil
        clearRefreshSnapshot()
    }

    private final class ScanState {
        let root: URL
        let metadata: VaultMetadata
        let localAPFS: Bool
        let existingByPath: [String: FileIdentity]
        let allowEarlyNewIdentities: Bool
        var unpublishedIdentities: [FileIdentity] = []
        var previewPublished = false
        typealias Source = (path: String, data: Data?, modified: Date, hash: String, stamp: SourceStamp?)
        var identitiesPrepared = false
        var identityPosition = 0
        var missingByHash: [String: [FileIdentity]] = [:]
        var newByHash: [String: [Source]] = [:]
        var nextIdentities: [FileIdentity] = []
        var resolvedNotes: [ParsedNote] = []
        var earlyIdentities: [String: FileIdentity] = [:]
        var result = Snapshot()
        var sources: [(path: String, data: Data?, modified: Date, hash: String, stamp: SourceStamp?)] = []
        var scannedPaths = Set<String>()
        var observedPaths = Set<String>()
        var unavailableFolders = Set<String>()
        var enumerationFailed = false
        var directories: [String: DirectoryIndex] = [:]
        var enumerator: FileManager.DirectoryEnumerator?
        var deferredURL: URL?
        init(root: URL, metadata: VaultMetadata, localAPFS: Bool, identities: [FileIdentity]) {
            self.root = root; self.metadata = metadata; self.localAPFS = localAPFS
            allowEarlyNewIdentities = identities.isEmpty
            existingByPath = identities.reduce(into: [:]) { $0[$1.path] = $1 }
        }
        func nextURL() -> URL? {
            if let url = deferredURL { deferredURL = nil; return url }
            return enumerator?.nextObject() as? URL
        }
    }

    private func scan() throws -> Snapshot {
        if let state = initialScan { _ = try active(); return partialSnapshot(state) }
        let (root, metadata) = try active()
        let localAPFS = try SourceStamp.supports(root) && (root.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem != true)
        if localAPFS, let snapshot = try? reconcileLocalIndex(root: root, metadata: metadata) { return snapshot }
        let state = try beginScan()
        while try !advanceScan(state, limit: Int.max) {}
        return try finishScan(state)
    }

    private func beginScan() throws -> ScanState {
        let (root, metadata) = try active()
        let localAPFS = try SourceStamp.supports(root) && (root.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem != true)
        localIndex = nil
        scanCount += 1
        let notesURL = compatible ? root : root.appendingPathComponent("notes")
        try validate(notesURL, inside: root)
        guard try fileType(notesURL) == .typeDirectory else {
            throw VaultError(code: "VAULT_UNAVAILABLE", message: "笔记目录不可用。", retryable: true)
        }
        let state = ScanState(root: root, metadata: metadata, localAPFS: localAPFS, identities: identities)
        if compatible { state.result.folders = [""] }
        if let stamp = try SourceStamp(notesURL, localAPFS: localAPFS) {
            state.directories[relative(notesURL, root: root)] = DirectoryIndex(stamp: stamp, names: [])
        }
        state.enumerator = fm.enumerator(at: notesURL, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles], errorHandler: { [weak state] url, _ in
                state?.enumerationFailed = true
                state?.unavailableFolders.insert(self.relative(url, root: root))
                return true
            })
        guard state.enumerator != nil else { throw VaultError(code: "SCAN_FAILED", message: "无法读取笔记目录。", retryable: true) }
        return state
    }

    private func advanceScan(_ state: ScanState, limit: Int) throws -> Bool {
        let root = state.root, metadata = state.metadata, localAPFS = state.localAPFS
        let localDevice = try SourceStamp(root, localAPFS: localAPFS)?.device
        let started = DispatchTime.now().uptimeNanoseconds
        var entries = 0
        while let url = state.nextURL() {
            defer { entries += 1 }
            if entries > 0 && (entries >= limit || DispatchTime.now().uptimeNanoseconds - started >= 12_000_000) {
                state.deferredURL = url
                return false
            }
            state.observedPaths.insert(relative(url, root: root))
            do {
                state.directories[relative(url.deletingLastPathComponent(), root: root)]?.names.insert(url.lastPathComponent)
                try validate(url, inside: root)
                let type = try fileType(url)
                if type == .typeDirectory {
                    let path = self.relative(url, root: root)
                    state.result.folders.append(path)
                    if let stamp = try SourceStamp(url, localAPFS: localAPFS), stamp.device == localDevice { state.directories[path] = DirectoryIndex(stamp: stamp, names: []) }
                    continue
                }
                guard type == .typeRegular else { state.result.coverage.issues += 1; continue }
                guard url.pathExtension.lowercased() == "md" else { continue }
                let availability = try availability(of: url)
                guard availability != .pending else { state.result.coverage.pending += 1; continue }
                let path = relative(url, root: root)
                // Cloud versions still use coordination; local files must match identity and both clocks.
                let candidateStamp = availability == .local ? try SourceStamp(url, localAPFS: localAPFS) : nil
                let stamp = candidateStamp?.device == localDevice ? candidateStamp : nil
                if let stamp, let cached = parsedCache[path], cached.vaultID == metadata.vaultId, cached.sourceStamp == stamp {
                    try requireNoConflict(url)
                    state.scannedPaths.insert(path)
                    if compatible, let modified = cached.modified {
                        state.sources.append((path, nil, modified, cached.hash, stamp))
                        state.result.notes.append(cached.parsed)
                    } else { state.result.notes.append(cached.parsed) }
                    continue
                }
                let parsed: ParsedNote? = try coordinateRead(url, inside: root) { coordinated in
                    try self.requireNoConflict(coordinated)
                    let data = try self.readSource(coordinated)
                    let path = self.relative(coordinated, root: root)
                    let hash = sha256(data)
                    let verifiedStamp = stamp != nil && stamp == (try? SourceStamp(coordinated, localAPFS: localAPFS)) ? stamp : nil
                    state.scannedPaths.insert(path)
                    if self.compatible {
                        let modified = try coordinated.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? Date(timeIntervalSince1970: 0)
                        state.sources.append((path, data, modified, hash, verifiedStamp))
                        if let previous = state.existingByPath[path] ?? (state.allowEarlyNewIdentities ? FileIdentity(id: UUID().uuidString.lowercased(), path: path, hash: hash, createdAt: timestamp(modified)) : nil) {
                            state.earlyIdentities[path] = previous
                            let value = try parseObsidianNote(data, relativePath: path, vaultID: metadata.vaultId, identity: previous, modified: modified)
                            self.parseMissCount += 1
                            self.parsedCache[path] = ParsedCacheEntry(hash: hash, vaultID: metadata.vaultId, identityID: previous.id, createdAt: previous.createdAt, modified: modified, parsed: value, sourceStamp: verifiedStamp)
                            state.result.notes.append(value)
                            if !state.previewPublished && state.existingByPath[path] == nil { state.unpublishedIdentities.append(previous) }
                        }
                        return nil
                    }
                    if let cached = self.parsedCache[path], cached.hash == hash, cached.vaultID == metadata.vaultId,
                       cached.identityID == nil, cached.createdAt == nil, cached.modified == nil {
                        self.parsedCache[path]?.sourceStamp = verifiedStamp
                        return cached.parsed
                    }
                    let value = try parseNote(data, relativePath: path, vaultID: metadata.vaultId)
                    self.parseMissCount += 1
                    self.parsedCache[path] = ParsedCacheEntry(hash: hash, vaultID: metadata.vaultId,
                        identityID: nil, createdAt: nil, modified: nil, parsed: value, sourceStamp: verifiedStamp)
                    return value
                }
                if let parsed { state.result.notes.append(parsed) }
            } catch let error as VaultError where error.code == "FILE_PENDING" {
                state.result.coverage.pending += 1
            } catch {
                state.result.coverage.issues += 1
            }
        }
        state.enumerator = nil
        return true
    }

    private func advanceIdentities(_ state: ScanState, limit: Int) throws -> Bool {
        guard compatible else { return true }
        let root = state.root, metadata = state.metadata
        if !state.identitiesPrepared {
            state.identitiesPrepared = true
            let missing = identities.filter { item in
                guard !state.observedPaths.contains(item.path),
                      !state.unavailableFolders.contains(where: { $0.isEmpty || item.path == $0 || item.path.hasPrefix($0 + "/") }) else { return false }
                let url = root.appendingPathComponent(item.path)
                guard (try? validate(url, inside: root)) != nil else { return false }
                var info = stat()
                return lstat(url.path, &info) != 0 && errno == ENOENT
            }
            state.missingByHash = Dictionary(grouping: missing, by: \.hash)
            state.newByHash = Dictionary(grouping: state.sources.filter { state.existingByPath[$0.path] == nil }, by: \.hash)
        }
        let started = DispatchTime.now().uptimeNanoseconds
        var processed = 0
        while state.identityPosition < state.sources.count {
            let source = state.sources[state.identityPosition]
            state.identityPosition += 1
            defer { processed += 1 }
            let hash = source.hash
            let moved = state.missingByHash[hash] ?? []
            let candidates = state.newByHash[hash] ?? []
            let previous = state.existingByPath[source.path] ?? (moved.count == 1 && candidates.count == 1 ? moved.first : nil) ?? state.earlyIdentities[source.path]
            let identity = FileIdentity(id: previous?.id ?? UUID().uuidString.lowercased(), path: source.path, hash: hash, createdAt: previous?.createdAt ?? timestamp(source.modified))
            state.nextIdentities.append(identity)
            do {
                if let cached = parsedCache[source.path], cached.hash == hash, cached.vaultID == metadata.vaultId,
                   cached.identityID == identity.id, cached.createdAt == identity.createdAt, cached.modified == source.modified {
                    parsedCache[source.path]?.sourceStamp = source.stamp
                    state.resolvedNotes.append(cached.parsed)
                } else {
                    let data = try source.data ?? coordinateRead(root.appendingPathComponent(source.path), inside: root) { try self.readSource($0) }
                    let value = try parseObsidianNote(data, relativePath: source.path, vaultID: metadata.vaultId, identity: identity, modified: source.modified)
                    parseMissCount += 1
                    parsedCache[source.path] = ParsedCacheEntry(hash: hash, vaultID: metadata.vaultId,
                        identityID: identity.id, createdAt: identity.createdAt, modified: source.modified, parsed: value, sourceStamp: source.stamp)
                    state.resolvedNotes.append(value)
                }
            }
            catch { state.result.coverage.issues += 1 }
            if processed + 1 >= limit || DispatchTime.now().uptimeNanoseconds - started >= 12_000_000 { return false }
        }
        state.result.notes = state.resolvedNotes
        return true
    }

    private func finishScan(_ state: ScanState) throws -> Snapshot {
        let root = state.root, localAPFS = state.localAPFS
        if state.enumerationFailed { state.result.coverage.issues += 1 }
        while try !advanceIdentities(state, limit: Int.max) {}
        if compatible, !state.enumerationFailed, state.result.coverage.issues == 0, state.result.coverage.pending == 0 {
            try persistIdentities(state.nextIdentities)
        } else if compatible {
            // Partial coverage cannot retire or rebind unknown sources. Persist only
            // new readable identities so the notes already shown can still be opened.
            let knownIDs = Set(identities.map(\.id))
            let readableIDs = Set(state.resolvedNotes.map { $0.note.id })
            let additions = state.nextIdentities.filter { !knownIDs.contains($0.id) && readableIDs.contains($0.id) }
            if !additions.isEmpty { try persistIdentities(identities + additions) }
        }
        parsedCache = parsedCache.filter { state.scannedPaths.contains($0.key) }
        var result = state.result
        let groups = Dictionary(grouping: result.notes, by: { $0.note.id })
        for (id, notes) in groups where notes.count > 1 {
            result.duplicateIDs.insert(id)
            result.coverage.issues += notes.count
        }
        result.notes.removeAll { result.duplicateIDs.contains($0.note.id) }
        result.notes.sort {
            let left = $0.createdDate, right = $1.createdDate
            return left == right ? $0.note.id < $1.note.id : left > right
        }
        result.coverage.indexed = result.notes.count
        result.coverage.complete = result.coverage.pending == 0 && result.coverage.issues == 0
        result.coverage.indexedAt = timestamp()
        if localAPFS, result.coverage.complete, state.directories.count == Set(result.folders).count,
           result.notes.allSatisfy({ parsedCache[$0.note.relativePath]?.sourceStamp != nil }),
           state.directories.allSatisfy({ path, directory in directory.stamp == (try? SourceStamp(root.appendingPathComponent(path), localAPFS: true)) }) {
            localIndex = (result, state.directories)
        }
        return result
    }

    private func getStatus(using snapshot: Snapshot? = nil) throws -> Data {
        struct Status: Encodable {
            let connected: Bool
            let vaultId: String?
            let vaultName: String?
            var draftScope: String? = nil
            let coverage: Coverage
            var indexing: IndexingProgress? = nil
            let phase: String
            let syncState: String
            let capabilities: [String]
            private enum CodingKeys: String, CodingKey { case connected, vaultId, vaultName, draftScope, coverage, indexing, phase, syncState, capabilities }
            func encode(to encoder: Encoder) throws {
                var values = encoder.container(keyedBy: CodingKeys.self)
                try values.encode(connected, forKey: .connected)
                try values.encode(vaultId, forKey: .vaultId)
                try values.encode(vaultName, forKey: .vaultName)
                try values.encodeIfPresent(draftScope, forKey: .draftScope)
                try values.encode(coverage, forKey: .coverage)
                try values.encodeIfPresent(indexing, forKey: .indexing)
                try values.encode(phase, forKey: .phase)
                try values.encode(syncState, forKey: .syncState)
                try values.encode(capabilities, forKey: .capabilities)
            }
        }
        let capabilities = ["listProposals", "reviewProposal", "listHistory", "getRevision", "restoreRevision", "listNotes", "getStatus", "queryNotes", "getNote", "saveNote", "getNoteProperties", "updateNoteProperty", "setNoteCreatedAt", "getPropertyLabels", "renamePropertyLabel", "getPropertyLayout", "setPropertyLayout", "getPropertyIcons", "setPropertyIcon", "getNotePins", "setNotePinned", "getTagPreferences", "setTagPreferences", "listTags", "listFolders", "resolveLink", "getPhotoInfo", "saveDraft", "getDrafts", "dismissDraftReminder", "deleteDraft", "deleteNote", "getTrash", "getTrashedNote", "restoreNote", "permanentlyDeleteNote", "importAttachment"]
        guard let root, let metadata else {
            return try encode(Status(connected: false, vaultId: nil, vaultName: nil,
                coverage: Coverage(complete: false, indexed: 0, pending: 0, issues: 0, indexedAt: nil),
                phase: "M1", syncState: "notConnected", capabilities: capabilities))
        }
        if let indexFailure { throw indexFailure }
        let snapshot = try snapshot ?? scan()
        if snapshot.mcpScope == nil { seedRefreshSnapshot(snapshot) }
        let coverage = snapshot.coverage
        return try encode(Status(connected: true, vaultId: metadata.vaultId, vaultName: root.lastPathComponent, draftScope: snapshot.mcpScope == nil ? localScope : nil,
            coverage: coverage, indexing: snapshot.mcpScope == nil ? indexing : nil, phase: "M1", syncState: coverage.complete ? "localReadComplete" : "incomplete",
            capabilities: capabilities))
    }

    private func queryNotes(_ query: Query, using checked: Snapshot?) throws -> Data {
        let snapshot = try checked ?? snapshot(for: "queryNotes")
        let candidates = query.scopeTag.map { name in
            let scope = tagKey(name)
            return snapshot.notes.filter { $0.note.tags.contains(scope) }
        } ?? snapshot.notes
        let sort = query.sort ?? "createdAt"
        guard ["createdAt", "updatedAt", "pinnedAt", "relevance"].contains(sort) else { throw VaultError(code: "INVALID_PARAMS", message: "笔记排序无效。") }
        let pins = query.pinned != nil || sort == "pinnedAt" ? try readNotePins(snapshot: snapshot) : NotePins(pins: [:], contentHash: "")
        let byUpdate = sort == "updatedAt" || sort == "relevance"
        var ranks: [String: Int] = [:]
        if sort == "relevance", let text = query.query, !text.isEmpty {
            let needle = text.lowercased()
            for parsed in candidates {
                let title = (parsed.note.title ?? "").lowercased()
                ranks[parsed.note.id] = title == needle ? 0 : title.contains(needle) ? 1 : 2
            }
        }
        let sortDates = try Dictionary(uniqueKeysWithValues: candidates.map { parsed in
            (parsed.note.id, byUpdate ? try parseDate(parsed.note.updatedAt) : sort == "pinnedAt" ? try parseDate(pins.pins[parsed.note.id] ?? parsed.note.createdAt) : parsed.createdDate)
        })
        let ordered = sort == "createdAt" ? candidates : candidates.sorted {
            let lhs = ranks[$0.note.id] ?? 0, rhs = ranks[$1.note.id] ?? 0
            if lhs != rhs { return lhs < rhs }
            return sortDates[$0.note.id] == sortDates[$1.note.id] ? $0.note.id < $1.note.id : sortDates[$0.note.id]! > sortDates[$1.note.id]!
        }
        if let folder = query.folder, !folder.isEmpty {
            let parts = folder.split(separator: "/", omittingEmptySubsequences: false)
            guard (compatible || parts.first == "notes"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }), !folder.contains("\\"), !folder.contains("\0") else {
                throw VaultError(code: "INVALID_PARAMS", message: "目录路径无效。")
            }
        }
        let from = try query.from.map(parseDate)
        let to = try query.to.map(parseDate)
        if let from, let to, from > to { throw VaultError(code: "INVALID_PARAMS", message: "开始时间不能晚于结束时间。") }
        let limit = query.limit ?? 50
        guard (1...100).contains(limit) else { throw VaultError(code: "INVALID_PARAMS", message: "limit 必须为 1 至 100。") }
        var fingerprintQuery = query
        fingerprintQuery.cursor = nil
        let queryHash = sha256(try encode(fingerprintQuery) + Data((snapshot.mcpScope ?? "").utf8))
        // indexedAt changes on every scan and must not invalidate an unchanged snapshot.
        // Source hashes cover the whole Markdown; do not encode every body again to fingerprint a page.
        let quickFilters = Set((query.quickFilters ?? []) + (query.quickFilter.map { [$0] } ?? []))
        let previews = (try? cardPreviewProperties(candidates, in: snapshot.notes)) ?? [:]
        let propertyMatches = try matchingChoiceProperties(query.propertyFilters ?? [:], in: snapshot)
        var contentTypes: [String: ContentType] = [:]
        if query.contentType != nil {
            for item in candidates {
                try Task.checkCancellation()
                let note = item.note
                contentTypes[note.id] = contentType(of: note, covers: previews[note.id]?.images ?? [])
            }
        }
        struct Fingerprint: Encodable {
            let id: String
            let hash: String
            let path: String
            let source: String
            let updatedAt: String?
            let hasCover: Bool?
            let contentType: ContentType?
            let matchesProperties: Bool?
        }
        let fingerprints = candidates.map {
            let note = $0.note
            return Fingerprint(id: note.id, hash: note.contentHash, path: note.relativePath, source: note.sourceUrl,
                               updatedAt: byUpdate ? note.updatedAt : nil,
                               hasCover: quickFilters.contains(.images) ? previews[note.id]?.images.isEmpty == false : nil,
                               contentType: contentTypes[note.id], matchesProperties: propertyMatches?.contains(note.id))
        }
        let snapshotHash = sha256(try encode(fingerprints) + Data("\(snapshot.coverage.pending):\(snapshot.coverage.issues):\(pins.contentHash)".utf8))
        var cursor: PageCursor?
        if let raw = query.cursor {
            guard let data = Data(base64Encoded: raw) else { throw VaultError(code: "INVALID_CURSOR", message: "分页游标无效。") }
            do { cursor = try JSONDecoder().decode(PageCursor.self, from: data) }
            catch { throw VaultError(code: "INVALID_CURSOR", message: "分页游标无效。") }
            _ = try parseDate(cursor!.createdAt)
            if let sortAt = cursor!.sortAt { _ = try parseDate(sortAt) }
            _ = try canonicalID(cursor!.id)
            guard cursor!.queryHash == queryHash else {
                throw VaultError(code: "CURSOR_QUERY_MISMATCH", message: "筛选条件已变化，请从第一页重新读取。")
            }
            guard cursor!.snapshotHash == snapshotHash else {
                throw VaultError(code: "STALE_CURSOR", message: "笔记库已变化，请从第一页重新读取。", retryable: true)
            }
        }
        let cursorDate = try cursor.map { try parseDate($0.sortAt ?? $0.createdAt) }
        let filters = Dictionary(uniqueKeysWithValues: candidates.map { parsed in
            let note = parsed.note
            var filters = parsedCache[note.relativePath]?.quickFilters ?? (indexing != nil ? (note.tags.isEmpty ? [.untagged] : []) : noteQuickFilters(note))
            if indexing == nil { parsedCache[note.relativePath]?.quickFilters = filters }
            if previews[note.id]?.images.isEmpty == false { filters.insert(.images) }
            return (note.id, filters)
        })
        var filterCounts = ["untagged": 0, "images": 0, "links": 0]
        var quickFilterTagDates: [String: Date] = [:]
        var quickFilterTagCounts: [String: Int] = [:]
        for parsed in candidates where parsed.note.deletedAt == nil {
            let noteFilters = filters[parsed.note.id]!
            for filter in noteFilters { filterCounts[filter.rawValue, default: 0] += 1 }
            let matchesQuickFilter = !quickFilters.isDisjoint(with: noteFilters)
            if matchesQuickFilter { try recordRecentTags(parsed.note, in: &quickFilterTagDates) }
            if matchesQuickFilter || (query.scopeTag != nil && quickFilters.isEmpty) {
                for tag in parsed.note.tags { quickFilterTagCounts[tag, default: 0] += 1 }
            }
        }
        let matches = ordered.filter { parsed in
            let note = parsed.note, date = sortDates[parsed.note.id]!
            if let pinned = query.pinned, (pins.pins[note.id] != nil) != pinned { return false }
            if sort == "pinnedAt", pins.pins[note.id] == nil { return false }
            if let folder = query.folder, !folder.isEmpty, !note.relativePath.hasPrefix(folder + "/") { return false }
            if (note.deletedAt != nil) != (query.deleted ?? false) { return false }
            if !quickFilters.isEmpty, quickFilters.isDisjoint(with: filters[note.id]!) { return false }
            if let contentType = query.contentType, contentTypes[note.id] != contentType { return false }
            if propertyMatches?.contains(note.id) == false { return false }
            if let text = query.query, !text.isEmpty, ((note.title ?? "") + "\n" + note.body).range(of: text, options: [.caseInsensitive, .literal]) == nil { return false }
            if let tags = query.tags, !tags.isEmpty {
                let matchesTag: (String) -> Bool = { value in let tag = tagKey(value); return note.tags.contains { $0 == tag || (query.exactTags != true && $0.hasPrefix(tag + "/")) } }
                if query.tagMatch == .any ? !tags.contains(where: matchesTag) : !tags.allSatisfy(matchesTag) { return false }
            }
            if let from, parsed.createdDate < from { return false }
            if let to, parsed.createdDate >= to { return false }
            if let cursor, let cursorDate {
                let rank = ranks[note.id] ?? 0, afterRank = ranks[cursor.id] ?? 0
                return rank > afterRank || (rank == afterRank && (date < cursorDate || (date == cursorDate && note.id > cursor.id)))
            }
            return true
        }
        // Limit actual JSON bytes as well as count. A single large legal note must still advance the cursor.
        let entries = matches.prefix(limit)
        let byteBudget = 2 * 1024 * 1024
        var notesData = Data("[".utf8)
        var page: [Note] = []
        for entry in entries {
            var note = entry.note
            note.cardPreview = query.includeCardPreview == true ? previews[note.id] : nil
            let encoded = try encode(note)
            let separatorSize = page.isEmpty ? 0 : 1
            if !page.isEmpty, notesData.count + separatorSize + encoded.count + 1 > byteBudget { break }
            if !page.isEmpty { notesData.append(contentsOf: ",".utf8) }
            notesData.append(encoded)
            page.append(note)
            if notesData.count + 1 >= byteBudget { break }
        }
        notesData.append(contentsOf: "]".utf8)
        let next = matches.count > page.count ? try page.last.map {
            try encode(PageCursor(createdAt: $0.createdAt, id: $0.id, queryHash: queryHash, snapshotHash: snapshotHash, sortAt: byUpdate ? $0.updatedAt : sort == "pinnedAt" ? pins.pins[$0.id] : nil)).base64EncodedString()
        } : nil
        // Reuse encoded notes instead of serializing potentially multi-megabyte bodies twice.
        var result = Data("{\"coverage\":".utf8)
        result.append(try encode(snapshot.coverage))
        result.append(contentsOf: ",\"filterCounts\":".utf8)
        result.append(try encode(filterCounts))
        result.append(contentsOf: ",\"quickFilterTagCounts\":".utf8)
        result.append(try encode(quickFilterTagCounts))
        if quickFilters.contains(where: { $0 != .untagged }) {
            result.append(contentsOf: ",\"recentQuickFilterTags\":".utf8)
            result.append(try encode(rankedRecentTags(quickFilterTagDates)))
        }
        result.append(contentsOf: ",\"nextCursor\":".utf8)
        result.append(try encode(next))
        result.append(contentsOf: ",\"notes\":".utf8)
        result.append(notesData)
        result.append(contentsOf: "}".utf8)
        return result
    }

    private func contentType(of note: Note, covers: [String]) -> ContentType {
        if let override = note.contentTypeOverride { return override }
        let path = note.relativePath
        let cached = parsedCache[path]
        if cached?.hash == note.contentHash, let inferred = cached?.inferredContentType, inferred.covers == covers {
            return inferred.type
        }
        let inferred = NoteCardContent.inferredType(body: note.body, tags: note.tags, covers: covers)
        if cached?.hash == note.contentHash { parsedCache[path]?.inferredContentType = (covers, inferred) }
        return inferred
    }

    private func getNote(id: String, snapshot: Snapshot, includeCardPreview: Bool = false) throws -> Note {
        let id = try canonicalID(id)
        if snapshot.duplicateIDs.contains(id) { throw VaultError(code: "DUPLICATE_ID", message: "多份文件使用同一个 ID，请先处理重复文件。") }
        guard let item = snapshot.notes.first(where: { $0.note.id == id }) else {
            throw VaultError(code: snapshot.coverage.complete ? "NOTE_NOT_FOUND" : "NOTE_UNAVAILABLE",
                             message: snapshot.coverage.complete ? "找不到此笔记。" : "部分文件尚不可读取，暂时无法确认此笔记。",
                             retryable: !snapshot.coverage.complete)
        }
        var note = item.note
        if includeCardPreview { note.cardPreview = try? cardPreviewProperties([item], in: snapshot.notes)?[id] }
        return note
    }

    private func newNotePath(_ value: String?, id: String, root: URL) throws -> String {
        let path = value ?? "\(compatible ? "" : "notes/")\(id).md"
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, (compatible || (parts.count >= 2 && parts.first == "notes")), path.hasSuffix(".md"),
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              !path.contains("\\"), !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw VaultError(code: "PATH_NOT_ALLOWED", message: "请选择笔记目录中的 Markdown 文件。")
        }
        let parent = root.appendingPathComponent(path).deletingLastPathComponent()
        try validate(parent, inside: root)
        guard fm.fileExists(atPath: parent.path), try fileType(parent) == .typeDirectory else {
            throw VaultError(code: "FOLDER_NOT_FOUND", message: "保存目录已移除，请保留草稿并重新选择目录。")
        }
        return path
    }

    public func removePhotoFromNote(id: String, baseHash: String, body: String, covers: Set<String>,
                                    remainingOrder: [String]?, expectedBinding: UUID) async throws -> String {
        await sourceIndexTask?.value
        try requireBinding(expectedBinding)
        if let indexFailure { throw indexFailure }
        try recoverRename()
        clearRefreshSnapshot()
        let request = SaveRequest(title: nil, id: id, body: body, tags: [], inheritedTags: nil, baseHash: baseHash, relativePath: nil)
        return try saveNote(request, clearingCovers: covers, remainingOrder: remainingOrder).contentHash
    }

    private func saveNote(_ request: SaveRequest, using checked: Snapshot? = nil, reviewed: Bool = false, clearingCovers: Set<String> = [], remainingOrder: [String]? = nil) throws -> Note {
        let id = try canonicalID(request.id)
        try validateDraftRequest(request, id: id)
        let tags = try validatedTags(inlineTags(request.body))
        let inheritedTags = try validatedTags(request.inheritedTags ?? [])
        let (root, metadata) = try active()
        let snapshot = try checked ?? scan()
        if snapshot.duplicateIDs.contains(id) { throw VaultError(code: "DUPLICATE_ID", message: "笔记 ID 重复，无法覆盖保存。") }
        guard snapshot.coverage.complete else {
            throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库包含待下载、冲突或格式异常文件，可以先保存本机草稿，处理后再提交。", retryable: true)
        }
        let existing = snapshot.notes.first { $0.note.id == id }
        if checked?.mcpScope != nil || reviewed { try validateAssistantBody(request.body, original: existing) }
        if existing?.note.deletedAt != nil { throw VaultError(code: "NOTE_DELETED", message: "此笔记已删除，无法编辑。") }
        var requestedPath = request.relativePath
        if existing == nil && request.baseHash == nil && (requestedPath == nil || requestedPath!.hasSuffix(id + ".md")) {
            requestedPath = namedNotePath(requestedPath ?? "\(compatible ? "" : "notes/")\(id).md", title: request.title ?? "", paths: snapshot.notes.map { $0.note.relativePath })
        }
        if let existing, let title = request.title, title != existing.note.title, safeNoteTitle(title) != fileTitle(existing.note.relativePath) {
            let path = namedNotePath(existing.note.relativePath, title: title, paths: snapshot.notes.map { $0.note.relativePath })
            if path != existing.note.relativePath { return try renameNote(request, existing: existing, snapshot: snapshot, to: path, root: root, metadata: metadata) }
        }
        let target = try root.appendingPathComponent(existing?.note.relativePath ?? newNotePath(requestedPath, id: id, root: root))
        let config = existing == nil ? try readPropertyDefinitions(root) : nil
        let inherited = try config.map { try inheritedProperties(libraryProperties(snapshot, forDefaults: true), stored: $0.values) } ?? []
        let saved: Note
        do { saved = try coordinateWrite(target, inside: root) { coordinated in
            try self.requireNoConflict(coordinated)
            var frontmatter = Node([(Node, Node)]())
            var original: ParsedNote?
            var before: Data?
            if self.fm.fileExists(atPath: coordinated.path) {
                let data = try self.readSource(coordinated)
                before = data
                guard request.baseHash == sha256(data) else {
                    throw VaultError(code: "HASH_CONFLICT", message: "文件已在其他位置修改，原文未被覆盖。请保留草稿并重新读取。")
                }
                let parsed = try self.compatible ? parseObsidianNote(data, relativePath: self.relative(coordinated, root: root), vaultID: metadata.vaultId,
                    identity: FileIdentity(id: existing?.note.id ?? id, path: self.relative(coordinated, root: root), hash: sha256(data), createdAt: existing?.identityCreatedAt ?? timestamp()), modified: Date()) : parseNote(data, relativePath: self.relative(coordinated, root: root), vaultID: metadata.vaultId)
                original = parsed
                guard parsed.note.id == id else { throw VaultError(code: "HASH_CONFLICT", message: "目标文件身份已改变。") }
                guard parsed.note.deletedAt == nil else { throw VaultError(code: "NOTE_DELETED", message: "此笔记已删除，M1 不提供恢复编辑。") }
                frontmatter = parsed.frontmatter
            } else {
                guard request.baseHash == nil, existing == nil else {
                    throw VaultError(code: "NOTE_NOT_FOUND", message: "原文件已移除，不能从旧缓存恢复。")
                }
                frontmatter["id"] = Node(id, Tag(.str), .doubleQuoted)
                frontmatter["createdAt"] = Node(timestamp(), Tag(.str), .doubleQuoted)
            }
            frontmatter["updatedAt"] = Node(timestamp(), Tag(.str), .doubleQuoted)
            let displayTitle = noteTitleOverride(request.title, original: original, path: self.relative(coordinated, root: root))
            var data = try self.compatible ? encodedObsidianNote(original, body: request.body, displayTitle: displayTitle) : encodedNote(frontmatter: frontmatter, body: request.body, original: original, displayTitle: displayTitle)
            if !clearingCovers.isEmpty, let before {
                let visibility = try self.readPropertyLayout().visibility
                let config = try self.readPropertyDefinitions(root)
                let properties = try self.effectiveNoteProperties(before, snapshot: snapshot, config: config).properties
                var cleared = Set<String>()
                for property in properties where property.type == "image" && visibility["property:" + property.name] != "hidden" {
                    guard case .text(let value) = property.value, clearingCovers.contains(value) else { continue }
                    data = try patchNoteProperty(data, change: PropertyChange(id: id, baseHash: "", name: property.name, type: "image", value: .text(""), remove: nil))
                    cleared.insert(value)
                }
                guard cleared == clearingCovers else { throw VaultError(code: "PHOTOS_CHANGED", message: "封面图片已更改，请重新打开笔记。") }
            }
            if let remainingOrder {
                data = try patchNoteProperty(data, change: PropertyChange(id: id, baseHash: "", name: NotePhotoOrder.propertyKey,
                                                                          type: "list", value: .list(remainingOrder), remove: nil))
            }
            for property in inherited {
                data = try patchNoteProperty(data, change: PropertyChange(id: id, baseHash: "", name: property.name, type: property.type, value: property.value, remove: nil, create: true, options: property.options))
            }
            if existing == nil && !inheritedTags.isEmpty {
                data = try patchNoteProperty(data, change: PropertyChange(id: id, baseHash: "", name: "tags", type: "list", value: .list(inheritedTags), remove: nil, create: nil))
            }
            if let config, try self.readPropertyDefinitions(root).hash != config.hash { throw VaultError(code: "HASH_CONFLICT", message: "属性定义已修改，请重新保存。") }
            guard data.count <= 8 * 1024 * 1024 else {
                throw VaultError(code: "NOTE_TOO_LARGE", message: "M1 单条 Markdown 最大支持 8 MiB。")
            }
            let identity = FileIdentity(id: id, path: self.relative(coordinated, root: root), hash: sha256(data), createdAt: existing?.identityCreatedAt ?? timestamp())
            let note = try self.compatible ? parseObsidianNote(data, relativePath: identity.path, vaultID: metadata.vaultId, identity: identity, modified: Date()).note : parseNote(data, relativePath: identity.path, vaultID: metadata.vaultId).note
            try self.writeSource(data, before: before, at: coordinated, identity: identity, root: root, source: reviewed ? "assistant" : checked?.mcpScope == nil ? "editor" : "mcp")
            return note
        } } catch { try recoverRename(); throw error }
        // Committing the source succeeds independently of best-effort draft cleanup.
        // A changed or unreadable draft must survive, never be discarded as "already saved".
        try? removeCommittedDraft(request, id: id, tags: tags)
        return saved
    }

    private struct TagGroup: Codable, Equatable {
        enum Color: String, Codable { case `default`, brown, orange, yellow, green, blue, purple, pink, red }
        let id: String; let name: String; let tags: [String]; let icon: String?; let description: String?; let color: Color?
    }
    private struct TagPreferences: Codable, Equatable { var pinned: [String]; var icons: [String: String]; var groups: [TagGroup]?; var labels: [String: String]? }
    private struct TagPreferenceState: Encodable {
        let pinned: [String]; let icons: [String: String]; let groups: [TagGroup]; let labels: [String: String]; let contentHash: String; let initialized: Bool
    }
    private func validTagPreferences(_ value: TagPreferences) -> Bool {
        func validIcon(_ icon: String) -> Bool {
            icon.utf16.count <= 32 && !icon.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
        }
        let groups = value.groups ?? []
        guard Set(groups.map(\.id)).count == groups.count, Set(groups.map { tagKey($0.name) }).count == groups.count,
              groups.allSatisfy({ group in
                  !group.id.isEmpty && !group.name.isEmpty && group.name == group.name.trimmingCharacters(in: .whitespacesAndNewlines)
                      && ![group.id, group.name].contains(where: { $0.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } })
                      && validIcon(group.icon ?? "") && Set(group.tags).count == group.tags.count
                      && (group.description ?? "").utf16.count <= 280
              }) else { return false }
        let tags = value.pinned + Array(value.icons.keys) + groups.flatMap(\.tags) + Array((value.labels ?? [:]).keys)
        return Set(value.pinned).count == value.pinned.count && tags.allSatisfy {
            !$0.isEmpty && $0 == tagKey($0) && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
                && !$0.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
        } && (value.labels ?? [:]).values.allSatisfy { $0.utf16.count <= 280 } && value.icons.values.allSatisfy(validIcon)
    }
    private func decodedTagPreferences(_ data: Data?) throws -> TagPreferenceState {
        do {
            let initialized = data?.isEmpty == false
            let value = initialized ? try JSONDecoder().decode(TagPreferences.self, from: data!) : TagPreferences(pinned: [], icons: [:])
            guard validTagPreferences(value) else { throw VaultError(code: "INVALID_TAG_PREFERENCES", message: "标签设置无效。") }
            return TagPreferenceState(pinned: value.pinned, icons: value.icons, groups: value.groups ?? [], labels: value.labels ?? [:], contentHash: sha256(data ?? Data()), initialized: initialized)
        } catch { throw VaultError(code: "INVALID_TAG_PREFERENCES", message: "标签设置无法读取，请检查 .memocard/tag-preferences.json。") }
    }
    private func tagPreferenceData(_ url: URL) throws -> Data? {
        fm.fileExists(atPath: url.path) ? try readSource(url) : nil
    }
    private func readTagPreferences() throws -> TagPreferenceState {
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/tag-preferences.json")
        try validate(path, inside: root)
        if !fm.fileExists(atPath: path.path) { return try decodedTagPreferences(nil) }
        return try coordinateRead(path, inside: root) { try self.decodedTagPreferences(self.tagPreferenceData($0)) }
    }
    private func setTagPreferences(_ value: TagPreferences, baseHash: String) throws -> TagPreferenceState {
        guard validTagPreferences(value) else { throw VaultError(code: "INVALID_TAG_PREFERENCES", message: "标签设置无效。") }
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/tag-preferences.json")
        return try coordinateWrite(path, inside: root) { url in
            try self.requireNoConflict(url)
            let current = try self.decodedTagPreferences(self.tagPreferenceData(url))
            guard current.contentHash == baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "标签设置已在其他位置修改，请重试。", retryable: true) }
            var next = value
            next.groups = value.groups ?? current.groups
            next.labels = value.labels ?? current.labels
            if current.initialized && current.pinned == next.pinned && current.icons == next.icons && current.groups == next.groups && current.labels == next.labels { return current }
            let data = try encode(next)
            try data.write(to: url, options: .atomic)
            return try self.decodedTagPreferences(data)
        }
    }

    private struct PropertyLabels: Encodable { let labels: [String: String]; let contentHash: String }
    private struct PropertyIcons: Encodable { let icons: [String: String]; let contentHash: String }
    private struct PropertyLayoutValue: Codable, Equatable { let order: [String]; let visibility: [String: String] }
    private struct PropertyLayout: Encodable { let order: [String]; let visibility: [String: String]; let contentHash: String }
    private let systemPropertyLabels = ["system:contentType": "内容类型", "system:tags": "标签", "system:updatedAt": "更新时间", "system:createdAt": "创建时间", "system:filename": "文件名"]
    private func defaultPropertyLabel(_ key: String) -> String { systemPropertyLabels[key] ?? String(key.dropFirst("property:".count)) }
    private func validPropertyLabel(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 100 && value == value.trimmingCharacters(in: .whitespacesAndNewlines) && !value.unicodeScalars.contains { $0.value < 32 }
    }
    private func validPropertyLayoutKey(_ key: String) -> Bool {
        (systemPropertyLabels[key] != nil || key.hasPrefix("property:") && key.count > 9)
            && key == key.trimmingCharacters(in: .whitespacesAndNewlines)
            && !key.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
    private func validNoteIconKey(_ key: String) -> Bool {
        guard key.hasPrefix("note:") else { return false }
        let id = String(key.dropFirst(5))
        return (try? canonicalID(id)) == id
    }
    private func validPropertyIconKey(_ key: String) -> Bool {
        validNoteIconKey(key) || (key != "system:filename" && validPropertyLayoutKey(key))
    }
    private func validPropertyIcon(_ icon: String, for key: String) -> Bool {
        if icon.range(of: #"\Aicon:[a-z][a-z0-9-]{0,63}\z"#, options: .regularExpression) != nil { return true }
        guard validNoteIconKey(key), icon.hasPrefix("emoji:") else { return false }
        let emoji = icon.dropFirst(6)
        return emoji.count == 1 && emoji.utf16.count <= 32
            && !emoji.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
            && emoji.unicodeScalars.contains { $0.value == 0x20e3 || ($0.value > 127 && $0.properties.isEmoji) }
    }
    private func decodedPropertyIcons(_ bytes: Data) throws -> PropertyIcons {
        let icons = bytes.isEmpty ? [:] : (try? JSONDecoder().decode([String: String].self, from: bytes))
        guard let icons, icons.allSatisfy({ validPropertyIconKey($0.key) && validPropertyIcon($0.value, for: $0.key) }) else {
            throw VaultError(code: "INVALID_PROPERTY_ICON", message: "无法读取属性图标设置。")
        }
        return PropertyIcons(icons: icons, contentHash: sha256(bytes))
    }
    private func propertyIcons(change: (key: String, icon: String?, baseHash: String)? = nil) throws -> PropertyIcons {
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/property-icons.json")
        try validate(path, inside: root)
        guard let change else {
            if !fm.fileExists(atPath: path.path) { return try decodedPropertyIcons(Data()) }
            return try coordinateRead(path, inside: root) { try self.decodedPropertyIcons(self.propertyMetadataBytes($0)) }
        }
        guard validPropertyIconKey(change.key), change.icon.map({ validPropertyIcon($0, for: change.key) }) ?? true else {
            throw VaultError(code: "INVALID_PROPERTY_ICON", message: "这个位置不支持该图标。")
        }
        return try coordinateWrite(path, inside: root) { url in
            try self.requireNoConflict(url)
            let current = try self.decodedPropertyIcons(self.propertyMetadataBytes(url))
            guard current.contentHash == change.baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "图标设置已更新，请重试。", retryable: true) }
            if current.icons[change.key] == change.icon { return current }
            var icons = current.icons
            icons[change.key] = change.icon
            let bytes = try encode(icons)
            try bytes.write(to: url, options: .atomic)
            return PropertyIcons(icons: icons, contentHash: sha256(bytes))
        }
    }
    private func validPropertyLayout(_ value: PropertyLayoutValue) -> Bool {
        Set(value.order).count == value.order.count && value.order.allSatisfy(validPropertyLayoutKey)
            && value.visibility.allSatisfy { validPropertyLayoutKey($0.key) && ["always", "hide-empty", "hidden"].contains($0.value) }
    }
    private func decodedPropertyLayout(_ data: Data) throws -> PropertyLayout {
        let value: PropertyLayoutValue
        do {
            if data.isEmpty { value = PropertyLayoutValue(order: [], visibility: [:]) }
            else {
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], Set(object.keys) == ["order", "visibility"] else {
                    throw VaultError(code: "INVALID_PROPERTY_LAYOUT", message: "属性布局设置无效。")
                }
                value = try JSONDecoder().decode(PropertyLayoutValue.self, from: data)
            }
        } catch { throw VaultError(code: "INVALID_PROPERTY_LAYOUT", message: "属性布局配置无法读取，请检查 .memocard/property-layout.json。") }
        guard validPropertyLayout(value) else { throw VaultError(code: "INVALID_PROPERTY_LAYOUT", message: "属性布局配置无法读取，请检查 .memocard/property-layout.json。") }
        return PropertyLayout(order: value.order, visibility: value.visibility, contentHash: sha256(data))
    }
    private func propertyMetadataBytes(_ url: URL) throws -> Data {
        guard fm.fileExists(atPath: url.path) else { return Data() }
        return try readSource(url)
    }
    private func readPropertyLayout() throws -> PropertyLayout {
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/property-layout.json")
        try validate(path, inside: root)
        if !fm.fileExists(atPath: path.path) { return try decodedPropertyLayout(Data()) }
        return try coordinateRead(path, inside: root) { try self.decodedPropertyLayout(self.propertyMetadataBytes($0)) }
    }
    private func setPropertyLayout(_ value: PropertyLayoutValue, baseHash: String) throws -> PropertyLayout {
        guard validPropertyLayout(value) else { throw VaultError(code: "INVALID_PROPERTY_LAYOUT", message: "属性布局设置无效。") }
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/property-layout.json")
        return try coordinateWrite(path, inside: root) { url in
            try self.requireNoConflict(url)
            let current = try self.decodedPropertyLayout(self.propertyMetadataBytes(url))
            guard current.contentHash == baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "属性布局已在其他位置修改，请重新加载后重试。", retryable: true) }
            if current.order == value.order && current.visibility == value.visibility { return current }
            let bytes = try encode(value)
            try bytes.write(to: url, options: .atomic)
            return try self.decodedPropertyLayout(bytes)
        }
    }
    private func decodedNotePins(_ data: Data) throws -> NotePins {
        do {
            let pins = data.isEmpty ? [:] : try JSONDecoder().decode([String: String].self, from: data)
            for (id, date) in pins {
                if id.hasPrefix("path:") {
                    let path = String(id.dropFirst(5)), parts = path.split(separator: "/", omittingEmptySubsequences: false)
                    guard path.lowercased().hasSuffix(".md"), !parts.contains(where: { $0.isEmpty || $0.hasPrefix(".") }), !path.contains("\\"), !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { throw VaultError(code: "INVALID_PINS", message: "固定记录路径无效。") }
                } else if try canonicalID(id) != id { throw VaultError(code: "INVALID_PINS", message: "固定记录身份无效。") }
                _ = try parseDate(date)
            }
            return NotePins(pins: pins, contentHash: sha256(data))
        } catch { throw VaultError(code: "INVALID_PINS", message: "固定记录无法读取，请检查 .memocard/pins.json。") }
    }

    private func resolvedNotePins(_ stored: NotePins, snapshot: Snapshot) -> NotePins {
        let pins = Dictionary(uniqueKeysWithValues: snapshot.notes.compactMap { item -> (String, String)? in
            guard item.note.deletedAt == nil, let date = stored.pins[compatible ? "path:" + item.note.relativePath : item.note.id] else { return nil }
            return (item.note.id, date)
        })
        return NotePins(pins: pins, contentHash: stored.contentHash)
    }

    private func readStoredNotePins() throws -> NotePins {
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/pins.json")
        try validate(path, inside: root)
        if !fm.fileExists(atPath: path.path) { return try decodedNotePins(Data()) }
        return try coordinateRead(path, inside: root) { try self.decodedNotePins(self.readSource($0)) }
    }

    private func readNotePins(snapshot: Snapshot? = nil) throws -> NotePins {
        let stored = try readStoredNotePins()
        if stored.pins.isEmpty { return stored }
        return try resolvedNotePins(stored, snapshot: snapshot ?? scan())
    }

    private func setNotePinned(id: String, pinned: Bool, baseHash: String) throws -> NotePins {
        let id = try canonicalID(id)
        let snapshot = try scan()
        guard snapshot.coverage.complete else { throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库尚未完整读取，暂时无法修改固定状态。") }
        let note = try getNote(id: id, snapshot: snapshot)
        guard note.deletedAt == nil else { throw VaultError(code: "NOTE_NOT_FOUND", message: "找不到此笔记。") }
        let key = compatible ? "path:" + note.relativePath : id
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/pins.json")
        return try coordinateWrite(path, inside: root) { url in
            try self.requireNoConflict(url)
            let data = self.fm.fileExists(atPath: url.path) ? try self.readSource(url) : Data()
            let current = try self.decodedNotePins(data)
            guard current.contentHash == baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "固定状态已在其他位置修改，请重试。", retryable: true) }
            var pins = current.pins
            if pinned { if pins[key] == nil { pins[key] = timestamp() } }
            else { pins.removeValue(forKey: key) }
            if pins == current.pins { return self.resolvedNotePins(current, snapshot: snapshot) }
            let bytes = try encode(pins)
            try bytes.write(to: url, options: .atomic)
            return self.resolvedNotePins(NotePins(pins: pins, contentHash: sha256(bytes)), snapshot: snapshot)
        }
    }

    private func propertyLabelBytes(_ url: URL) throws -> Data {
        guard fm.fileExists(atPath: url.path) else { return Data() }
        return try readSource(url)
    }
    private func decodedPropertyLabels(_ data: Data) throws -> PropertyLabels {
        let labels: [String: String]
        do { labels = data.isEmpty ? [:] : try JSONDecoder().decode([String: String].self, from: data) }
        catch { throw VaultError(code: "INVALID_PROPERTY", message: "属性名称配置无法读取，请检查 .memocard/property-labels.json。") }
        guard labels.allSatisfy({ (systemPropertyLabels[$0.key] != nil || $0.key.hasPrefix("property:") && $0.key.count > 9) && validPropertyLabel($0.value) }) else {
            throw VaultError(code: "INVALID_PROPERTY", message: "属性名称配置无法读取，请检查 .memocard/property-labels.json。")
        }
        return PropertyLabels(labels: labels, contentHash: sha256(data))
    }
    private func readPropertyLabels() throws -> PropertyLabels {
        let (root, _) = try active()
        let path = root.appendingPathComponent(".memocard/property-labels.json")
        try validate(path, inside: root)
        if !fm.fileExists(atPath: path.path) { return try decodedPropertyLabels(Data()) }
        return try coordinateRead(path, inside: root) { try self.decodedPropertyLabels(self.propertyLabelBytes($0)) }
    }
    private func renamePropertyLabel(key: String, label: String, baseHash: String) throws -> PropertyLabels {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validPropertyLabel(label) else { throw VaultError(code: "INVALID_PROPERTY", message: "属性名不能为空、超过 100 字或包含控制字符。") }
        let snapshot = try scan()
        guard snapshot.coverage.complete else { throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库尚未完整读取，无法安全修改属性名称。") }
        let (root, _) = try active()
        var keys = Set(systemPropertyLabels.keys)
        for item in snapshot.notes {
            let data = try coordinateRead(root.appendingPathComponent(item.note.relativePath), inside: root) { try self.readSource($0) }
            for property in try readNoteProperties(data).properties { keys.insert("property:" + property.name) }
        }
        guard keys.contains(key) else { throw VaultError(code: "INVALID_PROPERTY", message: "属性已被移除，请重新加载。") }
        let path = root.appendingPathComponent(".memocard/property-labels.json")
        return try coordinateWrite(path, inside: root) { url in
            try self.requireNoConflict(url)
            let current = try self.decodedPropertyLabels(self.propertyLabelBytes(url))
            guard current.contentHash == baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "属性名称已在其他位置修改，请重新打开后重试。") }
            guard !keys.union(current.labels.keys).contains(where: { $0 != key && (current.labels[$0] ?? self.defaultPropertyLabel($0)) == label }) else { throw VaultError(code: "INVALID_PROPERTY", message: "属性名称已存在。") }
            var labels = current.labels
            if label == self.defaultPropertyLabel(key) { labels.removeValue(forKey: key) } else { labels[key] = label }
            let data = try encode(labels)
            try data.write(to: url, options: .atomic)
            return PropertyLabels(labels: labels, contentHash: sha256(data))
        }
    }

    private func readPropertyDefinitions(_ root: URL) throws -> (before: Data?, values: [String: PropertyDefinition], hash: String) {
        let path = root.appendingPathComponent(propertyDefinitionPath)
        try validate(path, inside: root)
        let data = fm.fileExists(atPath: path.path) ? try coordinateRead(path, inside: root) { try self.readSource($0) } : nil
        let values: [String: PropertyDefinition]
        do { values = data == nil || data!.isEmpty ? [:] : try JSONDecoder().decode([String: PropertyDefinition].self, from: data!) }
        catch { throw VaultError(code: "INVALID_PROPERTY", message: "属性定义配置无法读取，请检查 .memocard/property-definitions.json。") }
        guard values.allSatisfy({ !$0.key.isEmpty && !["id", "createdAt", "updatedAt", "deletedAt", "tags"].contains($0.key) && validPropertyDefinition($0.value) }) else {
            throw VaultError(code: "INVALID_PROPERTY", message: "属性定义配置无法读取，请检查 .memocard/property-definitions.json。")
        }
        return (data, values, sha256(data ?? Data()))
    }
    private func cachedNoteProperties(_ item: ParsedNote) throws -> [NoteProperty] {
        try cachedPropertyData(item).properties
    }
    // An older note can be valid Markdown but not editable by the property
    // editor. Isolate that limitation to discovery and new-note defaults.
    private func readablePropertyData(_ item: ParsedNote) throws -> NoteProperties? {
        do { return try cachedPropertyData(item) }
        catch let error as VaultError where error.code == "INVALID_PROPERTY" { return nil }
    }
    private func cachedPropertyData(_ item: ParsedNote) throws -> NoteProperties {
        if let cached = parsedCache[item.note.relativePath], cached.hash == item.note.contentHash, let data = cached.propertyData { return data }
        // The snapshot already verified the source hash. Only YAML is needed for library options.
        let properties = try readNoteProperties(Data((item.originalHeader ?? "").utf8))
        propertyParseMissCount += 1
        if parsedCache[item.note.relativePath]?.hash == item.note.contentHash { parsedCache[item.note.relativePath]?.propertyData = properties }
        return properties
    }
    private func libraryProperties(_ snapshot: Snapshot, forDefaults: Bool = false) throws -> [NoteProperty] {
        try snapshot.notes.filter { $0.note.deletedAt == nil }.sorted { $0.note.relativePath < $1.note.relativePath }.flatMap { item in
            if forDefaults { return try readablePropertyData(item)?.properties ?? [] }
            return try cachedNoteProperties(item)
        }
    }
    private func matchingChoiceProperties(_ selection: [String: [String]], in snapshot: Snapshot) throws -> Set<String>? {
        let selected = selection.filter { !$0.value.isEmpty }.mapValues(Set.init)
        guard !selected.isEmpty else { return nil }
        let (root, _) = try active()
        let stored = try readPropertyDefinitions(root).values.filter { selected[$0.key] != nil }
        let fields = try inheritedProperties(libraryProperties(snapshot).filter { selected[$0.name] != nil }, stored: stored)
        var conditions: [String: (definition: PropertyDefinition, options: Set<String>)] = [:]
        for field in fields where field.type == "select" || field.type == "multiSelect" {
            let options = selected[field.name]!.intersection((field.options ?? []).map(\.name))
            guard !options.isEmpty else { return [] }
            conditions[field.name] = (PropertyDefinition(type: field.type, options: field.options), options)
        }
        guard conditions.count == selected.count else { return [] }
        var matches = Set<String>()
        for item in snapshot.notes {
            try Task.checkCancellation()
            let properties = try cachedNoteProperties(item)
            let match = conditions.allSatisfy { name, condition in
                guard let raw = properties.first(where: { $0.name == name }), raw.type != "unsupported" else { return false }
                switch convertedProperty(raw, definition: condition.definition).value {
                case .text(let value): return condition.options.contains(value)
                case .list(let values): return !condition.options.isDisjoint(with: values)
                case .checkbox: return false
                }
            }
            if match { matches.insert(item.note.id) }
        }
        return matches
    }
    private func cardPreviewProperties(_ items: [ParsedNote], in library: [ParsedNote]?) throws -> [String: CardPreviewProperties]? {
        let page = items.map { ($0.note.id, (try? cachedNoteProperties($0)) ?? []) }.filter { !$0.1.isEmpty }
        guard !page.isEmpty else { return [:] }
        let names = Set(page.flatMap { $0.1.map(\.name) })
        let (root, _) = try active()
        let config = try readPropertyDefinitions(root)
        let layout = try readPropertyLayout()
        let inferred = names.filter { config.values[$0] == nil }
        // A conflicting type elsewhere in the library turns an inferred property into text.
        // At startup only text and explicitly configured types are already unambiguous.
        if library == nil, page.contains(where: { _, properties in
            properties.contains { inferred.contains($0.name) && $0.type != "text" && $0.type != "unsupported"
                && layout.visibility["property:" + $0.name] != "hidden" }
        }) { return nil }
        let all = inferred.isEmpty ? [] : (library ?? items).filter { $0.note.deletedAt == nil }.flatMap { item in
            ((try? cachedNoteProperties(item)) ?? []).filter { inferred.contains($0.name) }
        }
        let stored = config.values.filter { names.contains($0.key) && ["text", "image"].contains($0.value.type) }
        let definitions = try inheritedProperties(all, stored: stored)
        let byName = Dictionary(uniqueKeysWithValues: definitions.map { ($0.name, $0) })
        let positions = Dictionary(uniqueKeysWithValues: layout.order.enumerated().map { ($0.element, $0.offset) })
        var result: [String: CardPreviewProperties] = [:]
        for (id, properties) in page {
            let ordered = properties.sorted { a, b in
                let left = positions["property:" + a.name] ?? Int.max
                let right = positions["property:" + b.name] ?? Int.max
                return left == right ? a.name.utf16.lexicographicallyPrecedes(b.name.utf16) : left < right
            }
            var preview = CardPreviewProperties()
            for raw in ordered {
                guard layout.visibility["property:" + raw.name] != "hidden", raw.type != "unsupported",
                    let definition = byName[raw.name], ["text", "image"].contains(definition.type) else { continue }
                let property = raw.type == definition.type ? raw : convertedProperty(raw, definition: PropertyDefinition(type: definition.type, options: definition.options))
                guard case .text(let value) = property.value else { continue }
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if property.type == "image" { preview.images.append(value) }
                else if preview.text == nil { preview.text = trimmed }
            }
            if !preview.images.isEmpty || preview.text != nil { result[id] = preview }
        }
        return result
    }
    private func effectiveNoteProperties(_ data: Data, snapshot: Snapshot, config: (before: Data?, values: [String: PropertyDefinition], hash: String)) throws -> NoteProperties {
        let raw = try readNoteProperties(data)
        let all = try libraryProperties(snapshot, forDefaults: true).map(listAsMultiSelect)
        let groups = Dictionary(grouping: all, by: \.name)
        let inherited = try inheritedProperties(groups: groups, stored: config.values)
        let byName = Dictionary(uniqueKeysWithValues: inherited.map { ($0.name, $0) })
        var properties = raw.properties.map { property -> NoteProperty in
            guard property.type != "unsupported" else { return property }
            let property = listAsMultiSelect(property)
            if let definition = config.values[property.name] { return convertedProperty(property, definition: resolvedPropertyDefinition(definition, properties: groups[property.name] ?? [])) }
            guard let inherited = byName[property.name] else { return property }
            if property.type != inherited.type {
                return convertedProperty(property, definition: PropertyDefinition(type: inherited.type, options: inherited.options))
            }
            return NoteProperty(name: property.name, type: property.type, value: property.value, editable: property.editable, options: inherited.options)
        }
        let names = Set(properties.map(\.name))
        properties += inherited.filter { !names.contains($0.name) }.map {
            NoteProperty(name: $0.name, type: $0.type, value: $0.value, editable: raw.writable, options: $0.options, missing: $0.type == "checkbox" ? true : nil)
        }
        properties.sort { $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) }
        return NoteProperties(properties: properties, tagProperty: raw.tagProperty, contentHash: raw.contentHash, writable: raw.writable, definitionHash: config.hash)
    }
    private func updatePropertyDefinition(_ change: PropertyChange, snapshot: Snapshot, existing: ParsedNote, root: URL, metadata: VaultMetadata) throws -> PropertyUpdateResult {
        let config = try readPropertyDefinitions(root)
        guard change.definitionHash == nil || change.definitionHash == config.hash else { throw VaultError(code: "HASH_CONFLICT", message: "属性定义已在其他位置修改，请重新打开后重试。") }
        let original = try readSource(root.appendingPathComponent(existing.note.relativePath))
        guard sha256(original) == change.baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "笔记已在其他位置修改，库级属性未更新。") }
        let removing = change.remove == true
        guard let current = try effectiveNoteProperties(original, snapshot: snapshot, config: config).properties.first(where: { $0.name == change.name }), current.editable, change.create != true, change.renameTo == nil, change.copyFrom == nil, removing || change.type != nil else { throw VaultError(code: "INVALID_PROPERTY", message: "只有可编辑的自定义属性支持修改库级定义。") }
        let type = change.type ?? current.type
        let properties = try libraryProperties(snapshot).filter { $0.name == change.name }.map(listAsMultiSelect)
        guard properties.allSatisfy({ $0.editable }) else { throw VaultError(code: "INVALID_PROPERTY", message: "此属性包含只读值，库级修改未保存。") }
        let typeChanged = (config.values[change.name].map { resolvedPropertyDefinition($0, properties: properties).type } ?? current.type) != type
        let definition = newPropertyDefinition(properties, type: type, options: change.options, includeValues: typeChanged)
        let previousDefinition = config.values[change.name].map { resolvedPropertyDefinition($0, properties: properties) }
        let previousOptions = mergedPropertyOptions(properties)
        guard removing || validPropertyDefinition(definition) else { throw VaultError(code: "INVALID_PROPERTY", message: "属性类型或选项定义无效，最多支持 200 个选项。") }
        if !removing, let rename = change.optionRename {
            let previous = config.values[change.name]?.options ?? mergedPropertyOptions(properties)
            guard !typeChanged, previous.contains(where: { $0.name == rename.from }), !previous.contains(where: { $0.name == rename.to }), definition.options?.contains(where: { $0.name == rename.to }) == true, definition.options?.contains(where: { $0.name == rename.from }) == false else { throw VaultError(code: "INVALID_PROPERTY", message: "选项重命名无效。") }
        }
        var changes: [RenameChange] = []
        var saved = existing.note
        var updatedSnapshot = snapshot
        var savedData = original
        for (index, item) in snapshot.notes.enumerated() where item.note.deletedAt == nil {
            if removing, let cached = parsedCache[item.note.relativePath], cached.hash == item.note.contentHash, let fields = cached.propertyData?.properties, !fields.contains(where: { $0.name == change.name }) { continue }
            let before = try coordinateRead(root.appendingPathComponent(item.note.relativePath), inside: root) { try self.readSource($0) }
            guard sha256(before) == item.note.contentHash else { throw VaultError(code: "HASH_CONFLICT", message: "笔记已在其他位置修改，库级属性未更新。") }
            let raw = try readNoteProperties(before)
            let stored = raw.properties.first(where: { $0.name == change.name })
            // Missing fields stay virtual unless this edit supplies a value for the current note.
            let hasValue = change.value.map { value in
                switch value { case .text(let text): return !text.isEmpty; case .list(let list): return !list.isEmpty; case .checkbox(let checked): return checked }
            } ?? false
            guard let property = stored ?? (!removing && item.note.id == existing.note.id && hasValue ? current : nil) else { continue }
            guard property.editable else { throw VaultError(code: "INVALID_PROPERTY", message: "「\(item.note.relativePath)」的此属性只读，库级修改未保存。") }
            let normalized = listAsMultiSelect(property)
            let effective = previousDefinition.map { convertedProperty(normalized, definition: $0) } ?? NoteProperty(name: normalized.name, type: normalized.type, value: normalized.value, editable: normalized.editable, options: normalized.options == nil ? nil : previousOptions)
            let converted = removing ? property : convertedProperty(effective, definition: definition, rename: change.optionRename, pruneOptions: !typeChanged)
            if !removing && (typeChanged || normalized.type != definition.type) && !losslessPropertyConversion(normalized, converted) {
                throw VaultError(code: "LOSSY_PROPERTY_CONVERSION", message: "「\(item.note.relativePath)」的「\(change.name)」无法无损转换。笔记库未修改，请先保留或调整原值。")
            }
            let value = item.note.id == existing.note.id && !typeChanged ? change.value ?? converted.value : converted.value
            let update = PropertyChange(id: item.note.id, baseHash: item.note.contentHash, name: change.name, type: definition.type, value: value, remove: removing ? true : nil, create: stored == nil ? true : nil, options: definition.options)
            var retainedValues: [String]?
            if let rename = change.optionRename, case .list(let values) = property.value { retainedValues = values.map { $0 == rename.from ? rename.to : $0 } }
            let after = try patchNoteProperty(before, change: update, updatedAt: compatible ? nil : timestamp(), retainedValues: retainedValues)
            guard after.count <= 8 * 1024 * 1024 else { throw VaultError(code: "NOTE_TOO_LARGE", message: "单条 Markdown 最大支持 8 MiB。") }
            let identity = FileIdentity(id: item.note.id, path: item.note.relativePath, hash: sha256(after), createdAt: item.identityCreatedAt)
            let parsed = try compatible ? parseObsidianNote(after, relativePath: identity.path, vaultID: metadata.vaultId, identity: identity, modified: Date()) : parseNote(after, relativePath: identity.path, vaultID: metadata.vaultId)
            changes.append(RenameChange(path: identity.path, before: before, after: after))
            updatedSnapshot.notes[index] = parsed
            if item.note.id == existing.note.id { saved = parsed.note; savedData = after }
        }
        var definitions = config.values
        if removing { definitions.removeValue(forKey: change.name) }
        else { definitions[change.name] = definition }
        let definitionData = try encode(definitions)
        changes.append(RenameChange(path: propertyDefinitionPath, before: config.before, after: definitionData))
        let propertyData = try effectiveNoteProperties(savedData, snapshot: updatedSnapshot, config: (definitionData, definitions, sha256(definitionData)))
        let journal = RenameJournal(root: root.path, scope: localScope, changes: changes, identities: identities)
        do {
            try coordinateWrite(root, inside: root, options: .forMerging) { _ in
                try encode(journal).write(to: self.renameJournalURL, options: .atomic)
                for change in changes {
                    guard try self.renameBytes(change.path, root: root) == change.before else { throw VaultError(code: "HASH_CONFLICT", message: "批量修改期间文件已改变，备份已保留。") }
                    let url = root.appendingPathComponent(change.path)
                    try self.requireNoConflict(url)
                    if let item = snapshot.notes.first(where: { $0.note.relativePath == change.path }) {
                        try self.noteHistory.record(id: item.note.id, path: change.path, source: "property", before: change.before, after: change.after!)
                    }
                    try change.after!.write(to: url, options: change.before == nil ? .withoutOverwriting : .atomic)
                }
                if self.compatible {
                    try self.persistIdentities(self.identities.map { item in
                        FileIdentity(id: item.id, path: item.path, hash: changes.first { $0.path == item.path }.map { sha256($0.after!) } ?? item.hash, createdAt: item.createdAt)
                    })
                }
                try self.fm.removeItem(at: self.renameJournalURL)
            }
        } catch { try recoverRename(); throw error }
        parsedCache.removeAll(); invalidateSnapshot()
        return PropertyUpdateResult(note: saved, propertyData: propertyData)
    }
    private func updateNoteProperty(_ change: PropertyChange, editingCreationTime: Bool = false, using checked: Snapshot? = nil) throws -> PropertyUpdateResult {
        guard let noteID = change.id, let baseHash = change.baseHash else {
            throw VaultError(code: "INVALID_PARAMS", message: "更新笔记属性需要笔记 ID 和保存版本。")
        }
        let id = try canonicalID(noteID)
        let snapshot = try checked ?? scan()
        guard snapshot.coverage.complete else { throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库尚未完整读取，无法安全修改属性。") }
        guard let existing = snapshot.notes.first(where: { $0.note.id == id }), existing.note.deletedAt == nil else { throw VaultError(code: "NOTE_NOT_FOUND", message: "找不到可编辑的笔记。") }
        let (root, metadata) = try active()
        let systemValue = editingCreationTime || change.name == ContentType.propertyKey || change.name == NotePhotoOrder.propertyKey
        if !systemValue && (change.definition == true || change.remove == true) { return try updatePropertyDefinition(change, snapshot: snapshot, existing: existing, root: root, metadata: metadata) }
        let config = try readPropertyDefinitions(root)
        guard change.definitionHash == nil || change.definitionHash == config.hash else { throw VaultError(code: "HASH_CONFLICT", message: "属性定义已在其他位置修改，请重新打开后重试。") }
        var adjusted = change
        if !systemValue, let stored = config.values[change.name], change.remove != true, change.renameTo == nil {
            let definition = resolvedPropertyDefinition(stored, properties: stored.type == "list" ? try libraryProperties(snapshot).filter { $0.name == change.name } : [])
            guard change.type == definition.type else { throw VaultError(code: "INVALID_PROPERTY", message: "属性类型已变化，请重新打开后编辑。") }
            if let options = change.options, !(change.create == true && options.isEmpty) {
                guard options.count == definition.options?.count, zip(options, definition.options ?? []).allSatisfy({ $0.name == $1.name && $0.color == $1.color }) else { throw VaultError(code: "INVALID_PROPERTY", message: "选项已变化，请重新打开后编辑。") }
            }
            adjusted.options = definition.options
        }
        do { return try coordinateWrite(root.appendingPathComponent(existing.note.relativePath), inside: root) { url in
            try self.requireNoConflict(url)
            let before = try self.readSource(url)
            guard sha256(before) == baseHash, try self.readPropertyDefinitions(root).before == config.before else { throw VaultError(code: "HASH_CONFLICT", message: "文件或属性定义已修改，请重新加载。") }
            let raw = try readNoteProperties(before)
            let effective = try self.effectiveNoteProperties(before, snapshot: snapshot, config: config)
            if let copyFrom = adjusted.copyFrom, !raw.properties.contains(where: { $0.name == copyFrom }), let copied = effective.properties.first(where: { $0.name == copyFrom && $0.editable }), adjusted.create == true {
                adjusted = PropertyChange(id: id, baseHash: baseHash, name: change.name, type: copied.type, value: copied.value, remove: nil, create: true, options: copied.options)
            }
            if !systemValue, !raw.properties.contains(where: { $0.name == change.name }), let inherited = effective.properties.first(where: { $0.name == change.name && $0.editable }), change.create != true, change.renameTo == nil {
                guard adjusted.type == inherited.type else { throw VaultError(code: "INVALID_PROPERTY", message: "属性类型已变化，请重新打开后编辑。") }
                adjusted.create = true
                adjusted.options = inherited.options
            }
            let data = try patchNoteProperty(before, change: adjusted, updatedAt: self.compatible ? nil : timestamp(), editingCreationTime: editingCreationTime)
            let identity = FileIdentity(id: id, path: existing.note.relativePath, hash: sha256(data), createdAt: existing.identityCreatedAt)
            let parsed = try self.compatible ? parseObsidianNote(data, relativePath: identity.path, vaultID: metadata.vaultId, identity: identity, modified: Date()) : parseNote(data, relativePath: identity.path, vaultID: metadata.vaultId)
            var updatedSnapshot = snapshot
            if let index = updatedSnapshot.notes.firstIndex(where: { $0.note.id == id }) { updatedSnapshot.notes[index] = parsed }
            let propertyData = try self.effectiveNoteProperties(data, snapshot: updatedSnapshot, config: config)
            try self.writeSource(data, before: before, at: url, identity: identity, root: root, source: checked?.mcpScope == nil ? "property" : "mcp")
            return PropertyUpdateResult(note: parsed.note, propertyData: propertyData)
        } } catch { try recoverRename(); throw error }
    }

    private func proposals(_ operation: String, params: Data, using snapshot: Snapshot, policy: MCPPolicy?) throws -> Data {
        guard let localScope else { throw Self.mcpMissing }
        let notes = snapshot.notes.map(\.note).filter { $0.deletedAt == nil }
        let inbox = ProposalInbox(file: localDataURL.appendingPathComponent("proposals-v1-" + localScope + ".json"),
                                  notes: Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) }), policy: policy)
        if operation == "submitProposal" {
            let input = try decode(ProposalInput.self, params)
            let original = snapshot.notes.first { $0.note.id == input.sources.first?.id }
            return try encode(inbox.submit(input, original: original))
        }
        var items = try inbox.load()
        if operation == "listProposals" {
            return try encode(inbox.list(params, items: items, coverage: snapshot.coverage, scope: snapshot.mcpScope ?? binding.uuidString))
        }
        let input = try decode(ProposalReview.self, params)
        guard policy == nil, input.confirm == true,
              let index = items.firstIndex(where: { $0.input.id == input.id && inbox.visible($0) }),
              items[index].revision == input.revision else { throw ProposalInbox.conflict }
        var row = items[index]
        let editable = row.state == "pending" || row.state == "deferred"
        let fresh = inbox.fresh(row.input)
        if input.remember == true {
            guard ["draft", "project", "complete"].contains(input.action), row.decision == nil,
                  let text = input.decision?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.utf8.count <= 2048 else { throw VaultError(code: "INVALID_PARAMS", message: "请填写要保留的决定。") }
            row.decision = text
        }
        func linkedNote() throws -> String {
            guard let id = input.targetId, let target = inbox.notes[id], target.contentHash == input.targetHash else { throw ProposalInbox.conflict }
            return id
        }
        row.ignoredRound = nil
        switch input.action {
        case "apply" where editable && row.input.kind == "edit":
            guard fresh, let target = row.input.sources.first, let body = input.body,
                  !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !hasKnowledgeHeader(body) else { throw ProposalInbox.conflict }
            row.state = "completed"
            items[index] = row
            // Leave room for the receipt before committing the Markdown.
            _ = try inbox.checkedData(items, reserving: 96)
            clearRefreshSnapshot()
            let saved = try saveNote(SaveRequest(title: nil, id: target.id, body: body, tags: [], inheritedTags: nil, baseHash: target.baseHash,
                                                   relativePath: nil, draftKey: UUID().uuidString.lowercased() + ":" + target.id),
                                     using: snapshot, reviewed: true)
            row.appliedHash = saved.contentHash
        case "draft" where editable && row.input.kind == "idea":
            guard fresh else { throw ProposalInbox.conflict }
            // A retry after interruption must not create a second draft or
            // overwrite a draft that the reviewer has already edited.
            let draft = row.revision
            let body = "> 助手提案小样 · " + row.input.id + "\n\n" + row.input.sample
            row.state = "adopted"
            row.draftId = draft
            items[index] = row
            _ = try inbox.checkedData(items)
            _ = try saveDraft(SaveRequest(title: row.input.title, id: draft, body: body, tags: [], inheritedTags: nil,
                                          baseHash: nil, relativePath: nil, draftKey: draft), createOnly: true)
        case "project" where editable && row.input.kind == "idea":
            guard fresh else { throw ProposalInbox.conflict }
            row.projectId = try linkedNote()
            row.state = "adopted"
        case "complete" where row.state == "adopted":
            row.workId = try linkedNote()
            row.state = "completed"
        case "defer" where editable:
            guard let time = input.revisitAt, try parseDate(time) > Date(),
                  let condition = input.condition?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !condition.isEmpty, condition.utf8.count <= 2048 else { throw VaultError(code: "INVALID_PARAMS", message: "请设置未来的日期和重提条件。") }
            row.revisitAt = time
            row.condition = condition
            row.state = "deferred"
        case "ignore" where editable:
            row.ignoredRound = row.input.round ?? row.input.id
        case "dismiss" where editable:
            row.state = "dismissed"
        default: throw VaultError(code: "INVALID_PARAMS", message: "此操作不适用于当前提案。")
        }
        if row.state != "deferred" { row.revisitAt = nil; row.condition = nil }
        row.revision = UUID().uuidString.lowercased()
        items[index] = row
        try inbox.save(items)
        return try encode(row)
    }

    private var noteHistory: NoteHistory {
        NoteHistory(directory: localDataURL.appendingPathComponent("versions-v1/" + localScope!))
    }

    private func historyOperation(_ operation: String, _ params: Data, using snapshot: Snapshot) throws -> Data {
        struct Input: Decodable { let id: String; var version, baseHash: String?; var confirm: Bool? }
        struct List: Encodable { let versions: [NoteHistory.Version] }
        struct Comparison: Encodable { let before, current: String }
        let input = try decode(Input.self, params)
        let id = try canonicalID(input.id)
        guard let item = snapshot.notes.first(where: { $0.note.id == id && $0.note.deletedAt == nil }) else { throw Self.mcpMissing }
        let path = item.note.relativePath
        if operation == "listHistory" {
            let entries = try noteHistory.read(id: id).filter { snapshot.mcpScope == nil || $0.path == path }
            return try encode(List(versions: entries))
        }
        guard let version = input.version, let entry = try noteHistory.read(id: id, version: canonicalID(version)).first,
              let bytes = entry.original else { throw VaultError(code: "NOT_FOUND", message: "此版本已过期，请重新查看历史。") }
        let (root, metadata) = try active()
        let url = root.appendingPathComponent(path)
        let conflict = VaultError(code: "HASH_CONFLICT", message: "当前笔记已有新内容，请重新核对差异。")
        guard input.baseHash == item.note.contentHash else { throw conflict }
        if operation == "getRevision" {
            let current = try coordinateRead(url, inside: root) { try self.readSource($0) }
            guard sha256(current) == input.baseHash else { throw conflict }
            return try encode(Comparison(before: String(decoding: bytes, as: UTF8.self), current: String(decoding: current, as: UTF8.self)))
        }
        guard input.confirm == true, snapshot.coverage.complete else { throw VaultError(code: "INVALID_PARAMS", message: "需完整读取笔记库并确认恢复。") }
        clearRefreshSnapshot()
        return try coordinateWrite(url, inside: root) { target in
            try self.requireNoConflict(target)
            let current = try self.readSource(target)
            guard sha256(current) == input.baseHash else { throw conflict }
            let identity = FileIdentity(id: id, path: path, hash: entry.contentHash, createdAt: item.identityCreatedAt)
            let parsed = try self.compatible ? parseObsidianNote(bytes, relativePath: path, vaultID: metadata.vaultId, identity: identity, modified: Date()) : parseNote(bytes, relativePath: path, vaultID: metadata.vaultId)
            guard parsed.note.id == id, parsed.note.deletedAt == nil else { throw conflict }
            try self.writeSource(bytes, before: current, at: target, identity: identity, root: root, source: "restore")
            return try encode(parsed.note)
        }
    }

    private func writeSource(_ data: Data, before: Data?, at url: URL, identity: FileIdentity, root: URL, source: String) throws {
        try noteHistory.record(id: identity.id, path: identity.path, source: source, before: before, after: data)
        if compatible {
            let journal = RenameJournal(root: root.path, scope: localScope, changes: [RenameChange(path: identity.path, before: before, after: data)], identities: identities)
            try encode(journal).write(to: renameJournalURL, options: .atomic)
        }
        try data.write(to: url, options: before == nil ? .withoutOverwriting : .atomic)
        if compatible {
            try persistIdentities(identities.filter { $0.id != identity.id } + [identity])
            try fm.removeItem(at: renameJournalURL)
        }
    }

    private struct RenameChange: Codable { let path: String; let before: Data?; let after: Data?; var exactName: Bool? = nil }
    private struct RenameJournal: Codable { let root: String; let scope: String?; let changes: [RenameChange]; let identities: [FileIdentity] }
    private var renameJournalURL: URL { identityURL.appendingPathExtension("rename.json") }

    private func renameBytes(_ path: String, root: URL, exactName: Bool? = nil) throws -> Data? {
        if path.hasPrefix(".memocard/trash/") { _ = try trashLocation(String(path.dropFirst(".memocard/trash/".count))) }
        else if path != propertyDefinitionPath && path != ".memocard/pins.json" { _ = try newNotePath(path, id: "", root: root) }
        let url = root.appendingPathComponent(path)
        try validate(url, inside: root)
        if exactName == true, try !fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path).contains(url.lastPathComponent) { return nil }
        return fm.fileExists(atPath: url.path) ? try readSource(url) : nil
    }

    private func recoverRename() throws {
        guard let root, metadata != nil, fm.fileExists(atPath: renameJournalURL.path) else { return }
        let journal = try JSONDecoder().decode(RenameJournal.self, from: Data(contentsOf: renameJournalURL))
        guard journal.scope.map({ $0 == localScope }) ?? (journal.root == root.path) else { throw VaultError(code: "RENAME_RECOVERY_REQUIRED", message: "保存事务恢复记录不属于当前笔记库。") }
        try coordinateWrite(root, inside: root, options: .forMerging) { _ in
            // Never roll back over an external edit. The durable journal remains available.
            for change in journal.changes {
                let current = try self.renameBytes(change.path, root: root, exactName: change.exactName)
                guard current == change.before || current == change.after else { throw VaultError(code: "RENAME_RECOVERY_REQUIRED", message: "保存事务期间文件被外部修改，事务记录和草稿已保留，请先处理恢复记录。") }
            }
            for change in journal.changes.reversed() {
                if try self.renameBytes(change.path, root: root, exactName: change.exactName) == change.before { continue }
                let url = root.appendingPathComponent(change.path)
                if let data = change.before { try data.write(to: url, options: change.exactName == true ? .withoutOverwriting : .atomic) }
                else if self.fm.fileExists(atPath: url.path) { try self.fm.removeItem(at: url) }
            }
            if self.compatible { try self.persistIdentities(journal.identities) }
            try self.fm.removeItem(at: self.renameJournalURL)
        }
        invalidateSnapshot(); parsedCache.removeAll()
    }

    private func renameNote(_ request: SaveRequest, existing: ParsedNote, snapshot: Snapshot, to path: String, root: URL, metadata: VaultMetadata) throws -> Note {
        let old = existing.note.relativePath, renames = [old: path], paths = snapshot.notes.map { $0.note.relativePath }
        let original = try readSource(root.appendingPathComponent(old))
        guard sha256(original) == request.baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "文件已在其他位置修改，原文未被覆盖。") }
        let caseOnly = old.lowercased() == path.lowercased()
        guard try renameBytes(path, root: root, exactName: caseOnly) == nil else { throw VaultError(code: "HASH_CONFLICT", message: "重命名目标已存在，原文未被覆盖。") }
        let parsed = try compatible ? parseObsidianNote(original, relativePath: old, vaultID: metadata.vaultId, identity: FileIdentity(id: existing.note.id, path: old, hash: sha256(original), createdAt: existing.identityCreatedAt), modified: Date()) : parseNote(original, relativePath: old, vaultID: metadata.vaultId)
        var frontmatter = parsed.frontmatter
        if !compatible { frontmatter["updatedAt"] = Node(timestamp(), Tag(.str), .doubleQuoted) }
        let displayTitle = noteTitleOverride(request.title, original: parsed, path: path)
        let encoded = try compatible ? encodedObsidianNote(parsed, body: request.body, displayTitle: displayTitle) : encodedNote(frontmatter: frontmatter, body: request.body, original: parsed, displayTitle: displayTitle)
        let data = Data(rewriteNoteLinks(String(decoding: encoded, as: UTF8.self), sourcePath: old, paths: paths, renames: renames).utf8)
        guard data.count <= 8 * 1024 * 1024 else { throw VaultError(code: "NOTE_TOO_LARGE", message: "单条 Markdown 最大支持 8 MiB。") }
        var changes = [RenameChange(path: path, before: nil, after: data, exactName: caseOnly ? true : nil)]
        for note in snapshot.notes where note.note.relativePath != old {
            let source = try readSource(root.appendingPathComponent(note.note.relativePath))
            let next = Data(rewriteNoteLinks(String(decoding: source, as: UTF8.self), sourcePath: note.note.relativePath, paths: paths, renames: renames).utf8)
            if next != source {
                guard next.count <= 8 * 1024 * 1024 else { throw VaultError(code: "NOTE_TOO_LARGE", message: "引用文件超出大小限制，重命名未提交。") }
                guard sha256(source) == note.note.contentHash else { throw VaultError(code: "HASH_CONFLICT", message: "引用笔记已被外部修改，重命名未提交。") }
                changes.append(RenameChange(path: note.note.relativePath, before: source, after: next))
            }
        }
        if compatible {
            let stored = try readStoredNotePins()
            if let date = stored.pins["path:" + old] {
                var pins = stored.pins; pins.removeValue(forKey: "path:" + old); pins["path:" + path] = date
                let before = try readSource(root.appendingPathComponent(".memocard/pins.json"))
                guard sha256(before) == stored.contentHash else { throw VaultError(code: "HASH_CONFLICT", message: "固定记录已改变，重命名未提交。") }
                changes.append(RenameChange(path: ".memocard/pins.json", before: before, after: try encode(pins)))
            }
        }
        let removal = RenameChange(path: old, before: original, after: nil, exactName: caseOnly ? true : nil)
        // A case-insensitive volume must release the old spelling before creating the new one.
        if caseOnly { changes.insert(removal, at: 0) } else { changes.append(removal) }
        let journal = RenameJournal(root: root.path, scope: localScope, changes: changes, identities: identities)
        let backup = localDataURL.appendingPathComponent("renames/\(UUID().uuidString.lowercased()).json")
        try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(journal).write(to: backup, options: .atomic)
        try encode(journal).write(to: renameJournalURL, options: .atomic)
        do {
            try coordinateWrite(root, inside: root, options: .forMerging) { _ in
                let origin = snapshot.mcpScope == nil ? "rename" : "mcp"
                try self.noteHistory.record(id: existing.note.id, path: old, source: origin, before: original, after: data)
                for change in changes {
                    if let after = change.after, let before = change.before,
                       let item = snapshot.notes.first(where: { $0.note.relativePath == change.path }) {
                        try self.noteHistory.record(id: item.note.id, path: change.path, source: origin, before: before, after: after)
                    }
                    guard try self.renameBytes(change.path, root: root) == change.before else { throw VaultError(code: "HASH_CONFLICT", message: "重命名期间文件被外部修改，原文与草稿已保留。") }
                    let url = root.appendingPathComponent(change.path)
                    if let bytes = change.after { try bytes.write(to: url, options: change.before == nil ? .withoutOverwriting : .atomic) }
                    else { try self.fm.removeItem(at: url) }
                }
                if self.compatible {
                    let next = self.identities.map { item -> FileIdentity in
                        let nextPath = item.path == old ? path : item.path
                        let hash = changes.first { $0.path == nextPath && $0.after != nil }.map { sha256($0.after!) } ?? item.hash
                        return FileIdentity(id: item.id, path: nextPath, hash: hash, createdAt: item.createdAt)
                    }
                    try self.persistIdentities(next)
                }
                try self.fm.removeItem(at: self.renameJournalURL)
            }
        } catch { try recoverRename(); throw error }
        parsedCache.removeAll(); invalidateSnapshot()
        try? removeCommittedDraft(request, id: existing.note.id, tags: validatedTags(inlineTags(request.body)))
        return try compatible ? parseObsidianNote(data, relativePath: path, vaultID: metadata.vaultId, identity: FileIdentity(id: existing.note.id, path: path, hash: sha256(data), createdAt: existing.identityCreatedAt), modified: Date()).note : parseNote(data, relativePath: path, vaultID: metadata.vaultId).note
    }

    private func removeCommittedDraft(_ request: SaveRequest, id: String, tags: [String]) throws {
        guard metadata != nil else { return }
        let inheritedTags = try validatedTags(request.inheritedTags ?? [])
        let key = try validatedDraftKey(request.draftKey, id: id)
        let path = try draftDirectory().appendingPathComponent("\(key).json")
        try validate(path, inside: localDataURL)
        guard fm.fileExists(atPath: path.path) else { return }
        let removed = try coordinateWrite(path, inside: localDataURL, options: .forDeleting) { coordinated in
            let draft = try JSONDecoder().decode(Draft.self, from: Data(contentsOf: coordinated))
            guard (draft.pendingProperties ?? []).isEmpty else { return false }
            guard draft.id == id, draft.title == request.title, draft.body == request.body, draft.tags == tags, (draft.inheritedTags ?? []) == inheritedTags, draft.baseHash == request.baseHash else { return false }
            try self.fm.removeItem(at: coordinated)
            return true
        }
        if removed { try removeRecoveredDraft(request, id: id) }
    }

    private func recordRecentTags(_ note: Note, in latest: inout [String: Date]) throws {
        guard !note.tags.isEmpty else { return }
        let updatedAt = try parseDate(note.updatedAt)
        for tag in note.tags where updatedAt > (latest[tag] ?? .distantPast) {
            latest[tag] = updatedAt
        }
    }

    private func rankedRecentTags(_ latest: [String: Date]) -> [String] {
        latest.sorted { a, b in
            // Match the browser's UTF-16 ordering when timestamps are equal.
            a.value == b.value ? a.key.utf16.lexicographicallyPrecedes(b.key.utf16) : a.value > b.value
        }.prefix(16).map(\.key)
    }

    private func listTags(flat: Bool, includeRecent: Bool, using checked: Snapshot?) throws -> Data {
        let snapshot = try checked ?? snapshot(for: "listTags")
        var counts: [String: Int] = [:]
        var latest: [String: Date] = [:]
        for parsed in snapshot.notes where parsed.note.deletedAt == nil {
            let names = Set(flat ? parsed.note.tags : parsed.note.tags.flatMap { tag -> [String] in
                let parts = tag.components(separatedBy: "/")
                return parts.indices.map { parts[...$0].joined(separator: "/") }
            })
            for tag in names { counts[tag, default: 0] += 1 }
            if includeRecent { try recordRecentTags(parsed.note, in: &latest) }
        }
        if checked == nil, flat, let preferences = try? readTagPreferences() {
            for tag in preferences.labels.keys where counts[tag] == nil { counts[tag] = 0 }
        }
        struct TagCount: Encodable { let name: String; let count: Int }
        let recentTags = includeRecent ? rankedRecentTags(latest) : nil
        struct Result: Encodable { let tags: [TagCount]; let coverage: Coverage; let recentTags: [String]? }
        return try encode(Result(tags: counts.keys.sorted().map { TagCount(name: $0, count: counts[$0]!) }, coverage: snapshot.coverage, recentTags: recentTags))
    }

    private struct DraftNamespace: Codable { let vaultId: String; let root: String }
    private let draftNamespaceFile = ".vault-scope.json"

    func draftDirectory() throws -> URL {
        // Once a vault has been opened, local drafts remain writable even if its provider goes offline.
        guard metadata != nil, let localScope else { throw VaultError(code: "VAULT_NOT_OPEN", message: "请先选择笔记库。") }
        let directory = localDataURL.appendingPathComponent("drafts/\(localScope)")
        try validate(directory, inside: localDataURL)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let info = directory.appendingPathComponent(draftNamespaceFile)
        let bytes = try encode(DraftNamespace(vaultId: metadata!.vaultId, root: root!.path))
        if (try? Data(contentsOf: info)) != bytes { try coordinateWrite(info, inside: localDataURL) { try bytes.write(to: $0, options: .atomic) } }
        return directory
    }

    private func recoveryDirectory(_ source: RecoverySource) throws -> URL {
        guard metadata != nil else { throw VaultError(code: "VAULT_NOT_OPEN", message: "请先选择笔记库。") }
        guard source.unscoped == true else { return try draftDirectory() }
        guard let scope = source.scope else { return localDataURL.appendingPathComponent("drafts/\(metadata!.vaultId)") }
        guard scope.count == 64, scope.allSatisfy({ "0123456789abcdef".contains($0) }) else { throw VaultError(code: "INVALID_DRAFT", message: "草稿目录标识无效。") }
        let directory = localDataURL.appendingPathComponent("drafts/\(scope)")
        let owner = try coordinateRead(directory.appendingPathComponent(draftNamespaceFile), inside: localDataURL) { try JSONDecoder().decode(DraftNamespace.self, from: Data(contentsOf: $0)) }
        guard owner.vaultId == metadata!.vaultId else { throw VaultError(code: "INVALID_DRAFT", message: "草稿不属于当前笔记库。") }
        return directory
    }

    private func validatedDraftKey(_ value: String?, id: String) throws -> String {
        guard let value else { return id } // Existing unkeyed recovery remains readable and writable.
        if value.lowercased() == id { return id }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let client = UUID(uuidString: String(parts[0])),
              client.uuidString.lowercased() == parts[0].lowercased(), parts[1].lowercased() == id else {
            throw VaultError(code: "INVALID_DRAFT", message: "草稿标识无效。")
        }
        return "\(client.uuidString.lowercased()):\(id)"
    }

    private func validateDraftRequest(_ request: SaveRequest, id: String) throws {
        _ = try validatedDraftKey(request.draftKey, id: id)
        if let source = request.recoveredFrom {
            _ = try validatedDraftKey(source.draftKey, id: id)
            if source.scope != nil { _ = try recoveryDirectory(source) }
        }
    }

    private func removeRecoveredDraft(_ request: SaveRequest, id: String) throws {
        guard let source = request.recoveredFrom else { return }
        let key = try validatedDraftKey(source.draftKey, id: id)
        guard key != (try validatedDraftKey(request.draftKey, id: id)) else { return }
        let directory = try recoveryDirectory(source)
        let path = directory.appendingPathComponent("\(key).json")
        guard fm.fileExists(atPath: path.path) else { return }
        try coordinateWrite(path, inside: localDataURL, options: .forDeleting) { coordinated in
            let bytes = try Data(contentsOf: coordinated)
            let draft = try JSONDecoder().decode(Draft.self, from: bytes)
            guard draft.id == id, (draft.revision ?? sha256(bytes)) == source.revision else { return }
            try self.fm.removeItem(at: coordinated)
        }
    }

    private func saveDraft(_ request: SaveRequest, createOnly: Bool = false) throws -> Data {
        let id = try canonicalID(request.id)
        try validateDraftRequest(request, id: id)
        let tags = try validatedTags(inlineTags(request.body))
        let inheritedTags = request.baseHash == nil ? try validatedTags(request.inheritedTags ?? []) : []
        let directory = try draftDirectory()
        let key = try validatedDraftKey(request.draftKey, id: id)
        let target = directory.appendingPathComponent("\(key).json")
        let draft = Draft(title: request.title, id: id, body: request.body, tags: tags, inheritedTags: inheritedTags.isEmpty ? nil : inheritedTags, baseHash: request.baseHash,
                          relativePath: request.relativePath, updatedAt: timestamp(), pendingProperties: request.pendingProperties, draftKey: key,
                          revision: UUID().uuidString.lowercased(), captureSource: request.captureSource)
        try coordinateWrite(target, inside: localDataURL) { url in
            if createOnly && self.fm.fileExists(atPath: url.path) {
                let previous = try decode(Draft.self, Data(contentsOf: url))
                guard previous.id == id, previous.body == draft.body, previous.title == draft.title else { throw ProposalInbox.conflict }
                return
            }
            try encode(draft).write(to: url, options: .atomic)
        }
        if request.baseHash == nil && request.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false && request.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (request.pendingProperties ?? []).isEmpty {
            try? removeRecoveredDraft(request, id: id)
        }
        return try encode(draft)
    }

    private var draftReminderURL: URL { localDataURL.appendingPathComponent("draft-reminders/\(localScope!).json") }

    private func reminderKey(_ key: String, unscoped: Bool, scope: String?) -> String {
        "\(unscoped ? scope ?? "legacy" : "current")/\(key)"
    }

    private func readDraftReminders() -> [String: String] {
        (try? coordinateRead(draftReminderURL, inside: localDataURL) { try JSONDecoder().decode([String: String].self, from: Data(contentsOf: $0)) }) ?? [:]
    }

    private func dismissDraftReminder(id: String, source: RecoverySource) throws -> Data {
        let id = try canonicalID(id), key = try validatedDraftKey(source.draftKey, id: id)
        let directory = try recoveryDirectory(source)
        let fingerprint = try coordinateRead(directory.appendingPathComponent("\(key).json"), inside: localDataURL) { url in
            guard try self.fileType(url) == .typeRegular else { throw VaultError(code: "INVALID_DRAFT", message: "草稿必须是普通文件，原记录已保留。") }
            let bytes = try Data(contentsOf: url), draft = try JSONDecoder().decode(Draft.self, from: bytes)
            guard draft.id == id, (draft.revision ?? sha256(bytes)) == source.revision else {
                throw VaultError(code: "DRAFT_CHANGED", message: "草稿已变化，请重新查看后再选择是否提醒。", retryable: true)
            }
            return sha256(bytes)
        }
        var reviews = readDraftReminders()
        reviews[reminderKey(key, unscoped: source.unscoped == true, scope: source.scope)] = fingerprint
        let path = draftReminderURL
        try validate(path, inside: localDataURL)
        try fm.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try coordinateWrite(path, inside: localDataURL) { try encode(reviews).write(to: $0, options: .atomic) }
        return try encode(["reminderDismissed": true])
    }

    private struct TrashMetadata: Codable { let id: String; let relativePath: String; let createdAt: String; let deletedAt: String }
    private struct TrashedNote: Encodable {
        let trashKey: String
        let deletedAt: String
        let note: Note
        let identityCreatedAt: String
        enum CodingKeys: String, CodingKey { case trashKey, deletedAt, note }
    }

    private func trashLocation(_ key: String) throws -> (token: String, path: String, url: URL) {
        let (root, _) = try active(), parts = key.split(separator:"/",omittingEmptySubsequences:false)
        guard parts.count >= 2, !key.contains("\\") else { throw VaultError(code:"INVALID_TRASH",message:"回收记录标识无效。") }
        let token = try canonicalID(String(parts[0])), path = parts.dropFirst().joined(separator:"/")
        let sourceParts = parts.dropFirst()
        guard (compatible || sourceParts.first == "notes"), path.lowercased().hasSuffix(".md"),
              sourceParts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw VaultError(code:"PATH_NOT_ALLOWED",message:"回收记录路径无效。")
        }
        let url = root.appendingPathComponent(".memocard/trash/\(token)/\(path)")
        try validate(url,inside:root)
        return (token,path,url)
    }

    private func readTrashedNote(_ key: String) throws -> TrashedNote {
        let location = try trashLocation(key), (root, metadata) = try active()
        let bytes = try coordinateRead(location.url,inside:root) { url in
            guard try self.fileType(url) == .typeRegular else { throw VaultError(code:"INVALID_TRASH",message:"回收笔记必须是普通文件。") }
            return try self.readSource(url)
        }
        let directory = root.appendingPathComponent(".memocard/trash/\(location.token)"), info = directory.appendingPathComponent("entry.json")
        let record: TrashMetadata? = fm.fileExists(atPath:info.path) ? try coordinateRead(info,inside:root) { try JSONDecoder().decode(TrashMetadata.self,from:self.readSource($0)) } : nil
        if let record { guard record.relativePath == location.path, (try canonicalID(record.id)) == record.id else { throw VaultError(code:"INVALID_TRASH",message:"回收记录与文件不匹配。") } }
        let date = try record?.deletedAt ?? timestamp(directory.resourceValues(forKeys:[.creationDateKey]).creationDate ?? Date())
        let id = record?.id ?? location.token, createdAt = record?.createdAt ?? date
        let note = try compatible ? parseObsidianNote(bytes,relativePath:location.path,vaultID:metadata.vaultId,identity:FileIdentity(id:id,path:location.path,hash:sha256(bytes),createdAt:createdAt),modified:Date()).note : parseNote(bytes,relativePath:location.path,vaultID:metadata.vaultId).note
        if let record, note.id != record.id { throw VaultError(code:"INVALID_TRASH",message:"回收记录与笔记身份不匹配。") }
        return TrashedNote(trashKey:key,deletedAt:date,note:note,identityCreatedAt:createdAt)
    }

    private func getTrash(policy: MCPPolicy? = nil) throws -> Data {
        struct Item: Encodable { let trashKey: String; let id: String; let title: String?; let relativePath: String; let deletedAt: String; let contentHash: String; let preview: String }
        struct Issue: Encodable { let path: String; let message: String }
        struct Result: Encodable { let notes: [Item]; let issues: [Issue] }
        let (root, _) = try active(), directory = root.appendingPathComponent(".memocard/trash")
        try validate(directory,inside:root)
        guard fm.fileExists(atPath:directory.path) else { return try encode(Result(notes:[],issues:[])) }
        var notes:[Item]=[], issues:[Issue]=[]
        func walk(_ folder:URL, prefix:String) throws {
            for url in try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil) where !url.lastPathComponent.hasPrefix(".") {
                let key = prefix.isEmpty ? url.lastPathComponent : prefix + "/" + url.lastPathComponent
                do {
                    try validate(url,inside:root)
                    if try fileType(url) == .typeDirectory { if prefix.isEmpty { _ = try canonicalID(url.lastPathComponent) }; try walk(url,prefix:key) }
                    else if url.pathExtension.lowercased() == "md" {
                        let value = try readTrashedNote(key), note=value.note
                        if policy?.access(note) == .hide { continue }
                        notes.append(Item(trashKey:key,id:note.id,title:note.title,relativePath:note.relativePath,deletedAt:value.deletedAt,contentHash:note.contentHash,preview:String(note.body.prefix(200))))
                    }
                } catch { if policy?.restricted == true { continue }; issues.append(Issue(path:key,message:"此回收记录无法读取，原文件已保留。")) }
            }
        }
        try walk(directory,prefix:"")
        return try encode(Result(notes:notes.sorted { $0.deletedAt == $1.deletedAt ? $0.trashKey < $1.trashKey : $0.deletedAt > $1.deletedAt },issues:issues))
    }

    private func permanentlyDeleteNote(_ key: String, baseHash: String) throws -> Data {
        let location = try trashLocation(key), (root, _) = try active()
        try coordinateWrite(location.url,inside:root,options:.forDeleting) { url in
            try self.requireNoConflict(url)
            guard try self.fileType(url) == .typeRegular else { throw VaultError(code:"INVALID_TRASH",message:"回收笔记必须是普通文件。") }
            guard sha256(try self.readSource(url)) == baseHash else { throw VaultError(code:"HASH_CONFLICT",message:"回收笔记已变化，请刷新后重新确认。") }
            try self.fm.removeItem(at:url)
        }
        return try encode(["deleted":true])
    }

    private func restoreNote(_ key: String, baseHash: String, using checked: Snapshot?, policy: MCPPolicy? = nil) throws -> Note {
        let archived = try readTrashedNote(key), location = try trashLocation(key), (root, metadata) = try active(), snapshot = try checked ?? scan()
        guard snapshot.coverage.complete else { throw VaultError(code:"SCAN_INCOMPLETE",message:"笔记库尚未完成校验，请稍后重试。",retryable:true) }
        guard !snapshot.notes.contains(where:{$0.note.id == archived.note.id}) else { throw VaultError(code:"DUPLICATE_ID",message:"此笔记身份已存在，回收记录已保留。") }
        var restored:Note?
        do { try coordinateWrite(root,inside:root,options:.forMerging) { _ in
            try self.validate(location.url,inside:root)
            try self.requireNoConflict(location.url)
            let original = try self.readSource(location.url)
            guard archived.note.contentHash == baseHash, sha256(original) == baseHash else { throw VaultError(code:"HASH_CONFLICT",message:"回收笔记已变化，请刷新后重试。") }
            var path = location.path, count = 2
            let originalURL = root.appendingPathComponent(path)
            while self.fm.fileExists(atPath:root.appendingPathComponent(path).path) {
                let name = originalURL.deletingPathExtension().lastPathComponent + " (\(count))." + originalURL.pathExtension
                path = originalURL.deletingLastPathComponent().appendingPathComponent(name).path.replacingOccurrences(of:root.path + "/",with:"");count += 1
            }
            if policy?.restricted == true && (path != location.path || policy?.access(archived.note) != .write) { throw Self.mcpDenied }
            let target = root.appendingPathComponent(path)
            try self.validate(target,inside:root);try self.fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true);try self.validate(target,inside:root)
            let journal = RenameJournal(root:root.path,scope:self.localScope,changes:[RenameChange(path:path,before:nil,after:original),RenameChange(path:".memocard/trash/" + key,before:original,after:nil)],identities:self.identities)
            try encode(journal).write(to:self.renameJournalURL,options:.atomic)
            // Publish fresh active-file metadata: providers can retain hidden
            // archive state when moving an inode out of .memocard/trash.
            try original.write(to: target, options: .withoutOverwriting)
            try self.fm.removeItem(at: location.url)
            let identity=FileIdentity(id:archived.note.id,path:path,hash:baseHash,createdAt:archived.identityCreatedAt)
            if self.compatible { try self.persistIdentities(self.identities.filter{$0.id != identity.id && $0.path != path} + [identity]) }
            try self.fm.removeItem(at:self.renameJournalURL)
            restored = try self.compatible ? parseObsidianNote(original,relativePath:path,vaultID:metadata.vaultId,identity:identity,modified:Date()).note : parseNote(original,relativePath:path,vaultID:metadata.vaultId).note
        }} catch { try recoverRename();throw error }
        parsedCache.removeAll();invalidateSnapshot()
        return restored!
    }

    private func deleteNote(id: String, baseHash: String, using checked: Snapshot?) throws -> Data {
        let id = try canonicalID(id), (root, _) = try active(), snapshot = try checked ?? scan()
        guard snapshot.coverage.complete else { throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库尚未完成校验，请稍后重试。", retryable: true) }
        guard !snapshot.duplicateIDs.contains(id) else { throw VaultError(code: "DUPLICATE_ID", message: "笔记 ID 重复，无法删除。") }
        guard let item = snapshot.notes.first(where: { $0.note.id == id && $0.note.deletedAt == nil }) else { throw VaultError(code: "NOTE_NOT_FOUND", message: "找不到此笔记。") }
        let note = item.note
        let source = root.appendingPathComponent(note.relativePath)
        let trashPath = ".memocard/trash/\(UUID().uuidString.lowercased())/\(note.relativePath)"
        let target = root.appendingPathComponent(trashPath)
        do { try coordinateWrite(source, inside: root, options: .forMoving) { url in
            try self.requireNoConflict(url)
            guard try self.fileType(url) == .typeRegular else { throw VaultError(code: "PATH_NOT_ALLOWED", message: "笔记必须是普通文件。") }
            let original = try self.readSource(url)
            guard sha256(original) == baseHash else { throw VaultError(code: "HASH_CONFLICT", message: "笔记已在其他位置修改，请重新读取后再删除。") }
            try self.validate(target, inside: root)
            try self.fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try self.validate(target, inside: root)
            let tokenDirectory = root.appendingPathComponent(trashPath.split(separator:"/").prefix(3).joined(separator:"/"))
            let metadataURL = tokenDirectory.appendingPathComponent("entry.json")
            try self.validate(metadataURL, inside:root)
            try encode(TrashMetadata(id:id,relativePath:note.relativePath,createdAt:item.identityCreatedAt,deletedAt:timestamp())).write(to:metadataURL,options:.atomic)
            let journal = RenameJournal(root:root.path,scope:self.localScope,changes:[RenameChange(path:trashPath,before:nil,after:original),RenameChange(path:note.relativePath,before:original,after:nil)],identities:self.identities)
            try encode(journal).write(to:self.renameJournalURL,options:.atomic)
            try self.fm.moveItem(at: url, to: target)
            if self.compatible { try self.persistIdentities(self.identities.filter{$0.id != id}) }
            try self.fm.removeItem(at:self.renameJournalURL)
        }} catch { try recoverRename();throw error }
        parsedCache.removeAll(); invalidateSnapshot()
        struct Deleted: Encodable { let id: String; let relativePath: String; let trashPath: String; let trashKey: String; let contentHash: String }
        return try encode(Deleted(id: id, relativePath: note.relativePath, trashPath: trashPath,
                                  trashKey: String(trashPath.dropFirst(".memocard/trash/".count)), contentHash: baseHash))
    }

    private func deleteDraft(id: String, source: RecoverySource) throws -> Data {
        let id = try canonicalID(id), key = try validatedDraftKey(source.draftKey, id: id)
        let path = try recoveryDirectory(source).appendingPathComponent("\(key).json")
        try coordinateWrite(path, inside: localDataURL, options: .forDeleting) { url in
            guard self.fm.fileExists(atPath: url.path) else { throw VaultError(code: "DRAFT_CHANGED", message: "草稿已变化，请刷新草稿后重试。", retryable: true) }
            guard try self.fileType(url) == .typeRegular else { throw VaultError(code: "INVALID_DRAFT", message: "草稿必须是普通文件，原记录已保留。") }
            let bytes = try Data(contentsOf: url), draft = try JSONDecoder().decode(Draft.self, from: bytes)
            guard draft.id == id, (draft.revision ?? sha256(bytes)) == source.revision else {
                throw VaultError(code: "DRAFT_CHANGED", message: "草稿已变化，请刷新草稿后重试。", retryable: true)
            }
            try self.fm.removeItem(at: url)
        }
        return try encode(["deleted": true])
    }

    private func getDrafts() throws -> Data {
        struct Issue: Encodable { let path: String; let code: String; let message: String }
        struct Result: Encodable { let drafts: [Draft]; let unscopedDrafts: [Draft]; let issues: [Issue] }
        var drafts: [Draft] = [], unscopedDrafts: [Draft] = [], issues: [Issue] = []
        let directory = try draftDirectory()
        let reviews = readDraftReminders()
        let legacy = localDataURL.appendingPathComponent("drafts/\(metadata!.vaultId)")
        var folders: [(URL, Bool, String?)] = [(directory, false, nil), (legacy, true, nil)]
        // A cross-volume move is indistinguishable from copying then removing the original.
        // Keep abandoned instances discoverable, but require explicit selection instead of auto-binding.
        let siblings = try fm.contentsOfDirectory(at: directory.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        for sibling in siblings where sibling != directory && sibling != legacy {
            if let owner = try? coordinateRead(sibling.appendingPathComponent(draftNamespaceFile), inside: localDataURL, { try JSONDecoder().decode(DraftNamespace.self, from: Data(contentsOf: $0)) }), owner.vaultId == metadata!.vaultId, !fm.fileExists(atPath: owner.root) {
                folders.append((sibling, true, sibling.lastPathComponent))
            }
        }
        for (folder, unscoped, scope) in folders where fm.fileExists(atPath: folder.path) {
            do {
                let paths = try coordinateRead(folder, inside: localDataURL) { try self.fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }
                for path in paths where path.pathExtension == "json" && path.lastPathComponent != draftNamespaceFile {
                    do {
                        let draft = try coordinateRead(path, inside: localDataURL) { url -> Draft in
                            guard try self.fileType(url) == .typeRegular else { throw VaultError(code: "INVALID_DRAFT", message: "草稿必须是普通文件，原记录已保留。") }
                            let bytes = try Data(contentsOf: url)
                            var value = try JSONDecoder().decode(Draft.self, from: bytes)
                            guard try canonicalID(value.id) == value.id else { throw VaultError(code: "INVALID_DRAFT", message: "草稿标识无效。") }
                            value.draftKey = try self.validatedDraftKey(value.draftKey, id: value.id)
                            guard url.deletingPathExtension().lastPathComponent == value.draftKey else { throw VaultError(code: "INVALID_DRAFT", message: "草稿文件名与标识不一致，原记录已保留。") }
                            _ = try parseDate(value.updatedAt)
                            value.revision = value.revision ?? sha256(bytes)
                            value.unscoped = unscoped ? true : nil
                            value.recoveryScope = scope
                            value.reminderDismissed = reviews[self.reminderKey(value.draftKey!, unscoped: unscoped, scope: scope)] == sha256(bytes) ? true : nil
                            return value
                        }
                        if unscoped { unscopedDrafts.append(draft) } else { drafts.append(draft) }
                    } catch {
                        issues.append(Issue(path: path.path, code: (error as? VaultError)?.code ?? "CORRUPT_DRAFT", message: "此草稿无法读取或格式无效，原文件已保留，可从此路径检查或备份。"))
                    }
                }
            } catch {
                issues.append(Issue(path: folder.path, code: "DRAFT_DIRECTORY_UNAVAILABLE", message: "此恢复目录暂时无法读取，原记录已保留。"))
            }
        }
        return try encode(Result(drafts: drafts.sorted { $0.updatedAt > $1.updatedAt }, unscopedDrafts: unscopedDrafts.sorted { $0.updatedAt > $1.updatedAt }, issues: issues))
    }

    public struct ImportedAttachment: Encodable, Sendable {
        public let relativePath, markdownPath, notePath: String
    }

    public func importDNG(_ data: Data, params: Data, expectedBinding: UUID) async throws -> Data {
        struct Context: Decodable { let noteId, notePath, vaultId: String?; let vaultBinding: UUID? }
        let context = try decode(Context.self, params)
        try requireBinding(expectedBinding)
        try requireBinding(context.vaultBinding)
        if let id = context.vaultId, id != (try active()).1.vaultId {
            throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换，请重新选择图片。")
        }
        let attachment = try await importAttachment(data, noteID: context.noteId, requestedPath: context.notePath,
                                                    expectedBinding: expectedBinding, dngOnly: true)
        return try encode(attachment)
    }

    public func importAttachment(_ data: Data, noteID: String?, requestedPath: String?, expectedBinding: UUID, dngOnly: Bool = false) async throws -> ImportedAttachment {
        let (root, notePath) = try await attachmentDestination(noteID: noteID, requestedPath: requestedPath, expectedBinding: expectedBinding)
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source), let uniformType = UTType(type as String),
              uniformType.conforms(to: .image), let ext = uniformType.preferredFilenameExtension else {
            throw VaultError(code: "INVALID_ATTACHMENT", message: "无法识别图片内容，请重新选择图片。")
        }
        if dngOnly && uniformType.identifier != "com.adobe.raw-image" {
            throw VaultError(code: "INVALID_ATTACHMENT", message: "无法识别这张 DNG 原片。")
        }
        let supportedTypes: Set<String> = [UTType.png.identifier, UTType.jpeg.identifier, UTType.gif.identifier,
                                           UTType.webP.identifier, UTType.heic.identifier, UTType.heif.identifier, "com.adobe.raw-image"]
        guard supportedTypes.contains(uniformType.identifier) else {
            throw VaultError(code: "UNSUPPORTED_ATTACHMENT", message: "暂不支持此图片格式，请先转换为 PNG、JPEG、GIF、WebP、HEIC、HEIF 或 DNG。")
        }
        let path = "assets/\(UUID().uuidString.lowercased()).\(ext)"
        let target = root.appendingPathComponent(path)
        try validate(target, inside: root)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await writeNewAttachment(target, inside: root, expectedBinding: expectedBinding) { url in
            try data.write(to: url, options: .atomic)
        }
        return importedAttachment(path: path, notePath: notePath)
    }

    // The picker prepares all renditions outside the vault before publishing the directory in one rename.
    public func importLivePhoto(from directory: URL, noteID: String?, requestedPath: String?, expectedBinding: UUID) async throws -> ImportedAttachment {
        let (root, notePath) = try await attachmentDestination(noteID: noteID, requestedPath: requestedPath, expectedBinding: expectedBinding)
        let path = "assets/\(UUID().uuidString.lowercased()).livephoto"
        let target = root.appendingPathComponent(path)
        try validate(target, inside: root)
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await writeNewAttachment(target, inside: root, expectedBinding: expectedBinding) { url in
            let staging = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
            defer { try? self.fm.removeItem(at: staging) }
            try self.fm.createDirectory(at: staging, withIntermediateDirectories: false)
            let names = try self.fm.contentsOfDirectory(atPath: directory.path)
            let originals = ["original.heic", "original.heif"].filter(names.contains)
            for name in ["cover.jpg", "paired.mov", "motion.mp4"] + originals {
                try Task.checkCancellation()
                let file = directory.appendingPathComponent(name)
                guard names.contains(name), try self.fileType(file) == .typeRegular,
                      (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) > 0 else {
                    throw VaultError(code: "INVALID_ATTACHMENT", message: "实况照片附件不完整，请重新选择。")
                }
                try self.fm.copyItem(at: file, to: staging.appendingPathComponent(name))
            }
            try self.fm.moveItem(at: staging, to: url)
        }
        return importedAttachment(path: path + "/cover.jpg", notePath: notePath)
    }

    private func writeNewAttachment(_ target: URL, inside root: URL, expectedBinding: UUID, _ write: (URL) throws -> Void) async throws {
        let coordinator = NSFileCoordinator()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try requireBinding(expectedBinding)
            try coordinateWrite(target, inside: root, coordinator: coordinator) { url in
                try Task.checkCancellation()
                guard !self.fm.fileExists(atPath: url.path) else { throw VaultError(code: "FILE_EXISTS", message: "附件文件已存在。") }
                try write(url)
            }
        } onCancel: { coordinator.cancel() }
    }

    /// Roll back a newly created attachment when its picker request was cancelled before inserting the link.
    public func discardUnattachedImport(_ imported: ImportedAttachment, expectedBinding: UUID) throws {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        let url = try attachmentURL(imported.relativePath, root: root)
        let target = Self.isLivePhotoCover(imported.relativePath) ? url.deletingLastPathComponent() : url
        try coordinateWrite(target, inside: root, options: .forDeleting) { try self.fm.removeItem(at: $0) }
    }

    public static func isLivePhotoCover(_ path: String) -> Bool { path.hasSuffix(".livephoto/cover.jpg") }

    public func livePhotoResourceURLs(target: String, sourcePath: String, wiki: Bool, expectedBinding: UUID) throws -> [URL] {
        try requireBinding(expectedBinding)
        let (root, _) = try active()
        guard let path = try imageAttachmentPath(target, sourcePath: sourcePath, wiki: wiki, root: root),
              Self.isLivePhotoCover(path) else { throw VaultError(code: "INVALID_ATTACHMENT", message: "找不到实况照片。") }
        let folder = root.appendingPathComponent(path).deletingLastPathComponent()
        return try coordinateRead(folder, inside: root) { directory in
            let names = try self.fm.contentsOfDirectory(atPath: directory.path)
            // JPEG originals double as the cover. Other originals retain their format and pairing metadata.
            let photo = Self.liveStillName(in: names)
            let urls = [photo, "paired.mov"].map { directory.appendingPathComponent($0) }
            for url in urls {
                try self.validate(url, inside: root)
                try self.requireReadableAttachment(url)
            }
            return urls
        }
    }

    private func attachmentDestination(noteID: String?, requestedPath: String?, expectedBinding: UUID) async throws -> (URL, String) {
        try requireBinding(expectedBinding)
        if noteID != nil, let task = sourceIndexTask {
            await indexingCheckpoint?("waiting")
            await task.value
            try requireBinding(expectedBinding)
            if let indexFailure { throw indexFailure }
        }
        try recoverRename()
        invalidateSnapshot()
        let (root, _) = try active()
        var notePath = compatible ? "new.md" : "notes/new.md"
        if let noteID {
            let id = try canonicalID(noteID)
            let snapshot = try scan()
            guard !snapshot.duplicateIDs.contains(id) else {
                throw VaultError(code: "DUPLICATE_ID", message: "笔记 ID 重复，无法确定图片引用位置。")
            }
            guard snapshot.coverage.complete else {
                throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库包含待下载、冲突或格式异常文件，暂时无法确定图片引用位置。", retryable: true)
            }
            if let note = snapshot.notes.first(where: { $0.note.id == id })?.note {
                guard note.deletedAt == nil else { throw VaultError(code: "NOTE_DELETED", message: "此笔记已删除，无法导入图片。") }
                notePath = note.relativePath
            } else {
                notePath = try newNotePath(requestedPath, id: id, root: root)
            }
        }
        return (root, notePath)
    }

    private func importedAttachment(path: String, notePath: String) -> ImportedAttachment {
        let directoryDepth = notePath.split(separator: "/").count - 1
        return ImportedAttachment(relativePath: path, markdownPath: String(repeating: "../", count: directoryDepth) + path,
                                  notePath: notePath)
    }

    private struct ResolvedLink: Encodable { let kind: String; let id: String?; let path: String }

    private func decodedLinkTarget(_ target: String, wiki: Bool) -> String? {
        let raw = String(target.split(separator: "#", omittingEmptySubsequences: false).first ?? "")
        guard let decoded = wiki ? raw : raw.removingPercentEncoding, !decoded.isEmpty,
              !decoded.contains("\\"), !decoded.contains(":"), !decoded.unicodeScalars.contains(where: { $0.value < 32 }) else { return nil }
        return decoded
    }

    private func resolveLink(_ target: String, sourcePath: String, wiki: Bool) throws -> ResolvedLink {
        let (root, _) = try active()
        let snapshot = try scan()
        guard snapshot.coverage.complete else { throw VaultError(code: "SCAN_INCOMPLETE", message: "笔记库尚未完整读取，无法安全解析链接。") }
        let raw = String(target.split(separator: "#", omittingEmptySubsequences: false).first ?? "")
        guard decodedLinkTarget(target, wiki: wiki) != nil else {
            throw VaultError(code: "LINK_NOT_FOUND", message: "链接路径无效。")
        }
        var paths = snapshot.notes.map { $0.note.relativePath }
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                try validate(url, inside: root)
                if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "dng"].contains(url.pathExtension.lowercased()), try fileType(url) == .typeRegular {
                    paths.append(relative(url, root: root))
                }
            }
        }
        let matches = noteLinkCandidates(raw, sourcePath: sourcePath, paths: paths, wiki: wiki)
        guard matches.count == 1 else { throw VaultError(code: matches.isEmpty ? "LINK_NOT_FOUND" : "AMBIGUOUS_LINK", message: matches.isEmpty ? "找不到链接目标。" : "链接匹配多份文件，请使用完整路径。") }
        let note = snapshot.notes.first { $0.note.relativePath == matches[0] }?.note
        return ResolvedLink(kind: note == nil ? "image" : "note", id: note?.id, path: matches[0])
    }

    var identityURL: URL { localDataURL.appendingPathComponent("identities-\(localScope!).json") }

    private func persistIdentities(_ values: [FileIdentity]) throws {
        if values.map({ "\($0.id):\($0.path):\($0.hash)" }) != identities.map({ "\($0.id):\($0.path):\($0.hash)" }) {
            try encode(values).write(to: identityURL, options: .atomic)
        }
        identities = values
    }

    private func readSource(_ url: URL) throws -> Data {
        guard try availability(of: url) != .pending else { throw VaultError(code: "FILE_PENDING", message: "文件尚未下载。", retryable: true) }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 8 * 1024 * 1024 else { throw VaultError(code: "NOTE_TOO_LARGE", message: "M1 单条 Markdown 最大支持 8 MiB。") }
        sourceReadCount += 1
        return try Data(contentsOf: url)
    }

    private enum FileAvailability { case local, downloaded, pending }

    private nonisolated func availability(of url: URL) throws -> FileAvailability {
        guard try url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem == true else { return .local }
        if try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus == .current { return .downloaded }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        return .pending
    }

    private func requireNoConflict(_ url: URL) throws {
        guard (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).isEmpty else {
            throw VaultError(code: "SOURCE_CONFLICT", message: "文件存在未解决的 iCloud 版本冲突，原版本均已保留。")
        }
    }

    private nonisolated func fileType(_ url: URL) throws -> FileAttributeType? {
        var value = stat()
        guard lstat(url.path, &value) == 0 else {
            if errno == ENOENT { throw CocoaError(.fileReadNoSuchFile) }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        switch value.st_mode & S_IFMT {
        case S_IFREG: return .typeRegular
        case S_IFDIR: return .typeDirectory
        case S_IFLNK: return .typeSymbolicLink
        default: return .typeUnknown
        }
    }

    private nonisolated func isInside(_ candidate: URL, _ root: URL) -> Bool {
        candidate.path == root.path || candidate.path.hasPrefix(root.path + "/")
    }

    private func relative(_ url: URL, root: URL) -> String {
        // File coordination may return /private/var while the selected URL uses /var.
        String(url.standardizedFileURL.path.dropFirst(root.path.count + 1))
    }

    private nonisolated func validate(_ url: URL, inside root: URL) throws {
        let candidate = url.standardizedFileURL
        let resolved = realpath(root.path, nil)
        defer { free(resolved) }
        guard isInside(candidate, root), try fileType(root) == .typeDirectory,
              let resolved, URL(fileURLWithPath: String(cString: resolved)).standardizedFileURL.path == root.path else {
            throw VaultError(code: "PATH_NOT_ALLOWED", message: "文件路径超出授权目录或授权目录已改变。")
        }
        var current = root
        let suffix = candidate.pathComponents.dropFirst(root.pathComponents.count)
        for part in suffix {
            current.appendPathComponent(part)
            do {
                if try fileType(current) == .typeSymbolicLink {
                    throw VaultError(code: "SYMLINK_NOT_ALLOWED", message: "笔记库不允许符号链接。")
                }
            } catch let error as VaultError { throw error }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { break }
        }
    }

    private nonisolated func coordinateRead<T>(_ url: URL, inside root: URL, _ body: (URL) throws -> T) throws -> T {
        try validate(url, inside: root)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            result = Result { try self.validate(coordinated, inside: root); return try body(coordinated) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw VaultError(code: "COORDINATION_FAILED", message: "未能获得文件读取权限。", retryable: true) }
        return try result.get()
    }

    private func coordinateWrite<T>(_ url: URL, inside root: URL, options: NSFileCoordinator.WritingOptions = .forReplacing,
                                    coordinator: NSFileCoordinator = NSFileCoordinator(), _ body: (URL) throws -> T) throws -> T {
        try validate(url, inside: root)
        var coordinationError: NSError?
        var result: Result<T, Error>?
        coordinator.coordinate(writingItemAt: url, options: options, error: &coordinationError) { coordinated in
            result = Result { try self.validate(coordinated, inside: root); return try body(coordinated) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw VaultError(code: "COORDINATION_FAILED", message: "未能获得文件写入权限。", retryable: true) }
        return try result.get()
    }
}
