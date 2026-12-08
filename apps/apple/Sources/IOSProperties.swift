import MemoCardCore
import PhotosUI
import SwiftUI

extension ContentType {
    var label: String {
        switch self {
        case .text: "手记"
        case .image: "图片"
        }
    }
}

struct PropertyEntry: Identifiable {
    let id: String
    let type: String
    let raw: [String: Any]
    var system = false
    var contentTypeOverride: String?
    var isContentType: Bool { key == "system:contentType" }

    static let contentTypes = ContentType.allCases.map { (value: $0.rawValue, label: $0.label) }
    static func contentType(override: String? = nil, inferred: String = "text") -> Self {
        let label = contentTypes.first { $0.value == (override ?? inferred) }?.label ?? ContentType.text.label
        return Self(id: "system:contentType", type: "select", raw: [
            "value": label, "options": contentTypes.map { ["name": $0.label, "color": "default"] },
            "editable": true,
        ], system: true, contentTypeOverride: override)
    }

    var key: String { system ? id : id == "tags" ? "system:tags" : "property:" + id }
    var glyph: String {
        switch key {
        case "system:contentType": "tag-layers"
        case "system:tags": "hash"
        case "system:updatedAt": "tag-clock"
        case "system:createdAt": "tag-calendar"
        case "system:filename": "tag-file"
        default: ["checkbox": "tag-check", "date": "tag-calendar", "image": "tag-image", "select": "tag-layers",
                  "multiSelect": "tag-checklist", "number": "hash"][type] ?? "tag-note"
        }
    }
    var title: String {
        [
            "system:tags": "标签", "system:filename": "文件名", "system:contentType": "内容类型", "system:updatedAt": "更新时间",
            "system:createdAt": "创建时间",
        ][key] ?? id
    }
    var text: String {
        if let list = raw["value"] as? [String] { return list.joined(separator: ", ") }
        if let text = raw["value"] as? String { return text }
        return (raw["value"] as? Bool).map(String.init) ?? ""
    }
}

