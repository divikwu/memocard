// Positions refer to the current actions, so selection, icons and badges never use cached values.
struct NativeSidebarTagIndex {
    let roots: [Int]
    private let childrenByPath: [String: [Int]]

    init(paths: [String?]) {
        var roots: [Int] = []
        var children: [String: [Int]] = [:]
        for (index, path) in paths.enumerated() {
            guard let path else { roots.append(index); continue }
            if let slash = path.lastIndex(of: "/") {
                children[String(path[..<slash]), default: []].append(index)
            } else {
                roots.append(index)
            }
        }
        self.roots = roots
        childrenByPath = children
    }

    func children(of path: String?) -> [Int] {
        guard let path else { return [] }
        return childrenByPath[path] ?? []
    }
}

#if os(iOS)
import SwiftUI
import UIKit

struct NativeNavigationSidebar: View {
    let host: NativeHost
    @State private var theme: IOSAppearance
    @ObservedObject private var surfaceState: NativeSurfaceState
    @ObservedObject private var appearance: NativeSurfaceAppearanceState
    @State private var snapshot: NativeSurface?
    @State private var pinnedOpen = true
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var navigationIconSize: CGFloat = 20
    @ScaledMetric(relativeTo: .subheadline) private var tagIconSize: CGFloat = 16
    private static let logo = UIImage(named: "MemoCardLogo")
    init(host: NativeHost) {
        self.host = host
        _theme = State(initialValue: host.appearance)
        surfaceState = host.nativeSurfaceStore.state(for: "navigation")
        appearance = host.nativeSurfaceStore.appearance
    }
    private var surface: NativeSurface? {
        surfaceState.surface.flatMap { $0.presented == true ? $0 : nil } ?? snapshot
    }
    private var radius: CGFloat { surface?.rowRadius.map { CGFloat($0) } ?? theme.corners.element }
    private func actions(_ id: String) -> [NativeAction] { surface?.sections?.first { $0.id == id }?.actions ?? [] }
    private func color(_ key: String) -> Color {
        if let rgba = appearance.value.palette?[key], rgba.count == 4 {
            return Color(.sRGB, red: rgba[0] / 255, green: rgba[1] / 255, blue: rgba[2] / 255, opacity: rgba[3] / 255)
        }
        switch key {
        case "sidebar-foreground": return theme.primaryText
        case "muted-foreground": return theme.secondaryText
        case "sidebar-icon": return theme.secondaryIcon
        case "sidebar-disabled": return Color(uiColor: theme.foreground.disabledText)
        case "icon-disabled": return Color(uiColor: theme.foreground.disabledIcon)
        default: break
        }
        return key == "sidebar" || key == "sidebar-accent" ? Color(uiColor: .secondarySystemBackground) : key == "sidebar-border" ? Color(uiColor: IOSSemanticColors.border) : .primary
    }
    private func send(_ id: String) { if let surface { host.nativeAction(surface, id) } }
    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 0) {
                header.fixedSize(horizontal: false, vertical: true)
                ScrollView { pinnedTags }.frame(minHeight: SidebarTokens.touchTargetSize)
            }
            ScrollView { VStack(spacing: 0) { header; pinnedTags } }
        }
        .scrollIndicators(.never)
        .modifier(IOSProductText()).foregroundStyle(color("sidebar-foreground"))
        .background(color("sidebar").ignoresSafeArea())
        .onReceive(host.$appearance) { theme = $0 }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { send("close") }
        .onReceive(surfaceState.$surface) { surface in
            if let current = surface, current.presented == true {
                if snapshot?.resetKey != current.resetKey { pinnedOpen = true }
                snapshot = current
            }
        }
    }
    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Button { send("home") } label: {
                    HStack(spacing: SidebarTokens.contentGap) {
                        if let logo = Self.logo {
                            Image(uiImage: logo).resizable().scaledToFit().frame(width: 32, height: 32)
                        }
                        Text("MemoCard").fontWeight(.semibold)
                        Spacer(minLength: 0)
                    }.padding(.leading, 4).frame(minHeight: SidebarTokens.touchTargetSize).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("MemoCard，返回主页")
                Button { send("vault") } label: {
                    NativeSidebarIcon(symbol: "down", size: 16)
                        .frame(width: SidebarTokens.touchTargetSize, height: SidebarTokens.touchTargetSize)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(color("sidebar-icon"))
                    .accessibilityLabel("笔记库：\(actions("library").first?.title ?? "记忆卡")")
            }
            if let message = surface?.sections?.first(where: { $0.id == "library" })?.message, !message.isEmpty {
                Text(message).foregroundStyle(theme.errorText)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
            VStack(spacing: 2) {
                ForEach(actions("pages")) { item in row(item, primary: true) }
            }
        }.padding(SidebarTokens.horizontalPadding)
    }

    private var pinnedTags: some View {
        VStack(spacing: 4) {
            let pinned = actions("pinned-tags")
            if !pinned.isEmpty {
                Button { pinnedOpen.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("置顶标签").fontWeight(.medium)
                        NativeSidebarIcon(symbol: "right", size: 16).foregroundStyle(color("sidebar-icon")).rotationEffect(.degrees(pinnedOpen ? 90 : 0))
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 12).frame(minHeight: SidebarTokens.touchTargetSize).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(color("muted-foreground"))
                    .accessibilityValue(pinnedOpen ? "已展开" : "已收起")
                if pinnedOpen {
                    LazyVStack(spacing: 2) { ForEach(pinned) { item in row(item, primary: false) } }
                }
            }
            if let error = surface?.error, !error.isEmpty {
                Text(error).foregroundStyle(theme.errorText)
            }
        }.padding(SidebarTokens.horizontalPadding)
    }

    private func row(_ item: NativeAction, primary: Bool) -> some View {
        let disabled = item.disabled == true
        let iconSize = primary ? navigationIconSize : tagIconSize
        return Button { send(item.id) } label: {
            HStack(spacing: primary ? 12 : SidebarTokens.contentGap) {
                if let emoji = item.emoji, !emoji.isEmpty {
                    Text(emoji).font(.system(size: iconSize)).accessibilityHidden(true)
                } else if let icon = item.icon {
                    NativeSidebarIcon(symbol: icon, size: iconSize)
                        .foregroundStyle(color(disabled ? "icon-disabled" : "sidebar-icon"))
                }
                Text(item.title).fontWeight(item.selected == true ? .medium : .regular)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: SidebarTokens.touchTargetSize).contentShape(Rectangle())
        }
        .buttonStyle(NativeSidebarButtonStyle(selected: item.selected == true,
                                              color: color(colorScheme == .dark ? "sidebar-active-dark" : "sidebar-accent"),
                                              radius: primary ? .greatestFiniteMagnitude : radius))
        .disabled(disabled).foregroundStyle(color(disabled ? "sidebar-disabled" : "sidebar-foreground"))
        .accessibilityLabel(item.path ?? item.title)
        .accessibilityAddTraits(item.selected == true ? .isSelected : [])
    }
}

