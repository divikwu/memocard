import AVFoundation
import ImageIO
import MemoCardCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum IOSLivePhotoError: LocalizedError {
    case unavailable
    var errorDescription: String? { "无法读取实况照片的照片或视频，请确认已下载后重试。" }
}

enum IOSLivePhotoImport {
    static func prepare(_ livePhoto: PHLivePhoto) async throws -> URL {
        let resources = PHAssetResource.assetResources(for: livePhoto)
        let pair: (PHAssetResource, PHAssetResource)
        if let photo = resources.first(where: { $0.type == .fullSizePhoto }),
           let movie = resources.first(where: { $0.type == .fullSizePairedVideo }) {
            pair = (photo, movie)
        } else if let photo = resources.first(where: { $0.type == .photo }),
                  let movie = resources.first(where: { $0.type == .pairedVideo }) {
            pair = (photo, movie)
        } else { throw IOSLivePhotoError.unavailable }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let type = UTType(pair.0.uniformTypeIdentifier)
            let cover = directory.appendingPathComponent("cover.jpg")
            let photo: URL
            switch type {
            case .jpeg: photo = cover
            case .heic: photo = directory.appendingPathComponent("original.heic")
            case .heif: photo = directory.appendingPathComponent("original.heif")
            default: throw IOSLivePhotoError.unavailable
            }
            let movie = directory.appendingPathComponent("paired.mov")
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            let manager = PHAssetResourceManager.default()
            try await manager.writeData(for: pair.0, toFile: photo, options: options)
            try Task.checkCancellation()
            try await manager.writeData(for: pair.1, toFile: movie, options: options)
            try Task.checkCancellation()
            if photo != cover {
                let settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3072]
                guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil),
                      let frame = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), settings as CFDictionary),
                      let output = CGImageDestinationCreateWithURL(cover as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
                else { throw IOSLivePhotoError.unavailable }
                CGImageDestinationAddImage(output, frame, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
                guard CGImageDestinationFinalize(output) else { throw IOSLivePhotoError.unavailable }
            }

            // Keep the original pair for PhotoKit and make a separate H.264 rendition for browsers.
            guard let export = AVAssetExportSession(asset: AVURLAsset(url: movie), presetName: AVAssetExportPreset1280x720)
            else { throw IOSLivePhotoError.unavailable }
            export.outputURL = directory.appendingPathComponent("motion.mp4")
            export.outputFileType = .mp4
            export.shouldOptimizeForNetworkUse = true
            try Task.checkCancellation()
            await withTaskCancellationHandler {
                await export.export()
            } onCancel: { export.cancelExport() }
            guard export.status == .completed else { throw export.error ?? IOSLivePhotoError.unavailable }
            return directory
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}

extension EnvironmentValues {
    @Entry var isCurrentPhotoPage = true
    @Entry var livePhotoPlaybackAllowed = true
}

struct IOSLivePhotoPlayback: View {
    let vault: IOSVault
    let target, source: String
    let wiki: Bool
    let preview: UIImage
    let fill: Bool
    let revision: Int
    var open: (() -> Void)?
    var onDisplayPhoto: ((UIImageView) -> Void)?
    @State private var resources: [URL] = []
    @State private var failed = false
    @State private var attempt = 0
    @State private var zoomed = false
    @State private var inViewport = false

    private var photoBounds: some View {
        Color.clear.aspectRatio(preview.size, contentMode: .fit)
            .frame(maxWidth: fill ? .infinity : nil)
    }

