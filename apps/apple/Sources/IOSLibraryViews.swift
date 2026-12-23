import AVFoundation
import MemoCardCore
import Photos
import SwiftUI
import UIKit

private struct IOSTagNotesHeading: View {
    @ObservedObject var host: NativeHost
    let tag: String
    let iconBackgroundSize: CGFloat
    let editTag: () -> Void
    @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 24

    var body: some View {
        let color = host.tagColors[tag]
        HStack(spacing: 0) {
            Button(action: editTag) {
                IOSTagIcon(action: host.tagAction(tag),
                           color: color.map { IOSAppearance.tagColor($0) } ?? host.appearance.secondaryIcon,
                           size: titleSize)
                    .font(.system(size: titleSize, weight: .semibold))
                    .frame(width: iconBackgroundSize, height: iconBackgroundSize)
                    .background(IOSAppearance.tagFill(color), in: RoundedRectangle(cornerRadius: host.appearance.corners.element))
                    .padding(.trailing, 8)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑标签")
            .accessibilityValue(TagGlyphPicker.name(for: host.preferences.icons[tag] ?? ""))
            Text(tag).lineLimit(1)
                .font(Font(IOSTypography.noteFont(host.appearance["headingFont"], size: titleSize, bold: true)))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tag-notes-heading")
        }
        .foregroundStyle(host.appearance.primaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct IOSLibraryView: View {
    static let pageMargin: CGFloat = 12
    static let tabContentSpacing: CGFloat = 12
    static let listRowInset: CGFloat = 8
    private static let homeHeaderTop: CGFloat = 10
    static let twoColumnSpacing: CGFloat = 6
    @ObservedObject var host: NativeHost
    let noteTransition: Namespace.ID
    var editTag: ((String) -> Void)?
    private var showsTagNotes: Bool { editTag != nil }
    @ScaledMetric(relativeTo: .title2) private var tagIconBackgroundSize: CGFloat = 40

    var body: some View {
        Group {
            if host.directoryTag == nil, host.libraryEditor == nil, let editor = host.editor {
                IOSEditor(host: host, session: editor) { EmptyView() }.id(editor.draftKey)
            } else if host.page == .drafts || host.page == .trash {
                IOSRecoveryList(host: host, trash: host.page == .trash).id(host.page)
            } else if host.page == .tags && !showsTagNotes {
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
                    let edges = collectionUnderlapEdges
                    let insets = UIEdgeInsets(top: edges.contains(.top) ? geometry.safeAreaInsets.top : 0, left: 0,
                                              bottom: edges.contains(.bottom) ? geometry.safeAreaInsets.bottom : 0, right: 0)
                    collectionViewport(width: geometry.size.width, home: host.page == .home, barInsets: insets)
                        .id(host.vault?.binding)
                        .ignoresSafeArea(.container, edges: edges)
                }
            }
        }
        .tint(host.appearance.tint)
        .alert("操作未完成", isPresented: Binding(get: {
            host.libraryEditor == nil && (host.directoryTag != nil) == showsTagNotes && host.problem != nil
        }, set: { if !$0 { host.problem = nil } })) {
            Button("好") { host.problem = nil }
        } message: {
            Text(host.problem ?? "")
        }
    }

    private var collectionUnderlapEdges: Edge.Set {
        let phone = UIDevice.current.userInterfaceIdiom == .phone
        if #available(iOS 26.0, *) { return phone ? .vertical : .top }
        return phone ? .bottom : []
    }

    private func collectionViewport(width: CGFloat, home: Bool, barInsets: UIEdgeInsets) -> some View {
        let mode: IOSLibraryLayoutMode = if host.layout == "list" {
            .list
        } else if host.gridColumns == 1 {
            .singleColumn
        } else {
            .twoColumns(adaptive: host.adaptiveGridHeight)
        }
        let hasCards = host.collectionMatchesSelection && !host.result.notes.isEmpty
        let spacing: CGFloat = width < 768 ? 12 : 16
        let hasLibraryControls = host.isOpeningVault || host.vault != nil
        let segmentsHeight = hasLibraryControls ? spacing + IOSSegments.height : 0
        let tag = showsTagNotes ? host.directoryTag : nil
        let tabsHeight = hasLibraryControls ? IOSSegments.height : 0
        let headerHeight = home ? Self.homeHeaderTop + IOSHomeMascot.height + segmentsHeight
            : (tag == nil ? tabsHeight : max(44, tagIconBackgroundSize))
        return IOSLibraryCollection(host: host, noteTransition: noteTransition, width: width, mode: mode, barInsets: barInsets,
                                      headerHeight: headerHeight, hasCards: hasCards,
                                      hasFooter: !host.isAwaitingCollectionData && (!hasCards || host.result.nextCursor != nil || host.collectionFailure != nil)) {
            if home {
                homeHeader(showsSegments: hasLibraryControls, spacing: spacing)
                    .padding(.top, Self.homeHeaderTop)
            } else if let tag, let editTag {
                IOSTagNotesHeading(host: host, tag: tag, iconBackgroundSize: tagIconBackgroundSize) { editTag(tag) }
            } else if hasLibraryControls {
                contentTypeTabs
            }
        } footer: {
            if let failure = host.collectionFailure {
                VStack(spacing: 8) {
                    Text(failure.message).font(.callout).foregroundStyle(host.appearance.secondaryText)
                    Button("重新加载笔记") { host.retryCollection() }
                }
            } else if hasCards {
                loadMore
            } else {
                collectionStatus
            }
        }
    }

    @ViewBuilder private var loadMore: some View {
        if host.collectionLoad == .more {
            ProgressView("正在加载更多笔记…")
        } else {
            Button("加载更多") { Task { await host.loadNotes(more: true) } }.disabled(host.loading)
        }
    }

    @ViewBuilder private var collectionStatus: some View {
        if host.vault == nil {
            IOSOpenFolderGuide(appearance: host.appearance, pickVault: host.pickVault)
        } else if !host.collectionMatchesSelection {
            if !host.loading { Button("重新加载笔记") { host.reloadCollectionSelection() } }
        } else if showsTagNotes && host.collectionFilters != IOSNoteFilters() {
            IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyDrawer", title: "没有找到相关笔记",
                                 detail: "试试其他筛选条件。") {
                Button("清除筛选") {
                    host.collectionFilters = IOSNoteFilters()
                    host.reloadCollectionSelection()
                }
            }
        } else if showsTagNotes {
            IOSLibraryEmptyState(appearance: host.appearance, art: "EmptyDrawer", title: "这个标签下还没有笔记",
                                 detail: "给笔记添加这个标签后，就会显示在这里。")
        } else {
            emptyCollection
        }
    }

    private func homeHeader(showsSegments: Bool, spacing: CGFloat) -> some View {
        VStack(spacing: spacing) {
            if host.appIcon.current == .standard {
                IOSHomeMascot()
            } else {
                IOSPortraitMascot(icon: host.appIcon.current)
                    .frame(width: IOSHomeMascot.height, height: IOSHomeMascot.height)
                    .id(host.appIcon.current)
            }
            if showsSegments {
                IOSSegments(
                    titles: ["最近更新", "已固定"],
                    selection: Binding(
                        get: { host.homePinned ? 1 : 0 },
                        set: {
                            guard host.homePinned != ($0 == 1) else { return }
                            host.homePinned = $0 == 1
                            host.reloadCollectionSelection()
                        })
                ).frame(height: IOSSegments.height)
            }
        }
    }

    private var contentTypeTabs: some View {
        let types = [nil] + ContentType.allCases.map(Optional.some)
        return IOSSegments(
            titles: types.map { $0?.label ?? "全部类型" },
            selection: Binding(
                get: { types.firstIndex(of: host.collectionFilters.contentType) ?? 0 },
                set: { host.selectNotesContentType(types[$0]) })
        )
        .frame(height: IOSSegments.height)
        .accessibilityIdentifier("content-type-tabs")
    }

    private var emptyCollection: some View {
        let pinned = host.resultQuery == .home(pinned: true)
        let tags: [String]
        let filters: Set<String>
        let contentType: ContentType?
        let hasProperties: Bool
        if case let .notes(selection, _) = host.resultQuery {
            (tags, filters, contentType) = (selection.tags, selection.features, selection.contentType)
            hasProperties = !selection.properties.isEmpty
        } else {
            (tags, filters, contentType) = ([], [], nil)
            hasProperties = false
        }
        let filtered = !filters.isEmpty || !tags.isEmpty || hasProperties
        let copy: (String, String) = if pinned {
            ("把常用笔记固定在这里", "点笔记右上角的大头钉即可固定。")
        } else if !tags.isEmpty || hasProperties || filters.count > 1 || (filtered && contentType != nil) {
            ("没有找到相关笔记", "试试其他筛选条件。")
        } else if filtered {
            switch filters.first {
            case "images": ("还没有包含图片的笔记", "插入图片的笔记会显示在这里。")
            case "links": ("还没有包含网页链接的笔记", "添加网址的笔记会显示在这里。")
            default: ("所有笔记都已添加标签", "未加标签的笔记会显示在这里。")
            }
        } else if let contentType {
            (contentType == .text ? "暂无\(contentType.label)" : "暂无\(contentType.label)笔记", "切换到全部类型，浏览其他笔记。")
        } else {
            ("记下第一条笔记", "写下一句话就能开始。")
        }
        return IOSLibraryEmptyState(appearance: host.appearance, art: pinned ? "EmptyRail" : "EmptyDrawer", title: copy.0, detail: copy.1) {
            if pinned || filtered {
                Button(pinned ? "浏览笔记" : "查看所有笔记") { host.navigate(.notes) }
            } else if contentType != nil {
                Button("查看所有笔记") { host.selectNotesContentType(nil) }
            } else {
                Button("新建笔记") { host.run { try await host.edit() } }
            }
        }
    }
}

struct IOSLibrarySkeleton: View {
    let mode: IOSLibraryLayoutMode
    let appearance: IOSAppearance
    let listInset: CGFloat
    let itemFrames: [CGRect]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Canvas { context, size in
            let wide = size.width >= 768 && !dynamicTypeSize.isAccessibilitySize
            let frames = itemFrames.isEmpty ? estimatedFrames(in: size, wide: wide) : itemFrames
            let lines: [(width: CGFloat, height: CGFloat)] = [(88, 14), (128, 10), (104, 10)]
            func line(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
                guard width > 0 else { return }
                let rect = CGRect(x: x, y: y, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: appearance.corners.compact), with: .color(Color(uiColor: IOSSemanticColors.fillSubtle)))
            }
            if mode == .list, let last = frames.last {
                let background = CGRect(x: 0, y: 0, width: size.width, height: last.maxY + listInset)
                context.fill(Path(roundedRect: background, cornerRadius: appearance.corners.card), with: .color(appearance.collection))
            }
            for frame in frames {
                if mode == .list {
                    let inset = IOSLibraryView.listRowInset
                    line(x: frame.minX + inset, y: frame.midY - 6, width: min(136, frame.width - 2 * inset), height: 12)
                    if wide { line(x: frame.maxX - inset - 80, y: frame.midY - 5, width: 80, height: 10) }
                } else {
                    context.fill(Path(roundedRect: frame, cornerRadius: appearance.corners.card), with: .color(appearance.card))
                    var y = frame.minY + 12
                    for (width, height) in lines {
                        guard y + height <= frame.maxY else { break }
                        line(x: frame.minX + 12, y: y, width: min(width, frame.width - 24), height: height)
                        y += height + 8
                    }
                }
            }
        }
    }

