#if os(iOS)
import SwiftUI

struct NativeCollectionFilters: View {
    let host: NativeHost
    @ObservedObject var state: NativeSurfaceState
    let instance: String
    @State private var category: NativeSection?

    var body: some View {
        page(nil)
            .sheet(item: $category) { section in page(section) }
    }

    private func page(_ section: NativeSection?) -> some View {
        IOSGroupedSheet(appearance: host.appearance, title: section.map { $0.title ?? "筛选选项" }) {
            CollectionFilterPage(host: host, state: state, instance: instance, categoryID: section?.id) {
                category = $0
            }
        }
    }
}

struct IOSGroupedSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let appearance: IOSAppearance
    let title: String?
    @ViewBuilder let content: Content

    var body: some View {
        Group {
            if let title {
                NavigationStack {
                    content
                        .navigationTitle(title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { dismiss() }
                            }
                        }
                }
            } else {
                content
            }
        }
        .environment(\.iosAppearance, appearance)
        .tint(appearance.tint)
        .presentationBackground(appearance.background)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

struct IOSGroupedSheetList<Content: View>: View {
    @Environment(\.iosAppearance) private var theme
    var spacing: CGFloat = 8
    var topInset: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
                .padding(.top, topInset)
                .padding(.bottom, 24)
                .padding(.horizontal, IOSGroupedList.rowInset)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
        }
        .background(theme.background)
    }
}

struct IOSGroupedSearchField: View {
    @Environment(\.iosAppearance) private var theme
    @Binding var query: String
    let prompt: String
    let icon: String
    let focused: FocusState<Bool>.Binding
    let identifier: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(theme.primaryIcon)
                .accessibilityHidden(true)
            TextField(prompt, text: $query, prompt: Text(prompt).foregroundStyle(theme.secondaryText))
                .foregroundStyle(theme.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { focused.wrappedValue = false }
                .focused(focused)
                .accessibilityIdentifier(identifier)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.body)
                        .foregroundStyle(theme.secondaryIcon)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, query.isEmpty ? 14 : 2)
        .padding(.vertical, 2)
        .frame(minHeight: 44)
        .background(theme.control, in: Capsule())
        .padding(.horizontal, IOSGroupedList.rowInset)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
    }
}

