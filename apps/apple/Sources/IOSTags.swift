import MemoCardCore
import SwiftUI

struct TagSheet: Identifiable {
    let id = UUID()
    let group: Bool
    let key: String?
}

extension NativeAction {
    init(id: String, title: String, glyph: String, defaultIcon: String) {
        let symbol = glyph.hasPrefix("icon:")
        self.init(id: id, title: title, icon: symbol ? String(glyph.dropFirst(5)) : defaultIcon,
                  emoji: glyph.isEmpty || symbol ? nil : glyph)
    }
}

struct IOSTagIcon: View {
    let action: NativeAction
    let color: Color
    let size: CGFloat

    var body: some View {
        if let emoji = action.emoji {
            Text(emoji)
        } else {
            NativeSidebarIcon(symbol: action.icon == "hash" ? "hash" : "tag-" + (action.icon ?? "tag"), size: size)
                .foregroundStyle(color)
        }
    }
}

extension View {
    func tagFormSheet(host: NativeHost, item: Binding<TagSheet?>,
                      changeTag: ((String, String?) async throws -> Void)? = nil) -> some View {
        sheet(item: item) { item in
            IOSGroupedSheet(appearance: host.appearance, title: nil) {
                IOSTagForm(host: host, item: item, changeTag: changeTag ?? { try await host.changeTag($0, to: $1) })
            }
        }
    }
}

private enum TagFormLayout {
    static let minimumRowHeight: CGFloat = 48
    static var card: IOSGroupedCard { IOSGroupedCard(singleLineHeight: minimumRowHeight) }
}

private extension View {
    func tagFormRow() -> some View {
        padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: TagFormLayout.minimumRowHeight, alignment: .leading)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .contentShape(Rectangle())
    }
}

private struct TagGroupPressed: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

private struct TagGroupButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.preference(key: TagGroupPressed.self, value: configuration.isPressed)
    }
}

