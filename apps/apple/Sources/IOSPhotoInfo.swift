import MapKit
import MemoCardCore
import SwiftUI

/// A note link needs its original context. Quick capture already has a vault-relative path.
enum IOSPhotoSource: Hashable {
    case link(target: String, path: String, wiki: Bool)
    case attachment(String)

    init(markdown: String, path: String) {
        let link = MarkdownTarget.link(markdown)
        self = .link(target: link.target, path: path, wiki: link.wiki)
    }

    func resolve(in vault: IOSVault) async throws -> String {
        let relativePath: String
        switch self {
        case .attachment(let path): relativePath = path
        case .link(let target, let path, let wiki):
            guard let resolved = try await vault.core.noteImagePath(target: target, sourcePath: path, wiki: wiki,
                                                                    expectedBinding: vault.binding) else {
                throw VaultError(code: "FILE_MISSING", message: "找不到这张照片，文件可能已移动。", retryable: true)
            }
            relativePath = resolved
        }
        try Task.checkCancellation()
        return relativePath
    }
}

struct IOSPhotoInfoPanel: View {
    let source: IOSPhotoSource
    let vault: IOSVault
    let thumbnail: UIImage?
    let theme: IOSAppearance
    @State private var path = ""
    @State private var info: PhotoInfo?
    @State private var error: String?
    @State private var attempt = 0

    private var coordinate: CLLocationCoordinate2D? {
        guard let latitude = info?.latitude, let longitude = info?.longitude else { return nil }
        let point = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(point) ? point : nil
    }

    var body: some View {
        let coordinate = self.coordinate
        IOSGroupedSheet(appearance: theme, title: "照片信息", detents: [coordinate == nil ? .medium : .height(560), .large]) {
            IOSForm {
                if let info {
                    PhotoDetails(info: info, retry: retry)
                    if let coordinate {
                        PhotoLocation(place: info.place, coordinate: coordinate, thumbnail: thumbnail)
                    } else if let place = info.place {
                        IOSFormSection { Text(place).iosFormRow() }
                    }
                    IOSPhotoRecoveryActions(vault: vault, path: path, info: info, reload: retry)
                } else {
                    IOSFormSection {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error ?? "正在读取照片信息…").foregroundStyle(theme.secondaryText)
                            if error != nil { Button("重试", action: retry).frame(minHeight: 44) }
                        }.iosFormRow(verticalPadding: 12)
                    }
                }
            }
            .foregroundStyle(theme.primaryText)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("photo-info-panel")
        }
        .task(id: attempt) {
            do {
                let relativePath = try await source.resolve(in: vault)
                let result = try await vault.core.photoInfo(relativePath: relativePath, expectedBinding: vault.binding)
                if !Task.isCancelled { path = relativePath; info = result }
            } catch {
                guard !Task.isCancelled else { return }
                switch (error as? VaultError)?.code {
                case "FILE_PENDING": self.error = "原片尚未下载，请在下载完成后重试。"
                case "FILE_MISSING", "LINK_NOT_FOUND": self.error = "找不到这张照片，文件可能已移动。"
                case "UNAUTHORIZED": self.error = "笔记库授权已变化，请重新打开照片。"
                case "NO_PERMISSION", "SYMLINK_NOT_ALLOWED", "PATH_NOT_ALLOWED": self.error = "没有权限读取这张照片。"
                default: self.error = "无法读取照片信息，请重试。"
                }
            }
        }
    }

    private func retry() {
        info = nil
        error = nil
        attempt += 1
    }
}

enum IOSPhotoFormat {
    static func date(_ value: String?, precise: Bool = false) -> String? {
        guard let value else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = format.date(from: value), format.string(from: date) == value else { return nil }
        format.locale = Locale(identifier: "zh_CN")
        format.dateFormat = precise ? "yyyy年M月d日 HH:mm:ss" : "yyyy年M月d日 EEEE HH:mm"
        return format.string(from: date)
    }