    private func estimatedFrames(in size: CGSize, wide: Bool) -> [CGRect] {
        let width = mode.itemWidth(in: size.width, listInset: listInset)
        let textCardHeight: CGFloat = 74 // Three text bars with their spacing and insets.
        var frames: [CGRect] = []
        for column in 0..<mode.columns {
            let x = listInset + CGFloat(column) * (width + mode.gap)
            var y = listInset
            var row = 0
            while y < size.height {
                let height: CGFloat
                switch mode {
                case .list: height = wide ? 36 : 44
                case .singleColumn: height = textCardHeight
                case .twoColumns(false): height = width
                case .twoColumns(true): height = (column + row).isMultiple(of: 2) ? width : min(width + textCardHeight, width * 16 / 9)
                }
                frames.append(CGRect(x: x, y: y, width: width, height: height))
                y += height + mode.gap
                row += 1
            }
        }
        return frames
    }
}

private struct IOSHomeMascot: View {
    static let height: CGFloat = 108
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
                .frame(width: 116, height: Self.height)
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
        .accessibilityValue(IOSAppIcon.standard.title)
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
    var verticalPadding: CGFloat = 16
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
        .padding(.vertical, verticalPadding)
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
    init(appearance: IOSAppearance, art: String, title: String, detail: String, showsBackground: Bool = true, verticalPadding: CGFloat = 16) {
        self.init(appearance: appearance, art: art, title: title, detail: detail, showsBackground: showsBackground,
                  verticalPadding: verticalPadding) { EmptyView() }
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

struct IOSSegments: UIViewRepresentable {
    @Environment(\.iosAppearance) private var theme
    static let height: CGFloat = 36
    @ScaledMetric(relativeTo: .body) private var fontSize = IOSTypography.fontSize
    let titles: [String]
    @Binding var selection: Int

    final class Control: UISegmentedControl, UIGestureRecognizerDelegate {
        // UIKit tracks the glass thumb at the window. Observe only vertical drags
        // that start on this control, leaving horizontal tracking to the system.
        private lazy var verticalPan: UIPanGestureRecognizer = {
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(dragVertically))
            gesture.maximumNumberOfTouches = 1
            gesture.delegate = self
            return gesture
        }()
        private weak var scroll: UIScrollView?
        private var startY: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            verticalPan.view?.removeGestureRecognizer(verticalPan)
            window?.addGestureRecognizer(verticalPan)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touch.view?.isDescendant(of: self) == true
        }
        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard gesture === verticalPan else { return super.gestureRecognizerShouldBegin(gesture) }
            let velocity = verticalPan.velocity(in: window)
            guard abs(velocity.y) > abs(velocity.x) else { return false }
            var parent = superview
            while let view = parent, !(view is UIScrollView) { parent = view.superview }
            scroll = parent as? UIScrollView
            guard let scroll, scroll.isScrollEnabled else { return false }
            return scroll.contentSize.height + scroll.adjustedContentInset.top + scroll.adjustedContentInset.bottom > scroll.bounds.height
        }
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gesture === verticalPan
        }

        @objc private func dragVertically() {
            guard let scroll, !scroll.isDragging else { return }
            if verticalPan.state == .began { startY = scroll.contentOffset.y }
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let ending = verticalPan.state == .ended
            var y = startY - verticalPan.translation(in: window).y
            if ending {
                let rate = scroll.decelerationRate.rawValue
                y -= verticalPan.velocity(in: window).y / 1000 * rate / (1 - rate)
            }
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(max(y, minY), maxY)), animated: ending)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($selection) }
    final class Coordinator: NSObject {
        var value: Binding<Int>
        init(_ value: Binding<Int>) { self.value = value }
        @objc func change(_ sender: UISegmentedControl) { value.wrappedValue = sender.selectedSegmentIndex }
    }
    func makeUIView(context: Context) -> UISegmentedControl {
        let control = Control(items: titles)
        control.addTarget(context.coordinator, action: #selector(Coordinator.change), for: .valueChanged)
        return control
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? uiView.intrinsicContentSize.width, height: Self.height)
    }
    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.value = $selection
        control.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: fontSize), .foregroundColor: theme.foreground.secondary], for: .normal)
        control.setTitleTextAttributes([.font: UIFont.systemFont(ofSize: fontSize, weight: .medium), .foregroundColor: theme.foreground.text], for: .selected)
        for (index, title) in titles.enumerated() where control.titleForSegment(at: index) != title {
            control.setTitle(title, forSegmentAt: index)
        }
        if control.selectedSegmentIndex != selection { control.selectedSegmentIndex = selection }
    }
}

