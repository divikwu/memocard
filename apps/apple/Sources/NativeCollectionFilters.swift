#if os(iOS)
import SwiftUI

struct NativeCollectionFilters: View {
    let host: NativeHost
    @ObservedObject var state: NativeSurfaceState
    let instance: String
    @State private var query = ""
    @State private var typesExpanded = true
    @State private var tagsExpanded = true
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var iconSize: CGFloat = 16

    private var theme: IOSAppearance { host.appearance }

    var body: some View {
        NavigationStack {
            if let surface = state.surface, surface.instance == instance {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let types = surface.sections?.first(where: { $0.id == "types" }) {
                            VStack(alignment: .leading, spacing: 4) {
                                sectionHeader("类型", expanded: $typesExpanded)
                                if typesExpanded {
                                    let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 1 : 2)
                                    LazyVGrid(columns: columns, spacing: 8) {
                                        ForEach(types.actions ?? []) { item in
                                            option(item, in: surface, fillsRow: true)
                                        }
                                    }
                                    .padding(12)
                                    .background(theme.card, in: RoundedRectangle(cornerRadius: theme.corners.card))
                                }
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            sectionHeader("标签", expanded: $tagsExpanded)
                            if tagsExpanded { tags(in: surface) }
                        }
                    }
                    .padding(.horizontal, IOSLibraryView.pageMargin)
                    .padding(.bottom, 16)
                }
                .accessibilityIdentifier("collection-filter-options")
                .scrollDismissesKeyboard(.interactively)
                .background(theme.background)
                .navigationTitle(surface.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let clear = surface.primary {
                            Button(clear.title) { query = ""; host.nativeAction(surface, clear.id) }
                                .disabled(clear.disabled == true)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { host.nativeAction(surface, "close") }
                    }
                }
            }
        }
        .tint(theme.primaryText)
        .presentationBackground(theme.background)
        .presentationDetents(host.tags.isEmpty && !textSize.isAccessibilitySize ? [.medium, .large] : [.large])
        .presentationCornerRadius(theme.corners.page)
        .presentationDragIndicator(.visible)
    }

    private func sectionHeader(_ title: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack {
                Text(title).fontWeight(.semibold).foregroundStyle(theme.primaryText)
                Spacer()
                NativeSidebarIcon(symbol: "down", size: 16)
                    .foregroundStyle(theme.secondaryIcon)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 180 : 0))
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "已展开" : "已折叠")
    }

    private func tags(in surface: NativeSurface) -> some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            if !host.tags.isEmpty || !query.isEmpty {
                HStack(spacing: 8) {
                    NativeSidebarIcon(symbol: "search", size: iconSize).foregroundStyle(theme.secondaryIcon)
                    TextField("搜索标签", text: $query, prompt: Text("搜索标签").foregroundColor(theme.secondaryText))
                        .foregroundStyle(theme.primaryText)
                        .accessibilityLabel("搜索筛选标签")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onChange(of: query) { _, text in host.nativeAction(surface, "query", value: text) }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(theme.control, in: Capsule())
            }
            if surface.loading == true {
                ProgressView("正在读取标签…")
            } else if let message = surface.sections?.first(where: { $0.id == "tags" })?.message {
                HStack(spacing: 12) {
                    Image(query.isEmpty ? "EmptyDrawer" : "EmptyLoupe").resizable().scaledToFit()
                        .frame(width: 56, height: 56).foregroundStyle(theme.primaryIcon).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message).fontWeight(.semibold).foregroundStyle(theme.primaryText)
                        Text(!query.isEmpty ? "试试其他关键词。" : host.tags.isEmpty ? "给笔记添加标签后即可筛选。" : "试试其他笔记类型。")
                            .foregroundStyle(theme.secondaryText)
                    }
                }
                .padding(4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach((surface.sections ?? []).filter { $0.id.hasPrefix("group:") }) { group in
                VStack(alignment: .leading, spacing: 4) {
                    if let title = group.title {
                        Text(title).fontWeight(.semibold).foregroundStyle(theme.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                    }
                    NativeTagFlow(spacing: 8) {
                        ForEach(group.actions ?? []) { item in option(item, in: surface, fillsRow: false) }
                    }
                }
            }
        }
        .padding(12)
        .background(theme.card, in: RoundedRectangle(cornerRadius: theme.corners.card))
    }

    private func option(_ item: NativeAction, in surface: NativeSurface, fillsRow: Bool) -> some View {
        let selected = item.selected == true
        return Button {
            host.nativeAction(surface, item.id)
        } label: {
            HStack(spacing: 6) {
                if let emoji = item.emoji { Text(emoji) }
                else {
                    NativeSidebarIcon(symbol: item.icon == "hash" ? "hash" : "tag-" + (item.icon ?? "tag"), size: iconSize)
                        .foregroundStyle(selected ? theme.primaryIcon : theme.secondaryIcon)
                }
                Text(item.title).foregroundStyle(theme.primaryText).fontWeight(selected ? .semibold : .regular)
                if fillsRow { Spacer(minLength: 0) }
                if let count = item.badge {
                    Text(String(count)).monospacedDigit().foregroundStyle(theme.secondaryText).fixedSize()
                }
                if selected {
                    NativeSidebarIcon(symbol: "tag-check", size: iconSize).foregroundStyle(theme.primaryIcon)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
        }
        .buttonStyle(IOSFilterButtonStyle(fill: selected ? theme.controlSelected : theme.control))
        .disabled(item.disabled == true)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.badge.map { "\($0) 条笔记" } ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