struct NativeMoreNavigation: View {
    let host: NativeHost
    @ObservedObject private var state: NativeSurfaceState

    init(host: NativeHost) {
        self.host = host
        state = host.nativeSurfaceStore.state(for: "navigation")
    }

    var body: some View {
        NavigationStack {
            IOSList {
                if let surface = state.surface {
                    ForEach((surface.sections ?? []).reversed()) { section in
                        let items = (section.actions ?? []).filter { section.id != "pages" || $0.id == "calendar" }
                        if !items.isEmpty {
                            Section {
                                ForEach(items) { item in
                                    Button { host.nativeAction(surface, item.id) } label: {
                                        Label {
                                            Text(item.title)
                                        } icon: {
                                            if let emoji = item.emoji { Text(emoji) }
                                            else if let icon = item.icon { NativeSidebarIcon(symbol: icon, size: 20) }
                                        }
                                    }
                                    .accessibilityIdentifier("more-" + item.id)
                                    .disabled(item.disabled == true)
                                }
                            } header: {
                                if section.id == "library" { Text("笔记库") }
                                else if let title = section.title { Text(title) }
                            } footer: {
                                if let message = section.message { Text(message) }
                            }
                        }
                    }
                    if let error = surface.error, !error.isEmpty { Text(error).foregroundStyle(host.appearance.errorText) }
                }
            }
            .tint(host.appearance.primaryText)
            .navigationTitle("更多")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { if let surface = state.surface { host.nativeAction(surface, "close") } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(host.appearance.corners.page)
        .presentationDragIndicator(.visible)
    }
}

struct NativeSidebarIcon: View {
    let symbol: String
    let size: CGFloat
    var body: some View {
        let image = UIImage(named: "Sidebar-\(symbol)") ?? UIImage(named: "Sidebar-hash")
        Image(uiImage: image ?? UIImage()).renderingMode(.template).resizable().scaledToFit()
            .frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct NativeSidebarButtonStyle: ButtonStyle {
    let selected: Bool
    let color: Color
    let radius: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(selected || configuration.isPressed ? color : .clear, in: RoundedRectangle(cornerRadius: radius))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

#if DEBUG
private enum NativeSidebarPreviewData {
    enum State: String, CaseIterable, Hashable {
        case populated = "示例", empty = "空态", error = "错误"
    }
    static func surfaces(palette: [String: [Double]], state: State = .populated) -> [String: NativeSurface] {
        return ["chrome": NativeSurface(id: "chrome", instance: "sidebar-preview-chrome", kind: "chrome", title: "预览主题", palette: palette),
                "navigation": NativeSurface(
            id: "navigation", instance: "sidebar-preview", kind: "list", title: "MemoCard", presented: true,
            error: state == .error ? "标签加载失败，请稍后重试。" : nil,
            resetKey: "sidebar-preview-\(state.rawValue)", rowRadius: SidebarPreviewPalette.rowRadius,
            sections: [
                NativeSection(id: "pages", actions: [
                    NativeAction(id: "home", title: "主页", icon: "home", selected: true),
                    NativeAction(id: "notes", title: "所有笔记", icon: "notebook"),
                    NativeAction(id: "calendar", title: "日历", icon: "calendar", disabled: true),
                    NativeAction(id: "tags", title: "标签", icon: "hash"),
                ]),
                NativeSection(id: "pinned-tags", actions: state == .populated ? [
                    NativeAction(id: "tag:体验/使用指南", title: "体验/使用指南", icon: "hash", emoji: "📘")
                ] : []),
                NativeSection(id: "library", actions: [NativeAction(id: "vault", title: "侧栏布局示例")]),
            ]
        )]
    }
}

#Preview("侧栏布局", traits: .fixedLayout(width: 326, height: 874)) {
    NativeNavigationSidebar(host: NativeHost(previewSurfaces: NativeSidebarPreviewData.surfaces(palette: SidebarPreviewPalette.light)))
        .preferredColorScheme(.light)
}

#Preview("侧栏 · 深色大字", traits: .fixedLayout(width: 326, height: 874)) {
    NativeNavigationSidebar(host: NativeHost(previewSurfaces: NativeSidebarPreviewData.surfaces(palette: SidebarPreviewPalette.dark)))
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.accessibility5)
}

#Preview("侧栏 · 数据状态", traits: .fixedLayout(width: 326, height: 874)) {
    @Previewable @State var state = NativeSidebarPreviewData.State.populated
    VStack(spacing: 0) {
        Picker("数据状态", selection: $state) {
            ForEach(NativeSidebarPreviewData.State.allCases, id: \.self) { state in
                Text(state.rawValue).tag(state)
            }
        }.pickerStyle(.segmented).padding(8)
        NativeNavigationSidebar(host: NativeHost(previewSurfaces: NativeSidebarPreviewData.surfaces(palette: SidebarPreviewPalette.light, state: state)))
            .id(state)
    }
    .preferredColorScheme(.light)
}

#endif

#endif
