import CryptoKit
import MemoCardCore
import PhotosUI
import SwiftUI

// This device's Photos identifiers are hints only. Never put them in the shared vault.
enum IOSPhotoLink {
    private static func key(_ root: URL, _ path: String) -> String {
        let value = root.standardizedFileURL.appendingPathComponent(path).path.precomposedStringWithCanonicalMapping
        return "photo-source-" + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func remember(_ item: PhotosPickerItem, root: URL, path: String) {
        if let id = item.itemIdentifier { UserDefaults.standard.set(id, forKey: key(root, path)) }
    }

    static func identifier(root: URL, path: String) -> String? {
        UserDefaults.standard.string(forKey: key(root, path))
    }
}

private struct SelectedOriginal: Transferable {
    let photo: PhotoOriginal

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            let photo = try PhotoOriginal(url: file.file, filename: file.file.lastPathComponent)
            return SelectedOriginal(photo: photo)
        }
    }
}

/// Keep the review list bounded, but never let early weak matches crowd out a
/// later strong match. A local identifier is a hint, not proof of identity.
struct IOSPhotoCandidates {
    private(set) var ids = [String]()
    private var priorityCount = 0
    private let limit = 5

    mutating func consider(_ id: String, linked: Bool, match: @autoclosure () -> PhotoMatch?) {
        if linked {
            ids.insert(id, at: 0)
            priorityCount += 1
        } else {
            guard priorityCount < limit, let result = match() else { return }
            if result == .strong {
                ids.insert(id, at: priorityCount)
                priorityCount += 1
            } else if ids.count < limit { ids.append(id) }
        }
        if ids.count > limit { ids.removeLast() }
    }
}

struct IOSRecoveryEntry: Identifiable {
    let target: PhotoRecoveryTarget
    var id: String { target.path }
    var candidates = IOSPhotoCandidates()
    var original: PhotoOriginal?
    var ready = false
    var noChanges = false
    var change: PhotoRecoveryChange?
    var issue: String?
    var saved: Bool { change != nil }
    var missing: Bool { !saved && candidates.ids.isEmpty && original == nil }
    var changes: PhotoFields? {
        change?.added ?? original.map { target.changes(from: $0, includeLocation: false) }
    }
}

struct IOSRecoveryScan {
    var entries = [IOSRecoveryEntry]()
    var skippedFiles = 0
    var skippedAssets = 0
    var limited = false
}

// Keep synchronous thumbnail requests, disk reads and matching off the main actor.
// Full-size resources are only requested for matches or an explicit selection.
actor IOSPhotoLibraryReader {
    private let unavailable = VaultError(code: "PHOTO_UNAVAILABLE", message: "无法读取原图，请确认照片已下载或重新选择。")

    func read(_ item: PhotosPickerItem) async throws -> PhotoOriginal {
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if let id = item.itemIdentifier, access == .authorized || access == .limited,
           let original = try? await read(id) { return original }
        try Task.checkCancellation()
        guard let choice = try await item.loadTransferable(type: SelectedOriginal.self) else { throw unavailable }
        return choice.photo
    }

    func read(_ identifier: String) async throws -> PhotoOriginal {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { throw unavailable }
        let resources = PHAssetResource.assetResources(for: asset)
        guard let resource = resources.first(where: { $0.type == .photo }) ?? resources.first(where: { $0.type == .fullSizePhoto })
        else { throw unavailable }
        let ext = (resource.originalFilename as NSString).pathExtension
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        defer { try? FileManager.default.removeItem(at: temp) }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: resource, toFile: temp, options: options)
        try Task.checkCancellation()
        return try PhotoOriginal(url: temp, filename: resource.originalFilename, creationDate: asset.creationDate,
                                 latitude: asset.location?.coordinate.latitude, longitude: asset.location?.coordinate.longitude)
    }

    func scan(core: VaultStore, root: URL, binding: UUID,
              progress: @MainActor @Sendable (String) -> Void) async throws -> IOSRecoveryScan {
        var scan = IOSRecoveryScan()
        let paths = try await core.photoRecoveryPaths(expectedBinding: binding)
        var linked = [Int: String]()
        for (index, path) in paths.enumerated() {
            try Task.checkCancellation()
            if index % 10 == 0 { await progress("检查笔记库照片 \(index + 1) / \(paths.count)") }
            do {
                guard let target = try await core.photoRecoveryTarget(path, expectedBinding: binding, missingOnly: true) else { continue }
                linked[scan.entries.count] = IOSPhotoLink.identifier(root: root, path: path)
                scan.entries.append(IOSRecoveryEntry(target: target))
            } catch let error as VaultError where ["UNAUTHORIZED", "VAULT_CHANGED"].contains(error.code) {
                throw error
            } catch { scan.skippedFiles += 1 }
        }
        try Task.checkCancellation()
        guard !scan.entries.isEmpty else { return scan }
        let permission = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        scan.limited = permission == .limited
        guard permission == .authorized || scan.limited else {
            throw VaultError(code: "PHOTO_ACCESS", message: "没有相册读取权限。可在系统设置中允许访问，或在照片信息中单张选择原图。")
        }
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isSynchronous = true
        options.isNetworkAccessAllowed = false
        for index in 0..<assets.count {
            try Task.checkCancellation()
            if index % 25 == 0 { await progress("比对相册缩略图 \(index + 1) / \(assets.count)") }
            autoreleasepool {
                let asset = assets.object(at: index)
                let id = asset.localIdentifier
                let photo = thumbnail(asset, options: options)
                if photo == nil { scan.skippedAssets += 1 }
                for i in scan.entries.indices {
                    let image = scan.entries[i].target.image
                    scan.entries[i].candidates.consider(id, linked: linked[i] == id, match: photo.flatMap { image.match($0) })
                }
            }
        }
        for i in scan.entries.indices {
            try Task.checkCancellation()
            let entry = scan.entries[i]
            guard entry.candidates.ids.count == 1, let id = entry.candidates.ids.first else { continue }
            await progress("核对候选原图 \(i + 1) / \(scan.entries.count)")
            do {
                let original = try await read(id)
                guard let match = entry.target.match(original) else {
                    scan.entries[i].candidates = IOSPhotoCandidates()
                    continue
                }
                scan.entries[i].original = original
                let fields = entry.target.changes(from: original, includeLocation: false)
                scan.entries[i].ready = match == .strong && !fields.isEmpty
                if entry.target.changes(from: original, includeLocation: true).isEmpty {
                    scan.entries[i].noChanges = true
                }
            } catch { scan.entries[i].issue = "原图暂不可用，请重试" }
        }
        try Task.checkCancellation()
        return scan
    }

    private func thumbnail(_ asset: PHAsset, options: PHImageRequestOptions) -> PhotoFingerprint? {
        var result: PhotoFingerprint?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 144, height: 144),
                                               contentMode: .aspectFit, options: options) { image, _ in
            guard let image, image.size.width > 0, image.size.height > 0 else { return }
            let scale = 144 / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            if let cg = rendered.cgImage {
                result = PhotoFingerprint(cg, width: asset.pixelWidth, height: asset.pixelHeight)
            }
        }
        return result
    }
}
