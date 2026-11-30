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
final class IOSEditSession: Identifiable {
    let id: String
    let vault: IOSVault
    let draftKey: String
    let document = IOSNoteBlocks()
    var imageLed = false
    private var leadingImageLayout: (path: String, images: [String], ratio: CGFloat)?
    var title: String { didSet { if oldValue != title { changed() } } }
    var body: String { didSet { if oldValue != body && !applyingTagEdit { changed() } } }
    var inheritedTags: [String] = [] { didSet { if oldValue != inheritedTags { changed() } } }
    struct Attachment: Codable, Equatable { let path, markdown: String }
    var attachments: [Attachment] = [] { didSet { if oldValue != attachments { changed() } } }
    var hash: String?
    var path: String?
    var failure: String?
    var autoCommit: Bool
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
            imageLed = Self.isImageLed(note, firstBlock: body.blocks.first)
        }

        static func isImageLed(_ note: IOSNote, firstBlock: IOSNoteBlock?) -> Bool {
            note.contentTypeOverride.map { $0 == "image" }
                ?? (firstBlock?.kind == .image && IOSCardContent.read(note).imageLed)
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
        title = draft?["title"] as? String ?? note?.title ?? ""
        body = draft?["body"] as? String ?? note?.body ?? ""
        path = draft?["relativePath"] as? String ?? note?.relativePath
        hash = draft?["baseHash"] as? String ?? note?.contentHash
        self.autoCommit = autoCommit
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
                    attachments = images
                } else if body.hasSuffix("\n\n" + suffix) {
                    body.removeLast(suffix.count + 2)
                    attachments = images
                }
            }
            dirty = true
            protectedVersion = resumingCapture ? version : -1
        }
        if autoCommit {
            document.load(body, parsed: prepared?.body)
            if let note {
                imageLed = prepared?.imageLed ?? PreparedNote.isImageLed(note, firstBlock: document.blocks.first)
            }
        }
    }
    private var markdown: String {
        ([body] + attachments.map(\.markdown)).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    func prepareLeadingImage() async {
        guard imageLed, let path else { return }
        let images = document.leadingImageTargets
        guard !images.isEmpty else { return }
        let ratio = await IOSNoteImages.measuredAspectRatio(for: images, path: path, vault: vault)
        if !Task.isCancelled { leadingImageLayout = (path, images, ratio) }
    }
    func preparedAspectRatio(for images: [String]) -> CGFloat? {
        guard let leadingImageLayout, leadingImageLayout.path == path, leadingImageLayout.images == images else { return nil }
        return leadingImageLayout.ratio
    }
    var nonempty: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingProperties.isEmpty
    }
    var captureTags: [String] { inlineTags(body) }
    var canRecord: Bool {
        !attachments.isEmpty || !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var applyingTagEdit = false
    func acceptTagEdit(_ note: IOSNote, previousHash: String) {
        guard note.id == id, hash == previousHash, !dirty else { return }
        applyingTagEdit = true
        body = note.body
        hash = note.contentHash
        applyingTagEdit = false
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
    func integrateAttachments() {
        guard !attachments.isEmpty else { return }
        body = markdown
        attachments = []
    }
    func changed() {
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

    private func serialize(commit: Bool) async throws {
        while let writing { try await writing.value }
        guard dirty, commit || protectedVersion != version else { return }
        let task = Task { @MainActor in
            defer { writing = nil }
            do {
                repeat { try await write(commit: commit) } while commit && dirty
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
        var request: [String: Any] = [
            "id": id, "title": title, "body": markdown, "tags": [] as [String], "draftKey": draftKey,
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
            _ = try await vault.object("saveDraft", request)
            if !autoCommit {
                let storageKey = "ios.capture.images." + draftKey
                if attachments.isEmpty {
                    UserDefaults.standard.removeObject(forKey: storageKey)
                } else {
                    UserDefaults.standard.set(try JSONEncoder().encode(attachments), forKey: storageKey)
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
    func importPhoto(_ item: PhotosPickerItem) async throws -> VaultStore.ImportedAttachment {
        guard let photo = try await item.loadTransferable(type: PickedPhoto.self) else {
            throw VaultError(code: "INVALID_ATTACHMENT", message: "未能从相册读取这张图片，请重新选择。")
        }
        return try await vault.core.importAttachment(photo.bytes, noteID: id, requestedPath: path, expectedBinding: vault.binding)
    }
    func attach(_ item: PhotosPickerItem) async throws {
        let imported = try await importPhoto(item)
        let link = imported.markdownPath
        if autoCommit {
            body += (body.isEmpty ? "" : "\n\n") + "![](" + link + ")"
        } else {
            attachments.append(Attachment(path: imported.relativePath, markdown: "![](" + link + ")"))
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
        guard !items.isEmpty, !busy else { return }
        busy = true
        render()
        run {
            defer {
                self.busy = false
                self.render()
            }
            var errors: [String] = []
            for (index, item) in items.enumerated() {
                guard self.vault === session.vault else { return }
                do { try await session.attach(item) }
                catch { errors.append("第 \(index + 1) 张：\(error.localizedDescription)") }
            }
            try await session.protect()
            if !errors.isEmpty { self.problem = errors.joined(separator: "\n") }
        }
    }
}

struct IOSPhotoButton: View {
    let session: IOSEditSession
    let host: NativeHost
    @State private var photos: [PhotosPickerItem] = []
    var body: some View {
        PhotosPicker(selection: $photos, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current) {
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

struct IOSNoteLoadingSkeleton: View {
    let appearance: IOSAppearance
    let showsImage: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: 12) {
                if showsImage {
                    shape.aspectRatio(3 / 4, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 4)
                }
                shape.frame(width: width * 0.76, height: 24)
                shape.frame(width: min(72, width), height: 12)
                    .padding(.vertical, 8)
                if !showsImage {
                    shape.frame(width: width * 0.96, height: 12)
                    shape.frame(width: width * 0.88, height: 12)
                    shape.frame(width: width * 0.59, height: 12)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: (Double(appearance["measure"]) ?? 45) * IOSTypography.fontSize)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在打开笔记…")
    }

    private var shape: some View {
        RoundedRectangle(cornerRadius: appearance.corners.compact)
            .fill(Color(uiColor: IOSSemanticColors.fillSubtle))
    }
}

struct IOSEditor: View {
    let host: NativeHost
    @Bindable var session: IOSEditSession
    private var document: IOSNoteBlocks { session.document }
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = UIDevice.current.userInterfaceIdiom == .phone ? 28 : 32
    @ScaledMetric(relativeTo: .body) private var propertyTextSize = IOSTypography.fontSize
    @State private var outlineTarget: UUID?
    @State private var properties = false
    @State private var choosingPhoto = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var typography = false
    @State private var table = false
    @State private var folders: [String]?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var noteFonts: [String: String] = [:]
    private var fontKey: String { "ios.note.font." + (host.status?.vaultId ?? "") + "." + session.id }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                IOSBlockEditor(host: host, session: session, document: document, fonts: noteFonts, selection: $selection) { imageAboveTitle in
                    header(imageAboveTitle: imageAboveTitle)
                }
                .padding(.horizontal, 16).padding(.bottom, 32)
                .frame(maxWidth: (Double(host.appearance["measure"]) ?? 45) * IOSTypography.fontSize)
                .frame(maxWidth: .infinity).padding(.top, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: outlineTarget) { _, id in
                if let id {
                    host.keyWindow?.endEditing(true)
                    proxy.scrollTo(id, anchor: .top)
                    outlineTarget = nil
                }
            }
        }
        .toolbar {
            if let chrome = host.nativeSurfaces["chrome"] {
                ToolbarItem(placement: .topBarTrailing) {
                    NativePageMenu(host: host, chrome: chrome) {
                        let headings = document.blocks.filter { $0.level != nil }
                        if !headings.isEmpty {
                            Menu("大纲") {
                                ForEach(headings) { heading in
                                    Button(heading.payload) { outlineTarget = heading.id }
                                }
                            }
                        }
                        Menu("文本格式") {
                            ForEach(Self.commands, id: \.0) { group in
                                Menu(group.0) { ForEach(group.1, id: \.self) { kind in Button(kind) { format(kind) } } }
                            }
                            if session.hash == nil {
                                Button("选择保存目录") {
                                    host.run { folders = try await session.vault.object("listFolders")["folders"] as? [String] ?? [] }
                                }
                            }
                            Button("插入表格") { table = true }
                            Menu("插入标签") {
                                ForEach(host.tags) { tag in Button(tag.name) { insert("#" + tag.name + " ") } }
                            }
                        }
                        Button("添加图片") { choosingPhoto = true }.disabled(host.busy)
                        Button("外观和布局") { typography = true }
                        Divider()
                    }
                }
            }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photos, selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            host.importPhotos(items, into: session)
        }
        .confirmationDialog(
            "选择保存目录", isPresented: Binding(get: { folders != nil }, set: { if !$0 { folders = nil } }), presenting: folders
        ) { paths in
            Button("笔记库默认目录") { session.selectFolder(nil) }
            ForEach(paths.filter { !$0.isEmpty }, id: \.self) { folder in Button(folder) { session.selectFolder(folder) } }
        }
        .sheet(isPresented: $table) {
            IOSTableComposer {
                insert("\n\n" + $0 + "\n\n")
                table = false
            }
            .presentationCornerRadius(host.appearance.corners.page)
        }
        .sheet(isPresented: $properties) { IOSProperties(host: host, session: session) }
        .sheet(isPresented: $typography) {
            NavigationStack {
                IOSForm {
                    ForEach(["headingFont", "bodyFont"], id: \.self) { key in
                        Picker(
                            key == "headingFont" ? "标题字体" : "正文字体",
                            selection: Binding(
                                get: { noteFonts[key] ?? "" },
                                set: {
                                    noteFonts[key] = $0.isEmpty ? nil : $0
                                    UserDefaults.standard.set(noteFonts, forKey: fontKey)
                                })
                        ) {
                            Text("跟随全局设置").tag("")
                            ForEach(IOSAppearance.fonts, id: \.0) { value, label in
                                Text(label).tag(value)
                            }
                        }
                    }
                }.navigationTitle("外观和布局").toolbar { Button("完成") { typography = false } }
            }
            .presentationDetents([.medium])
            .presentationCornerRadius(host.appearance.corners.page)
        }
        .onAppear {
            noteFonts = (UserDefaults.standard.dictionary(forKey: fontKey) as? [String: String] ?? [:]).filter {
                !$0.value.isEmpty
            }
        }
        .onChange(of: session.hash) { host.render() }
    }

    private func header(imageAboveTitle: Bool) -> some View {
        let visualSpacing: CGFloat = 16
        let font = UIFont.systemFont(ofSize: propertyTextSize)
        let label = NSAttributedString(string: "查看属性", attributes: [.font: font])
        let ink = IOSTypography.glyphInkBounds(label)
        let buttonHeight = max(44, ceil(font.lineHeight))
        let labelInset = (buttonHeight - ink.height) / 2
        // The multiline title field includes space above and below the visible glyphs.
        let titleTopInset = titleSize * 5 / 28
        let titleBottomInset = titleSize * 4 / 28
        return VStack(alignment: .leading, spacing: 0) {
            TextField("标题", text: $session.title, axis: .vertical)
                .foregroundStyle(host.appearance.primaryText)
                .font(Font(IOSTypography.noteFont(noteFonts["headingFont"] ?? host.appearance["headingFont"], size: titleSize, bold: true)))
                .accessibilityIdentifier("editor-title")
                .padding(.top, imageAboveTitle ? visualSpacing - titleTopInset : 0)
            Button {
                host.keyWindow?.endEditing(true)
                host.run {
                    try await session.flush()
                    properties = true
                }
            } label: {
                IOSGlyphCenteredLine(height: buttonHeight, inkCenter: ink.midY) {
                    Text("查看属性").font(Font(font)).foregroundStyle(host.appearance.secondaryText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, visualSpacing - titleBottomInset - labelInset)
            if let error = session.failure {
                Text(error).foregroundStyle(host.appearance.errorText).padding(.top, 8)
                HStack {
                    if session.hash != nil {
                        Button("读取磁盘版本") {
                            host.run {
                                try await session.protect()
                                let note: IOSNote = try await session.vault.read("getNote", ["id": session.id])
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
        .padding(.bottom, session.failure == nil ? visualSpacing - labelInset : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func insert(_ replacement: String, in selectedRange: NSRange? = nil, caret: Int? = nil) {
        let selection = selectedRange ?? self.selection
        let original = session.body as NSString
        let start = min(selection.location, original.length)
        let range = NSRange(location: start, length: min(selection.length, original.length - start))
        session.body = original.replacingCharacters(in: range, with: replacement)
        self.selection = NSRange(location: range.location + (caret ?? replacement.utf16.count), length: 0)
        document.load(session.body)
        if let i = document.blocks.indices.last(where: { document.offset(of: $0) <= self.selection.location }) {
            let block = document.blocks[i]
            document.focused = block.kind == .image || block.kind == .divider ? nil : block.id
            document.focusedPart = 0
            document.touch = nil
            document.caret = NSRange(location: min(block.source.utf16.count, self.selection.location - document.offset(of: i)), length: 0)
        }
    }
    private static let commands = [
        ("文字", ["粗体", "斜体", "删除线", "下划线", "高亮", "上标", "下标"]),
        ("段落", ["一级标题", "二级标题", "三级标题", "无序列表", "有序列表", "清单", "引用", "提示框", "分隔线"]),
        ("链接与代码", ["链接", "双链", "行内代码", "代码块", "行内公式", "块公式"]),
    ]
    private func format(_ kind: String) {
        let text = session.body as NSString
        let selected = text.substring(with: NSIntersectionRange(selection, NSRange(location: 0, length: text.length)))
        let fence = String(repeating: "\u{60}", count: 3)
        let tokens: [String: (String, String)] = [
            "一级标题": ("# ", ""), "二级标题": ("## ", ""), "三级标题": ("### ", ""),
            "粗体": ("**", "**"), "斜体": ("*", "*"), "删除线": ("~~", "~~"), "下划线": ("<u>", "</u>"),
            "高亮": ("<mark>", "</mark>"), "上标": ("<sup>", "</sup>"), "下标": ("<sub>", "</sub>"),
            "引用": ("> ", ""), "提示框": ("<aside data-callout-icon=\"💡\">\n", "\n</aside>"),
            "无序列表": ("- ", ""), "有序列表": ("1. ", ""), "清单": ("- [ ] ", ""), "分隔线": ("\n\n---\n\n", ""),
            "行内代码": ("\u{60}", "\u{60}"), "代码块": (fence + "\n", "\n" + fence),
            "行内公式": ("$", "$"), "块公式": ("$$\n", "\n$$"), "链接": ("[", "](https://)"), "双链": ("[[", "]]"),
        ]
        guard let (prefix, suffix) = tokens[kind] else { return }
        let insertionFormat = Self.commands[0].1.contains(kind) || kind == "行内代码"
        if insertionFormat, selection.length == 0,
           let i = document.blocks.indices.last(where: { document.offset(of: $0) <= selection.location }) {
            let block = document.blocks[i]
            if block.kind == .paragraph || block.level != nil || block.depth != nil {
                let location = max(block.textRange.location, selection.location - document.offset(of: i))
                document.focused = block.id
                document.focusedPart = 0
                document.touch = nil
                document.caret = NSRange(location: location, length: 0)
                document.nextFormat = .init(block: block.id, location: location, prefix: prefix, suffix: suffix)
                return
            }
        }
        let blockCommand = Self.commands[1].1.contains(kind) || ["代码块", "块公式"].contains(kind)
        if blockCommand, let i = document.blocks.indices.last(where: { document.offset(of: $0) <= selection.location }) {
            let block = document.blocks[i]
            if block.kind == .paragraph || block.level != nil || block.depth != nil {
                let start = document.offset(of: i)
                if kind == "分隔线", !block.source.isEmpty {
                    insert("\n\n---\n\n", in: NSRange(location: start + block.source.utf16.count, length: 0))
                } else {
                    insert(prefix + block.payload + suffix, in: NSRange(location: start, length: block.source.utf16.count),
                           caret: prefix.utf16.count + block.payload.utf16.count)
                }
                return
            }
        }
        insert(prefix + selected + suffix, caret: prefix.utf16.count + selected.utf16.count)
    }
}

private struct IOSTableComposer: View {
    let insert: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cells = [["", ""], ["", ""]]
    var body: some View {
        NavigationStack {
            IOSForm {
                ForEach(cells.indices, id: \.self) { row in
                    Section(row == 0 ? "表头" : "第 \(row) 行") {
                        ForEach(cells[row].indices, id: \.self) { col in
                            TextField("第 \(col + 1) 列", text: $cells[row][col])
                        }
                    }
                }
                Button("添加行") { cells.append(Array(repeating: "", count: cells[0].count)) }
                Button("添加列") { for i in cells.indices { cells[i].append("") } }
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
