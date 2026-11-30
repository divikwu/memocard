import MemoCardCore
import SwiftUI
import UIKit

private struct SelectedFilterBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

struct IOSLibraryView: View {
    static let pageMargin: CGFloat = 12
    @ObservedObject var host: NativeHost
    let noteTransition: Namespace.ID
    @ScaledMetric(relativeTo: .subheadline) private var filterHeight: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        Group {
            if host.libraryEditor == nil, let editor = host.editor {
                IOSEditor(host: host, session: editor).id(editor.draftKey)
            } else if host.page == .drafts || host.page == .trash {
                IOSRecoveryList(host: host, trash: host.page == .trash).id(host.page)
            } else if host.page == .tags {
                IOSTagDirectory(host: host)
            } else if host.page == .calendar {
                IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyDrawer", title: "日历", detail: "日历视图即将推出。")
                    .padding(.horizontal, Self.pageMargin)
                    .padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if host.page == .settings {
                Color.clear
            } else {
                GeometryReader { geometry in
                    let list = host.layout == "list"
                    let home = host.page == .home
                    let compact = geometry.size.width < 768
                    let opening = host.isOpeningVault
                    let showSkeleton = opening || host.showCollectionSkeleton
                    let listWidth = geometry.size.width - 2 * Self.pageMargin
                    ScrollView {
                        VStack(spacing: compact && (home || list) ? 12 : 16) {
                            if home {
                                IOSHomeMascot()
                                if opening {
                                    Capsule().fill(Color(uiColor: IOSSemanticColors.fillSubtle))
                                        .frame(height: IOSSegments.height).accessibilityHidden(true)
                                } else if host.vault != nil {
                                    IOSSegments(
                                        titles: ["最近更新", "已固定"],
                                        selection: Binding(
                                            get: { host.homePinned ? 1 : 0 },
                                            set: {
                                                host.homePinned = $0 == 1
                                                host.reloadCollectionSelection()
                                            })
                                    ).frame(height: IOSSegments.height)
                                }
                            } else if host.vault != nil {
                                collectionFilters
                            }
                            if showSkeleton {
                                noteCollection(list: list, width: listWidth, skeleton: true)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(opening ? "正在打开笔记库…" : "正在加载笔记…")
                            } else if host.vault == nil {
                                IOSOpenFolderGuide(appearance: host.appearance, pickVault: host.pickVault)
                            } else if !host.collectionMatchesSelection && !host.loading {
                                Button("重新加载笔记") { host.reloadCollectionSelection() }
                            } else if host.result.notes.isEmpty {
                                emptyCollection.allowsHitTesting(host.collectionMatchesSelection)
                                    .accessibilityHidden(!host.collectionMatchesSelection)
                            } else {
                                noteCollection(list: list, width: listWidth, skeleton: false)
                                    .allowsHitTesting(host.collectionMatchesSelection)
                                    .accessibilityHidden(!host.collectionMatchesSelection)
                            }
                            if !showSkeleton, host.collectionMatchesSelection, host.result.nextCursor != nil {
                                Button("加载更多") { Task { await host.loadNotes(more: true) } }.disabled(host.loading)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, Self.pageMargin)
                        .padding(.top, home ? 18 : 8)
                        .padding(.bottom, 24)
                    }
                    .scrollDisabled(opening)
                    .refreshable { await host.refreshData() }
                    .id(host.page)
                }
            }
        }
        .tint(host.appearance.tint)
        .alert("操作未完成", isPresented: Binding(get: { host.libraryEditor == nil && host.problem != nil }, set: { if !$0 { host.problem = nil } })) {
            Button("好") { host.problem = nil }
        } message: {
            Text(host.problem ?? "")
        }
    }
    @ViewBuilder private func noteCollection(list: Bool, width: CGFloat, skeleton: Bool) -> some View {
        let appearance = host.appearance
        if list {
            let inset: CGFloat = appearance.minimal ? 8 : 0
            let wide = width >= 768
            LazyVStack(spacing: 0) {
                if skeleton {
                    ForEach(0..<8) { _ in
                        HStack {
                            skeletonLine(width: 136, height: 12)
                            Spacer()
                            if wide && !dynamicTypeSize.isAccessibilitySize { skeletonLine(width: 80, height: 10) }
                        }
                        .padding(.horizontal, 8)
                        .frame(minHeight: wide && !dynamicTypeSize.isAccessibilitySize ? 36 : 44)
                    }
                } else {
                    ForEach(host.result.notes) { note in
                        noteTransitionSource(note.id) {
                            IOSNoteRow(host: host, note: note, wide: wide, width: width - 2 * inset)
                        }
                    }
                }
            }
            .padding(inset)
            .background(appearance.collection)
            .clipShape(RoundedRectangle(cornerRadius: appearance.corners.card, style: .circular))
        } else {
            let count = max(2, min(4, Int(width / 260)))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 8) {
                if skeleton {
                    ForEach(0..<(count * 3), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: appearance.corners.card)
                            .fill(appearance.card)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(alignment: .topLeading) {
                                VStack(alignment: .leading, spacing: 8) {
                                    skeletonLine(width: 88, height: 14)
                                    skeletonLine(width: 128, height: 10)
                                    skeletonLine(width: 104, height: 10)
                                }.padding(12)
                            }
                    }
                } else {
                    ForEach(host.result.notes) { note in
                        noteTransitionSource(note.id) {
                            IOSNoteCard(host: host, note: note, imageRevision: host.revision)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func noteTransitionSource<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 18, *) {
            content().matchedTransitionSource(id: id, in: noteTransition)
        } else {
            content()
        }
    }

    private func skeletonLine(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: host.appearance.corners.compact)
            .fill(Color(uiColor: IOSSemanticColors.fillSubtle))
            .frame(maxWidth: width).frame(height: height)
    }

    private var collectionFilters: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                quickFilterButtons
            }
            .accessibilityIdentifier("quick-filter-strip")
            .scrollClipDisabled()
            .scrollIndicators(.hidden)
            .onChange(of: host.quickFilter, initial: true) { _, type in proxy.scrollTo(type ?? "all") }
        }
    }

    private var quickFilterButtons: some View {
        HStack(spacing: 8) {
            ForEach(host.noteTypes) { type in
                let selected = type.selected == true
                Button {
                    host.selectNoteType(type.id)
                } label: {
                    HStack(spacing: 6) {
                        NativeSidebarIcon(symbol: type.icon == "hash" ? "hash" : "tag-" + (type.icon ?? "layers"), size: 16)
                            .foregroundStyle(selected ? host.appearance.primaryIcon : host.appearance.secondaryIcon)
                        Text(type.title)
                            .foregroundStyle(selected ? host.appearance.primaryText : host.appearance.secondaryText)
                            .fontWeight(selected ? .semibold : .regular)
                    }
                    .fixedSize().padding(.horizontal, 12)
                    .frame(minHeight: max(40, filterHeight))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .anchorPreference(key: SelectedFilterBounds.self, value: .bounds) { selected ? $0 : nil }
                .id(type.id)
            }
        }
        .backgroundPreferenceValue(SelectedFilterBounds.self) { anchor in
            if let anchor {
                GeometryReader { geometry in
                    let bounds = geometry[anchor]
                    Group {
                        if #available(iOS 26.0, *) {
                            Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
                        } else {
                            Capsule().fill(host.appearance.control)
                                .overlay { Capsule().strokeBorder(Color(uiColor: IOSSemanticColors.border), lineWidth: 1) }
                        }
                    }
                    .frame(width: bounds.width, height: bounds.height)
                    .position(x: bounds.midX, y: bounds.midY)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.32), value: bounds)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var emptyCollection: some View {
        let pinned = host.resultQuery == .home(pinned: true)
        let tags: [String]
        let filter: String?
        if case let .notes(selectedTags, quickFilter) = host.resultQuery {
            (tags, filter) = (selectedTags, quickFilter)
        } else {
            (tags, filter) = ([], nil)
        }
        let filtered = filter != nil || !tags.isEmpty
        let copy: (String, String) = if pinned {
            ("把常用笔记固定在这里", "点笔记右上角的大头钉即可固定。")
        } else if !tags.isEmpty {
            ("没有找到相关笔记", "试试其他筛选条件。")
        } else if filtered {
            switch filter {
            case "images": ("还没有包含图片的笔记", "插入图片的笔记会显示在这里。")
            case "links": ("还没有包含网页链接的笔记", "添加网址的笔记会显示在这里。")
            default: ("所有笔记都已添加标签", "未加标签的笔记会显示在这里。")
            }
        } else {
            ("记下第一条笔记", "写下一句话就能开始。")
        }
        return IOSLibraryEmptyState(appearance: host.appearance, art: pinned ? "EmptyRail" : "EmptyDrawer", title: copy.0, detail: copy.1) {
            if pinned || filtered {
                Button(pinned ? "浏览笔记" : "查看所有笔记") { host.navigate(.notes) }
            } else {
                Button("新建笔记") { host.run { try await host.edit() } }
            }
        }
    }

}

private struct IOSHomeMascot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastTap: ContinuousClock.Instant?
    @State private var tapCount = 0

    private static let bounce = KeyframeTimeline(initialValue: CGSize(width: 1, height: 1)) {
        LinearKeyframe(CGSize(width: 1.10, height: 0.86), duration: 0.0756, timingCurve: .easeIn)
        LinearKeyframe(CGSize(width: 0.95, height: 1.08), duration: 0.1134, timingCurve: .easeOut)
        LinearKeyframe(CGSize(width: 1.03, height: 0.97), duration: 0.1134, timingCurve: .easeInOut)
        LinearKeyframe(CGSize(width: 1, height: 1), duration: 0.1176, timingCurve: .easeInOut)
    }

    private var duration: Double { tapCount == 4 ? 1.10 : 0.56 }

    var body: some View {
        Button {
            let now = ContinuousClock.now
            if let lastTap, lastTap.duration(to: now) < .milliseconds(1600) {
                tapCount = tapCount % 4 + 1
            } else {
                tapCount = 1
            }
            lastTap = now
        } label: {
            // Drive the pose and bounce with one clock, restarted on every tap.
            KeyframeAnimator(initialValue: 1.10, trigger: lastTap) { elapsed in
                let scale = Self.bounce.value(time: min(elapsed, Self.bounce.duration))
                Canvas { context, size in
                    context.draw(Image(pose(at: elapsed)), in: CGRect(origin: .zero, size: size))
                }
                .frame(width: 116, height: 108)
                .scaleEffect(x: reduceMotion ? 1 : scale.width, y: reduceMotion ? 1 : scale.height,
                             anchor: UnitPoint(x: 0.5, y: 0.78))
                .transaction { $0.animation = nil }
            } keyframes: { _ in
                MoveKeyframe(0.0)
                LinearKeyframe(duration, duration: duration)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(MascotButtonStyle())
        .accessibilityLabel("MemoCard 吉祥物").accessibilityIdentifier("home-mascot")
    }

    private func pose(at elapsed: Double) -> String {
        guard tapCount > 0, elapsed < duration else { return "HomeMascot" }
        if tapCount == 4 { return "DizzyMascot" }
        if elapsed < 0.12 { return "BlinkMascot" }
        switch tapCount {
        case 1: return "HeartMascot"
        case 2: return "SparkleMascot"
        default: return "HappyMascot"
        }
    }

    private struct MascotButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { configuration.label }
    }
}

private struct IOSOpenFolderGuide: View {
    let appearance: IOSAppearance
    let pickVault: (Bool) -> Void
    var body: some View {
        IOSLibraryEmptyState(appearance: appearance, art: "EmptyPlug", title: "选择笔记库",
                             detail: "新建时请选择空文件夹。", footer: "仅访问所选文件夹") {
            VStack(spacing: 4) {
                Button { pickVault(true) } label: {
                    HStack(spacing: 8) {
                        Image("Vault-add").resizable().frame(width: 16, height: 16).accessibilityHidden(true)
                        Text("新建笔记库")
                    }
                }
                Button { pickVault(false) } label: {
                    HStack(spacing: 8) {
                        NativeSidebarIcon(symbol: "tag-folder", size: 16)
                        Text("打开笔记库")
                    }
                }
            }
        }
    }
}

struct IOSLibraryEmptyState<Actions: View>: View {
    let appearance: IOSAppearance
    let art: String
    let title: String
    let detail: String
    var footer: String? = nil
    var showsBackground = true
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Image(art).resizable().scaledToFit().frame(maxWidth: 144, maxHeight: 116)
                    .foregroundStyle(appearance.primaryIcon).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text(title).fontWeight(.medium).frame(minHeight: 28)
                        .foregroundStyle(appearance.primaryText).accessibilityAddTraits(.isHeader)
                    Text(detail).foregroundStyle(appearance.secondaryText)
                }
            }
            actions().buttonStyle(EmptyStateButtonStyle(surface: appearance.action))
            if let footer { Text(footer).foregroundStyle(appearance.secondaryText) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 384)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background {
            if showsBackground {
                RoundedRectangle(cornerRadius: appearance.corners.card).fill(Color(uiColor: IOSSemanticColors.fillSubtle))
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

extension IOSLibraryEmptyState where Actions == EmptyView {
    init(appearance: IOSAppearance, art: String, title: String, detail: String, showsBackground: Bool = true) {
        self.init(appearance: appearance, art: art, title: title, detail: detail, showsBackground: showsBackground) { EmptyView() }
    }
}

struct IOSFilterButtonStyle: ButtonStyle {
    let fill: Color
    var minimumHitSize: CGFloat? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule().fill(fill)
                    .overlay { if configuration.isPressed { Capsule().fill(Color(uiColor: IOSSemanticColors.pressed)) } }
            }
            .frame(minWidth: minimumHitSize, minHeight: minimumHitSize, alignment: .trailing)
            .contentShape(Rectangle())
    }
}