private struct CollectionFilterPage: View {
    let host: NativeHost
    @ObservedObject var state: NativeSurfaceState
    let instance: String
    let categoryID: String?
    let presentCategory: (NativeSection) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.iosAppearance) private var theme
    @State private var query = ""
    @FocusState private var focused: Bool
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        if let surface = state.surface, surface.instance == instance {
            let sections = surface.sections ?? []
            let categories = sections.filter { $0.icon != nil }
            let category = categories.first { $0.id == categoryID }
            let matchingCategories = categories.filter { term.isEmpty || $0.title?.localizedCaseInsensitiveContains(term) == true }
            let matches = optionGroups(matching: categories.filter { categoryID == nil || $0.id == categoryID })
            let showsTags = categoryID == "tags" || (categoryID == nil && !term.isEmpty)
            let tags = showsTags ? optionGroups(matching: sections.filter { $0.id.hasPrefix("group:") }) : []
            let applied = sections.first { $0.id == "applied" }?.actions ?? []
            VStack(spacing: 0) {
                IOSGroupedSearchField(query: $query, prompt: category?.title.map { "搜索" + $0 } ?? "搜索筛选条件",
                                      icon: "line.3.horizontal.decrease", focused: $focused,
                                      identifier: category == nil ? "collection-filter-search" : "collection-filter-option-search")
                    .padding(.top, categoryID == nil ? 18 : 4)
                    .padding(.bottom, 8)
                IOSGroupedSheetList(spacing: categoryID == nil ? 24 : 8, topInset: categoryID == nil ? 24 : 12) {
                    if let categoryID {
                        let groups = categoryID == "tags" ? tags : matches
                        if groups.isEmpty {
                            status(term.isEmpty ? category?.message ?? "暂无选项" : "没有匹配的筛选条件")
                        } else {
                            groupedOptions(groups, in: surface, fromSearch: false)
                        }
                    } else if term.isEmpty {
                        if !applied.isEmpty {
                            AppliedCollectionFilters(items: applied, categories: categories,
                                                     open: openCategory,
                                                     send: { host.nativeAction(surface, $0) })
                        }
                        categoryList(categories, title: "所有筛选")
                    } else {
                        if !matchingCategories.isEmpty { categoryList(matchingCategories, title: "分类") }
                        ForEach(matches) { group in
                            IOSGroupedSection(heading: group.title) {
                                options(group.actions ?? [], in: surface, fromSearch: true)
                            }
                        }
                        if !tags.isEmpty {
                            IOSGroupedSection(heading: "标签") {
                                groupedOptions(tags, in: surface, fromSearch: true)
                            }
                        }
                        if matchingCategories.isEmpty && matches.isEmpty && tags.isEmpty { status("没有匹配的筛选条件") }
                    }
                    if let error = surface.error { status(error) }
                }
                .accessibilityIdentifier("collection-filter-options")
                .scrollDismissesKeyboard(.interactively)
            }
            .background(theme.background)
            .accessibilityAction(.escape) { dismiss() }
        }
    }

    private func openCategory(_ category: NativeSection) {
        focused = false
        query = ""
        presentCategory(category)
    }

    private func categoryList(_ categories: [NativeSection], title: String) -> some View {
        IOSGroupedSection(heading: title) {
            IOSGroupedRows(items: categories, dividerInset: IOSGroupedList.categoryTextInset, singleLineHeight: IOSGroupedList.rowHeight) { category in
                Button { openCategory(category) } label: {
                    IOSGroupedRowLabel(title: category.title ?? "") {
                        NativeSidebarIcon(symbol: category.icon ?? "tag-layers", size: IOSGroupedList.iconSize)
                    }
                    .padding(.horizontal, IOSGroupedList.rowInset)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: IOSGroupedList.rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("filter-category-" + category.id)
            }
        }
    }

    private func matchesSearch(_ item: NativeAction) -> Bool {
        if term.isEmpty { return true }
        if item.path == "tags" { return IOSTag(name: item.title, count: 0).matches(term) }
        return item.title.localizedCaseInsensitiveContains(term)
    }

    private func optionGroups(matching sections: [NativeSection]) -> [NativeSection] {
        sections.compactMap { section in
            var group = section
            group.actions = section.actions?.filter(matchesSearch)
            return group.actions?.isEmpty == false ? group : nil
        }
    }

    private func groupedOptions(_ groups: [NativeSection], in surface: NativeSurface, fromSearch: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(groups) { group in
                IOSGroupedSection(heading: groups.count > 1 ? group.title : nil) {
                    options(group.actions ?? [], in: surface, fromSearch: fromSearch)
                }
            }
        }
    }

    private func options(_ items: [NativeAction], in surface: NativeSurface, fromSearch: Bool) -> some View {
        IOSChoiceRows(items: items, identifierPrefix: "filter-option-") { item in
            host.nativeAction(surface, item.id)
            if fromSearch {
                focused = false
                query = ""
            }
        }
    }

    private func status(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(theme.secondaryText)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(IOSGroupedCard(singleLineHeight: 48, verticalPadding: 16))
    }
}

struct IOSGroupedRowLabel<Icon: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.iosAppearance) private var theme
    let title: String
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: IOSGroupedList.labelSpacing) {
            icon.foregroundStyle(theme.usesMinimalTheme(in: colorScheme) ? theme.secondaryIcon : theme.primaryIcon)
                .frame(width: IOSGroupedList.iconColumn, alignment: .leading)
                .accessibilityHidden(true)
            Text(title).foregroundStyle(theme.primaryText)
        }
    }
}

struct IOSGroupedRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var dividerInset = IOSGroupedList.rowInset
    var singleLineHeight: CGFloat = IOSGroupedList.rowHeight
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(items) { item in
                row(item).overlay(alignment: .top) {
                    if item.id != items.first?.id {
                        IOSGroupedDivider(leadingInset: dividerInset)
                    }
                }
            }
        }
        .buttonStyle(FilterRowButtonStyle())
        .modifier(IOSGroupedCard(singleLineHeight: singleLineHeight))
    }
}

private struct FilterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct AppliedCollectionFilters: View {
    private static let rowHeight: CGFloat = 54
    @Environment(\.iosAppearance) private var theme
    @ScaledMetric(relativeTo: .body) private var tagHeight = IOSTypography.lineHeight
    @ScaledMetric(relativeTo: .body) private var tagVerticalSpacing = IOSTypography.tagVerticalSpacing
    let items: [NativeAction]
    let categories: [NativeSection]
    let open: (NativeSection) -> Void
    let send: (String) -> Void

