import MemoCardCore
import SwiftUI

struct PropertyPill: View {
    @ScaledMetric(relativeTo: .body) private var fontSize = IOSTypography.fontSize
    let value: String
    let color: String?
    var removable = false
    var body: some View {
        let lineHeight = IOSTypography.height(forFontSize: fontSize)
        let tint = IOSAppearance.tagColor(color)
        let label = NSAttributedString(string: value, attributes: [.font: UIFont.systemFont(ofSize: fontSize)])
        HStack(spacing: 6) {
            IOSGlyphCenteredLine(height: lineHeight, inkCenter: IOSTypography.glyphInkCenter(label)) {
                Text(value).lineLimit(1)
            }
            if removable { Image(systemName: "xmark").font(.caption).accessibilityHidden(true) }
        }
        .modifier(IOSProductText())
        .foregroundStyle(tint)
        .padding(.horizontal, IOSTypography.tagHorizontalPadding)
        .frame(height: lineHeight)
        .background(IOSAppearance.tagFill(color), in: Capsule())
    }
}

struct PropertyChoiceRow: View {
    @Environment(\.iosAppearance) private var theme
    let name: String
    let color: String?
    let selected: Bool
    var bodyOnly = false
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack {
                PropertyPill(value: name, color: color)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                if bodyOnly { Text("正文").foregroundStyle(theme.secondaryText) }
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PropertyOption: Identifiable {
    var name: String
    var color: String
    var id: String { name }
    var record: [String: String] { ["name": name, "color": color] }
}

struct IOSPropertyOptions: View {
    let field: PropertyEntry
    let title: String
    @ObservedObject var host: NativeHost
    let bodyTags: [String]
    let locateBodyTag: (String) -> Void
    let save: ([String: Any]) async throws -> Void
    let changeTag: (String, String?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var tagVerticalSpacing = IOSTypography.tagVerticalSpacing
    @State private var query = ""
    @State private var composing = false
    @State private var editing: PropertyOption?
    @State private var busy = false
    @State private var failure: String?
    @State private var deletingProperty = false
    @FocusState private var searching: Bool

    private var isTags: Bool { field.key == "system:tags" }
    private var selected: [String] {
        field.raw["value"] as? [String] ?? (field.text.isEmpty ? [] : [field.text])
    }
    private var bodyOnly: [String] { isTags ? bodyTags.filter { !selected.contains($0) } : [] }
    private var options: [PropertyOption] {
        var values: [PropertyOption]
        if isTags {
            let colors = host.tagColors
            values = host.tags.map { PropertyOption(name: $0.name, color: colors[$0.name] ?? "default") }
        } else {
            let records = field.raw["options"] as? [[String: String]] ?? []
            values = records.compactMap { item in item["name"].map { PropertyOption(name: $0, color: item["color"] ?? "default") } }
        }
        var known = Set(values.map(\.name))
        for name in selected + bodyOnly where known.insert(name).inserted {
            values.append(PropertyOption(name: name, color: "default"))
        }
        return values
    }
    private var needle: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return isTags ? String(trimmed.dropFirst(trimmed.hasPrefix("#") ? 1 : 0)).lowercased() : trimmed
    }
    private var validNewName: Bool {
        guard !needle.isEmpty else { return false }
        return isTags ? !needle.contains("/") && inlineTags("#" + needle) == [needle] : needle.count <= 100
    }

    var body: some View {
        let all = options
        let colors = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.color) })
        let rows = all.filter { option in
            needle.isEmpty || (isTags ? IOSTag(name: option.name, count: 0).matches(needle) : option.name.localizedCaseInsensitiveContains(needle))
        }
        let canCreate = !field.isContentType && validNewName && colors[needle] == nil
        NavigationStack {
            IOSForm {
                IOSFormSection {
                    NativeTagFlow(spacing: IOSTypography.tagHorizontalSpacing, verticalSpacing: tagVerticalSpacing) {
                        ForEach(selected, id: \.self) { name in
                            if field.isContentType {
                                PropertyPill(value: name, color: colors[name])
                            } else {
                                Button { pick(name, remove: true) } label: {
                                    PropertyPill(value: name, color: colors[name], removable: true)
                                }.buttonStyle(.plain).accessibilityLabel("移除 " + name)
                            }
                        }
                        ForEach(bodyOnly, id: \.self) { name in
                            Button { locateBodyTag(name) } label: {
                                PropertyPill(value: name, color: colors[name])
                            }.buttonStyle(.plain).accessibilityLabel("定位正文标签 " + name)
                                .accessibilityHint("选中正文中首次出现的标签名称")
                        }
                        TextField(selected.isEmpty && bodyOnly.isEmpty ? "搜索或输入名称" : "搜索", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($searching).submitLabel(.done)
                            .frame(width: selected.isEmpty && bodyOnly.isEmpty || searching ? 160 : 56)
                            .accessibilityIdentifier("property-value")
                            .onSubmit {
                                guard !composing else { return }
                                if canCreate { pick(needle, create: true) }
                                else if let match = rows.first, match.name == needle, !bodyOnly.contains(needle) { pick(needle) }
                            }
                    }
                    .iosFormRow().onTapGesture { searching = true }
                }
                IOSFormSection(heading: field.isContentType ? "选择一个选项" : "选择或创建一个选项") {
                    if canCreate && !composing {
                        Button { pick(needle, create: true) } label: {
                            HStack { Text("创建"); PropertyPill(value: needle, color: nil) }
                        }.buttonStyle(IOSFormActionStyle()).accessibilityLabel("创建 " + needle)
                    }
                    ForEach(rows) { option in
                        HStack(spacing: 8) {
                            PropertyChoiceRow(name: option.name, color: option.color, selected: selected.contains(option.name),
                                              bodyOnly: bodyOnly.contains(option.name)) {
                                if bodyOnly.contains(option.name) { locateBodyTag(option.name) } else { pick(option.name) }
                            }
                            if !field.isContentType {
                                Button {
                                    searching = false
                                    editing = option
                                } label: {
                                    Image(systemName: "ellipsis").foregroundStyle(host.appearance.secondaryIcon).frame(width: 44, height: 44)
                                }.buttonStyle(.plain).accessibilityLabel("编辑 " + option.name)
                            }
                        }.iosFormRow(verticalPadding: 0)
                            .overlay(alignment: .top) {
                                if canCreate && !composing || option.id != rows.first?.id { IOSGroupedDivider() }
                            }
                    }
                    if rows.isEmpty && !canCreate {
                        IOSLibraryEmptyState(appearance: host.appearance, art: needle.isEmpty ? "EmptyDrawer" : "EmptyLoupe",
                                             title: needle.isEmpty ? "还没有选项" : "没有匹配项",
                                             detail: needle.isEmpty ? "输入名称即可创建。" : "试试其他关键词。", showsBackground: false)
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isTags && !field.isContentType {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("删除属性", role: .destructive) { deletingProperty = true }
                        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("属性操作")
                    }
                }
                if isTags && !needle.isEmpty {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isTags && canCreate && !composing ? "创建并完成" : "完成") {
                        if isTags && canCreate { pick(needle, create: true, finish: true) } else { dismiss() }
                    }.disabled(composing).accessibilityIdentifier("property-options-done")
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { notification in
                if searching, editing == nil, let field = notification.object as? UITextField, field.isFirstResponder {
                    composing = field.markedTextRange != nil
                }
            }
            .onChange(of: searching) { _, focused in if !focused { composing = false } }
            .disabled(busy).interactiveDismissDisabled(busy)
            .confirmationDialog("从笔记库删除这个属性？", isPresented: $deletingProperty, titleVisibility: .visible) {
                Button("删除属性", role: .destructive) {
                    perform { try await save(["name": field.id, "remove": true]); dismiss() }
                }
            }
            .alert("无法保存", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") {}
            } message: { Text(failure ?? "") }
            .sheet(item: $editing) { option in
                PropertyOptionSettings(option: option, names: Set(all.map(\.name)), isTag: isTags) { replacement in
                    if isTags {
                        if replacement?.name != option.name {
                            try await changeTag(option.name, replacement?.name)
                            if !query.isEmpty { query = replacement?.name ?? "" }
                        }
                        if let replacement { host.setTagColor(replacement.color, for: replacement.name) }
                    } else {
                        let next = all.compactMap { $0.name == option.name ? replacement : $0 }
                        let selection = selected.compactMap { $0 == option.name ? replacement?.name : $0 }
                        var change = parameters(selection, options: next)
                        change["definition"] = true
                        if let replacement, replacement.name != option.name {
                            change["optionRename"] = ["from": option.name, "to": replacement.name]
                        }
                        try await save(change)
                    }
                }
            }
        }
        .presentationCornerRadius(host.appearance.corners.page)
        .presentationDragIndicator(.visible)
    }

    private func parameters(_ selected: [String], options: [PropertyOption]) -> [String: Any] {
        var change: [String: Any] = ["name": field.id, "type": field.type]
        if field.type == "select" { change["value"] = selected.first ?? "" }
        else { change["value"] = selected }
        if !isTags { change["options"] = options.map(\.record) }
        return change
    }

    private func pick(_ name: String, create: Bool = false, remove: Bool = false, finish: Bool = false) {
        let single = field.type == "select"
        var next = selected
        if remove { next.removeAll { $0 == name } }
        else if single { next = [name] }
        else if next.contains(name) { next.removeAll { $0 == name } }
        else { next.append(name) }

        perform {
            if field.isContentType {
                guard let type = PropertyEntry.contentTypes.first(where: { $0.label == name }) else { return }
                if type.value != field.contentTypeOverride {
                    try await save(["name": "memocard:contentTypeOverride", "type": "text", "value": type.value])
                }
            } else if next != selected || create {
                let choices = create ? options + [PropertyOption(name: name, color: "default")] : options
                var change = parameters(next, options: choices)
                if create && !isTags { change["definition"] = true }
                try await save(change)
            }
            query = ""
            searching = false
            if single || finish { dismiss() }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { failure = error.localizedDescription }
        }
    }
}

private struct PropertyOptionSettings: View {
    @Environment(\.iosAppearance) private var theme
    let option: PropertyOption
    let names: Set<String>
    let isTag: Bool
    let save: (PropertyOption?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var color: String
    @State private var confirming = false
    @State private var info = false
    @State private var busy = false
    @State private var failure: String?
    private let palette = [("default", "默认"), ("brown", "棕色"), ("orange", "橙色"), ("yellow", "黄色"),
                           ("green", "绿色"), ("blue", "蓝色"), ("purple", "紫色"), ("pink", "粉色"), ("red", "红色")]

    init(option: PropertyOption, names: Set<String>, isTag: Bool, save: @escaping (PropertyOption?) async throws -> Void) {
        self.option = option
        self.names = names
        self.isTag = isTag
        self.save = save
        _name = State(initialValue: option.name)
        _color = State(initialValue: option.color)
    }
    private var cleaned: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return isTag ? trimmed.lowercased() : trimmed
    }
    private var invalid: String? {
        if cleaned == option.name { return nil }
        if names.contains(cleaned) { return "这个名称已存在。" }
        if isTag && (cleaned.contains("/") || inlineTags("#" + cleaned) != [cleaned]) { return "请输入有效的标签名称。" }
        if cleaned.isEmpty || (!isTag && cleaned.count > 100) { return "请输入 1 至 100 个字符。" }
        return nil
    }
    var body: some View {
        NavigationStack {
            IOSForm {
                VStack(alignment: .leading, spacing: 6) {
                    IOSFormSection {
                        HStack {
                            TextField("名称", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                            Button { info = true } label: {
                                Image(systemName: "info.circle.fill").foregroundStyle(theme.secondaryIcon)
                            }.buttonStyle(.plain).accessibilityLabel("编辑范围")
                        }.iosFormRow()
                    }
                    Group {
                        if let invalid { Text(invalid).foregroundStyle(theme.errorText) }
                        else if isTag { Text("重命名会更新整个笔记库中使用此标签的笔记。") }
                    }
                    .font(.footnote).foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, IOSGroupedList.rowInset)
                }
                IOSFormSection {
                    Button(role: .destructive) { confirming = true } label: {
                        Label("删除", systemImage: "trash")
                    }.buttonStyle(IOSFormActionStyle())
                }
                IOSFormSection(heading: "颜色") {
                    ForEach(palette, id: \.0) { key, label in
                        Button { color = key } label: {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: theme.corners.inner)
                                    .fill(IOSAppearance.tagFill(key))
                                    .frame(width: 24, height: 24)
                                Text(label)
                                Spacer()
                                if color == key { Image(systemName: "checkmark") }
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(IOSFormActionStyle())
                        .overlay(alignment: .top) { if key != palette.first?.0 { IOSGroupedDivider() } }
                        .accessibilityLabel(label).accessibilityAddTraits(color == key ? .isSelected : [])
                    }
                }
                if let failure { Text(failure).foregroundStyle(theme.errorText) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { PropertyPill(value: cleaned.isEmpty ? option.name : cleaned, color: color) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if cleaned == option.name && color == option.color { dismiss() }
                        else { commit(PropertyOption(name: cleaned, color: color)) }
                    }.disabled(invalid != nil).accessibilityIdentifier("option-settings-done")
                }
            }
            .disabled(busy).interactiveDismissDisabled(busy)
            .confirmationDialog("从整个笔记库删除「" + option.name + "」？", isPresented: $confirming, titleVisibility: .visible) {
                Button("删除", role: .destructive) { commit(nil) }
            }
            .alert("编辑范围", isPresented: $info) { Button("好") {} } message: {
                Text(isTag ? "重命名和删除会更新笔记库中的标签。颜色保存在此设备。" : "名称与颜色会应用到笔记库中使用此选项的所有笔记。")
            }
        }.presentationCornerRadius(theme.corners.page).presentationDragIndicator(.visible)
    }
    private func commit(_ replacement: PropertyOption?) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await save(replacement); dismiss() } catch { failure = error.localizedDescription }
        }
    }
}
