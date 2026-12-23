import MemoCardCore
import PhotosUI
import SwiftUI

struct IOSPhotoRecoveryActions: View {
    let vault: IOSVault
    let path: String
    let info: PhotoInfo
    let reload: () -> Void
    @Environment(\.iosAppearance) private var theme
    @State private var selection: PhotosPickerItem?
    @State private var entry: IOSRecoveryEntry?
    @State private var error: String?
    @State private var removing = false
    @State private var confirmRemoval = false

    var body: some View {
        let showPicker = info.isMissingCoreCaptureInfo
        let hasSupplement = info.supplementHash != nil
        if info.supplementUnavailable == true {
            IOSFormSection {
                Text("暂时无法应用补全记录，当前仅显示附件信息。").iosFormRow()
                Button("重试", action: reload).buttonStyle(IOSFormActionStyle())
            }
        } else if showPicker || hasSupplement {
            IOSFormSection {
                if hasSupplement {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("已从系统相册补全")
                        if let name = info.originalFilename { Text("原文件名 " + name).foregroundStyle(theme.secondaryText) }
                    }.iosFormRow()
                    IOSGroupedDivider()
                }
                if showPicker {
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
                        Label {
                            Text("补全照片信息")
                        } icon: {
                            NativeSidebarIcon(symbol: "image-recovery", size: IOSGroupedList.iconSize)
                        }
                    }
                    .buttonStyle(IOSFormActionStyle())
                    .accessibilityIdentifier("photo-recovery-picker")
                    if hasSupplement { IOSGroupedDivider() }
                }
                if hasSupplement {
                    Button("撤销补全", role: .destructive) { confirmRemoval = true }.buttonStyle(IOSFormActionStyle())
                }
                if removing || (selection != nil && entry == nil) { ProgressView().iosFormRow() }
                if let error { Text(error).foregroundStyle(theme.errorText).iosFormRow() }
            }
            .disabled(removing)
            .task(id: selection) {
                guard selection != nil else { return }
                error = nil
                do {
                    guard let target = try await vault.core.photoRecoveryTarget(path, expectedBinding: vault.binding) else { return }
                    try Task.checkCancellation()
                    entry = IOSRecoveryEntry(target: target)
                } catch {
                    if !Task.isCancelled { self.error = error.localizedDescription; selection = nil }
                }
            }
            .sheet(item: $entry, onDismiss: { selection = nil }) { item in
                IOSRecoveryReview(vault: vault, entry: item, initial: selection) { _ in reload() }
            }
            .alert("撤销这张照片的全部补全信息？", isPresented: $confirmRemoval) {
                Button("取消", role: .cancel) {}
                Button("撤销补全", role: .destructive) {
                    guard let hash = info.supplementHash else { return }
                    removing = true
                    Task {
                        defer { removing = false }
                        do {
                            try await vault.core.removePhotoSupplement(path, hash: hash, expectedBinding: vault.binding)
                            reload()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            } message: { Text("同步后所有端都会移除补全记录。原照片和笔记保持不变。") }
        }
    }
}

private struct RecoveryThumbnail: View {
    let image: PhotoFingerprint
    var size: CGFloat = 56

    var body: some View {
        if let bytes = image.preview, let thumbnail = UIImage(data: bytes) {
            Image(uiImage: thumbnail).resizable().scaledToFit()
                .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
        }
    }
}

private extension PhotoFields {
    var summary: String {
        [IOSPhotoFormat.date(capturedAt), model ?? make, originalFilename].compactMap { $0 }.joined(separator: " · ")
    }