struct IOSTagDirectory: View {
    private static let rowInsets = EdgeInsets(top: 0, leading: IOSLibraryView.listRowInset, bottom: 0, trailing: 4)
    private static let rowHeight: CGFloat = 44
    private static let sectionSpacing: CGFloat = 8
    private static let groupInset: CGFloat = 8
    private static let chipHorizontalPadding: CGFloat = 12
    @ObservedObject var host: NativeHost
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var sheet: TagSheet?
    @State private var collapsed: Set<String> = []
    @State private var sortByCount = false
    @ScaledMetric(relativeTo: .subheadline) private var sectionTitleSize: CGFloat = 14
    private var rowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: host.appearance.corners.element, style: .circular)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: IOSLibraryView.tabContentSpacing) {
                IOSSegments(
                    titles: ["全部", "标签群组"], selection: Binding(get: { host.groupTab ? 1 : 0 }, set: { host.groupTab = $0 == 1 })
                ).frame(height: IOSSegments.height)
                let sorted = host.tags.map { (tag: $0, key: $0.sortKey) }.sorted { a, b in
                    if sortByCount && a.tag.count != b.tag.count { return a.tag.count > b.tag.count }
                    let order = a.key.localizedStandardCompare(b.key)
                    return order == .orderedSame ? a.tag.name < b.tag.name : order == .orderedAscending
                }.map(\.tag)
                let isEmpty = host.groupTab ? host.preferences.groups.isEmpty : sorted.isEmpty
                if host.busy {
                    ProgressView("正在打开笔记库…").frame(maxWidth: .infinity)
                } else if host.vault == nil {
                    IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyPlug", title: "连接笔记库后查看标签", detail: "打开笔记库即可查看标签和群组。") {
                        Button("打开笔记库") { host.pickVault() }
                    }
                } else if isEmpty {
                    emptyDirectory
                } else {
                    VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                        if host.groupTab {
                            groupDirectory(sorted: sorted)
                        } else if sortByCount {
                            rows(sorted)
                        } else {
                            let sections = Dictionary(grouping: sorted) { tag in
                                let initial = tag.sortKey.prefix(1).uppercased()
                                return initial.range(of: "^[A-Z0-9]$", options: .regularExpression) == nil ? "其他" : initial
                            }
                            ForEach(sections.keys.sorted(), id: \.self) { initial in
                                let chips = host.layout == "cards"
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(initial)
                                        .font(.system(size: sectionTitleSize, weight: .regular))
                                        .foregroundStyle(host.appearance.secondaryText)
                                        .accessibilityAddTraits(.isHeader)
                                        .padding(.top, chips ? Self.groupInset : 0)
                                        .padding(.leading, chips ? Self.groupInset + Self.chipHorizontalPadding : Self.rowInsets.leading)
                                    rows(sections[initial] ?? [])
                                }
                                .padding(.vertical, host.layout == "list" ? Self.groupInset : 0)
                            }
                        }
                    }
                    .padding(host.appearance.listModuleInset(in: colorScheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(directoryBackground, in: RoundedRectangle(cornerRadius: host.appearance.corners.card))
                }
            }
            .padding(.horizontal, IOSLibraryView.pageMargin)
            .padding(.vertical, 16)
        }
        .refreshable { await host.refreshData() }
        .toolbar {
            if host.directoryTag == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    NativeToolbarButtonPair(appearance: host.appearance) {
                        addMenu
                        if let chrome = host.nativeSurfaces["chrome"] {
                            NativePageMenu(host: host, chrome: chrome, hitSize: 44) {
                                NativeCollectionLayoutMenu(host: host, chrome: chrome)
                                if UIDevice.current.userInterfaceIdiom != .phone {
                                    Button("搜索标签", systemImage: "magnifyingglass") { host.present("search") }.disabled(host.vault == nil || host.busy)
                                }
                                Menu("标签排序", systemImage: "arrow.up.arrow.down") {
                                    Picker("标签排序", selection: $sortByCount) {
                                        Text("按名称排序").tag(false)
                                        Text("按笔记数排序").tag(true)
                                    }
                                    .pickerStyle(.inline)
                                    .labelsHidden()
                                }
                            }
                        }
                    }
                }
            }
        }
        .tagFormSheet(host: host, item: $sheet)
    }

    private var addMenu: some View {
        Menu {
            Button("新建标签") { sheet = TagSheet(group: false, key: nil) }
            Button("新建标签群组") { sheet = TagSheet(group: true, key: nil) }
        } label: {
            Image("Tags-add").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 20, height: 20)
                .foregroundStyle(host.appearance.primaryIcon)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("添加标签")
        .disabled(host.vault == nil || host.busy)
    }

    private var directoryBackground: Color {
        host.appearance.usesMinimalTheme(in: colorScheme) || host.layout == "list" ? host.appearance.collection : .clear
    }

    private func groupDirectory(sorted: [IOSTag]) -> some View {
        let groups = host.preferences.groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(groups, id: \.id) { group in
                let open = !collapsed.contains(group.id)
                VStack(alignment: .leading, spacing: 0) {
                    groupHeader(group, open: open)
                    if open {
                        let names = Set(group.tags)
                        let members = sorted.filter { names.contains($0.name) }
                        Group {
                            if members.isEmpty {
                                Text("还没有添加标签").foregroundStyle(host.appearance.secondaryText)
                                    .frame(minHeight: 36)
                            } else {
                                rows(members)
                            }
                        }
                        .padding(.leading, 28)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color.iosDivider).frame(width: 1)
                                .frame(width: 20).accessibilityHidden(true)
                        }
                        .padding(.leading, Self.rowInsets.leading)
                        .padding(.trailing, host.layout == "list" ? Self.rowInsets.trailing : 12)
                    }
                }
            }
        }
    }

    private func groupHeader(_ group: IOSGroup, open: Bool) -> some View {
        func toggle() {
            if open { collapsed.insert(group.id) } else { collapsed.remove(group.id) }
        }

        return HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Group {
                        if let glyph = group.icon, !glyph.isEmpty && !glyph.hasPrefix("icon:") {
                            Text(glyph)
                        } else {
                            let symbol = group.icon.flatMap { $0.hasPrefix("icon:") ? String($0.dropFirst(5)) : nil }
                            NativeSidebarIcon(symbol: "tag-" + (symbol ?? "folder"), size: 18)
                                .foregroundStyle(IOSAppearance.tagColor(group.color))
                        }
                    }
                    .frame(width: 20)
                    Text(group.name).foregroundStyle(host.appearance.primaryText).fontWeight(.medium).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(group.name)
            .accessibilityValue(open ? "已展开" : "已收起")
            Button(action: toggle) {
                NativeSidebarIcon(symbol: "right", size: 16)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: open)
                    .frame(width: Self.rowHeight, height: Self.rowHeight).contentShape(Rectangle())
            }
            .foregroundStyle(host.appearance.secondaryIcon)
            .accessibilityHidden(true)
            Menu {
                Button("编辑群组") { sheet = TagSheet(group: true, key: group.id) }
            } label: {
                listMoreLabel
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .foregroundStyle(host.appearance.secondaryIcon)
            .accessibilityLabel("群组操作 " + group.name)
        }
        .buttonStyle(TagGroupButtonStyle())
        .padding(Self.rowInsets)
        .backgroundPreferenceValue(TagGroupPressed.self) { pressed in
            if pressed {
                rowShape.fill(Color(uiColor: IOSSemanticColors.pressed))
            }
        }
    }

    private var listMoreLabel: some View {
        Image(IOSEditorIcon.more.rawValue).renderingMode(.template).resizable().scaledToFit()
            .frame(width: 16, height: 16)
            .frame(width: Self.rowHeight, height: Self.rowHeight).contentShape(Rectangle())
    }

    private func titleAndDescription(_ title: String, _ description: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(host.appearance.primaryText).lineLimit(1)
            if let description, !description.isEmpty {
                Text(description).foregroundStyle(host.appearance.secondaryText).lineLimit(2)
            }
        }.padding(.vertical, 4)
    }

    private var emptyDirectory: some View {
        IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyDrawer", title: host.groupTab ? "还没有标签群组" : "还没有标签",
                             detail: host.groupTab ? "创建群组，把相关标签放在一起。" : "笔记中的标签会显示在这里。") {
            Button(host.groupTab ? "新建标签群组" : "新建标签") { sheet = TagSheet(group: host.groupTab, key: nil) }
        }
    }

    @ViewBuilder private func rows(_ tags: [IOSTag]) -> some View {
        let chips = host.layout == "cards"
        let colors = host.tagColors
        let items = ForEach(tags) { tag in
            let row = Button {
                host.openTag(tag.name)
            } label: {
                let count = Text(String(tag.count)).monospacedDigit()
                    .fixedSize().foregroundStyle(host.appearance.secondaryText)
                HStack(spacing: chips ? 6 : 8) {
                    IOSTagIcon(action: host.tagAction(tag.name),
                               color: colors[tag.name].map { IOSAppearance.tagColor($0) } ?? host.appearance.secondaryIcon,
                               size: 18)
                        .frame(width: chips ? nil : 20)
                    if chips {
                        Text(tag.name).lineLimit(1)
                            .foregroundStyle(IOSAppearance.tagColor(colors[tag.name]))
                        count.font(.caption).opacity(0.84)
                    } else {
                        titleAndDescription(tag.name, host.preferences.labels[tag.name])
                        Spacer(minLength: 4)
                        count.frame(minWidth: Self.rowHeight)
                    }
                }
                .padding(.horizontal, chips ? Self.chipHorizontalPadding : 0)
                .frame(minHeight: chips ? 36 : Self.rowHeight)
                .contentShape(chips ? AnyShape(Capsule(style: .circular)) : AnyShape(Rectangle()))
            }
            .accessibilityLabel(tag.name).accessibilityValue("\(tag.count) 条笔记")
            if chips {
                row.buttonStyle(IOSRowHighlightStyle(radius: nil, selectedFill: IOSAppearance.tagFill(colors[tag.name])))
            } else {
                row.buttonStyle(.plain)
                    .overlay(alignment: .bottom) {
                        if tag.id != tags.last?.id { IOSDivider().padding(.leading, 28) }
                    }
                    .clipShape(rowShape)
            }
        }
        if chips {
            NativeTagFlow(spacing: IOSTypography.tagHorizontalSpacing, verticalSpacing: 8) { items }
                .padding(host.groupTab ? .trailing : .horizontal, Self.groupInset)
                .padding(.vertical, Self.groupInset)
                .background {
                    // Give taps in the gaps an exact hit so iOS won't forward them to a nearby tag.
                    Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
                }
        } else {
            LazyVStack(spacing: 0) { items }
                .padding(host.groupTab ? EdgeInsets() : Self.rowInsets)
        }
    }
}