private struct EmptyStateButtonStyle: ButtonStyle {
    @Environment(\.iosAppearance) private var theme
    let surface: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium).foregroundStyle(theme.primaryText)
            .padding(.horizontal, 16).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background {
                Capsule().fill(surface)
                    .overlay { if configuration.isPressed { Capsule().fill(Color(uiColor: IOSSemanticColors.pressed)) } }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}

/// Leave vertical pans to the containing scroll view. A tap or VoiceOver activation
/// changes the selection, using UISegmentedControl's own visual and accessibility elements.
struct IOSSegments: UIViewRepresentable {
    @Environment(\.iosAppearance) private var theme
    static let height: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var fontSize = IOSTypography.fontSize
    let titles: [String]
    @Binding var selection: Int
    final class Control: UIView {
        let segments: UISegmentedControl
        private let indicator = UIView()

        init(titles: [String]) {
            segments = UISegmentedControl(items: titles)
            super.init(frame: .zero)
            backgroundColor = IOSSemanticColors.fillSubtle
            indicator.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .systemGray3 : .white }
            addSubview(indicator)
            // UIKit's default track adds a second tint over the project's background color.
            segments.setBackgroundImage(UIImage(), for: .normal, barMetrics: .default)
            segments.backgroundColor = .clear
            addSubview(segments)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            segments.frame = bounds
            layer.cornerRadius = bounds.height / 2
            let index = segments.selectedSegmentIndex
            indicator.isHidden = index == UISegmentedControl.noSegment
            guard !indicator.isHidden else { return }
            let visualIndex = effectiveUserInterfaceLayoutDirection == .rightToLeft ? segments.numberOfSegments - 1 - index : index
            let width = bounds.width / CGFloat(segments.numberOfSegments)
            let frame = CGRect(x: CGFloat(visualIndex) * width, y: 0, width: width, height: bounds.height).insetBy(dx: 2, dy: 2)
            if indicator.frame.size == frame.size, indicator.frame.origin != frame.origin, !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.indicator.frame = frame
                }
            } else {
                indicator.frame = frame
            }
            indicator.layer.cornerRadius = indicator.bounds.height / 2
        }
        // The scroll view can cancel tracking on a plain UIView. UIKit's private
        // segmented-control recognizers otherwise consume drags before it can pan.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            self.point(inside: point, with: event) ? self : nil
        }
        @objc private func tap(_ recognizer: UITapGestureRecognizer) {
            let x = recognizer.location(in: self).x
            let count = segments.numberOfSegments
            let index = min(count - 1, max(0, Int(x / max(1, bounds.width) * CGFloat(count))))
            segments.selectedSegmentIndex = effectiveUserInterfaceLayoutDirection == .rightToLeft ? count - 1 - index : index
            segments.sendActions(for: .valueChanged)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator($selection) }
    final class Coordinator: NSObject {
        var value: Binding<Int>
        init(_ value: Binding<Int>) { self.value = value }
        @objc func change(_ sender: UISegmentedControl) { value.wrappedValue = sender.selectedSegmentIndex }
    }
    func makeUIView(context: Context) -> Control {
        let view = Control(titles: titles)
        view.segments.addTarget(context.coordinator, action: #selector(Coordinator.change), for: .valueChanged)
        return view
    }
    func updateUIView(_ view: Control, context: Context) {
        context.coordinator.value = $selection
        view.segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: theme.foreground.secondary], for: .normal)
        view.segments.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: fontSize, weight: .medium), .foregroundColor: theme.foreground.text], for: .selected)
        for (index, title) in titles.enumerated() where view.segments.titleForSegment(at: index) != title {
            view.segments.setTitle(title, forSegmentAt: index)
        }
        view.segments.selectedSegmentIndex = selection
        view.setNeedsLayout()
    }
}