    var body: some View {
        NativeLivePhoto(resources: failed ? [] : resources, preview: preview, fill: fill, inViewport: inViewport,
                        open: open, onDisplayPhoto: onDisplayPhoto) { scale in
            if zoomed != (scale > 1) { zoomed = scale > 1 }
        } failure: {
            failed = true
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { geometry in
            guard fill, let viewport = geometry.bounds(of: .scrollView(axis: .vertical)) else { return true }
            return viewport.intersects(CGRect(origin: .zero, size: geometry.size))
        } action: { inViewport = $0 }
        .overlay {
            photoBounds.allowsHitTesting(false).overlay(alignment: .topLeading) {
                if failed {
                    Button("重试实况播放") { attempt += 1 }
                        .buttonStyle(.borderedProminent).padding(8)
                } else if !zoomed {
                    IOSPhotoBadge {
                        HStack(spacing: 4) {
                            Image(systemName: "livephoto").imageScale(.large)
                            Text("实况")
                        }
                    }
                    .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
        }
        .task(id: [revision, attempt]) {
            do {
                let urls = try await vault.core.livePhotoResourceURLs(target: target, sourcePath: source, wiki: wiki, expectedBinding: vault.binding)
                guard !Task.isCancelled else { return }
                failed = false
                resources = urls
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct NativeLivePhoto: UIViewRepresentable {
    let resources: [URL]
    let preview: UIImage
    let fill: Bool
    let inViewport: Bool
    @Environment(\.isCurrentPhotoPage) private var isCurrent
    @Environment(\.livePhotoPlaybackAllowed) private var playbackAllowed
    let open: (() -> Void)?
    let onDisplayPhoto: ((UIImageView) -> Void)?
    let zoomScaleChanged: (CGFloat) -> Void
    let failure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView {
        let coordinator = context.coordinator
        let view = coordinator.player
        let container: UIView
        let photo: UIImageView
        if fill {
            let pinch = IOSInlinePinchImage.PinchView()
            container = pinch
            photo = pinch.photo
        } else {
            let scroll = IOSZoomableNoteImage.PhotoScrollView()
            scroll.onZoomScaleChange = zoomScaleChanged
            container = scroll
            photo = scroll.photo
        }
        photo.isUserInteractionEnabled = true
        photo.addSubview(view)
        view.frame = photo.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isHidden = true
        view.delegate = coordinator
        view.isAccessibilityElement = false
        photo.isAccessibilityElement = true
        photo.accessibilityIdentifier = "live-photo-player"
        photo.accessibilityLabel = "实况照片"
        photo.accessibilityHint = "长按打开图片操作，双指缩放"
        photo.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "播放实况") { [weak view] _ in
            guard let view, view.livePhoto != nil else { return false }
            view.startPlayback(with: .full)
            return true
        }]
        view.playbackGestureRecognizer.isEnabled = false
        view.isMuted = true
        if fill {
            let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tapped))
            photo.addGestureRecognizer(tap)
        }
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        let coordinator = context.coordinator
        let view = coordinator.player
        guard let photo = view.superview as? UIImageView else { return }
        if photo.image !== preview {
            photo.image = preview
            container.setNeedsLayout()
        }
        onDisplayPhoto?(photo)
        view.contentMode = fill ? .scaleAspectFill : .scaleAspectFit
        coordinator.open = open
        // The detail pager follows full-screen swipes. Returning to it isn't another page visit.
        if !isCurrent { coordinator.played = false }
        else if fill && !playbackAllowed { coordinator.played = true }
        coordinator.active = isCurrent && playbackAllowed && inViewport
        guard coordinator.resources != resources else {
            coordinator.playIfNeeded()
            return
        }
        coordinator.cancel()
        view.livePhoto = nil
        view.isHidden = true
        photo.accessibilityValue = nil
        guard !resources.isEmpty else { return }
        coordinator.resources = resources
        coordinator.request = PHLivePhoto.request(withResourceFileURLs: resources, placeholderImage: preview,
            targetSize: .zero, contentMode: fill ? .aspectFill : .aspectFit) { [weak photo, weak view] livePhoto, info in
                guard coordinator.resources == resources, info[PHLivePhotoInfoCancelledKey] as? Bool != true else { return }
                guard info[PHLivePhotoInfoIsDegradedKey] as? Bool != true else { return }
                if let livePhoto {
                    view?.livePhoto = livePhoto
                    view?.isHidden = false
                    photo?.accessibilityValue = "可播放"
                    coordinator.playIfNeeded()
                } else { failure() }
            }
    }

    static func dismantleUIView(_ container: UIView, coordinator: Coordinator) {
        coordinator.cancel()
        coordinator.player.stopPlayback()
        (container as? IOSInlinePinchImage.PinchView)?.restore()
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        let player = PHLivePhotoView()
        var resources: [URL] = []
        var request = PHLivePhotoRequestIDInvalid
        var open: (() -> Void)?
        var played = false
        var active = false {
            didSet { if oldValue && !active { player.stopPlayback() } }
        }
        @objc func tapped() { open?() }
        func playIfNeeded() {
            guard active, !played, player.livePhoto != nil else { return }
            played = true
            player.startPlayback(with: .full)
        }
        func cancel() {
            resources = []
            if request != PHLivePhotoRequestIDInvalid { PHLivePhoto.cancelRequest(withRequestID: request) }
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            livePhotoView.superview?.accessibilityValue = "播放中"
        }
        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            livePhotoView.superview?.accessibilityValue = "播放结束"
        }
    }
}