    var details: [String] {
        return [originalFilename, IOSPhotoFormat.date(capturedAt, precise: true), offset, make, model, lens,
                equivalent.map { "等效 " + IOSPhotoFormat.decimal($0, 3) + " mm" },
                focalLength.map { "实际焦距 " + IOSPhotoFormat.decimal($0, 3) + " mm" },
                iso.map { "ISO " + IOSPhotoFormat.decimal($0, 3) }, aperture.map { "ƒ" + IOSPhotoFormat.decimal($0, 3) },
                seconds.map(IOSPhotoFormat.shutter),
                compensation.map { IOSPhotoFormat.decimal($0, 3) + " ev" }].compactMap { $0 }
    }
}

private struct IOSRecoveryReview: View {
    let vault: IOSVault
    let entry: IOSRecoveryEntry
    var initial: PhotosPickerItem?
    let saved: (PhotoRecoveryChange) -> Void
    @Environment(\.iosAppearance) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var choice: PhotosPickerItem?
    @State private var index = 0
    @State private var photo: PhotoOriginal?
    @State private var location = false
    @State private var loading = false
    @State private var saving = false
    @State private var error: String?
    private struct Request: Equatable { let choice: PhotosPickerItem?; let index: Int }

    var body: some View {
        IOSGroupedSheet(appearance: theme, title: "补全照片信息") {
            IOSForm {
                IOSFormSection {
                    HStack {
                        VStack {
                            RecoveryThumbnail(image: entry.target.image, size: 112)
                            Text("笔记照片")
                        }
                        Spacer()
                        if let photo {
                            VStack {
                                RecoveryThumbnail(image: photo.image, size: 112)
                                Text("相册原图")
                            }
                        } else if loading { ProgressView("读取原图…") }
                    }.iosFormRow(verticalPadding: 16)
                    if entry.candidates.ids.count > 1 && choice == nil {
                        HStack {
                            Button("上一张") { index -= 1 }.disabled(index == 0)
                            Spacer()
                            Text("\(index + 1) / \(entry.candidates.ids.count)").foregroundStyle(theme.secondaryText)
                            Spacer()
                            Button("下一张") { index += 1 }.disabled(index + 1 == entry.candidates.ids.count)
                        }.iosFormRow()
                    }
                    IOSGroupedDivider()
                    PhotosPicker(selection: $choice, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
                        Text("从系统相册选择原图")
                    }.buttonStyle(IOSFormActionStyle())
                }
                if let error { Text(error).foregroundStyle(theme.errorText) }
                if let photo {
                    if entry.target.match(photo) == nil {
                        Text("两张照片不匹配，请重新选择原图。").foregroundStyle(theme.errorText)
                    } else { preview(photo) }
                }
            }
            .foregroundStyle(theme.primaryText)
            .task(id: Request(choice: choice, index: index)) { await load() }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
    }

    @ViewBuilder private func preview(_ photo: PhotoOriginal) -> some View {
        let fields = entry.target.changes(from: photo, includeLocation: true)
        if fields.isEmpty {
            Text("原图没有更多可补全的信息。").foregroundStyle(theme.secondaryText)
        } else {
            if entry.target.match(photo) == .review {
                Text("请仔细核对两张照片，确认是同一次拍摄。").foregroundStyle(theme.secondaryText)
            }
            IOSFormSection(heading: "将补全以下缺失信息") {
                if !fields.details.isEmpty { Text(fields.details.joined(separator: " · ")).iosFormRow(verticalPadding: 12) }
                if fields.hasLocation {
                    Toggle("同时补全拍摄位置", isOn: $location).iosFormRow()
                    if location {
                        VStack(alignment: .leading) {
                            if let place = fields.place { Text(place) }
                            if let lat = fields.latitude, let lon = fields.longitude { Text("\(lat, specifier: "%.5f"), \(lon, specifier: "%.5f")") }
                        }.foregroundStyle(theme.secondaryText).iosFormRow()
                    }
                }
                IOSGroupedDivider()
                Button(saving ? "正在保存…" : "确认补全") { save(photo) }
                    .buttonStyle(IOSFormActionStyle())
                    .disabled(entry.target.changes(from: photo, includeLocation: location).isEmpty || loading)
            }
            Text("只在笔记库中保存补全信息，所有端同步后可见。").font(.footnote).foregroundStyle(theme.secondaryText)
        }
    }

    private func load() async {
        error = nil
        location = false
        photo = nil
        loading = true
        do {
            let result: PhotoOriginal?
            let reader = IOSPhotoLibraryReader()
            if let item = choice ?? initial { result = try await reader.read(item) }
            else if let existing = entry.original { result = existing }
            else if entry.candidates.ids.indices.contains(index) { result = try await reader.read(entry.candidates.ids[index]) }
            else { result = nil }
            try Task.checkCancellation()
            photo = result
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "无法读取原图，请确认已下载或重新选择。"
        }
        loading = false
    }

    private func save(_ original: PhotoOriginal) {
        saving = true
        Task {
            defer { saving = false }
            do {
                let change = try await vault.core.recoverPhoto(entry.target, from: original, includeLocation: location)
                if let item = choice ?? initial { IOSPhotoLink.remember(item, root: vault.url, path: entry.id) }
                saved(change)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct IOSPhotoRecoveryBatch: View {
    let vault: IOSVault
    @Environment(\.iosAppearance) private var theme
    @State private var scan = IOSRecoveryScan()
    @State private var scanning = false
    @State private var finished = false
    @State private var progress = ""
    @State private var error: String?
    @State private var review: IOSRecoveryEntry?
    @State private var excluded = Set<String>()
    @State private var confirm = false
    @State private var confirmUndo = false
    @State private var writing = false

    private var selected: [Int] {
        scan.entries.indices.filter {
            let row = scan.entries[$0]
            return row.ready && !row.saved && !excluded.contains(row.id)
        }
    }

    var body: some View {
        IOSForm {
            if !finished {
                IOSFormSection(heading: "查找缺少拍摄信息的照片") {
                    Text("在本机比对笔记照片和允许访问的相册照片。只核对候选原图，可能需要从 iCloud 下载。确认后再保存，不修改照片和笔记。")
                        .foregroundStyle(theme.secondaryText).iosFormRow(verticalPadding: 12)
                    IOSGroupedDivider()
                    if scanning {
                        ProgressView(progress).iosFormRow()
                        Button("取消扫描") { scanning = false }.buttonStyle(IOSFormActionStyle())
                    } else {
                        Button("开始扫描") { scanning = true }.buttonStyle(IOSFormActionStyle())
                            .accessibilityIdentifier("photo-recovery-start")
                    }
                }
                if let error { Text(error).foregroundStyle(theme.errorText) }
            } else {
                results
            }
        }
        .foregroundStyle(theme.primaryText)
        .background(theme.background.ignoresSafeArea())
        .navigationTitle("补全历史照片信息")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(writing)
        .disabled(writing)
        .task(id: scanning) {
            guard scanning else { return }
            error = nil
            progress = "检查笔记库…"
            do {
                let reader = IOSPhotoLibraryReader()
                let result = try await reader.scan(core: vault.core, root: vault.url, binding: vault.binding) { message in
                    if !Task.isCancelled { progress = message }
                }
                try Task.checkCancellation()
                scan = result
                excluded.removeAll()
                finished = true
            } catch {
                if Task.isCancelled { return }
                self.error = error.localizedDescription
            }
            scanning = false
        }
        .sheet(item: $review) { row in
            IOSRecoveryReview(vault: vault, entry: row) { change in
                guard let i = scan.entries.firstIndex(where: { $0.id == row.id }) else { return }
                scan.entries[i].issue = nil
                scan.entries[i].change = change
                // After undo, the user must opt back in to the original suggestion.
                excluded.insert(row.id)
            }
        }
        .alert("补全所选 \(selected.count) 张照片？", isPresented: $confirm) {
            Button("取消", role: .cancel) {}
            Button("确认补全") { write(undo: false) }
        } message: { Text("只保存缺失字段，不含位置。补全结果随笔记库同步。") }
        .alert("撤销本次已保存的补全信息？", isPresented: $confirmUndo) {
            Button("取消", role: .cancel) {}
            Button("撤销", role: .destructive) { write(undo: true) }
        } message: { Text("保留补全前已有的信息，以及其他设备后续的修改。") }
    }

    @ViewBuilder private var results: some View {
        let saved = scan.entries.filter(\.saved).count
        let missing = scan.entries.filter(\.missing).count
        let unchanged = scan.entries.filter { !$0.saved && $0.noChanges }.count
        let waiting = scan.entries.count - saved - missing - unchanged
        IOSFormSection {
            VStack(alignment: .leading, spacing: 8) {
                if scan.entries.isEmpty {
                    Text(scan.skippedFiles == 0 ? "没有找到需要补全的照片" : "已读取的照片中没有需要补全的照片")
                } else {
                    Text("已补全 \(saved) · 待确认 \(waiting) · 未找到 \(missing)")
                    if unchanged > 0 { Text("\(unchanged) 张原图没有更多信息。") }
                }
                if scan.limited { Text("只比对了允许访问的照片。") }
                if scan.skippedFiles + scan.skippedAssets > 0 {
                    Text("未能读取 \(scan.skippedFiles) 张笔记照片、\(scan.skippedAssets) 张相册缩略图。可下载后重新扫描。")
                }
                if waiting > 0 { Text("仅预选匹配度高且唯一的原图。点开单张可核对信息、选择其他原图或单独补全位置。") }
            }.iosFormRow(verticalPadding: 12)
            if writing {
                ProgressView(progress).iosFormRow()
            } else {
                let selectionCount = selected.count
                if selectionCount > 0 {
                    IOSGroupedDivider()
                    Button("补全所选 \(selectionCount) 张") { confirm = true }.buttonStyle(IOSFormActionStyle())
                }
                IOSGroupedDivider()
                if saved > 0 {
                    Button("撤销本次补全", role: .destructive) { confirmUndo = true }.buttonStyle(IOSFormActionStyle())
                } else {
                    Button("重新扫描") { finished = false; scanning = true }.buttonStyle(IOSFormActionStyle())
                }
            }
        }
        if !scan.entries.isEmpty {
            IOSFormSection(heading: "扫描结果") {
                ForEach(scan.entries) { row in
                    if row.id != scan.entries.first?.id { IOSGroupedDivider() }
                    resultRow(row)
                }
            }
        }
    }

    private func resultRow(_ row: IOSRecoveryEntry) -> some View {
        HStack(spacing: 8) {
            if row.ready && !row.saved {
                Button {
                    if !excluded.insert(row.id).inserted { excluded.remove(row.id) }
                } label: {
                    Image(systemName: excluded.contains(row.id) ? "circle" : "checkmark.circle.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(excluded.contains(row.id) ? "选择" : "取消选择")
            }
            Button { review = row } label: {
                HStack {
                    RecoveryThumbnail(image: row.target.image)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.issue ?? status(row)).foregroundStyle(row.issue == nil ? theme.primaryText : theme.errorText)
                        let summary = row.changes?.summary ?? ""
                        Text(summary.isEmpty ? row.id : summary).lineLimit(2).truncationMode(.middle)
                            .font(.footnote).foregroundStyle(theme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    if !row.saved { Image(systemName: "chevron.forward").foregroundStyle(theme.secondaryIcon) }
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }.disabled(row.saved)
        }.iosFormRow()
    }

    private func status(_ row: IOSRecoveryEntry) -> String {
        if row.saved { return "已补全" }
        if row.missing { return "未找到原图，手动选择" }
        if row.noChanges { return "原图没有更多信息" }
        if row.ready { return "匹配度高" }
        if row.candidates.ids.count > 1 { return "多个候选，请核对" }
        return "请核对原图"
    }

    private func write(undo: Bool) {
        let indices = undo ? scan.entries.indices.filter { scan.entries[$0].saved } : selected
        writing = true
        Task {
            defer { writing = false }
            for (position, i) in indices.enumerated() {
                let row = scan.entries[i]
                progress = (undo ? "撤销中 " : "保存中 ") + "\(position + 1) / \(indices.count)"
                do {
                    if undo, let change = row.change {
                        try await vault.core.undoPhotoRecovery(change)
                        scan.entries[i].change = nil
                    } else if !undo, let photo = row.original {
                        let change = try await vault.core.recoverPhoto(row.target, from: photo, includeLocation: false)
                        scan.entries[i].change = change
                    }
                    scan.entries[i].issue = nil
                } catch { scan.entries[i].issue = error.localizedDescription }
            }
        }
    }
}
