import MemoCardCore
import SwiftUI

private struct TagSheet: Identifiable {
    let id = UUID()
    let group: Bool
    let key: String?
}
struct IOSTagDirectory: View {
    @ObservedObject var host: NativeHost
    @State private var sheet: TagSheet?
    @State private var collapsed: Set<String> = []
    @State private var sortByCount = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                    VStack(alignment: .leading, spacing: 16) {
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
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(initial).fontWeight(.semibold).foregroundStyle(host.appearance.secondaryText)
                                        .accessibilityAddTraits(.isHeader)
                                    rows(sections[initial] ?? [])
                                }
                            }
                        }
                    }
                    .padding(host.appearance.minimal ? 12 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(directoryBackground, in: RoundedRectangle(cornerRadius: host.appearance.corners.card))
                }
            }
            .padding(.horizontal, IOSLibraryView.pageMargin)
            .padding(.vertical, 16)
        }
        .refreshable { await host.refreshData() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button("新建标签") { sheet = TagSheet(group: false, key: nil) }
                    Button("新建标签群组") { sheet = TagSheet(group: true, key: nil) }
                } label: {
                    Label("添加标签", systemImage: "plus")
                        .foregroundStyle(host.appearance.primaryIcon)
                        .contentShape(Rectangle())
                }
                .tint(host.appearance.primaryIcon)
                .accessibilityLabel("添加标签")
                .disabled(host.vault == nil || host.busy)
                if let chrome = host.nativeSurfaces["chrome"] {
                    NativePageMenu(host: host, chrome: chrome) {
                        if UIDevice.current.userInterfaceIdiom != .phone {
                            Button("搜索标签") { host.present("search") }.disabled(host.vault == nil || host.busy)
                        }
                        Picker("标签排序", selection: $sortByCount) {
                            Text("按名称排序").tag(false)
                            Text("按笔记数排序").tag(true)
                        }
                        .pickerStyle(.menu)
                    }
                }
            }
        }
        .sheet(item: $sheet) { item in IOSTagForm(host: host, item: item).presentationCornerRadius(host.appearance.corners.page) }
    }
    private var directoryBackground: Color {
        host.appearance.minimal || host.layout == "list" ? host.appearance.collection : .clear
    }

    private func groupDirectory(sorted: [IOSTag]) -> some View {
        let groups = host.preferences.groups.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(groups, id: \.id) { group in
                let open = !collapsed.contains(group.id)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Button {
                            if open { collapsed.insert(group.id) } else { collapsed.remove(group.id) }
                        } label: {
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
                                Spacer(minLength: 0)
                                NativeSidebarIcon(symbol: open ? "down" : "right", size: 14)
                                    .foregroundStyle(host.appearance.secondaryIcon)
                                    .frame(width: 44, height: 44)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(IOSRowHighlightStyle(radius: host.appearance.corners.element)).accessibilityLabel(group.name)
                        .accessibilityValue(open ? "已展开" : "已收起")
                        Menu {
                            Button("编辑群组") { sheet = TagSheet(group: true, key: group.id) }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                        .foregroundStyle(host.appearance.secondaryIcon).accessibilityLabel("群组操作 " + group.name)
                    }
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
                                .frame(width: 20).padding(.bottom, 6).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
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
            HStack(spacing: chips ? 2 : 8) {
                Button {
                    host.navigate(.notes, tag: tag.name)
                } label: {
                    HStack(spacing: chips ? 6 : 8) {
                        let action = host.tagAction(tag.name)
                        if let emoji = action.emoji {
                            Text(emoji)
                        } else {
                            NativeSidebarIcon(
                                symbol: action.icon == "hash" ? "hash" : "tag-" + (action.icon ?? "tag"), size: 18)
                                .foregroundStyle(colors[tag.name].map { IOSAppearance.tagColor($0) } ?? host.appearance.secondaryIcon)
                        }
                        if chips {
                            Text(tag.name).lineLimit(1)
                                .foregroundStyle(IOSAppearance.tagColor(colors[tag.name]))
                        } else {
                            titleAndDescription(tag.name, host.preferences.labels[tag.name])
                            Spacer(minLength: 4)
                        }
                        Text(String(tag.count)).monospacedDigit()
                            .fixedSize().foregroundStyle(host.appearance.secondaryText)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(IOSRowHighlightStyle(radius: host.appearance.corners.element))
                .accessibilityLabel(tag.name).accessibilityValue("\(tag.count) 条笔记")
                Menu {
                    Button("编辑标签") { sheet = TagSheet(group: false, key: tag.name) }
                    Button(host.preferences.pinned.contains(tag.name) ? "取消置顶" : "置顶标签") {
                        host.run {
                            try await host.changePreferences {
                                if $0.pinned.contains(tag.name) {
                                    $0.pinned.removeAll { $0 == tag.name }
                                } else {
                                    $0.pinned.append(tag.name)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: chips ? 32 : 44, height: 44)
                }.foregroundStyle(host.appearance.secondaryIcon).accessibilityLabel("管理 " + tag.name)
            }
            .padding(.leading, chips ? 12 : 0)
            .padding(.trailing, chips ? 4 : 0)
            .background {
                if chips {
                    Capsule().fill(IOSAppearance.tagFill(colors[tag.name])).padding(.vertical, 4)
                }
            }
            .overlay(alignment: .bottom) {
                if !chips && tag.id != tags.last?.id { IOSDivider().padding(.leading, 26) }
            }
        }
        if chips {
            NativeTagFlow(spacing: 8) { items }
        } else {
            LazyVStack(spacing: 0) { items }
        }
    }
}

private struct IOSTagForm: View {
    @ObservedObject var host: NativeHost
    let item: TagSheet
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

    init(host: NativeHost, item: TagSheet) {
        self.host = host
        self.item = item
        let group = item.group ? host.preferences.groups.first { $0.id == item.key } : nil
        let tag = item.group ? nil : item.key
        _name = State(initialValue: group?.name ?? tag ?? "")
        _details = State(initialValue: group?.description ?? tag.flatMap { host.preferences.labels[$0] } ?? "")
        _glyph = State(initialValue: group?.icon ?? tag.flatMap { host.preferences.icons[$0] } ?? "")
        _color = State(initialValue: group?.color ?? "default")
        let groups = tag.map { name in host.preferences.groups.filter { $0.tags.contains(name) }.map(\.id) }
        _members = State(initialValue: Set(group?.tags ?? groups ?? []))
    }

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
        NavigationStack {
            IOSForm {
                Section("名称") {
                    HStack(spacing: 12) {
                        Button { choosingIcon = true } label: {
                            TagFormGlyph(value: glyph, group: item.group, color: color)
                                .frame(width: 44, height: 44)
                                .background(host.appearance.control, in: RoundedRectangle(cornerRadius: host.appearance.corners.element))
                        }
                        .buttonStyle(.plain).accessibilityLabel("更换图标").accessibilityValue(TagGlyphPicker.name(for: glyph))
                        TextField(item.group ? "群组名称" : "标签名称", text: $name)
                            .accessibilityLabel("名称").autocorrectionDisabled().textInputAutocapitalization(.never)
                    }
                }
                Section("说明") {
                    TextField("添加说明…", text: $details, axis: .vertical)
                        .lineLimit(2...5).accessibilityLabel("说明")
                }
                Section {
                    NavigationLink {
                        TagMembershipPicker(appearance: host.appearance, title: membershipTitle, choices: choices, group: item.group, selected: $members)
                    } label: {
                        let selectedNames = choices.filter { members.contains($0.id) }.map(\.title)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(membershipTitle)
                                Spacer()
                                Text("\(members.count)").monospacedDigit().foregroundStyle(host.appearance.secondaryText)
                            }
                            if !selectedNames.isEmpty {
                                Text(selectedNames.joined(separator: "、"))
                                    .foregroundStyle(host.appearance.secondaryText).lineLimit(2)
                            }
                        }
                    }
                    .accessibilityIdentifier("tag-form-membership")
                    if item.group {
                        Picker("群组颜色", selection: $color) {
                            ForEach(TagFormGlyph.colors, id: \.0) { key, title in
                                Label { Text(title) } icon: {
                                    Circle().fill(IOSAppearance.tagColor(key)).frame(width: 12, height: 12)
                                }.tag(key)
                            }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(host.appearance.errorText).accessibilityAddTraits(.updatesFrequently) }
                if item.key != nil {
                    Section {
                        Button(item.group ? "删除群组" : "删除标签", role: .destructive) { deleting = true }
                    }
                }
            }
            .disabled(saving).scrollDismissesKeyboard(.interactively)
            .navigationTitle(item.group ? (item.key == nil ? "新建标签群组" : "编辑标签群组") : (item.key == nil ? "新建标签" : "编辑标签"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $choosingIcon) {
                TagGlyphPicker(appearance: host.appearance, value: $glyph, group: item.group, color: color)
            }
            .toolbar {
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
        guard !saving else { return }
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
                if !item.group, let source = item.key, delete || source != key.lowercased() {
                    try await host.changeTag(source, to: delete ? nil : key.lowercased())
                    if delete {
                        dismiss()
                        return
                    }
                }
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
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct TagFormGlyph: View {
    let value: String
    let group: Bool
    let color: String
    static let colors = [("default", "默认"), ("brown", "棕色"), ("orange", "橙色"), ("yellow", "黄色"),
                         ("green", "绿色"), ("blue", "蓝色"), ("purple", "紫色"), ("pink", "粉色"), ("red", "红色")]

    var body: some View {
        if value.isEmpty || value.hasPrefix("icon:") {
            let symbol = value.isEmpty ? (group ? "tag-folder" : "hash") : "tag-" + String(value.dropFirst(5))
            NativeSidebarIcon(symbol: symbol, size: 20).foregroundStyle(IOSAppearance.tagColor(color))
        } else {
            Text(value).lineLimit(1)
        }
    }
}

private struct TagGlyphPicker: View {
    let appearance: IOSAppearance
    @Binding var value: String
    let group: Bool
    let color: String
    @Environment(\.dismiss) private var dismiss
    @State private var emoji: Bool
    @State private var query = ""
    private static let icons = [
        ("note", "笔记"), ("file", "文件"), ("folder", "文件夹"), ("book", "书籍"),
        ("bookmark", "书签"), ("task", "任务"), ("check", "完成"), ("calendar", "日历"),
        ("clock", "时钟"), ("flag", "旗帜"), ("star", "星标"), ("target", "目标"),
        ("sticky-note", "便签"), ("notebook", "笔记本"), ("files", "多个文件"), ("archive", "归档"),
        ("pin", "图钉"), ("checklist", "清单"), ("grid", "网格"), ("layers", "图层"),
        ("user", "人物"), ("team", "团队"), ("mail", "邮件"), ("comment", "评论"),
        ("link", "链接"), ("tag", "标签"), ("edit", "编辑"), ("idea", "灵感"),
        ("chart", "图表"), ("database", "数据库"), ("code", "代码"), ("shield", "安全"),
        ("briefcase", "公文包"), ("presentation", "演示"), ("brush", "画笔"), ("ai", "人工智能"),
        ("settings", "设置"), ("wrench", "扳手"), ("shopping-bag", "购物袋"), ("rocket", "火箭"),
        ("image", "图片"), ("camera", "相机"), ("music", "音乐"), ("headphones", "耳机"),
        ("trophy", "奖杯"), ("gift", "礼物"), ("home", "家"), ("location", "地点"),
        ("globe", "地球"), ("airplane", "旅行"), ("coffee", "咖啡"), ("leaf", "叶子"),
        ("paw", "动物"), ("sun", "太阳"), ("moon", "月亮"), ("fire", "火焰"),
        ("video", "视频"), ("dumbbell", "健身"), ("game", "游戏"), ("wallet", "钱包"),
        ("restaurant", "餐饮"), ("health", "健康"), ("laptop", "笔记本电脑"), ("phone", "手机"),
    ]
    private static let emojis = [("📚", "书籍"), ("🗂️", "文件夹"), ("💡", "灵感"), ("⭐", "星标"),
                                 ("🎨", "设计"), ("💼", "工作"), ("📝", "笔记"), ("🎯", "目标"),
                                 ("🌱", "生活"), ("📅", "日历"), ("📷", "摄影"), ("🧩", "项目")]

    static func name(for value: String) -> String {
        if value.isEmpty { return "默认" }
        if value.hasPrefix("icon:") {
            let key = String(value.dropFirst(5))
            return icons.first { $0.0 == key }?.1 ?? key
        }
        return value
    }

    init(appearance: IOSAppearance, value: Binding<String>, group: Bool, color: String) {
        self.appearance = appearance
        _value = value
        self.group = group
        self.color = color
        _emoji = State(initialValue: !value.wrappedValue.isEmpty && !value.wrappedValue.hasPrefix("icon:"))
    }
    var body: some View {
        IOSList {
            Picker("图标类型", selection: $emoji) {
                Text("图标").tag(false)
                Text("Emoji").tag(true)
            }.pickerStyle(.segmented)
            Section {
                let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let custom = needle.count == 1 && needle.unicodeScalars.contains { $0.properties.isEmoji && $0.value > 127 || $0.value == 0xFE0F }
                var options: [(String, String)] {
                    if emoji && custom { return [(needle, needle)] }
                    return (emoji ? Self.emojis : Self.icons).filter {
                        needle.isEmpty || $0.0.localizedCaseInsensitiveContains(needle) || $0.1.localizedCaseInsensitiveContains(needle)
                    }
                }
                if options.isEmpty {
                    IOSLibraryEmptyState(appearance: appearance, art: "EmptyLoupe", title: emoji ? "没有匹配的 Emoji" : "没有匹配的图标",
                                         detail: emoji ? "试试其他关键词，或直接输入 Emoji。" : "试试其他关键词。")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(options, id: \.0) { key, label in
                            let choice = emoji ? key : "icon:" + key
                            Button {
                                value = choice
                                dismiss()
                            } label: {
                                TagFormGlyph(value: choice, group: group, color: color).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(value == choice ? appearance.controlSelected : .clear, in: RoundedRectangle(cornerRadius: appearance.corners.element))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(label)
                                .accessibilityAddTraits(value == choice ? .isSelected : [])
                        }
                    }
                }
            }
            Button("恢复默认图标") { value = ""; dismiss() }
        }
        .contentMargins(.horizontal, IOSLibraryView.pageMargin, for: .scrollContent)
        .navigationTitle("选择图标").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: emoji ? "搜索或输入 Emoji" : "搜索图标")
        .onChange(of: emoji) { query = "" }
    }
}

private struct TagMembershipPicker: View {
    let appearance: IOSAppearance
    let title: String
    let choices: [NativeAction]
    let group: Bool
    @Binding var selected: Set<String>
    @State private var query = ""
    var body: some View {
        IOSList {
            let matching = choices.filter { query.isEmpty || IOSTag(name: $0.title, count: 0).matches(query) }
            if matching.isEmpty {
                IOSLibraryEmptyState(appearance: appearance, art: choices.isEmpty ? "EmptyDrawer" : "EmptyLoupe",
                                     title: choices.isEmpty ? (group ? "还没有标签" : "还没有标签群组") : "没有匹配结果",
                                     detail: choices.isEmpty ? (group ? "先在标签页新建标签。" : "先在标签页新建群组。") : "试试其他关键词。")
            }
            ForEach(matching) { choice in
                let checked = selected.contains(choice.id)
                Button {
                    if checked { selected.remove(choice.id) } else { selected.insert(choice.id) }
                } label: {
                    HStack(spacing: 10) {
                        if let emoji = choice.emoji { Text(emoji) }
                        else {
                            NativeSidebarIcon(symbol: choice.icon == "hash" ? "hash" : "tag-" + (choice.icon ?? "folder"), size: 18)
                                .foregroundStyle(IOSAppearance.tagColor(choice.color))
                        }
                        Text(choice.title)
                        Spacer()
                        if checked { Image(systemName: "checkmark") }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(choice.title)
                    .accessibilityAddTraits(checked ? .isSelected : [])
            }
        }
        .contentMargins(.horizontal, IOSLibraryView.pageMargin, for: .scrollContent)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: group ? "搜索标签" : "搜索群组")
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
            func renamed(_ names: [String]) -> [String] {
                var seen = Set<String>()
                return names.compactMap { $0 == source ? destination : $0 }.filter { seen.insert($0).inserted }
            }
            prefs.pinned = renamed(prefs.pinned)
            for i in prefs.groups.indices { prefs.groups[i].tags = renamed(prefs.groups[i].tags) }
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
    }
}