    static func decimal(_ value: Double, _ digits: Int = 2) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...digits)))
    }

    static func shutter(_ seconds: Double) -> String {
        let reciprocal = (1 / seconds).rounded()
        return seconds <= 0.5 && abs(reciprocal * seconds - 1) < 0.02
            ? "1/" + decimal(reciprocal) + " s" : decimal(seconds, 4) + " s"
    }
}

private struct PhotoDetails: View {
    @Environment(\.iosAppearance) private var theme
    let info: PhotoInfo
    let retry: () -> Void
    @State private var showLens = false

    private var camera: String {
        if let make = info.make?.split(separator: " ").first, let model = info.model,
           model.lowercased().hasPrefix(make.lowercased()) { return model }
        return [info.make, info.model].compactMap { $0 }.joined(separator: " ")
    }

    private var equivalent: String? { info.equivalent.map { IOSPhotoFormat.decimal($0) + " mm" } }
    private var aperture: String? { info.aperture.map { "ƒ" + IOSPhotoFormat.decimal($0) } }

    private var exposure: [String] {
        let shutter = info.seconds.map(IOSPhotoFormat.shutter)
        return [info.iso.map { "ISO " + IOSPhotoFormat.decimal($0) }, equivalent,
                info.compensation.map { IOSPhotoFormat.decimal($0, 1) + " ev" }, aperture, shutter].compactMap { $0 }
    }

    private func size(_ bytes: Int) -> String {
        let divisor = bytes >= 1_000_000 ? 1_000_000 : bytes >= 1000 ? 1000 : 1
        return IOSPhotoFormat.decimal(Double(bytes) / Double(divisor), 1) + (divisor == 1 ? " B" : divisor == 1000 ? " KB" : " MB")
    }

    private var file: String {
        var parts = [String]()
        if let width = info.width, let height = info.height {
            let mp = Double(width * height) / 1_000_000
            if mp >= 0.01 { parts.append(IOSPhotoFormat.decimal(mp, mp < 1 ? 2 : 0) + " MP") }
            parts.append("\(width) × \(height)")
        }
        if let bytes = info.byteCount { parts.append((info.live ? "静态 " : "") + size(bytes)) }
        return parts.joined(separator: " · ")
    }

    private var lens: String? {
        if let model = info.lens {
            let specs = [equivalent, aperture].compactMap { $0 }.joined(separator: " ")
            return specs.isEmpty ? model : model + " — " + specs
        }
        return !camera.isEmpty || !exposure.isEmpty || info.focalLength != nil ? "无镜头信息" : nil
    }

    @ViewBuilder private var badges: some View {
        if let format = info.format {
            Text(format).font(.caption).foregroundStyle(theme.secondaryText)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(theme.control, in: Capsule())
        }
        if info.live { Image(systemName: "livephoto").accessibilityLabel("实况") }
    }