private struct IOSTagForm: View {
    @ObservedObject var host: NativeHost
    let item: TagSheet
    let changeTag: (String, String?) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var details: String
    @State private var glyph: String
    @State private var color: String
    @State private var members: Set<String>
    @State private var choosingIcon = false
    @State private var error: String?
    @State private var deleting = false
    @State private var saving = false
    @State private var renamedTag: String?

    init(host: NativeHost, item: TagSheet, changeTag: @escaping (String, String?) async throws -> Void) {
        self.host = host
        self.item = item
        self.changeTag = changeTag
        let group = item.group ? host.preferences.groups.first { $0.id == item.key } : nil
        let tag = item.group ? nil : item.key
        _name = State(initialValue: group?.name ?? tag ?? "")
        _details = State(initialValue: group?.description ?? tag.flatMap { host.preferences.labels[$0] } ?? "")
        _glyph = State(initialValue: group?.icon ?? tag.flatMap { host.preferences.icons[$0] } ?? "")
        _color = State(initialValue: group?.color ?? tag.flatMap { host.tagColors[$0] } ?? "default")
        let groups = tag.map { name in host.preferences.groups.filter { $0.tags.contains(name) }.map(\.id) }
        _members = State(initialValue: Set(group?.tags ?? groups ?? []))
    }