private struct IOSNoteRow: View {
    let host: NativeHost
    let note: IOSNote
    let wide: Bool
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var titleSize = IOSTypography.fontSize

    var body: some View {
        let showDetails = wide && !typeSize.isAccessibilitySize
        let activeTag = host.page == .notes && host.selectedTags.count == 1 ? host.selectedTags.first : nil
        let title = note.displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.isEmpty ? "新内容" : title
        HStack(spacing: 8) {
            Text(displayTitle).foregroundStyle(host.appearance.primaryText)
                .font(Font(IOSTypography.noteFont(host.appearance["headingFont"], size: titleSize, bold: true)))
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true).allowsHitTesting(false)
            if showDetails {
                let tags = note.tags.filter { $0 != activeTag }
                if !tags.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(tags.prefix(2), id: \.self) { name in
                            Button { host.navigate(.notes, tag: name) } label: {
                                Text(name).lineLimit(1)
                                    .foregroundStyle(IOSAppearance.tagColor(host.tagColors[name]))
                                    .padding(.horizontal, 6).frame(minHeight: 20)
                                    .background(IOSAppearance.tagFill(host.tagColors[name]), in: Capsule())
                            }
                            .buttonStyle(.plain).accessibilityLabel("筛选标签 " + name)
                        }
                        if tags.count > 2 {
                            Text("+\(tags.count - 2)").fixedSize()
                                .foregroundStyle(host.appearance.secondaryText)
                                .accessibilityLabel("另有 \(tags.count - 2) 个标签").allowsHitTesting(false)
                        }
                    }
                    .frame(maxWidth: width / 3, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
                }
                Text(listDate(host.page == .home ? note.updatedAt : note.createdAt))
                    .monospacedDigit().lineLimit(1)
                    .foregroundStyle(host.appearance.secondaryText).fixedSize(horizontal: true, vertical: false)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, showDetails ? 6 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: showDetails ? 36 : 44)
        .background {
            Button { host.openLibraryNote(note) } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(IOSListRowStyle(radius: host.appearance.corners.element))
            .accessibilityLabel("打开 " + displayTitle).accessibilitySortPriority(1)
        }
    }
}