struct IOSNoteRow: View {
    let host: NativeHost
    let note: IOSNote
    let cardState: IOSLibraryCardState
    let wide: Bool
    let width: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var titleSize = IOSTypography.fontSize

    var body: some View {
        let showDetails = wide && !typeSize.isAccessibilitySize
        let activeTag = host.collectionTags.count == 1 ? host.collectionTags.first : nil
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
                    HStack(spacing: IOSTypography.tagHorizontalSpacing) {
                        ForEach(tags.prefix(2), id: \.self) { name in
                            Button { host.openTag(name) } label: {
                                PropertyPill(action: host.tagAction(name), color: host.tagColors[name])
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
        .padding(.horizontal, IOSLibraryView.listRowInset).padding(.vertical, showDetails ? 6 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: showDetails ? 36 : 44)
        .background {
            Button { host.openLibraryNote(note, from: cardState) } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(IOSRowHighlightStyle(radius: host.appearance.corners.element))
            .accessibilityLabel("打开 " + displayTitle).accessibilitySortPriority(1)
            .accessibilityIdentifier("library-note-" + note.id)
        }
    }
}

struct IOSNoteCard: View {
    private struct ImageSource: Hashable {
        let binding: UUID
        let notePath: String
        let target: String
    }

    private struct ImageRequest: Hashable {
        let source: ImageSource
        let revision: Int
    }

    let host: NativeHost
    let note: IOSNote
    let imageRevision: Int
    let adaptiveWidth: CGFloat?
    let coverRatio: CGFloat?
    @Bindable var cardState: IOSLibraryCardState
    @ScaledMetric(relativeTo: .subheadline) private var summarySize: CGFloat = 14
    @ScaledMetric(relativeTo: .subheadline) private var summaryLineSpacing: CGFloat = 2
    @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 17
    private var content: IOSCardContent { note.indexedCardContent ?? IOSCardContent() }
    private var slide: Int { cardState.slide }
    @State private var thumbnails: [ImageRequest: UIImage] = [:]

    var body: some View {
        let usesGallery = content.imageLed && content.images.count > 1
        let cover = imageRequest(at: 0)
        let current = usesGallery ? imageRequest(at: slide) : cover
        let neighbors = usesGallery ? neighboringPages.compactMap(imageRequest(at:)) : []
        let waitingForCover = adaptiveWidth != nil && !content.images.isEmpty && coverRatio == nil
        let foreground = cardState.visible && !waitingForCover ? current : nil
        let requests = foreground.map { [$0] + neighbors } ?? []
        Group {
            if adaptiveWidth != nil {
                cardContent(usesGallery: usesGallery, imageHeight: adaptiveImageHeight)
                    .frame(maxHeight: maximumCardHeight, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { cardContent(usesGallery: usesGallery, imageHeight: nil) }
            }
        }
            .buttonStyle(.plain)
            .background(host.appearance.card)
            .clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.card))
            .task(id: requests, priority: .userInitiated) {
                guard !Task.isCancelled else { return }
                guard let foreground = requests.first else {
                    if !thumbnails.isEmpty { thumbnails.removeAll() }
                    return
                }
                let visibleSources = Set(requests.map(\.source))
                thumbnails = thumbnails.filter { visibleSources.contains($0.key.source) }
                if thumbnails[foreground] == nil { await loadImage(foreground, priority: .userInitiated) }
                let missing = requests.dropFirst().filter { thumbnails[$0] == nil }
                guard !missing.isEmpty, !Task.isCancelled else { return }
                if slide == 0 {
                    // Let quickly scrolling cards leave before warming their neighbors.
                    do { try await Task.sleep(for: .milliseconds(180)) }
                    catch { return }
                }
                for neighbor in missing {
                    guard !Task.isCancelled else { return }
                    await loadImage(neighbor, priority: .utility)
                }
            }
    }

    private var minimumCardHeight: CGFloat? { host.gridColumns == 2 ? adaptiveWidth : nil }
    private var maximumCardHeight: CGFloat? { minimumCardHeight.map { $0 * 16 / 9 } }

    private var adaptiveImageHeight: CGFloat? {
        guard let width = adaptiveWidth else { return nil }
        let height = width * (coverRatio ?? IOSLibraryCardState.minimumCoverHeightRatio)
        return min(height, maximumCardHeight ?? height)
    }

    @ViewBuilder private func cardContent(usesGallery: Bool, imageHeight: CGFloat?) -> some View {
        if usesGallery {
            gallery.frame(height: imageHeight)
        } else {
            Button(action: open) {
                if let cover = content.images.first {
                    if content.imageLed {
                        image(cover).frame(height: imageHeight)
                    } else {
                        VStack(spacing: 0) {
                            image(cover)
                                .frame(minHeight: minimumCardHeight.map { $0 * IOSLibraryCardState.minimumCoverHeightRatio } ?? imageHeight,
                                       idealHeight: imageHeight, maxHeight: imageHeight)
                                .clipShape(RoundedRectangle(cornerRadius: host.appearance.corners.card))
                            cardText(includesSummary: false).layoutPriority(1)
                        }
                    }
                } else {
                    cardText(includesSummary: true)
                }
            }
            .accessibilityLabel("打开 \(note.displayTitle)")
            .accessibilityIdentifier("library-note-" + note.id)
        }
    }

    private func cardText(includesSummary: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(note.displayTitle)
                .font(Font(IOSTypography.noteFont(host.appearance["headingFont"], size: titleSize, bold: true)))
                .foregroundStyle(host.appearance.primaryText).lineLimit(adaptiveWidth == nil ? 3 : nil)
                .layoutPriority(1)
            if includesSummary && !content.text.isEmpty {
                Text(content.text)
                    .font(Font(IOSTypography.noteFont(host.appearance["bodyFont"], size: summarySize)))
                    .lineSpacing(summaryLineSpacing)
                    .foregroundStyle(host.appearance.secondaryText.opacity(0.84))
                    .lineLimit(adaptiveWidth == nil ? 3 : nil)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: includesSummary ? minimumCardHeight : nil,
               maxHeight: includesSummary && adaptiveWidth == nil ? .infinity : nil, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var gallery: some View {
        let visibleCount = min(content.images.count, 5)
        let firstVisible = max(0, min(slide - visibleCount / 2, content.images.count - visibleCount))
        var loaded: [Int: UIImage] = [:]
        for index in [slide] + neighboringPages {
            if let request = imageRequest(at: index) { loaded[index] = thumbnail(for: request.source) }
        }
        return IOSCardImagePager(selection: $cardState.slide, count: content.images.count, thumbnails: loaded, open: open)
        .id(content.images)
        .clipped()
        .accessibilityRepresentation {
            Button("打开 \(note.displayTitle)", action: open)
                .accessibilityIdentifier("library-note-" + note.id)
                .accessibilityValue("第 \(slide + 1) 张图片，共 \(content.images.count) 张")
                .accessibilityScrollAction { edge in
                    switch edge {
                    case .leading: cardState.slide = (slide + 1) % content.images.count
                    case .trailing: cardState.slide = (slide + content.images.count - 1) % content.images.count
                    default: break
                    }
                }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                ForEach(0..<visibleCount, id: \.self) { offset in
                    Circle()
                        .fill(host.appearance.primaryIcon.opacity(firstVisible + offset == slide ? 1 : 0.25))
                        .frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 5)
            .frame(height: 12)
            .background {
                Capsule().fill(.ultraThinMaterial).opacity(0.65)
            }
            .padding(.bottom, 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var neighboringPages: [Int] {
        let count = content.images.count
        let next = (slide + 1) % count
        return count == 2 ? [next] : [next, (slide + count - 1) % count]
    }

    private func open() {
        let index = content.imageLed ? slide : 0
        let image = imageRequest(at: index).flatMap { thumbnail(for: $0.source) }
        host.openLibraryNote(note, from: cardState, photoIndex: index, thumbnail: image)
    }
    private func imageRequest(at index: Int) -> ImageRequest? {
        guard content.images.indices.contains(index), let binding = host.vault?.binding else { return nil }
        let source = ImageSource(binding: binding, notePath: note.relativePath, target: content.images[index])
        return ImageRequest(source: source, revision: imageRevision)
    }

    private func thumbnail(for source: ImageSource) -> UIImage? {
        thumbnails[ImageRequest(source: source, revision: imageRevision)]
            ?? thumbnails.first(where: { $0.key.source == source })?.value
            ?? host.vault?.cachedCardImage(path: source.notePath, target: source.target)
    }

    private func loadImage(_ request: ImageRequest, priority: TaskPriority) async {
        let source = request.source
        guard !Task.isCancelled, let vault = host.vault, vault.binding == source.binding else { return }
        let image = await vault.cardImage(path: source.notePath, target: source.target, revision: request.revision, priority: priority)
        guard !Task.isCancelled, host.vault === vault else { return }
        // Replace this source only after validation, including a missing image.
        thumbnails = thumbnails.filter { $0.key.source != source }
        if let image { thumbnails[request] = image }
    }

    private func image(_ raw: String) -> some View {
        let thumbnail = host.vault.flatMap { vault in
            self.thumbnail(for: ImageSource(binding: vault.binding, notePath: note.relativePath, target: raw))
        }
        return Group {
            if let thumbnail {
                cardImage(thumbnail)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
    }

    private func cardImage(_ image: UIImage) -> some View {
        GeometryReader { geometry in
            IOSCardCover(image: image, cornerRadius: host.appearance.corners.card)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

final class IOSCardPhotoView: UIView {
    // UIKit snapshots this view during the zoom. Clip its contents so the snapshot includes the corners.
    private let photo = UIImageView()
    var image: UIImage? {
        get { photo.image }
        set { photo.image = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        photo.layer.cornerCurve = .continuous
        photo.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        photo.frame = bounds
        addSubview(photo)
    }

    required init?(coder: NSCoder) { nil }

    func setCornerRadius(_ radius: CGFloat) {
        photo.layer.cornerRadius = radius
    }

    func scaleToDetail(width: CGFloat) -> CGFloat? {
        guard let size = image?.size, size.width > 0, size.height > 0,
              width > 0, !bounds.isEmpty else { return nil }
        // The card fills its bounds. The detail fits the same photo to its width.
        let fillScale = max(bounds.width / size.width, bounds.height / size.height)
        return (width / size.width) / fillScale
    }
}

private struct IOSCardCover: UIViewRepresentable {
    let image: UIImage
    let cornerRadius: CGFloat

    func makeUIView(context: Context) -> IOSCardPhotoView {
        let view = IOSCardPhotoView()
        view.tag = IOSLibraryCardState.photoViewTag
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: IOSCardPhotoView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ view: IOSCardPhotoView, context: Context) {
        view.image = image
        view.setCornerRadius(cornerRadius)
    }
}

private struct IOSCardImagePager: UIViewRepresentable {
    @Binding var selection: Int
    let count: Int
    let thumbnails: [Int: UIImage]
    let open: () -> Void

    func makeUIView(context: Context) -> Pager { Pager() }
    func updateUIView(_ view: Pager, context: Context) { view.update(self) }

    final class Pager: UIScrollView, UIScrollViewDelegate {
        private let pages = (0..<3).map { _ in IOSCardPhotoView() }
        private var gallery: IOSCardImagePager?
        private var current: Int?

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            isPagingEnabled = true
            bounces = false
            hideScrollIndicators()
            contentInsetAdjustmentBehavior = .never
            pages[1].tag = IOSLibraryCardState.photoViewTag
            for page in pages { addSubview(page) }
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openNote)))
        }
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = bounds.size
            guard size != pages[1].bounds.size else { return }
            contentSize = CGSize(width: 3 * size.width, height: size.height)
            for (slot, page) in pages.enumerated() {
                page.frame = CGRect(origin: CGPoint(x: CGFloat(slot) * size.width, y: 0), size: size)
            }
            contentOffset = CGPoint(x: size.width, y: 0)
        }

        func update(_ gallery: IOSCardImagePager) {
            self.gallery = gallery
            display(gallery.selection, in: gallery)
        }

        private func display(_ index: Int, in gallery: IOSCardImagePager) {
            for (slot, page) in pages.enumerated() {
                let source = (index + slot - 1 + gallery.count) % gallery.count
                page.image = gallery.thumbnails[source]
            }
            if current != index {
                current = index
                contentOffset = CGPoint(x: bounds.width, y: 0)
            }
        }

        private func recenter() {
            guard bounds.width > 0, let current, let gallery else { return }
            let offset = Int((contentOffset.x / bounds.width).rounded()) - 1
            guard offset != 0 else { return }
            // A new drag can interrupt deceleration between pages. Keep that fractional distance under the finger.
            let position = contentOffset.x - CGFloat(offset) * bounds.width
            let index = (current + offset + gallery.count) % gallery.count
            display(index, in: gallery)
            contentOffset.x = position
            gallery.selection = index
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            pages[1].setCornerRadius(0)
            recenter()
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { recenter() }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { recenter() }
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture === panGestureRecognizer {
                let velocity = panGestureRecognizer.velocity(in: self)
                if abs(velocity.y) > abs(velocity.x) { return false }
            }
            return super.gestureRecognizerShouldBegin(gesture)
        }

        @objc private func openNote() { gallery?.open() }
    }
}

typealias MarkdownTarget = MemoCardCore.MarkdownTarget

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

    let host: NativeHost
    let path: String
    let images: [String]
    var captions: [String?] = []
    var photoIDs: [String]?
    var inlinePhotoID: String?
    var reorderPhotos: (([String], [String]) async throws -> Void)?
    var deletePhoto: ((String) async throws -> String?)?
    @Binding var shareID: String?
    @State private var sharedPhoto: SharedPhoto?
    @State private var shareError: String?
    @State private var saveError: String?
    @State private var deletionID: String?
    @State private var confirmedDeletionID: String?
    @State private var deletionError: String?
    var initialAspectRatio: CGFloat?
    var openingPhoto: IOSNoteOpeningPhoto?
    var awaitingAspectRatio = false
    var onPageChange: ((Int) -> Void)?
    var onPreviewChange: ((Bool) -> Void)?
    @Environment(\.libraryPhotoRoute) private var photoRoute
    @State private var selectedPhotoID: String?
    private struct PhotoSortDraft: Identifiable {
        let id = UUID()
        let photos: [IOSPhotoOrderItem]
        let selectedID: String
    }
    @State private var sorting: PhotoSortDraft?
    private var page: Int {
        (selectedPhotoID ?? inlinePhotoID).flatMap { pageIDs.firstIndex(of: $0) } ?? images.firstIndex(where: { $0 == openingPhoto?.target }) ?? 0
    }
    private var pageCountText: String { "\(page + 1)/\(images.count)" }
    @State private var expanded = false
    @State private var previewVisible = false
    @State private var inlinePhotos = NSMapTable<NSString, UIImageView>.strongToWeakObjects()
    @State private var fullScreenPhotos = NSMapTable<NSString, UIImageView>.strongToWeakObjects()
    @State private var layout: (request: LayoutRequest, aspectRatio: CGFloat)?
    static let minimumAspectRatio: CGFloat = 9 / 16

    var body: some View {
        let inlineIndex = inlinePhotoID.flatMap { pageIDs.firstIndex(of: $0) }
        let request = host.vault.map { LayoutRequest(binding: $0.binding, path: path, images: inlineIndex.map { [images[$0]] } ?? images, revision: host.revision) }
        let resolved = layout.flatMap { $0.request.matchesSource(request) ? $0.aspectRatio : nil } ?? initialAspectRatio ?? openingPhoto?.aspectRatio
        let detail = Color.clear.aspectRatio(resolved ?? Self.minimumAspectRatio, contentMode: .fit)
            .overlay {
                if let inlineIndex {
                    previewButton(index: inlineIndex) { image(images[inlineIndex], fillsWidth: true, loadsImage: resolved != nil) }
                } else if images.count > 1 {
                    pager(expandable: true, loadsImages: resolved != nil)
                } else if let target = images.first {
                    previewButton(index: 0) { image(target, fillsWidth: true, loadsImage: resolved != nil) }
                }
            }
            .opacity(expanded && previewVisible ? 0 : 1)
            .environment(\.livePhotoPlaybackAllowed, !expanded)
            .background(Color(uiColor: IOSSemanticColors.fillSubtle))
            .detailPhotoTransition(openingPhoto == nil ? nil : photoRoute, corners: host.appearance.corners)
            .frame(maxWidth: .infinity)
            .buttonStyle(.plain)
            .task(id: awaitingAspectRatio ? nil : request) {
                guard !awaitingAspectRatio, let request else { return }
                if layout == nil, let initialAspectRatio {
                    layout = (request, initialAspectRatio)
                } else {
                    await measure(request)
                }
            }
            .onChange(of: page, initial: true) { _, index in
                onPageChange?(index)
                if openingPhoto != nil, images.indices.contains(index) {
                    photoRoute?.selectDetailPhoto(images[index])
                }
            }
            .background {
                GeometryReader { source in
                    Color.clear.fullScreenCover(isPresented: $expanded, onDismiss: {
                        previewVisible = false
                        onPreviewChange?(false)
                        sorting = nil
                        if inlinePhotoID != nil { selectedPhotoID = nil }
                        fullScreenPhotos.removeAllObjects()
                    }) {
                        fullScreenPreview(sourceFrame: source.frame(in: .global))
                            .onAppear {
                                guard !previewVisible else { return }
                                previewVisible = true
                                onPreviewChange?(true)
                            }
                    }
                    // The photo animates from its own frame inside the transparent cover.
                    .transaction(value: expanded) { $0.disablesAnimations = true }
                }
            }
        photoActions(detail, fullScreen: false)
            .onChange(of: expanded) { shareID = nil }
            .onChange(of: pageIDs.indices.contains(page) ? pageIDs[page] : nil) { shareID = nil }
            .task(id: shareID) {
                guard let id = shareID, let index = pageIDs.firstIndex(of: id), let vault = host.vault else { return }
                let link = MarkdownTarget.link(images[index])
                do {
                    let photo = try await SharedPhoto.load(id: id, link: link, path: path, vault: vault)
                    guard !Task.isCancelled, host.vault === vault, shareID == id else { return }
                    // Missing attachments can still be removed from the note.
                    if let photo { sharedPhoto = photo }
                    else { deletionID = id }
                } catch {
                    guard !Task.isCancelled, host.vault === vault, shareID == id else { return }
                    shareError = error.localizedDescription
                }
                shareID = nil
            }
    }

    private func photoActions<V: View>(_ view: V, fullScreen: Bool) -> some View {
        view.background {
            PhotoSharePresenter(photo: expanded == fullScreen ? sharedPhoto : nil) { photo, action in
                sharedPhoto = nil
                switch action {
                case .delete: deletionID = photo.id
                case .save: savePhoto(photo.data)
                case .copy: UIPasteboard.general.setData(photo.data, forPasteboardType: photo.type)
                case nil: break
                }
            }
        }
        .alert("未能读取图片", isPresented: Binding(get: { expanded == fullScreen && shareError != nil },
                                               set: { if !$0 { shareError = nil } })) {
            Button("好") {}
        } message: { Text(shareError ?? "") }
        .alert("未能保存图片", isPresented: Binding(get: { expanded == fullScreen && saveError != nil },
                                               set: { if !$0 { saveError = nil } })) {
            Button("好") {}
        } message: { Text(saveError ?? "") }
        .sheet(isPresented: Binding(
            get: { expanded == fullScreen && deletionID != nil },
            set: { if !$0 && expanded == fullScreen { deletionID = nil } }
        ), onDismiss: {
            guard let id = confirmedDeletionID else { return }
            confirmedDeletionID = nil
            remove(id)
        }) {
            PhotoDeletionActions {
                confirmedDeletionID = deletionID
                deletionID = nil
            } cancel: {
                deletionID = nil
            }
        }
        .alert("未能删除图片", isPresented: Binding(get: { expanded == fullScreen && deletionError != nil },
                                               set: { if !$0 { deletionError = nil } })) {
            Button("好") {}
        } message: { Text(deletionError ?? "") }
    }

    private func savePhoto(_ data: Data) {
        Task {
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                saveError = "请在系统设置中允许记忆卡添加照片。"
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
                }
            } catch { saveError = error.localizedDescription }
        }
    }

    private func remove(_ id: String) {
        guard let deletePhoto else { return }
        Task {
            do {
                let neighbor = try await deletePhoto(id)
                selectedPhotoID = neighbor
                if neighbor == nil { expanded = false }
            } catch { deletionError = error.localizedDescription }
        }
    }

    private func fullScreenPreview(sourceFrame: CGRect) -> some View {
        let openActions: (() -> Void)? = deletePhoto == nil ? nil : {
            guard pageIDs.indices.contains(page) else { return }
            shareID = pageIDs[page]
        }
        let preview = IOSFullScreenImagePreview(host: host,
                                  source: images.indices.contains(page) ? IOSPhotoSource(markdown: images[page], path: path) : nil,
                                  pageCountText: images.count > 1 ? pageCountText : "",
                                  caption: captions.indices.contains(page) ? captions[page] : nil,
                                  sourceFrame: sourceFrame, sourceRadius: host.appearance.corners.compact,
                                  thumbnail: images.indices.contains(page) ? inlinePhotos.object(forKey: images[page] as NSString)?.image : nil,
                                  currentPhoto: { pageIDs.indices.contains(page) ? fullScreenPhotos.object(forKey: pageIDs[page] as NSString) : nil },
                                  sort: images.count > 1 && reorderPhotos != nil ? startSorting : nil,
                                  openPhotoActions: openActions) {
            if images.count > 1 {
                pager(expandable: false)
            } else if let target = images.first { image(target, fullScreenID: pageIDs.first) }
        }
        .fullScreenCover(item: $sorting) { draft in
            if let reorderPhotos {
                IOSPhotoOrderEditor(host: host, path: path, photos: draft.photos, selectedID: draft.selectedID,
                                    cancel: { sorting = nil }) { newOrder in
                    try await reorderPhotos(draft.photos.map(\.id), newOrder)
                    selectedPhotoID = draft.selectedID
                    sorting = nil
                }
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
            }
        }
        return photoActions(preview, fullScreen: true)
    }

    private func startSorting() {
        let ids = pageIDs
        guard ids.indices.contains(page) else { return }
        let photos = zip(ids, images).map { IOSPhotoOrderItem(id: $0, target: $1) }
        sorting = PhotoSortDraft(photos: photos, selectedID: ids[page])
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

    private var pageIDs: [String] {
        if let photoIDs { return photoIDs }
        var occurrences: [String: Int] = [:]
        return images.map { target in
            defer { occurrences[target, default: 0] += 1 }
            return NotePhotoOrder.id(target, occurrence: occurrences[target, default: 0])
        }
    }

    private func pager(expandable: Bool, loadsImages: Bool = true) -> some View {
        let ids = pageIDs
        let current = page
        let selection = Binding(get: { page }, set: { index in
            guard expandable != expanded, sorting == nil, ids.indices.contains(index) else { return }
            selectedPhotoID = ids[index]
        })
        return TabView(selection: selection) {
            ForEach(Array(ids.enumerated()), id: \.element) { index, _ in
                let target = images[index]
                Group {
                    if expandable {
                        previewButton(index: index) {
                            image(target, fillsWidth: true, loadsImage: loadsImages && abs(index - current) <= 1)
                        }
                    } else {
                        image(target, loadsImage: abs(index - current) <= 1, fullScreenID: ids[index])
                            .accessibilityElement(children: VaultStore.isLivePhotoCover(MarkdownTarget.link(target).target) ? .contain : .ignore)
                            .accessibilityLabel(pageLabel(index))
                    }
                }
                .tag(index)
                .environment(\.isCurrentPhotoPage, index == current)
                .accessibilityHidden(index != current)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .overlay(alignment: .topTrailing) {
            if expandable {
                IOSPhotoBadge { Text(verbatim: pageCountText) }
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private func previewButton<Label: View>(index: Int, @ViewBuilder label: () -> Label) -> some View {
        if VaultStore.isLivePhotoCover(MarkdownTarget.link(images[index]).target) {
            label()
        } else {
            Button { expanded = true } label: { label().contentShape(Rectangle()) }
                .accessibilityLabel("预览图片")
                .accessibilityValue(images.count > 1 ? pageLabel(index) : "")
        }
    }

    private func pageLabel(_ index: Int) -> String {
        "第 \(index + 1) 张图片，共 \(images.count) 张"
    }

    private func image(_ target: String, fillsWidth: Bool = false, loadsImage: Bool = true,
                       fullScreenID: String? = nil) -> some View {
        let link = MarkdownTarget.link(target)
        let inlinePreview = fullScreenID == nil ? nil : inlinePhotos.object(forKey: target as NSString)?.image
        return IOSResolvedImage(host: host, target: link.target, source: path, wiki: link.wiki,
                                fillsWidth: fillsWidth, loadsImage: loadsImage, onBlackBackground: fullScreenID != nil,
                                openLivePhoto: fillsWidth ? { expanded = true } : nil,
                                preview: inlinePreview ?? host.vault?.cachedCardImage(path: path, target: target) ?? (openingPhoto?.target == target ? openingPhoto?.thumbnail : nil),
                                onDisplayPhoto: { view in
                                    if let fullScreenID { fullScreenPhotos.setObject(view, forKey: fullScreenID as NSString) }
                                    else { inlinePhotos.setObject(view, forKey: target as NSString) }
                                })
    }
}

private struct SharedPhoto {
    let id: String
    let data: Data
    let type: String
    let filename: String

    static func load(id: String, link: (target: String, wiki: Bool), path: String, vault: IOSVault) async throws -> Self? {
        guard let file = try await vault.core.noteImagePath(target: link.target, sourcePath: path, wiki: link.wiki,
                                                            expectedBinding: vault.binding) else { return nil }
        let data = try await vault.core.asset(relativePath: file, expectedBinding: vault.binding)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else { return nil }
        return Self(id: id, data: data, type: type as String, filename: (file as NSString).lastPathComponent)
    }
}

private struct PhotoSharePresenter: UIViewControllerRepresentable {
    let photo: SharedPhoto?
    let finish: (SharedPhoto, Action?) -> Void

    enum Action: String, CaseIterable {
        case delete, save, copy

        var type: UIActivity.ActivityType { .init("dev.divikwu.memocard.photo." + rawValue) }
        var title: String {
            switch self {
            case .delete: "删除"
            case .save: "下载"
            case .copy: "复制"
            }
        }
        var assetName: String {
            switch self {
            case .delete: "PhotoShare-Delete02"
            case .save: "PhotoShare-Download01"
            case .copy: "PhotoShare-Copy01"
            }
        }
    }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ presenter: UIViewController, context: Context) {
        guard let photo, presenter.view.window != nil, presenter.presentedViewController == nil else { return }
        let provider = NSItemProvider()
        provider.suggestedName = photo.filename
        provider.registerDataRepresentation(forTypeIdentifier: photo.type, visibility: .all) { completion in
            completion(photo.data, nil)
            return nil
        }
        let configuration = UIActivityItemsConfiguration(itemProviders: [provider])
        configuration.metadataProvider = { key in key == .title ? photo.filename : nil }
        configuration.previewProvider = { _, _, _ in provider }
        configuration.applicationActivitiesProvider = { Action.allCases.map(PhotoActivity.init) }
        let controller = UIActivityViewController(activityItemsConfiguration: configuration)
        controller.excludedActivityTypes = [.print, .saveToCameraRoll, .copyToPasteboard]
        controller.completionWithItemsHandler = { type, completed, _, _ in
            finish(photo, completed ? Action.allCases.first { $0.type == type } : nil)
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = presenter.view.bounds
        }
        presenter.present(controller, animated: true)
    }

    private final class PhotoActivity: UIActivity {
        let action: Action
        init(_ action: Action) { self.action = action }
        override var activityType: UIActivity.ActivityType? { action.type }
        override var activityTitle: String? { action.title }
        override var activityImage: UIImage? {
            guard let image = UIImage(named: action.assetName), let pixels = image.cgImage else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            // Delete and copy center their straight strokes on half points. Align their edges at 3x.
            let offset = action != .save && image.scale == 3 ? 0.5 / image.scale : 0
            return UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24), format: format).image { context in
                context.cgContext.interpolationQuality = .low
                UIImage(cgImage: pixels).draw(in: CGRect(x: offset, y: offset, width: 24, height: 24))
            }.withRenderingMode(.alwaysTemplate)
        }
        override func canPerform(withActivityItems activityItems: [Any]) -> Bool { true }
        override func perform() { activityDidFinish(true) }
    }
}

private struct PhotoDeletionActions: View {
    let remove: () -> Void
    let cancel: () -> Void
    @State private var contentHeight: CGFloat = 148

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("从这篇笔记中删除这张图片？")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .accessibilityAddTraits(.isHeader)
                Divider()
                Button(role: .destructive, action: remove) {
                    Text("删除图片").frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                }
                .tint(.red)
                Divider()
                Button(role: .cancel, action: cancel) {
                    Text("取消").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 50)
                        .contentShape(Rectangle())
                }
                .tint(.primary)
            }
            .font(.body)
            .padding(.horizontal, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .ignoresSafeArea(.container, edges: .bottom)
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.hidden)
    }
}

private struct IOSFullBleedPhotoPager<Content: View>: UIViewRepresentable {
    let showsContent: Bool
    let swipeUp: () -> Void
    let tap: () -> Void
    var hold: (() -> Void)?
    var currentPhoto: (() -> UIImageView?)?
    @ViewBuilder let content: Content

    private var configuration: some UIContentConfiguration {
        UIHostingConfiguration {
            if #available(iOS 26, *) { content.scrollEdgeEffectHidden(true, for: .vertical) }
            else { content }
        }.margins(.all, 0)
    }

    func makeUIView(context: Context) -> Canvas {
        let canvas = Canvas()
        let recognizer = UITapGestureRecognizer(target: canvas, action: #selector(Canvas.tapped))
        recognizer.cancelsTouchesInView = false
        canvas.addGestureRecognizer(recognizer)
        let swipe = UISwipeGestureRecognizer(target: canvas, action: #selector(Canvas.swipedUp))
        swipe.direction = .up
        swipe.delegate = canvas
        canvas.addGestureRecognizer(swipe)
        let hold = UILongPressGestureRecognizer(target: canvas, action: #selector(Canvas.held(_:)))
        hold.delegate = canvas
        recognizer.require(toFail: hold)
        canvas.addGestureRecognizer(hold)
        canvas.longPress = hold
        let pager = configuration.makeContentView()
        pager.frame = canvas.bounds
        pager.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.addSubview(pager)
        return canvas
    }

    func updateUIView(_ canvas: Canvas, context: Context) {
        canvas.tap = tap
        canvas.swipeUp = swipeUp
        canvas.hold = hold
        canvas.currentPhoto = currentPhoto
        canvas.longPress?.isEnabled = hold != nil
        canvas.subviews.first?.isHidden = !showsContent
        (canvas.subviews.first as? UIContentView)?.configuration = configuration
    }

    // The page-style TabView otherwise recenters each page inside the navigation safe area.
    final class Canvas: UIView, UIGestureRecognizerDelegate {
        var tap: (() -> Void)?
        var hold: (() -> Void)?
        var swipeUp: (() -> Void)?
        @objc func swipedUp() { swipeUp?() }
        weak var longPress: UILongPressGestureRecognizer?
        var currentPhoto: (() -> UIImageView?)?
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer is UISwipeGestureRecognizer {
                var ancestor = touch.view
                while let view = ancestor, view !== self {
                    if let scroll = view as? UIScrollView, scroll.zoomScale > 1 || scroll.isZooming { return false }
                    ancestor = view.superview
                }
                return true
            }
            guard let view = currentPhoto?(), view.window != nil else { return true }
            return view.bounds.contains(touch.location(in: view))
        }
        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                hold?()
            }
        }
        @objc func tapped() { tap?() }
        override var safeAreaInsets: UIEdgeInsets { .zero }
    }
}

struct IOSFullScreenImagePreview<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var unfolded = false
    @State private var pagerVisible = false
    @State private var transitionRevision = 0
    @State private var returningPhoto: (image: UIImage, frame: CGRect)?
    @ObservedObject var host: NativeHost
    let source: IOSPhotoSource?
    @State private var showingInfo = false
    // The sheet binding can reset before the dismissal animation finishes.
    @State private var infoSheetActive = false
    private struct InfoKey: Hashable {
        let binding: UUID
        let source: IOSPhotoSource
        let revision: Int
    }
    var pageCountText = ""
    var caption: String?
    var sourceFrame: CGRect?
    var sourceRadius: CGFloat = 0
    var thumbnail: UIImage?
    var currentPhoto: (() -> UIImageView?)?
    var sort: (() -> Void)?
    var openPhotoActions: (() -> Void)?
    @ViewBuilder let content: Content

    private var showingControls: Bool { sourceFrame == nil || unfolded }

    var body: some View {
        photoStage
            .allowsHitTesting(!infoSheetActive)
            .accessibilityHidden(infoSheetActive)
            .overlay {
                // Own outside taps until onDismiss. A second tap on the system
                // dimming view can dismiss the cover without its photo transition.
                Color.black.opacity(showingInfo ? 0.2 : 0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { showingInfo = false }
                    .allowsHitTesting(infoSheetActive)
                    .accessibilityHidden(true)
                    .animation(reduceMotion ? nil : .default, value: showingInfo)
            }
            .environment(\.colorScheme, .dark)
            .background(Color.black.opacity(showingControls ? 1 : 0).ignoresSafeArea())
            .presentationBackground(.clear)
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .accessibilityAction(.escape, back)
            .background {
                Button(action: back) { EmptyView() }.keyboardShortcut(.cancelAction).accessibilityHidden(true)
            }
            .sheet(isPresented: $showingInfo, onDismiss: { infoSheetActive = false }) {
                if let source, let vault = host.vault {
                    IOSGroupedSheet(appearance: host.appearance, title: "照片信息", detents: [.medium, .large]) {
                        IOSPhotoInfoPanel(source: source, vault: vault, thumbnail: currentPhoto?()?.image ?? thumbnail)
                            .id(InfoKey(binding: vault.binding, source: source, revision: host.revision))
                    }
                    .presentationBackgroundInteraction(.enabled)
                }
            }
            .onChange(of: host.vault?.binding) { dismiss() }
            .onAppear {
                if sourceFrame != nil, transitionRevision == 0 { setExpanded(true) }
            }
    }

    private func showInfo() {
        guard !infoSheetActive, source != nil, host.vault != nil else { return }
        infoSheetActive = true
        showingInfo = true
    }

    private func back() {
        if infoSheetActive { showingInfo = false } else { setExpanded(false) }
    }

    private var photoStage: some View {
        ZStack(alignment: .bottom) {
            GeometryReader { viewport in
                let bounds = viewport.frame(in: .global)
                let photo = returningPhoto ?? thumbnail.map { (image: $0, frame: AVMakeRect(aspectRatio: $0.size, insideRect: bounds)) }
                let usesSnapshot = sourceFrame != nil && !reduceMotion && photo != nil
                IOSFullBleedPhotoPager(showsContent: !usesSnapshot || pagerVisible, swipeUp: showInfo,
                                       tap: { setExpanded(!unfolded) }, hold: openPhotoActions, currentPhoto: currentPhoto) {
                    content.environment(\.livePhotoPlaybackAllowed, sourceFrame == nil || pagerVisible)
                }
                    .frame(width: bounds.width, height: bounds.height)
                    .clipped()
                    .opacity(usesSnapshot || showingControls ? 1 : 0)
                if let sourceFrame {
                    PhotoTransitionLayer(photo: usesSnapshot ? photo : nil, viewport: bounds, target: sourceFrame, radius: sourceRadius,
                                         progress: unfolded ? 0 : 1)
                        .opacity(pagerVisible ? 0 : 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .ignoresSafeArea(.container)
            if let caption {
                Text(caption).font(.subheadline).foregroundStyle(.white)
                    .multilineTextAlignment(.center).padding(8)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                    .padding(8).opacity(showingControls ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .top) {
            HStack(spacing: 6) {
                NativeCloseButton(label: "关闭图片", size: 44) { back() }
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !pageCountText.isEmpty {
                    Text(verbatim: pageCountText).font(.headline.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("full-screen-photo-page")
                        .allowsHitTesting(false)
                }
                HStack(spacing: 0) {
                    if source != nil {
                        Button(action: showInfo) {
                            Image(systemName: showingInfo ? "info.circle.fill" : "info.circle")
                                .font(.system(size: 21, weight: .medium))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("照片信息")
                    }
                    if let sort {
                        Button(action: sort) {
                            Image("Property-sort").renderingMode(.template).resizable().scaledToFit()
                                .frame(width: 20, height: 20)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("调整图片顺序")
                    }
                    if let openPhotoActions {
                        Button(action: openPhotoActions) {
                            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("更多图片操作")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(.horizontal, sort != nil || openPhotoActions != nil ? 4 : 0)
                .editorGlass(in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .opacity(showingControls ? 1 : 0)
        }
    }

    private func setExpanded(_ open: Bool) {
        guard sourceFrame != nil else { dismiss(); return }
        guard unfolded != open else { return }
        if pagerVisible {
            if !reduceMotion, let view = currentPhoto?(), let window = view.window,
               let image = view.image, image.size.width > 0, !view.bounds.isEmpty {
                returningPhoto = (image, view.convert(view.bounds, to: window))
            }
            pagerVisible = false
        }
        transitionRevision += 1
        let revision = transitionRevision
        withAnimation(.easeInOut(duration: 0.25), completionCriteria: .removed) { unfolded = open } completion: {
            guard revision == transitionRevision else { return }
            if open {
                pagerVisible = true
                returningPhoto = nil
            } else {
                withTransaction(\.disablesAnimations, true) { dismiss() }
            }
        }
    }
}

// Keep the pager at rest while the same image moves between its detail crop and full-screen frame.
private struct PhotoTransitionLayer: View, Animatable {
    let photo: (image: UIImage, frame: CGRect)?
    let viewport, target: CGRect
    let radius: CGFloat
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        if let photo {
            let width = interpolate(photo.frame.width, target.width)
            let height = width * photo.image.size.height / photo.image.size.width
            let clipWidth = interpolate(viewport.width, target.width)
            let clipHeight = interpolate(viewport.height, target.height)
            Image(uiImage: photo.image).resizable()
                .frame(width: width, height: height)
                .offset(x: (photo.frame.midX - viewport.midX) * (1 - progress),
                        y: (photo.frame.midY - viewport.midY) * (1 - progress))
                .frame(width: clipWidth, height: clipHeight)
                .clipShape(RoundedRectangle(cornerRadius: radius * progress, style: .continuous))
                .position(x: interpolate(viewport.midX, target.midX) - viewport.minX,
                          y: interpolate(viewport.midY, target.midY) - viewport.minY)
        }
    }

    private func interpolate(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
}

struct IOSDetailWidthImage: View {
    let image: UIImage

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = width * image.size.height / image.size.width
            Image(uiImage: image).resizable()
                .frame(width: width, height: height)
                .frame(width: width, height: geometry.size.height)
                .clipped()
        }
    }
}

struct IOSInlinePinchImage: UIViewRepresentable {
    let image: UIImage
    var onDisplayPhoto: ((UIImageView) -> Void)?
    let onZoom: () -> Void

    func makeUIView(context: Context) -> PinchView { PinchView() }

    func updateUIView(_ view: PinchView, context: Context) {
        view.onZoom = onZoom
        if view.photo.image !== image {
            view.photo.image = image
            view.setNeedsLayout()
        }
        onDisplayPhoto?(view.photo)
    }

    static func dismantleUIView(_ view: PinchView, coordinator: ()) { view.restore() }

    final class PinchView: UIView {
        let photo = UIImageView()
        var onZoom: (() -> Void)?
        private var zoomPreview: UIImageView?
        private var startFrame = CGRect.zero
        private var startFocus = CGPoint.zero

        init() {
            super.init(frame: .zero)
            photo.clipsToBounds = true
            photo.contentMode = .scaleAspectFill
            addSubview(photo)
            addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch)))
        }

        required init?(coder: NSCoder) { nil }

        private var restingFrame: CGRect {
            guard let image = photo.image else { return bounds }
            let height = min(bounds.height, bounds.width * image.size.height / image.size.width)
            return CGRect(x: bounds.minX, y: bounds.midY - height / 2, width: bounds.width, height: height)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            photo.frame = restingFrame
            if let zoomPreview, zoomPreview.image !== photo.image { zoomPreview.image = photo.image }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { restore() }
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                guard let window, let image = photo.image else { return }
                restore()
                let overlay = UIView(frame: window.bounds)
                overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                overlay.isUserInteractionEnabled = false
                window.addSubview(overlay)
                startFrame = convert(restingFrame, to: overlay)
                startFocus = gesture.location(in: overlay)
                // Animate only the still frame. Keep the Live Photo renderer at its resting size.
                let preview = UIImageView(image: image)
                preview.contentMode = photo.contentMode
                preview.clipsToBounds = true
                preview.frame = startFrame
                overlay.addSubview(preview)
                zoomPreview = preview
                photo.isHidden = true
                onZoom?()
                fallthrough
            case .changed:
                guard let preview = zoomPreview, let backdrop = preview.superview,
                      let image = preview.image, gesture.numberOfTouches == 2 else { return }
                let scale = min(4, max(1, gesture.scale))
                let focus = gesture.location(in: backdrop)
                // Reveal the cropped ends of tall photos without moving the pixels under the fingers.
                let naturalHeight = startFrame.width * image.size.height / image.size.width
                let height = min(naturalHeight, startFrame.height + backdrop.bounds.height * (scale - 1)) * scale
                preview.frame = CGRect(x: focus.x + (startFrame.minX - startFocus.x) * scale,
                                       y: focus.y + (startFrame.midY - startFocus.y) * scale - height / 2,
                                       width: startFrame.width * scale, height: height)
                backdrop.backgroundColor = UIColor.black.withAlphaComponent(min(0.65, scale - 1))
            case .ended, .cancelled, .failed:
                guard let preview = zoomPreview, let backdrop = preview.superview else { return }
                UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25,
                               delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                    preview.frame = self.convert(self.restingFrame, to: backdrop)
                    backdrop.backgroundColor = .clear
                } completion: { _ in
                    if self.zoomPreview === preview { self.restore() }
                }
            default: break
            }
        }

        func restore() {
            guard let preview = zoomPreview else { return }
            zoomPreview = nil
            preview.superview?.removeFromSuperview()
            photo.isHidden = false
        }
    }
}

struct IOSZoomableNoteImage: UIViewRepresentable {
    let image: UIImage
    var onDisplayPhoto: ((UIImageView) -> Void)?
    let onZoom: () -> Void

    func makeUIView(context: Context) -> PhotoScrollView { PhotoScrollView() }

    func updateUIView(_ scroll: PhotoScrollView, context: Context) {
        scroll.onZoom = onZoom
        if scroll.photo.image !== image { scroll.photo.image = image }
        onDisplayPhoto?(scroll.photo)
        scroll.setNeedsLayout()
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
        let photo = UIImageView()
        var onZoom: (() -> Void)?
        var onZoomScaleChange: ((CGFloat) -> Void)?
        private var viewport = CGSize.zero

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 4
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            if #available(iOS 26, *) {
                topEdgeEffect.isHidden = true
                bottomEdgeEffect.isHidden = true
            }
            photo.contentMode = .scaleAspectFit
            addSubview(photo)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let image = photo.image, !bounds.isEmpty else { return }
            let widthScale = bounds.width / image.size.width
            let fit = min(widthScale, bounds.height / image.size.height)
            let size = CGSize(width: image.size.width * fit, height: image.size.height * fit)
            if viewport != bounds.size || (zoomScale == 1 && photo.bounds.size != size) {
                // Keep the same point centered when the preview changes size while zoomed in.
                let old = viewport
                viewport = bounds.size
                if zoomScale == 1 {
                    photo.frame = CGRect(origin: .zero, size: size)
                    contentSize = size
                    centerRestingImage()
                } else {
                    func offset(_ position: CGFloat, _ previous: CGFloat, _ extent: CGFloat, _ next: CGFloat, _ fitted: CGFloat) -> CGFloat {
                        let fraction = (position + previous / 2) / max(previous, extent, 1)
                        return min(max(0, fitted - next), max(0, fraction * fitted - next / 2))
                    }
                    let scaled = CGSize(width: size.width * zoomScale, height: size.height * zoomScale)
                    let x = offset(contentOffset.x, old.width, contentSize.width, bounds.width, scaled.width)
                    let y = offset(contentOffset.y, old.height, contentSize.height, bounds.height, scaled.height)
                    photo.bounds.size = size
                    contentSize = scaled
                    centerPhoto()
                    contentOffset = CGPoint(x: x, y: y)
                }
            }
        }

        // At the resting scale, hand one-finger drags to the gallery or the document.
        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture === panGestureRecognizer, zoomScale <= 1, !isZooming { return false }
            return super.gestureRecognizerShouldBegin(gesture)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) { onZoom?() }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerPhoto()
            onZoomScaleChange?(zoomScale)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            if scale == 1 { centerRestingImage() }
        }

        private func centerPhoto() {
            photo.center = CGPoint(x: max(bounds.width, contentSize.width) / 2,
                                   y: max(bounds.height, contentSize.height) / 2)
        }

        private func centerRestingImage() {
            centerPhoto()
            contentOffset = CGPoint(x: max(0, contentSize.width - bounds.width) / 2,
                                    y: max(0, contentSize.height - bounds.height) / 2)
        }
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
    var openLivePhoto: (() -> Void)?
    var preview: UIImage?
    var onDisplayPhoto: ((UIImageView) -> Void)?
    @Environment(\.displayScale) private var displayScale
    @State private var size: CGSize = .zero
    @State private var loading: Request?
    @State private var loaded: (source: ImageSource, image: UIImage)?
    @State private var issue: (source: ImageSource, message: String)?
    @State private var magnifiedSource: ImageSource?
    private static let maximumPixels = 3072

    var body: some View {
        let imageSource = host.vault.map { ImageSource(binding: $0.binding, target: target, notePath: source, wiki: wiki) }
        let request = imageSource.flatMap { source in
            pixelLimit.map { Request(source: source, pixels: magnifiedSource == source ? Self.maximumPixels : $0, revision: host.revision) }
        }
        let currentImage = loaded.flatMap { $0.source == imageSource ? $0.image : nil }
        let previewImage = issue?.source == imageSource ? nil : preview
        Color.clear
        .overlay {
            if let image = currentImage ?? previewImage {
                if (fillsWidth || onBlackBackground), loadsImage, VaultStore.isLivePhotoCover(target), let vault = host.vault {
                    IOSLivePhotoPlayback(vault: vault, target: target, source: source, wiki: wiki,
                                         preview: image, fill: fillsWidth, revision: host.revision, open: openLivePhoto, onDisplayPhoto: onDisplayPhoto)
                        .id(imageSource)
                } else if fillsWidth {
                    IOSInlinePinchImage(image: image, onDisplayPhoto: onDisplayPhoto) { magnifiedSource = imageSource }
                        .id(imageSource)
                } else if onBlackBackground {
                    IOSZoomableNoteImage(image: image, onDisplayPhoto: onDisplayPhoto) { magnifiedSource = imageSource }
                        .id(imageSource)
                } else {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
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
        return Int((min(pixels, CGFloat(Self.maximumPixels)) / 128).rounded(.up)) * 128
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