    var body: some View {
        let selected = Dictionary(grouping: items, by: \.path)
        IOSGroupedSection(heading: "已应用") {
            IOSGroupedRows(items: categories.filter { selected[$0.id] != nil }, singleLineHeight: Self.rowHeight) { category in
                let values = selected[category.id] ?? []
                let title = category.title ?? ""
                HStack(spacing: 0) {
                    Button { open(category) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Text(title).foregroundStyle(theme.primaryText)
                                .frame(minHeight: tagHeight)
                            NativeTagFlow(spacing: IOSTypography.tagHorizontalSpacing, verticalSpacing: tagVerticalSpacing) {
                                ForEach(values) { item in
                                    PropertyPill(value: item.title, color: item.color)
                                }
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, IOSGroupedList.rowInset)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("编辑\(title)筛选")
                    .accessibilityValue(values.map(\.title).joined(separator: "、"))
                    .accessibilityIdentifier("filter-edit-" + category.id)
                    Button {
                        send("clear:" + category.id)
                    } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold))
                            .foregroundStyle(theme.secondaryIcon)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("移除\(title)筛选")
                    .accessibilityIdentifier("filter-remove-" + category.id)
                }
            }
        }
        .accessibilityIdentifier("collection-filters-applied")
    }
}

struct IOSChoiceRows: View {
    @ScaledMetric(relativeTo: .body) private var checkboxSize: CGFloat = 20
    let items: [NativeAction]
    let identifierPrefix: String
    let select: (NativeAction) -> Void

    var body: some View {
        let iconInset = CollectionFilterOption.iconWidth + CollectionFilterOption.labelSpacing
        let inset = IOSGroupedList.rowInset + checkboxSize + CollectionFilterOption.checkboxSpacing + iconInset
        IOSGroupedRows(items: items, dividerInset: inset, singleLineHeight: CollectionFilterOption.rowHeight) { item in
            CollectionFilterOption(checkboxSize: checkboxSize, item: item) { select(item) }
                .accessibilityIdentifier(identifierPrefix + item.id)
        }
    }
}

private struct CollectionFilterOption: View {
    static let rowHeight: CGFloat = 48
    static let checkboxSpacing: CGFloat = 12
    static let iconWidth: CGFloat = 18
    static let labelSpacing: CGFloat = 8
    @Environment(\.iosAppearance) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let checkboxSize: CGFloat
    let item: NativeAction
    let select: () -> Void

    var body: some View {
        let selected = item.selected == true
        let box = RoundedRectangle(cornerRadius: checkboxSize / 4, style: .continuous)
        Button(action: select) {
            HStack(spacing: Self.checkboxSpacing) {
                box.fill(selected ? Color.black : .clear)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark").font(.system(size: checkboxSize * 0.62, weight: .semibold))
                                .foregroundStyle(.white)
                        } else {
                            box.strokeBorder(theme.secondaryIcon.opacity(contrast == .increased ? 1 : 0.24), lineWidth: 1.5)
                        }
                    }
                    .frame(width: checkboxSize, height: checkboxSize)
                    .accessibilityHidden(true)
                HStack(spacing: Self.labelSpacing) {
                    CollectionFilterGlyph(item: item).frame(width: Self.iconWidth)
                    Text(item.title).foregroundStyle(theme.primaryText)
                }
                Spacer(minLength: 4)
                if let count = item.badge {
                    Text(count, format: .number).font(.subheadline.monospacedDigit())
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize()
                }
            }
            .padding(.horizontal, IOSGroupedList.rowInset)
            .padding(.vertical, 8)
            .frame(minHeight: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .disabled(item.disabled == true)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.badge.map { "\($0) 条笔记" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct CollectionFilterGlyph: View {
    @Environment(\.iosAppearance) private var theme
    let item: NativeAction

    var body: some View {
        Group {
            if let emoji = item.emoji { Text(emoji).font(.subheadline) }
            else {
                NativeSidebarIcon(symbol: item.icon == "hash" ? "hash" : "tag-" + (item.icon ?? "tag"), size: 16)
            }
        }
        .foregroundStyle(item.color.map(IOSAppearance.tagColor) ?? theme.secondaryIcon)
        .accessibilityHidden(true)
    }
}
#endif