private struct IOSListRowStyle: ButtonStyle {
    let radius: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(
            configuration.isPressed ? Color(uiColor: IOSSemanticColors.pressed) : .clear, in: RoundedRectangle(cornerRadius: radius, style: .circular))
    }
}

private struct IOSNoteCard: View {
    private struct ContentIdentity: Equatable {
        let hash: String
        let preview: IOSNote.Preview?
        let indexed: IOSCardContent?
    }

    private struct ImageSource: Hashable {
        let binding: UUID
        let notePath: String
        let target: String
    }

    private struct ImageRequest: Hashable {
        let source: ImageSource
        let revision: Int
    }

    private struct PrefetchRequest: Equatable {
        let current: ImageRequest
        let neighbors: [ImageRequest]
    }

    let host: NativeHost
    let note: IOSNote
    let imageRevision: Int
    @ScaledMetric(relativeTo: .subheadline) private var summarySize: CGFloat = 14
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    @State private var content: IOSCardContent
    @State private var slide = 0
    @State private var isVisible = false
    @State private var thumbnails: [ImageSource: (revision: Int, image: UIImage)] = [:]

    init(host: NativeHost, note: IOSNote, imageRevision: Int) {
        self.host = host
        self.note = note
        self.imageRevision = imageRevision
        _content = State(initialValue: note.indexedCardContent ?? IOSCardContent())
    }