    var body: some View {
        let time = IOSPhotoFormat.date(info.capturedAt)
        let parameters = exposure
        let hasIdentity = time != nil || info.filename != nil
        IOSFormSection {
            if hasIdentity {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        if let time {
                            Text(time).accessibilityValue([info.capturedAt, info.offset].compactMap { $0 }.joined(separator: " "))
                        }
                        if let name = info.filename {
                            Text(name).foregroundStyle(time == nil ? theme.primaryText : theme.secondaryText)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if camera.isEmpty { badges }
                }.iosFormRow(verticalPadding: 12)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("photo-info-identity")
                IOSGroupedDivider()
            }
            if !camera.isEmpty || (!hasIdentity && (info.format != nil || info.live)) {
                HStack {
                    if !camera.isEmpty { Text(camera).frame(maxWidth: .infinity, alignment: .leading) }
                    badges
                }.iosFormRow()
                IOSGroupedDivider()
            }
            VStack(alignment: .leading, spacing: 3) {
                if let lens {
                    if let actual = info.focalLength {
                        DisclosureGroup(isExpanded: $showLens) {
                            Text("实际焦距 " + IOSPhotoFormat.decimal(actual, 3) + " mm").frame(maxWidth: .infinity, alignment: .leading)
                        } label: { Text(lens) }.tint(theme.secondaryIcon)
                    } else { Text(lens) }
                }
                if !file.isEmpty { Text(file) }
                if let bytes = info.pairedByteCount { Text("配对 MOV " + size(bytes)) }
                if let issue = info.issue {
                    Text(issue == "unsupported" ? "暂不支持读取此原片的拍摄信息。" : "原片信息不完整，部分内容无法读取。")
                    if issue == "unreadable" { Button("重试", action: retry).frame(minHeight: 44) }
                } else if time == nil, lens == nil, info.latitude == nil, info.place == nil {
                    Text("这张照片没有可读取的拍摄信息。")
                }
            }.font(.subheadline).foregroundStyle(theme.secondaryText).iosFormRow(verticalPadding: 12)
            if !parameters.isEmpty {
                IOSGroupedDivider()
                ViewThatFits(in: .horizontal) {
                    parameterRow(parameters)
                    VStack(spacing: 8) {
                        parameterRow(Array(parameters.prefix(3)))
                        if parameters.count > 3 { parameterRow(Array(parameters.dropFirst(3))) }
                    }
                    VStack(alignment: .leading) {
                        ForEach(parameters, id: \.self) { Text($0) }
                    }
                }
                .font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryText)
                .iosFormRow()
            }
        }
    }

    private func parameterRow(_ values: [String]) -> some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.self) { value in
                if value != values.first { Spacer(minLength: 0); Divider(); Spacer(minLength: 0) }
                Text(value).fixedSize()
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

private struct PhotoLocation: View {
    @Environment(\.iosAppearance) private var theme
    let place: String?
    let coordinate: CLLocationCoordinate2D
    let thumbnail: UIImage?
    @State private var resolvedPlace: String?
    @State private var openFailed = false

    private var coordinates: String {
        String(format: "%.6f, %.6f", coordinate.latitude, coordinate.longitude)
    }

    private var location: CLLocation {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var body: some View {
        let title = place ?? resolvedPlace ?? coordinates
        IOSFormSection {
            Button(action: openMap) {
                VStack(spacing: 0) {
                    Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 750, longitudinalMeters: 750)),
                        interactionModes: []) {
                        if let thumbnail {
                            Annotation("拍摄地点", coordinate: coordinate) {
                                Image(uiImage: thumbnail).resizable().scaledToFill().frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white, lineWidth: 3)).shadow(radius: 3)
                            }.annotationTitles(.hidden)
                        } else { Marker("拍摄地点", coordinate: coordinate) }
                    }
                    .frame(height: 160)
                    HStack(spacing: 6) {
                        Text(verbatim: title).lineLimit(2)
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold))
                    }
                    .foregroundStyle(theme.tint)
                    .iosFormRow()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityHint("在地图中查看拍摄地点")
            .accessibilityIdentifier("photo-info-map")
            .contextMenu {
                Button {
                    UIPasteboard.general.string = coordinates
                } label: {
                    Label("复制坐标", systemImage: "doc.on.doc")
                    Text(verbatim: coordinates)
                }
            }
        }
        .task {
            guard place == nil, resolvedPlace == nil else { return }
            let name = try? await lookupPlace()
            if !Task.isCancelled { resolvedPlace = name }
        }
        .alert("无法打开地图", isPresented: $openFailed) {
            Button("复制坐标") { UIPasteboard.general.string = coordinates }
            Button("取消", role: .cancel) {}
        } message: { Text(verbatim: coordinates) }
    }

    private func lookupPlace() async throws -> String? {
        if #available(iOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location),
                  let item = try await request.mapItems.first else { return nil }
            return item.name ?? item.address?.shortAddress ?? item.addressRepresentations?.cityName
        }
        let result = try await CLGeocoder().reverseGeocodeLocation(location).first
        return result?.areasOfInterest?.first ?? result?.name ?? result?.thoroughfare ?? result?.locality
    }

    private func openMap() {
        // Reverse geocoding can snap to a nearby address. Keep the pin on the photo's coordinates.
        let item: MKMapItem
        if #available(iOS 26, *) {
            item = MKMapItem(location: location, address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        item.name = place ?? resolvedPlace ?? "拍摄地点"
        openFailed = !item.openInMaps(launchOptions: nil)
    }
}