private struct PropertyCheckbox: View {
    @Environment(\.iosAppearance) private var theme
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 20))
                .foregroundStyle(isOn ? Color(uiColor: theme.accent.icon) : theme.secondaryIcon)
                .frame(width: 44, height: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

private struct IOSPropertyLayout: Codable {
    var order: [String] = []
    var visibility: [String: String] = [:]
    var contentHash = ""
}

struct IOSProperties: View {
    private static let rowHeight: CGFloat = 44
    private static let thumbnailSize: CGFloat = 36

    @ObservedObject var host: NativeHost
    let session: IOSEditSession
    let locateBodyTag: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var tagVerticalSpacing = IOSTypography.tagVerticalSpacing
    @State private var entries: [PropertyEntry] = []
    @State private var editing: PropertyEntry?
    @State private var pendingBodyTag: String?
    @State private var photoField: PropertyEntry?
    @State private var choosingPhoto = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var hash = ""
    @State private var definitionHash: String?
    @State private var error: String?
    @State private var writable = false
    @State private var labels: [String: String] = [:]
    @State private var icons: [String: String] = [:]
    @State private var layout = IOSPropertyLayout()
    @State private var savingLayout = false
    @State private var changing = false
    @State private var expanded = false
    @State private var labelsHash = ""
    @State private var iconsHash = ""
    @State private var configuring = false
    @State private var renaming: PropertyEntry?
    @State private var newLabel = ""
    private var ordered: [PropertyEntry] {
        let all = layout.order.compactMap { key in entries.first { $0.key == key } }
        return all + entries.filter { !layout.order.contains($0.key) }
    }
    private func shown(_ field: PropertyEntry) -> Bool {
        switch layout.visibility[field.key] {
        case "hidden": false
        case "hide-empty":
            field.key == "system:contentType" || (field.raw["missing"] as? Bool != true
                && !displayValue(field).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        default: true
        }
    }
    private func pills(for field: PropertyEntry) -> [String] {
        if field.type == "select" { return field.text.isEmpty ? [] : [field.text] }
        var values = field.raw["value"] as? [String] ?? []
        if field.key == "system:tags" { values.append(contentsOf: session.captureTags) }
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
    private func displayValue(_ field: PropertyEntry) -> String {
        if field.type == "checkbox" { return field.text == "true" ? "已勾选" : "未勾选" }
        if ["list", "multiSelect", "select"].contains(field.type) { return pills(for: field).joined(separator: "、") }
        return field.text
    }
    var body: some View {
        NavigationStack {
            IOSList {
                let fields = ordered.filter { configuring || expanded || shown($0) }
                ForEach(fields, id: \.key) { field in
                    row(field)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                        .moveDisabled(!configuring || savingLayout)
                }
                .onMove { indices, offset in
                    move(fields, indices: indices, to: offset)
                }
                if !configuring {
                    if ordered.contains(where: { !shown($0) }) {
                        Button(expanded ? "收起" : "更多属性") { expanded.toggle() }
                    }
                    Button {
                        editing = PropertyEntry(id: "", type: "text", raw: [:])
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").frame(width: 16).accessibilityHidden(true)
                            Text("添加属性")
                        }.foregroundStyle(host.appearance.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!writable)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                    .listRowSeparator(.visible, edges: .top)
                    .listRowSeparator(.hidden, edges: .bottom)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                }
                if let error {
                    Text(error).foregroundStyle(host.appearance.errorText)
                    Button("重新读取") { change { await load() } }
                }
            }
            .listStyle(.plain)
            .listRowSpacing(0)
            .environment(\.defaultMinListRowHeight, Self.rowHeight)
            .environment(\.editMode, .constant(configuring ? .active : .inactive))
            .disabled(changing || savingLayout)
            .navigationTitle("属性").navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { configuring.toggle() } label: {
                        Image(configuring ? "Sidebar-tag-check" : "Property-sort")
                            .renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 20, height: 20)
                    }
                    .accessibilityLabel(configuring ? "结束调整" : "属性布局")
                    .disabled(layout.contentHash.isEmpty || changing || savingLayout)
                }
            }
            .interactiveDismissDisabled(configuring || changing || savingLayout)
            .alert(
                "修改显示名称", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                presenting: renaming
            ) { field in
                TextField("显示名称", text: $newLabel)
                Button("保存") {
                    let label = newLabel
                    change {
                        _ = try await session.vault.object(
                            "renamePropertyLabel", ["key": field.key, "label": label, "baseHash": labelsHash])
                        await load()
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .task { await load() }
            .sheet(item: $editing, onDismiss: {
                if let name = pendingBodyTag { pendingBodyTag = nil; locateBodyTag(name) }
            }) { field in
                let current = entries.first { $0.key == field.key } ?? field
                let title = labels[field.key] ?? field.title
                if current.key == "system:tags" || ["select", "multiSelect"].contains(current.type) {
                    IOSPropertyOptions(field: current, title: title, host: host, bodyTags: session.captureTags, locateBodyTag: { name in
                        pendingBodyTag = name
                        editing = nil
                    }, save: update) { from, to in
                        guard host.vault === session.vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
                        do {
                            try await host.changeTag(from, to: to) { note, previous in
                                session.acceptTagEdit(note, previousHash: previous)
                            }
                        } catch {
                            await load()
                            throw error
                        }
                        await load()
                    }
                    .disabled(!writable)
                } else {
                    PropertyForm(field: field, title: title, save: update)
                        .presentationCornerRadius(host.appearance.corners.page)
                }
            }
        }
        .presentationCornerRadius(host.appearance.corners.page)
        .presentationDragIndicator(.visible)
        .photosPicker(isPresented: $choosingPhoto, selection: $selectedPhoto, matching: .images, preferredItemEncoding: .current)
        .onChange(of: selectedPhoto) { _, item in
            guard let item, let field = photoField else { return }
            selectedPhoto = nil
            photoField = nil
            change {
                guard host.vault === session.vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
                let imported = try await session.importPhoto(item)
                guard host.vault === session.vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
                try await update(["name": field.id, "type": "image", "value": imported.markdownPath,
                                  "create": field.raw["missing"] as? Bool == true])
            }
        }
        .accessibilityAction(.escape) {
            guard !changing && !savingLayout else { return }
            if configuring { configuring = false } else { dismiss() }
        }
    }
    private func row(_ field: PropertyEntry) -> some View {
        let title = labels[field.key] ?? field.title
        let value = displayValue(field)
        let choices = field.raw["options"] as? [[String: String]] ?? []
        let pills = pills(for: field)
        let editable = writable && field.raw["editable"] as? Bool == true
        let alignThumbnail = !configuring && field.type == "image" && !value.isEmpty
        let alignText = !configuring && field.type != "checkbox" && !alignThumbnail
            && (pills.isEmpty || !editable)
        return HStack(alignment: alignText ? .firstTextBaseline : .top, spacing: 8) {
            HStack(alignment: alignThumbnail ? .top : .center, spacing: 6) {
                let icon = icons[field.key].flatMap { $0.hasPrefix("icon:") ? "tag-" + $0.dropFirst(5) : nil }
                NativeSidebarIcon(symbol: icon ?? field.glyph, size: 16)
                    .foregroundStyle(configuring ? host.appearance.primaryIcon : host.appearance.secondaryIcon)
                Text(title).lineLimit(1).truncationMode(.tail)
            }
            .foregroundStyle(configuring ? host.appearance.primaryText : host.appearance.secondaryText)
            .frame(width: configuring ? nil : 120, alignment: .leading)
            .frame(maxWidth: configuring ? .infinity : nil, minHeight: alignText || alignThumbnail ? nil : Self.rowHeight, alignment: .leading)
            .padding(.top, alignThumbnail ? (Self.rowHeight - Self.thumbnailSize) / 2 : 0)
            if configuring {
                Menu {
                    if field.contentTypeOverride != nil {
                        Button("恢复自动判断") {
                            change { try await update(["name": "memocard:contentTypeOverride", "remove": true]) }
                        }.disabled(!writable)
                    }
                    if editable { Button("编辑属性") { editing = field } }
                    Button("修改显示名称") { newLabel = title; renaming = field }
                    if field.key != "system:filename" {
                        Menu("图标") {
                            ForEach(["tag", "clock", "note", "folder", "image", "link", "star", "calendar"], id: \.self) { icon in
                                Button { setIcon("icon:" + icon, for: field) } label: { Label(icon, image: "Sidebar-tag-" + icon) }
                            }
                            Button("默认图标") { setIcon(nil, for: field) }
                        }
                    }
                    Picker("显示条件", selection: Binding(
                        get: { layout.visibility[field.key] ?? "always" },
                        set: { mode in setLayout { $0.visibility[field.key] = mode } }
                    )) {
                        Text("始终显示").tag("always")
                        Text("空值时隐藏").tag("hide-empty")
                        Text("始终隐藏").tag("hidden")
                    }.pickerStyle(.menu)
                    if let index = ordered.firstIndex(where: { $0.key == field.key }) {
                        Button("上移") { move(ordered, indices: [index], to: index - 1) }.disabled(index == 0)
                        Button("下移") { move(ordered, indices: [index], to: index + 2) }.disabled(index == ordered.count - 1)
                    }
                } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("设置 " + title).accessibilityIdentifier("property-menu-" + field.key)
            } else if field.type == "checkbox" {
                PropertyCheckbox(title: title, isOn: Binding(get: { field.text == "true" }, set: { checked in
                    change { try await update(["name": field.id, "type": "checkbox", "value": checked,
                                               "create": field.raw["missing"] as? Bool == true]) }
                })).disabled(!editable)
            } else if editable || field.isContentType {
                Button {
                    if field.type == "image" {
                        photoField = field
                        choosingPhoto = true
                    } else {
                        editing = field
                    }
                } label: {
                    Group {
                        if pills.isEmpty || !editable {
                            plainValue(value, type: field.type, readOnly: !editable)
                        } else {
                            NativeTagFlow(spacing: IOSTypography.tagHorizontalSpacing, verticalSpacing: tagVerticalSpacing) {
                                ForEach(pills, id: \.self) { name in
                                    PropertyPill(value: name, color: field.key == "system:tags" ? host.tagColors[name] : choices.first { $0["name"] == name }?["color"])
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!editable)
                    .accessibilityLabel(field.isContentType ? "编辑" + title : title)
                    .accessibilityValue(field.type == "image" && !value.isEmpty ? "图片" : value)
                    .accessibilityHint(field.type == "image" ? "打开相册选择图片" : "")
                    .accessibilityIdentifier("property-value-" + field.key)
            } else {
                plainValue(value, type: field.type, readOnly: true)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
            }
        }
    }

    @ViewBuilder private func plainValue(_ value: String, type: String, readOnly: Bool = false) -> some View {
        if type == "image", !value.isEmpty {
            IOSResolvedImage(host: host, target: value, source: session.path ?? "", contentMode: .fill)
                .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                .clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.compact))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("图片缩略图")
        } else if value.isEmpty {
            Text("空").foregroundStyle(Color(uiColor: host.appearance.foreground.disabledText))
        } else {
            Text(value).foregroundStyle(readOnly ? host.appearance.secondaryText : host.appearance.primaryText)
        }
    }

    private func move(_ fields: [PropertyEntry], indices: IndexSet, to offset: Int) {
        let keys = fields.map(\.key)
        let moved = indices.map { keys[$0] }
        let remaining = keys.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        let insertion = offset - indices.count(in: 0..<offset)
        let next = remaining.dropFirst(insertion).first
        let previous = remaining.prefix(insertion).last
        setLayout { layout in
            var order = layout.order + keys.filter { !layout.order.contains($0) }
            order.removeAll { moved.contains($0) }
            let position = next.flatMap { order.firstIndex(of: $0) }
                ?? previous.flatMap { order.firstIndex(of: $0).map { $0 + 1 } } ?? order.endIndex
            order.insert(contentsOf: moved, at: position)
            layout.order = order
        }
    }

    private func change(_ work: @escaping @MainActor () async throws -> Void) {
        guard !changing else { return }
        changing = true
        Task {
            defer { changing = false }
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }
    private func setIcon(_ value: String?, for field: PropertyEntry) {
        change {
            var params: [String: Any] = ["key": field.key, "baseHash": iconsHash]
            params["icon"] = value
            _ = try await session.vault.object("setPropertyIcon", params)
            await load()
        }
    }
    private func setLayout(_ edit: @escaping (inout IOSPropertyLayout) -> Void) {
        guard !savingLayout, !layout.contentHash.isEmpty else { return }
        func write(_ change: IOSPropertyLayout) async throws -> IOSPropertyLayout {
            try await session.vault.read("setPropertyLayout", ["order": change.order, "visibility": change.visibility,
                                                                "baseHash": change.contentHash])
        }
        var confirmed = layout
        edit(&layout)
        let candidate = layout
        savingLayout = true
        Task {
            defer { savingLayout = false }
            do {
                do { layout = try await write(candidate) }
                catch let conflict as VaultError where conflict.code == "HASH_CONFLICT" {
                    confirmed = try await session.vault.read("getPropertyLayout")
                    var latest = confirmed
                    edit(&latest)
                    layout = try await write(latest)
                }
                error = nil
                if candidate.visibility != confirmed.visibility || candidate.order != confirmed.order { await load() }
            } catch {
                layout = confirmed
                self.error = error.localizedDescription
            }
        }
    }
    private func update(_ parameters: [String: Any]) async throws {
        var request = parameters
        if session.hash == nil {
            request["definitionHash"] = definitionHash
            try await session.applyNewProperty(request)
            await load()
            host.refresh()
            return
        }
        request["id"] = session.id
        request["baseHash"] = hash
        request["definitionHash"] = definitionHash
        let note: IOSNote = try await session.vault.read("updateNoteProperty", request)
        session.hash = note.contentHash
        session.path = note.relativePath
        await load()
        host.refresh()
    }
    private func load() async {
        do {
            let data = try await session.vault.object("getNoteProperties", session.hash == nil ? [:] : ["id": session.id])
            let version = data["contentHash"] as? String ?? ""
            guard version == (session.hash ?? "") else { throw VaultError(code: "HASH_CONFLICT", message: "笔记已在其他位置修改，请重新打开笔记。") }
            hash = version
            definitionHash = data["definitionHash"] as? String
            writable = session.hash == nil || data["writable"] as? Bool == true
            let tag = data["tagProperty"] as? [String: Any]
            entries = ([tag].compactMap { $0 } + (data["properties"] as? [[String: Any]] ?? [])).compactMap { item in
                guard let key = item["name"] as? String, let type = item["type"] as? String else { return nil }
                var item = item
                if session.hash == nil { item["editable"] = true }
                return PropertyEntry(id: key, type: type, raw: item)
            }
            layout = try await session.vault.read("getPropertyLayout")
            if session.hash != nil {
                var inferredType = "text"
                let note = try await session.vault.libraryNote(id: session.id)
                session.coverImages = note.cardPreview?.images ?? []
                if note.contentTypeOverride == nil {
                    let imageLed = await Task.detached(priority: .userInitiated) {
                        IOSCardContent.read(note).imageLed
                    }.value
                    inferredType = imageLed ? "image" : "text"
                }
                session.imageLed = (note.contentTypeOverride ?? inferredType) == "image"
                func system(_ name: String, _ value: String) -> PropertyEntry {
                    PropertyEntry(id: "system:" + name, type: "text", raw: ["value": value], system: true)
                }
                entries = [.contentType(override: note.contentTypeOverride, inferred: inferredType)] + entries.filter { $0.key == "system:tags" }
                    + [system("updatedAt", libraryDate(note.updatedAt)), system("createdAt", libraryDate(note.createdAt)),
                       system("filename", (note.relativePath as NSString).lastPathComponent)]
                    + entries.filter { $0.key != "system:tags" }
            } else {
                entries.insert(.contentType(), at: 0)
            }
            let names = try await session.vault.object("getPropertyLabels")
            let glyphs = try await session.vault.object("getPropertyIcons")
            labels = names["labels"] as? [String: String] ?? [:]
            icons = glyphs["icons"] as? [String: String] ?? [:]
            labelsHash = names["contentHash"] as? String ?? ""
            iconsHash = glyphs["contentHash"] as? String ?? ""
            error = nil
        } catch { writable = false; self.error = error.localizedDescription }
    }
}

private struct PropertyForm: View {
    @Environment(\.iosAppearance) private var theme
    let field: PropertyEntry
    let title: String
    let save: ([String: Any]) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type = "text"
    @State private var value = ""
    @State private var options: [String] = []
    @State private var selected: [String] = []
    @State private var newOption = ""
    @State private var error: String?
    @State private var saving = false
    @State private var removing = false
    private let types = [
        ("text", "文本"), ("number", "数字"), ("checkbox", "复选框"), ("date", "日期"), ("image", "图片路径"), ("select", "单选"),
        ("multiSelect", "多选"),
    ]
    var body: some View {
        NavigationStack {
            IOSForm {
                if field.id.isEmpty {
                    IOSFormSection {
                        TextField("属性名称", text: $name).iosFormRow()
                        IOSGroupedDivider()
                        IOSChoiceMenuRow(title: "类型", options: types.map { NativeAction(id: $0.0, title: $0.1) },
                                         selection: $type, minimumHeight: IOSGroupedList.formRowHeight) { Text("类型") }
                            .accessibilityIdentifier("property-type")
                    }
                }
                IOSFormSection(heading: isChoice ? (type == "select" ? "单选" : "多选") : nil) {
                    switch type {
                    case "checkbox":
                        LabeledContent("已勾选") {
                            PropertyCheckbox(title: "已勾选", isOn: Binding(get: { value == "true" }, set: { value = String($0) }))
                        }.iosFormRow(verticalPadding: 0)
                    case "select", "multiSelect":
                        ForEach(options + selected.filter { !options.contains($0) }, id: \.self) { option in
                            PropertyChoiceRow(name: option, color: originalOptions.first { $0["name"] == option }?["color"],
                                              selected: selected.contains(option)) {
                                if selected.contains(option) { selected.removeAll { $0 == option } }
                                else if type == "select" { selected = [option] }
                                else { selected.append(option) }
                            }.iosFormRow(verticalPadding: 0)
                            IOSGroupedDivider()
                        }
                        HStack {
                            TextField("新选项", text: $newOption).onSubmit(addOption)
                            Button("添加", action: addOption).disabled(!canAddOption)
                        }.iosFormRow()
                    case "date":
                        if value.isEmpty {
                            Button("选择日期") { value = Self.day.string(from: Date()) }
                                .buttonStyle(IOSFormActionStyle())
                        } else {
                            DatePicker("日期", selection: Binding(
                                get: { Self.day.date(from: String(value.prefix(10))) ?? Date() },
                                set: { value = Self.day.string(from: $0) }
                            ), displayedComponents: .date)
                            .iosFormRow(verticalPadding: 4)
                            IOSGroupedDivider()
                            Button("清除日期") { value = "" }.buttonStyle(IOSFormActionStyle())
                        }
                    default:
                        TextField("值", text: $value, axis: .vertical)
                            .keyboardType(type == "number" ? .numbersAndPunctuation : .default)
                            .accessibilityIdentifier("property-value")
                            .iosFormRow()
                    }
                }
                if !field.id.isEmpty && field.id != "tags" {
                    IOSFormSection {
                        Button("删除属性", role: .destructive) { removing = true }.buttonStyle(IOSFormActionStyle())
                    }
                }
                if let error { Text(error).foregroundStyle(theme.errorText) }
            }.disabled(saving).navigationTitle(field.id.isEmpty ? "添加属性" : title)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { commit() }.disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !newOption.isEmpty && isChoice) }
                }
                .interactiveDismissDisabled(saving)
                .confirmationDialog("从笔记库删除这个属性？", isPresented: $removing) {
                    Button("删除属性", role: .destructive) { commit(remove: true) }
                }
        }.onAppear {
            name = field.id
            type = field.type
            value = field.text
            options = originalOptions.compactMap { $0["name"] }
            selected = field.raw["value"] as? [String] ?? (value.isEmpty ? [] : [value])
        }
    }
    private var originalOptions: [[String: String]] { field.raw["options"] as? [[String: String]] ?? [] }
    private var isChoice: Bool { type == "select" || type == "multiSelect" }
    private var canAddOption: Bool {
        let text = newOption.trimmingCharacters(in: .whitespacesAndNewlines)
        return !text.isEmpty && !options.contains(text)
    }
    private func addOption() {
        guard canAddOption else { return }
        let text = newOption.trimmingCharacters(in: .whitespacesAndNewlines)
        options.append(text)
        if type == "select" { selected = [text] }
        else if !selected.contains(text) { selected.append(text) }
        newOption = ""
    }
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    private func commit(remove: Bool = false) {
        func list(_ s: String) -> [String] {
            s.components(separatedBy: CharacterSet(charactersIn: ",，\n")).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        }
        var params: [String: Any] = ["name": name]
        if remove {
            params["remove"] = true
        } else {
            params["type"] = type
            params["create"] = field.id.isEmpty || field.raw["missing"] as? Bool == true
            switch type {
            case "checkbox": params["value"] = value == "true"
            case "select": params["value"] = selected.first ?? ""
            case "multiSelect": params["value"] = selected
            case "list": params["value"] = list(value)
            default: params["value"] = value
            }
            if isChoice {
                if !field.id.isEmpty && options != originalOptions.compactMap({ $0["name"] }) { params["definition"] = true }
                params["options"] = options.map { name in
                    originalOptions.first { $0["name"] == name } ?? ["name": name, "color": "default"]
                }
            }
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await save(params)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct RecoveryItem: Identifiable {
    let id: String
    let raw: [String: Any]
    let trash: Bool
    var title: String {
        let title = raw["title"] as? String ?? ""
        return title.isEmpty ? String(((raw["body"] ?? raw["preview"]) as? String ?? "新内容").prefix(60)) : title
    }
}
struct IOSRecoveryList: View {
    @ObservedObject var host: NativeHost
    let trash: Bool
    @State private var reading = true
    @State private var items: [RecoveryItem] = []
    @State private var issues: [String] = []
    @State private var deleting: RecoveryItem?
    @State private var preview: IOSNote?
    @State private var failure: String?
    var body: some View {
        IOSList {
            if items.isEmpty && failure == nil && issues.isEmpty {
                if reading {
                    ProgressView(trash ? "正在读取回收站…" : "正在读取草稿…").frame(maxWidth: .infinity)
                } else {
                    IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyDrawer", title: trash ? "回收站是空的" : "没有保留的草稿",
                        detail: trash ? "可在这里恢复已删除的笔记。" : "可在这里继续编辑草稿。")
                }
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title).fontWeight(.semibold).foregroundStyle(host.appearance.primaryText)
                    if item.raw["unscoped"] as? Bool == true { Text("其他笔记库位置的恢复记录").foregroundStyle(host.appearance.secondaryText) }
                    HStack {
                        if trash {
                            Button("预览") { readTrash(item) }.accessibilityIdentifier("trash-preview-" + item.title)
                            Button("恢复") { act("restoreNote", item) }.accessibilityIdentifier("trash-restore-" + item.title)
                        } else {
                            Button("继续编辑") {
                                if let vault = host.vault {
                                    if host.capture?.draftKey == item.raw["draftKey"] as? String { host.finishCapture() }
                                    host.editor = IOSEditSession(vault: vault, draft: item.raw)
                                    host.render()
                                }
                            }
                        }
                        Spacer()
                        Button(trash ? "永久删除" : "删除草稿", role: .destructive) { deleting = item }
                    }.buttonStyle(.borderless)
                }
                .listRowBackground(trash ? host.appearance.collection : host.appearance.card)
            }
            ForEach(issues, id: \.self) { Text($0).foregroundStyle(host.appearance.errorText) }
            if let failure { Text(failure).foregroundStyle(host.appearance.errorText) }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, IOSLibraryView.pageMargin, for: .scrollContent)
        .task(id: "\(trash)-\(host.revision)") { await load() }
        .sheet(item: $preview) { note in
            NavigationStack {
                ScrollView {
                    IOSMarkdown(host: host, source: note.body, path: note.relativePath)
                        .padding(.vertical).padding(.horizontal, host.appearance.bodyMargin)
                        .frame(maxWidth: IOSTypography.bodyColumnWidth)
                        .frame(maxWidth: .infinity)
                }
                .navigationTitle(note.displayTitle)
                .toolbar { Button("完成") { preview = nil } }
            }
            .presentationCornerRadius(host.appearance.corners.page)
        }
        .alert(
            trash ? "永久删除这条笔记？" : "删除这条草稿？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { item in
            Button("删除", role: .destructive) { act(trash ? "permanentlyDeleteNote" : "deleteDraft", item) }
            Button("取消", role: .cancel) {}
        }
    }
    private func load() async {
        guard let vault = host.vault else { return }
        reading = true
        defer { if !Task.isCancelled { reading = false } }
        do {
            let data = try await vault.object(trash ? "getTrash" : "getDrafts")
            guard !Task.isCancelled, host.vault === vault else { return }
            let values =
                (data[trash ? "notes" : "drafts"] as? [[String: Any]] ?? [])
                + (data["unscopedDrafts"] as? [[String: Any]] ?? [])
            items = values.compactMap { raw in
                guard let key = raw[trash ? "trashKey" : "draftKey"] as? String else { return nil }
                return RecoveryItem(
                    id: (raw["recoveryScope"] as? String ?? "") + key + (raw["revision"] as? String ?? ""), raw: raw,
                    trash: trash)
            }
            issues = (data["issues"] as? [[String: Any]] ?? []).compactMap { $0["message"] as? String }
            failure = nil
        } catch {
            if !Task.isCancelled, host.vault === vault { failure = error.localizedDescription }
        }
    }
    private func readTrash(_ item: RecoveryItem) {
        host.run {
            struct Trashed: Decodable { let note: IOSNote }
            let result: Trashed? = try await host.vault?.read("getTrashedNote", ["trashKey": item.raw["trashKey"]!])
            preview = result?.note
        }
    }
    private func act(_ operation: String, _ item: RecoveryItem) {
        var params = recoverySource(item.raw)
        params["id"] = item.raw["id"]
        params["trashKey"] = item.raw["trashKey"]
        params["baseHash"] = item.raw["contentHash"]
        host.run {
            _ = try await host.vault?.object(operation, params)
            await load()
            host.refresh()
        }
    }
}