    var body: some View {
        let usesGallery = content.imageLed && content.images.count > 1
        let current = imageRequest(at: usesGallery ? slide : 0)
        let neighbors = usesGallery ? [slide + 1, slide - 1].compactMap { imageRequest(at: $0) } : []
        let foreground = isVisible ? current : nil
        let prefetch: PrefetchRequest? = if let foreground, !neighbors.isEmpty,
                                           thumbnails[foreground.source]?.revision == foreground.revision,
                                           neighbors.contains(where: { thumbnails[$0.source]?.revision != $0.revision }) {
            PrefetchRequest(current: foreground, neighbors: neighbors)
        } else { nil }
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay {
                if usesGallery {
                    gallery
                } else {
                    Button(action: open) {
                        if let cover = content.images.first {
                            if content.imageLed {
                                image(cover)
                            } else {
                                VStack(spacing: 0) {
                                    image(cover).clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.card))
                                    cardText(includesSummary: false).layoutPriority(1)
                                }
                            }
                        } else {
                            cardText(includesSummary: true)
                        }
                    }
                    .accessibilityLabel("打开 \(note.displayTitle)")
                }
            }
            .buttonStyle(.plain)
            .background(host.appearance.card)
            .clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.card))
            .onDisappear { isVisible = false }
            .onGeometryChange(for: Bool.self) { geometry in
                guard let viewport = geometry.bounds(of: .scrollView(axis: .vertical)) else { return false }
                return !CGRect(origin: .zero, size: geometry.size).intersection(viewport).isEmpty
            } action: { visible in
                isVisible = visible
            }
            .task(id: ContentIdentity(hash: note.contentHash, preview: note.cardPreview, indexed: note.indexedCardContent)) {
                let value: IOSCardContent
                if let indexed = note.indexedCardContent { value = indexed }
                else { value = await Task.detached(priority: .utility) { IOSCardContent.read(note) }.value }
                if !Task.isCancelled {
                    if value.images != content.images || value.imageLed != content.imageLed { slide = 0 }
                    content = value
                }
            }
            .task(id: foreground, priority: .userInitiated) {
                guard let foreground, !Task.isCancelled else { return }
                let visibleSources = Set([foreground.source] + neighbors.map(\.source))
                thumbnails = thumbnails.filter { visibleSources.contains($0.key) }
                guard thumbnails[foreground.source]?.revision != foreground.revision else { return }
                await loadImage(foreground, priority: .userInitiated)
            }
            .task(id: prefetch, priority: .utility) {
                guard let prefetch, !Task.isCancelled else { return }
                if slide == 0 {
                    // Let quickly scrolling cards leave before warming their first neighboring page.
                    do { try await Task.sleep(for: .milliseconds(180)) }
                    catch { return }
                }
                for neighbor in prefetch.neighbors {
                    guard !Task.isCancelled else { return }
                    if thumbnails[neighbor.source]?.revision != neighbor.revision {
                        await loadImage(neighbor, priority: .utility)
                    }
                }
            }
    }

    private func cardText(includesSummary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(note.displayTitle)
                .font(Font(IOSTypography.noteFont(host.appearance["headingFont"], size: titleSize, bold: true)))
                .foregroundStyle(host.appearance.primaryText).lineLimit(3)
                .layoutPriority(1)
            if includesSummary && !content.text.isEmpty {
                Text(content.text)
                    .font(Font(IOSTypography.noteFont(host.appearance["bodyFont"], size: summarySize)))
                    .foregroundStyle(host.appearance.secondaryText).lineLimit(3)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: includesSummary ? .infinity : nil, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var gallery: some View {
        let visibleCount = min(content.images.count, 5)
        let firstVisible = max(0, min(slide - visibleCount / 2, content.images.count - visibleCount))
        let fallback = [slide, slide - 1, slide + 1].lazy.compactMap { index -> UIImage? in
            guard let request = imageRequest(at: index) else { return nil }
            return thumbnails[request.source]?.image
        }.first
        return TabView(selection: $slide) {
            ForEach(Array(content.images.enumerated()), id: \.element) { index, raw in
                Button(action: open) { image(raw, galleryFallback: fallback, inGallery: true) }
                    .accessibilityLabel("打开 \(note.displayTitle)")
                    .accessibilityValue("第 \(index + 1) 张图片，共 \(content.images.count) 张")
                    .tag(index).accessibilityHidden(index != slide)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                ForEach(0..<visibleCount, id: \.self) { offset in
                    Circle()
                        .fill(host.appearance.primaryIcon.opacity(firstVisible + offset == slide ? 1 : 0.25))
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background {
                Capsule().fill(.ultraThinMaterial).opacity(0.65)
            }
            .padding(.bottom, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func open() { host.openLibraryNote(note, imageLed: content.imageLed) }
    private func imageRequest(at index: Int) -> ImageRequest? {
        guard content.images.indices.contains(index), let binding = host.vault?.binding else { return nil }
        let source = ImageSource(binding: binding, notePath: note.relativePath, target: content.images[index])
        return ImageRequest(source: source, revision: imageRevision)
    }

    private func loadImage(_ request: ImageRequest, priority: TaskPriority) async {
        let source = request.source
        guard !Task.isCancelled, let vault = host.vault, vault.binding == source.binding else { return }
        let link = MarkdownTarget.link(source.target)
        let image = try? await vault.core.cardThumbnail(target: link.target, sourcePath: source.notePath, wiki: link.wiki,
                                                        maxPixels: 600, expectedBinding: source.binding, priority: priority)
        guard !Task.isCancelled, host.vault === vault, let image else { return }
        thumbnails[source] = (request.revision, UIImage(cgImage: image))
    }

    private func image(_ raw: String, galleryFallback: UIImage? = nil, inGallery: Bool = false) -> some View {
        let thumbnail = host.vault.flatMap { vault in
            thumbnails[ImageSource(binding: vault.binding, notePath: note.relativePath, target: raw)]?.image
        }
        return GeometryReader { geometry in
            if let displayed = thumbnail ?? galleryFallback {
                Image(uiImage: displayed).resizable().scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .blur(radius: thumbnail == nil ? 12 : 0, opaque: thumbnail == nil)
                    .clipped()
            } else if inGallery && !host.appearance.minimal {
                Color(uiColor: IOSSemanticColors.fillSubtle)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }
}

enum MarkdownTarget {}

struct IOSNoteImages: View {
    private struct LayoutRequest: Equatable {
        let binding: UUID
        let path: String
        let images: [String]
        let revision: Int

        func matchesSource(_ other: Self?) -> Bool {
            binding == other?.binding && path == other?.path && images == other?.images
        }
    }

    private struct Page: Identifiable {
        struct ID: Hashable {
            let target: String
            let occurrence: Int
        }
        let id: ID
    }

    let host: NativeHost
    let path: String
    let images: [String]
    var initialAspectRatio: CGFloat?
    var onPageChange: ((Int) -> Void)?
    @State private var page = 0
    @State private var expanded = false
    @State private var layout: (request: LayoutRequest, aspectRatio: CGFloat)?
    private static let minimumAspectRatio: CGFloat = 9 / 16

    var body: some View {
        let request = host.vault.map { LayoutRequest(binding: $0.binding, path: path, images: images, revision: host.revision) }
        let resolved = layout.flatMap { $0.request.matchesSource(request) ? $0.aspectRatio : nil } ?? initialAspectRatio
        Color.clear.aspectRatio(resolved ?? Self.minimumAspectRatio, contentMode: .fit)
            .overlay {
                if images.count > 1 {
                    pager(expandable: true, loadsImages: resolved != nil)
                } else if let target = images.first {
                    previewButton(index: 0) { image(target, fillsWidth: true, loadsImage: resolved != nil) }
                }
            }
            .background(Color(uiColor: IOSSemanticColors.fillSubtle))
            .clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.compact))
            .frame(maxWidth: .infinity)
            .buttonStyle(.plain)
            .task(id: request) {
                guard let request else { return }
                if layout == nil, let initialAspectRatio {
                    layout = (request, initialAspectRatio)
                } else {
                    await measure(request)
                }
            }
            .onChange(of: page, initial: true) { _, index in onPageChange?(index) }
            .onChange(of: images) { previous, current in
                let target = previous.indices.contains(page) ? previous[page] : nil
                if !current.indices.contains(page) || current[page] != target {
                    page = target.flatMap { current.firstIndex(of: $0) } ?? 0
                }
            }
            .fullScreenCover(isPresented: $expanded) {
                IOSFullScreenImagePreview {
                    if images.count > 1 { pager(expandable: false) }
                    else if let target = images.first { image(target, onBlackBackground: true) }
                }
            }
    }

    private func measure(_ request: LayoutRequest) async {
        guard layout?.request != request, let vault = host.vault, vault.binding == request.binding else { return }
        let ratio = await Self.measuredAspectRatio(for: request.images, path: request.path, vault: vault)
        guard !Task.isCancelled, host.vault === vault else { return }
        layout = (request, ratio)
    }

    static func measuredAspectRatio(for images: [String], path: String, vault: IOSVault) async -> CGFloat {
        var tallest = CGFloat.infinity
        for target in images {
            if Task.isCancelled { return Self.minimumAspectRatio }
            let link = MarkdownTarget.link(target)
            guard let ratio = try? await vault.core.noteImageAspectRatio(
                target: link.target, sourcePath: path, wiki: link.wiki, expectedBinding: vault.binding),
                ratio > Double(Self.minimumAspectRatio) else {
                // One tall image or an unreadable size means the height cap is sufficient.
                return Self.minimumAspectRatio
            }
            tallest = min(tallest, CGFloat(ratio))
        }
        return tallest.isFinite ? tallest : Self.minimumAspectRatio
    }

    private var pages: [Page] {
        var occurrences: [String: Int] = [:]
        return images.map { target in
            let count = occurrences[target, default: 0]
            occurrences[target] = count + 1
            return Page(id: .init(target: target, occurrence: count))
        }
    }

    private func pager(expandable: Bool, loadsImages: Bool = true) -> some View {
        TabView(selection: $page) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, item in
                Group {
                    if expandable {
                        previewButton(index: index) {
                            image(item.id.target, fillsWidth: true, loadsImage: loadsImages && abs(index - page) <= 1)
                        }
                    } else {
                        image(item.id.target, loadsImage: abs(index - page) <= 1, onBlackBackground: true)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(pageLabel(index))
                    }
                }
                .tag(index)
                .accessibilityHidden(index != page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .overlay(alignment: expandable ? .topTrailing : .bottomTrailing) {
            Text("\(page + 1)/\(images.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(expandable ? host.appearance.primaryText : Color.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.thinMaterial, in: Capsule())
                .padding(8)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    private func previewButton<Label: View>(index: Int, @ViewBuilder label: () -> Label) -> some View {
        Button { expanded = true } label: {
            label().contentShape(Rectangle())
        }
        .accessibilityLabel("预览图片")
        .accessibilityValue(images.count > 1 ? pageLabel(index) : "")
    }

    private func pageLabel(_ index: Int) -> String {
        "第 \(index + 1) 张图片，共 \(images.count) 张"
    }

    private func image(_ target: String, fillsWidth: Bool = false, loadsImage: Bool = true,
                       onBlackBackground: Bool = false) -> some View {
        let link = MarkdownTarget.link(target)
        return IOSResolvedImage(host: host, target: link.target, source: path, wiki: link.wiki,
                                fillsWidth: fillsWidth, loadsImage: loadsImage, onBlackBackground: onBlackBackground)
    }
}

struct IOSFullScreenImagePreview<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topTrailing) {
                NativeCloseButton(label: "关闭图片", size: 44) { dismiss() }
                    .padding(12)
            }
            .presentationBackground(.black)
            .preferredColorScheme(.dark)
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .accessibilityAction(.escape) { dismiss() }
    }
}

struct IOSResolvedImage: View {
    private struct ImageSource: Hashable {
        let binding: UUID
        let target, notePath: String
        let wiki: Bool
    }

    private struct Request: Hashable {
        let source: ImageSource
        let pixels: Int
        let revision: Int
    }

    let host: NativeHost
    let target, source: String
    var wiki = false
    var contentMode: ContentMode = .fit
    var fillsWidth = false
    var loadsImage = true
    var onBlackBackground = false
    @Environment(\.displayScale) private var displayScale
    @State private var size: CGSize = .zero
    @State private var loading: Request?
    @State private var loaded: (source: ImageSource, image: UIImage)?
    @State private var issue: (source: ImageSource, message: String)?

    var body: some View {
        let imageSource = host.vault.map { ImageSource(binding: $0.binding, target: target, notePath: source, wiki: wiki) }
        let request = imageSource.flatMap { source in
            pixelLimit.map { Request(source: source, pixels: $0, revision: host.revision) }
        }
        Color.clear
        .overlay {
            if let loaded, loaded.source == imageSource {
                if fillsWidth {
                    GeometryReader { geometry in
                        let width = geometry.size.width
                        let height = width * loaded.image.size.height / loaded.image.size.width
                        Image(uiImage: loaded.image).resizable()
                            .frame(width: width, height: height)
                            .frame(width: width, height: geometry.size.height)
                            .clipped()
                    }
                } else {
                    Image(uiImage: loaded.image).resizable().aspectRatio(contentMode: contentMode)
                }
            } else {
                if !onBlackBackground {
                    RoundedRectangle(cornerRadius: host.appearance.corners.compact)
                        .fill(Color(uiColor: IOSSemanticColors.fillSubtle))
                        .accessibilityHidden(true)
                }
                if let issue, issue.source == imageSource {
                    Text(issue.message).font(.caption)
                        .foregroundStyle(onBlackBackground ? Color.white.opacity(0.75) : host.appearance.secondaryText)
                        .multilineTextAlignment(.center).padding(8)
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { value in
            if size != value { size = value }
        }
        .onDisappear { loading = nil }
        .task(id: loadsImage ? request : nil) {
            if loadsImage, let request { await load(request) }
        }
    }

    private var pixelLimit: Int? {
        let pixels = max(size.width, size.height) * displayScale
        guard pixels.isFinite, pixels > 0 else { return nil }
        if pixels <= 384 { return 384 }
        if pixels <= 600 { return 600 }
        // Round up so adjacent viewport sizes can reuse a decoded thumbnail.
        return Int((min(pixels, 3072) / 128).rounded(.up)) * 128
    }

    private func load(_ request: Request) async {
        let source = request.source
        guard let vault = host.vault, vault.binding == source.binding else { return }
        loading = request
        issue = nil
        do {
            let image = try await vault.core.noteImage(target: source.target, sourcePath: source.notePath, wiki: source.wiki,
                                                       maxPixels: request.pixels, expectedBinding: source.binding) { preview in
                guard loading == request, host.vault === vault, loaded?.source != source else { return }
                loaded = (source, UIImage(cgImage: preview))
            }
            guard !Task.isCancelled, loading == request, host.vault === vault else { return }
            if let image {
                loaded = (source, UIImage(cgImage: image))
            } else {
                issue = (source, "图片无法显示")
            }
        } catch {
            guard !Task.isCancelled, loading == request, host.vault === vault else { return }
            if (error as? VaultError)?.code == "FILE_PENDING" {
                issue = (source, "图片待下载")
            } else {
                issue = (source, "图片加载失败")
            }
        }
    }
}