    private var namePlaceholder: String { item.group ? "群组名称" : "标签名称" }
    private var membershipTitle: String { item.group ? "群组成员" : "加入群组" }
    private var choices: [NativeAction] {
        if item.group {
            return host.tags.map { tag in
                let action = host.tagAction(tag.name)
                return NativeAction(id: tag.name, title: tag.name, icon: action.icon, emoji: action.emoji)
            }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return host.preferences.groups.map { group in
            let glyph = group.icon ?? ""
            return NativeAction(id: group.id, title: group.name,
                                icon: glyph.hasPrefix("icon:") ? String(glyph.dropFirst(5)) : "folder",
                                emoji: glyph.isEmpty || glyph.hasPrefix("icon:") ? nil : glyph, color: group.color)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        IOSSheetNavigationStack {
            IOSGroupedSheetList(spacing: 16, topInset: 12) {
                IOSGroupedSection(heading: "名称") {
                    HStack(spacing: 12) {
                        Button { choosingIcon = true } label: {
                            TagFormGlyph(value: glyph, group: item.group, color: color, iconSize: 16)
                                .frame(width: 32, height: 32)
                                .background(IOSAppearance.tagFill(color), in: Circle())
                                .contentShape(.interaction, Rectangle().inset(by: -6))
                        }
                        .buttonStyle(.plain).accessibilityLabel("更换图标").accessibilityValue(TagGlyphPicker.name(for: glyph))
                        TextField(namePlaceholder, text: $name)
                            .accessibilityLabel("名称").autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                    .padding(8)
                    .modifier(TagFormLayout.card)
                    if !item.group, let original = item.key, name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != original {
                        Text("重命名会更新整个笔记库中使用此标签的笔记。")
                            .font(.footnote).foregroundStyle(host.appearance.secondaryText)
                            .padding(.horizontal, IOSGroupedList.rowInset)
                    }
                }
                IOSGroupedSection(heading: "说明") {
                    TextField("添加说明…", text: $details, axis: .vertical)
                        .accessibilityLabel("说明")
                        .tagFormRow()
                        .modifier(TagFormLayout.card)
                }
                NavigationLink {
                    TagMembershipPicker(appearance: host.appearance, title: membershipTitle, choices: choices, group: item.group, selected: $members)
                } label: {
                    HStack(spacing: 4) {
                        Text(membershipTitle)
                        Spacer()
                        Text("\(members.count)").monospacedDigit().foregroundStyle(host.appearance.controlText)
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                            .foregroundStyle(host.appearance.controlText).accessibilityHidden(true)
                    }.tagFormRow()
                }
                .accessibilityLabel(membershipTitle)
                .accessibilityValue(item.group ? "\(members.count) 个标签" : "\(members.count) 个群组")
                .accessibilityIdentifier("tag-form-membership")
                .buttonStyle(IOSRowHighlightStyle(radius: 0))
                .modifier(TagFormLayout.card)
                TagColorList(color: $color)
                if let error { Text(error).foregroundStyle(host.appearance.errorText).accessibilityAddTraits(.updatesFrequently) }
                if item.key != nil {
                    Button(role: .destructive) { deleting = true } label: {
                        Text(item.group ? "删除群组" : "删除标签").foregroundStyle(host.appearance.errorText)
                            .tagFormRow()
                    }
                    .buttonStyle(IOSRowHighlightStyle(radius: 0))
                    .modifier(TagFormLayout.card)
                }
            }
            .modifier(IOSProductText())
            .foregroundStyle(host.appearance.primaryText)
            .disabled(saving).scrollDismissesKeyboard(.immediately)
            .navigationTitle(item.group ? (item.key == nil ? "新建标签群组" : "编辑标签群组") : (item.key == nil ? "新建标签" : "编辑标签"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $choosingIcon) {
                TagGlyphPicker(appearance: host.appearance, value: $glyph, group: item.group, color: color)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let preview = NativeAction(id: "preview", title: title.isEmpty ? namePlaceholder : title, glyph: glyph,
                                               defaultIcon: item.group ? "folder" : "hash")
                    PropertyPill(action: preview, color: color)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(preview.title)
                        .accessibilityValue(TagGlyphPicker.name(for: glyph) + "，" + (TagColorList.colors.first { $0.id == color }?.title ?? "默认"))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("tag-form-preview")
                }
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .confirmationDialog(item.group ? "删除这个群组？" : "从笔记及笔记库中删除这个标签？", isPresented: $deleting) {
                Button("删除", role: .destructive) { save(delete: true) }
            }
        }.interactiveDismissDisabled(saving)
    }

    private func save(delete: Bool = false) {
        guard !saving, let vault = host.vault else { return }
        var key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !delete && description.utf16.count > 280 {
            error = "说明最多可填写 280 个字符。"
            return
        }
        if !delete && item.group && host.preferences.groups.contains(where: { $0.id != item.key && $0.name.caseInsensitiveCompare(key) == .orderedSame }) {
            error = "这个群组名称已被使用。"
            return
        }
        if !delete && !item.group && key != item.key {
            if key.hasPrefix("#") { key.removeFirst() }
            key = key.lowercased().precomposedStringWithCanonicalMapping
            guard !key.contains("/"), inlineTags("#" + key).first == key else {
                error = "请输入有效的标签名称，不能包含空格、斜线或仅含数字。"
                return
            }
        }
        if !item.group && item.key == nil && host.tags.contains(where: { $0.name == key.lowercased() }) {
            error = "这个标签已存在。"
            return
        }
        error = nil
        saving = true
        Task {
            defer { saving = false }
            do {
                if !item.group, let source = renamedTag ?? item.key, delete || source != key.lowercased() {
                    let destination = delete ? nil : key.lowercased()
                    try await changeTag(source, destination)
                    renamedTag = destination
                    if delete {
                        dismiss()
                        return
                    }
                }
                guard host.vault === vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
                try await host.changePreferences { prefs in
                    if item.group {
                        let id = item.key ?? UUID().uuidString.lowercased()
                        prefs.groups.removeAll { $0.id == id }
                        if !delete {
                            prefs.groups.append(
                                IOSGroup(
                                    id: id, name: key, tags: members.sorted(), icon: glyph, description: description, color: color))
                        }
                    } else {
                        let tag = key.lowercased()
                        prefs.labels[tag] = description
                        prefs.icons[tag] = glyph.isEmpty ? nil : glyph
                        for i in prefs.groups.indices {
                            prefs.groups[i].tags.removeAll { $0 == tag }
                            if members.contains(prefs.groups[i].id) { prefs.groups[i].tags.append(tag) }
                        }
                    }
                }
                if !item.group, host.vault === vault, (host.tagColors[key.lowercased()] ?? "default") != color {
                    host.setTagColor(color, for: key.lowercased())
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct TagFormGlyph: View {
    let value: String
    let group: Bool
    let color: String
    var iconSize: CGFloat = 20

    var body: some View {
        if value.isEmpty || value.hasPrefix("icon:") {
            let symbol = value.isEmpty ? (group ? "tag-folder" : "hash") : "tag-" + String(value.dropFirst(5))
            NativeSidebarIcon(symbol: symbol, size: iconSize).foregroundStyle(IOSAppearance.tagColor(color))
        } else {
            Text(value).lineLimit(1)
        }
    }
}

struct TagGlyphPicker: View {
    let appearance: IOSAppearance
    @Binding var value: String
    let group: Bool
    let color: String
    @Environment(\.dismiss) private var dismiss
    @State private var emoji: Bool
    @State private var hasMoreBelow = false
    @State private var emojiCategory: String
    @State private var iconCategory: String
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private static let allIcons = IOSPropertyIconCatalog.groups.flatMap(\.choices)
    private static let iconCategories = [(id: "all", title: "全部图标", icon: "tag-grid")]
        + IOSPropertyIconCatalog.groups.map { (id: $0.symbol, title: $0.title, icon: $0.symbol) }

    private var category: String { emoji ? emojiCategory : iconCategory }
    private var selectionFill: Color { appearance.controlSelected.opacity(0.55) }
    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func name(for value: String) -> String {
        if value.isEmpty { return "默认" }
        if value.hasPrefix("icon:") {
            let key = String(value.dropFirst(5))
            return allIcons.first { $0.0 == key }?.1 ?? key
        }
        return value
    }

    init(appearance: IOSAppearance, value: Binding<String>, group: Bool, color: String) {
        self.appearance = appearance
        _value = value
        self.group = group
        self.color = color
        let glyph = value.wrappedValue
        let usesEmoji = !glyph.isEmpty && !glyph.hasPrefix("icon:")
        _emoji = State(initialValue: usesEmoji)
        _emojiCategory = State(initialValue: usesEmoji ? IOSEmojiCatalog.category(containing: glyph) : IOSEmojiCatalog.categories[0].id)
        let key = String(glyph.dropFirst(5))
        let iconGroup = glyph.hasPrefix("icon:") ? IOSPropertyIconCatalog.groups.first { $0.choices.contains { $0.0 == key } } : nil
        _iconCategory = State(initialValue: iconGroup?.symbol ?? "all")
    }

    private var options: [(String, String)] {
        let needle = searchTerm
        if emoji { return IOSEmojiCatalog.choices(in: emojiCategory, matching: needle) }
        if needle.isEmpty {
            return IOSPropertyIconCatalog.groups.first { $0.symbol == iconCategory }?.choices ?? Self.allIcons
        }
        return Self.allIcons.filter { $0.0.localizedCaseInsensitiveContains(needle) || $0.1.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        VStack(spacing: 0) {
            IOSGroupedSearchField(query: $query, prompt: emoji ? "搜索或输入 Emoji" : "搜索图标", icon: "magnifyingglass",
                                  focused: $searchFocused, identifier: "tag-glyph-search")
                .padding(.top, 4)
                .padding(.bottom, 8)
            IOSSegments(titles: ["图标", "Emoji"], selection: Binding(get: { emoji ? 1 : 0 }, set: { emoji = $0 == 1 }))
                .frame(height: IOSSegments.height)
                .padding(.horizontal, IOSGroupedList.rowInset)
                .frame(maxWidth: 600)
            pickerCard(options)
                .padding(.horizontal, IOSGroupedList.rowInset)
                .padding(.top, 12)
                .frame(maxWidth: 600)
            Button { value = ""; dismiss() } label: {
                Text("恢复默认图标").foregroundStyle(appearance.primaryText).tagFormRow()
            }
            .buttonStyle(.plain)
            .modifier(TagFormLayout.card)
            .padding(.horizontal, IOSGroupedList.rowInset)
            .padding(.vertical, 8)
            .frame(maxWidth: 600)
        }
        .modifier(IOSProductText())
        .background(appearance.background)
        .navigationTitle("选择图标").navigationBarTitleDisplayMode(.inline)
        .onChange(of: emoji) { query = "" }
    }

    private var emptyResults: some View {
        IOSLibraryEmptyState(appearance: appearance, art: "EmptyLoupe", title: emoji ? "没有匹配的 Emoji" : "没有匹配的图标",
                             detail: emoji ? "试试其他关键词，或直接输入 Emoji。" : "试试其他关键词。")
    }

    private func pickerCard(_ choices: [(String, String)]) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                Group {
                    if choices.isEmpty { emptyResults }
                    else { grid(choices) }
                }
                .padding(8)
                .onGeometryChange(for: Bool.self) { geometry in
                    guard let viewport = geometry.bounds(of: .scrollView) else { return false }
                    return geometry.size.height > viewport.maxY + 1
                } action: { hasMoreBelow = $0 }
            }
            .scrollDismissesKeyboard(.interactively)
            .id(category + query)
            .overlay(alignment: .bottom) {
                if hasMoreBelow {
                    LinearGradient(colors: [appearance.card.opacity(0), appearance.card], startPoint: .top, endPoint: .bottom)
                        .frame(height: 32)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            ViewThatFits(in: .horizontal) {
                categoryButtons
                ScrollView(.horizontal) { categoryButtons }.scrollIndicators(.hidden)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }
        .background(appearance.card)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var categoryButtons: some View {
        HStack(spacing: 0) {
            ForEach(emoji ? IOSEmojiCatalog.categories : Self.iconCategories, id: \.id) { item in
                let selected = item.id == category && searchTerm.isEmpty
                Button {
                    if emoji { emojiCategory = item.id } else { iconCategory = item.id }
                    query = ""
                    searchFocused = false
                } label: {
                    Circle().fill(selected ? selectionFill : .clear)
                        .frame(width: 36, height: 36)
                        .overlay {
                            NativeSidebarIcon(symbol: item.icon, size: 16)
                                .foregroundStyle(selected ? appearance.primaryIcon : appearance.secondaryIcon)
                        }
                        .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func grid(_ choices: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
            ForEach(choices, id: \.0) { key, label in
                let choice = emoji ? key : "icon:" + key
                Button {
                    value = choice
                    dismiss()
                } label: {
                    Circle().fill(value == choice ? selectionFill : .clear)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { TagFormGlyph(value: choice, group: group, color: color) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(label)
                    .accessibilityIdentifier(emoji ? "emoji-" + key : label)
                    .accessibilityAddTraits(value == choice ? .isSelected : [])
            }
        }
    }
}

private struct TagMembershipPicker: View {
    let appearance: IOSAppearance
    let title: String
    let choices: [NativeAction]
    let group: Bool
    @Binding var selected: Set<String>
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var matching: [NativeAction] {
        choices.filter { query.isEmpty || IOSTag(name: $0.title, count: 0).matches(query) }.map { choice in
            var option = choice
            option.selected = selected.contains(choice.id)
            return option
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            IOSGroupedSearchField(query: $query, prompt: group ? "搜索标签" : "搜索群组", icon: "magnifyingglass",
                                  focused: $searchFocused, identifier: "tag-membership-search")
                .padding(.top, 4)
                .padding(.bottom, 8)
            IOSGroupedSheetList {
                let options = matching
                if options.isEmpty {
                    IOSLibraryEmptyState(appearance: appearance, art: choices.isEmpty ? "EmptyDrawer" : "EmptyLoupe",
                                         title: choices.isEmpty ? (group ? "还没有标签" : "还没有标签群组") : "没有匹配结果",
                                         detail: choices.isEmpty ? (group ? "先在标签页新建标签。" : "先在标签页新建群组。") : "试试其他关键词。")
                } else {
                    IOSChoiceRows(items: options, identifierPrefix: "tag-member-") { choice in
                        if selected.contains(choice.id) { selected.remove(choice.id) } else { selected.insert(choice.id) }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .modifier(IOSProductText())
        .background(appearance.background)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

extension NativeHost {
    var tagColors: [String: String] {
        guard let id = status?.vaultId else { return [:] }
        return UserDefaults.standard.dictionary(forKey: "memocard:tag-colors:" + id) as? [String: String] ?? [:]
    }

    func setTagColor(_ color: String?, for name: String) {
        guard let id = status?.vaultId else { return }
        var colors = tagColors
        colors[name] = color == "default" ? nil : color
        objectWillChange.send()
        UserDefaults.standard.set(colors, forKey: "memocard:tag-colors:" + id)
    }

    /// The core checks each write against its source hash. On retry, accept only
    /// destination notes that this batch had already started changing.
    func changeTag(_ source: String, to destination: String?, didWrite: (IOSNote, String) -> Void = { _, _ in }) async throws {
        guard let vault else { return }
        let key = vault.binding.uuidString + ":" + source + ":" + (destination ?? "")
        guard !changingTag else { throw VaultError(code: "BUSY", message: "请等待标签更改完成。") }
        changingTag = true
        defer {
            changingTag = false
            refresh()
        }
        if let destination {
            guard destination != source else { return }
            guard destination.range(of: #"^[\p{L}\p{N}_-]+$"#, options: .regularExpression) != nil,
                destination.range(of: #"[\p{L}_-]"#, options: .regularExpression) != nil
            else { throw VaultError(code: "INVALID_TAG", message: "标签名称不能包含空格、斜线或仅含数字。") }
        }
        func notes(tag: String) async throws -> [IOSNote] {
            var result: [IOSNote] = []
            var cursor: String?
            repeat {
                var params: [String: Any] = ["tags": [tag], "exactTags": true, "limit": 100]
                params["cursor"] = cursor
                let page: IOSPage = try await vault.read("queryNotes", params)
                result += page.notes
                cursor = page.nextCursor
            } while cursor != nil
            return result
        }
        if let destination, tags.contains(where: { $0.name == destination }) {
            let prior = tagChangeAttempts[key] ?? []
            let existing = try await notes(tag: destination)
            guard !prior.isEmpty && existing.allSatisfy({ prior.contains($0.id) }) else {
                throw VaultError(code: "TAG_EXISTS", message: "目标标签已存在。")
            }
        }
        let matches = try await notes(tag: source)
        for note in matches {
            let properties = try await vault.object("getNoteProperties", ["id": note.id])
            guard self.vault === vault, properties["contentHash"] as? String == note.contentHash else {
                throw VaultError(code: "HASH_CONFLICT", message: "笔记库或笔记已变化，请重试。")
            }
            let field = properties["tagProperty"] as? [String: Any]
            let original = field?["value"] as? [String] ?? []
            let tags = original.compactMap { $0.lowercased() == source ? destination : $0 }
            let body = replacingInlineTag(in: note.body, from: source, to: destination)
            var hash = note.contentHash
            tagChangeAttempts[key, default: []].insert(note.id)
            if tags != original {
                let changed: IOSNote = try await vault.read(
                    "updateNoteProperty", ["id": note.id, "baseHash": hash, "type": "list", "name": "tags", "value": tags])
                didWrite(changed, hash)
                hash = changed.contentHash
            }
            if body != note.body {
                let changed = try await vault.read(
                    "saveNote",
                    ["id": note.id, "body": body, "tags": [] as [String], "baseHash": hash, "relativePath": note.relativePath],
                    as: IOSNote.self)
                didWrite(changed, hash)
            }
        }
        guard self.vault === vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
        try await changePreferences { prefs in
            prefs.pinned = replacingTag(source, with: destination, in: prefs.pinned)
            for i in prefs.groups.indices { prefs.groups[i].tags = replacingTag(source, with: destination, in: prefs.groups[i].tags) }
            let label = prefs.labels.removeValue(forKey: source)
            let icon = prefs.icons.removeValue(forKey: source)
            if let destination {
                prefs.labels[destination] = label
                prefs.icons[destination] = icon
            }
        }
        guard self.vault === vault else { throw VaultError(code: "VAULT_CHANGED", message: "笔记库已切换。") }
        if let color = tagColors[source] {
            setTagColor(nil, for: source)
            if let destination { setTagColor(color, for: destination) }
        }
        tagChangeAttempts[key] = nil
        updateTagSelection(source, to: destination)
    }
}

func replacingTag(_ source: String, with destination: String?, in names: [String]) -> [String] {
    var seen = Set<String>()
    return names.compactMap { $0 == source ? destination : $0 }.filter { seen.insert($0).inserted }
}
