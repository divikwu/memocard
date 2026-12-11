#if os(iOS)
import SwiftUI
import UIKit

struct NativeAction: Decodable, Identifiable, Equatable {
    let id: String
    var title: String
    var icon: String?
    var assetIcon: String?
    var path: String?
    var emoji: String?
    var badge: Int?
    var subtitle: String?
    var imagePath: String?
    var color: String?
    var disabled: Bool?
    var destructive: Bool?
    var selected: Bool?
}

struct NativeField: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let value: String
    var kind: String?
    var options: [NativeAction]?
    var disabled: Bool?
}

struct NativeSection: Decodable, Identifiable, Equatable {
    let id: String
    var title: String?
    var message: String?
    var actions: [NativeAction]?
    var fields: [NativeField]?
    var icon: String?
}

struct NativeSegmentAnchor: Decodable, Equatable {
    let x, y, width, height: CGFloat
}

struct NativeSurface: Decodable, Identifiable, Equatable {
    let id: String
    let instance: String
    let kind: String
    let title: String
    var presented: Bool?
    var busy: Bool?
    var loading: Bool?
    var searchResultQuery: String?
    var message: String?
    var error: String?
    var resetKey: String?
    var rowRadius: Double?
    var theme: String?
    var summary: String?
    var anchor: NativeSegmentAnchor?
    var palette: [String: [Double]]?
    var sections: [NativeSection]?
    var primary: NativeAction?
    var leading: NativeAction?
    var pin: NativeAction?
    var menu: [NativeAction]?
    var titleMenu: [NativeAction]?
    var bottom: [NativeAction]?
}

struct NativeChrome: View {
    let host: NativeHost
    @ObservedObject private var appearance: NativeSurfaceAppearanceState
    @State private var drawerRadius: CGFloat

    init(host: NativeHost) {
        self.host = host
        _drawerRadius = State(initialValue: host.appearance.corners.page)
        appearance = host.nativeSurfaceStore.appearance
    }

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .phone {
                NativeMainChrome(host: host)
            } else {
                NativeSidebarContainer(host: host, cornerRadius: drawerRadius).ignoresSafeArea()
                    .onReceive(host.$appearance.map { $0.corners.page }.removeDuplicates()) { drawerRadius = $0 }
            }
        }
        .preferredColorScheme(appearance.value.theme == "dark" ? .dark : appearance.value.theme == "light" ? .light : nil)
    }
}

private struct NativeSidebarContainer: UIViewControllerRepresentable {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    let host: NativeHost
    @ObservedObject private var presentation: NativeSurfacePresentationState
    @ObservedObject private var appearance: NativeSurfaceAppearanceState

    init(host: NativeHost, cornerRadius: CGFloat) {
        self.host = host
        self.cornerRadius = cornerRadius
        presentation = host.nativeSurfaceStore.presentation
        appearance = host.nativeSurfaceStore.appearance
    }

    func makeUIViewController(context: Context) -> SidebarController { SidebarController(host: host) }
    func updateUIViewController(_ controller: SidebarController, context: Context) {
        controller.update(open: presentation.value.navigationOpen,
                          canOpen: presentation.value.canOpenNavigation,
                          background: appearance.value.palette?["sidebar"],
                          cornerRadius: cornerRadius,
                          shadow: NativeElevation.drawer(dark: colorScheme == .dark))
    }

    final class SidebarController: UIViewController, UIGestureRecognizerDelegate {
        private let host: NativeHost
        private let sidebar: UIHostingController<NativeNavigationSidebar>
        private let main: UIHostingController<NativeMainChrome>
        private let card = UIView()
        private let cardContent = UIView()
        private let dismissArea = UIButton(type: .custom)
        private lazy var edgePan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        private lazy var closePan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        private var animator: UIViewPropertyAnimator?
        private var progress: CGFloat = 0
        private var dragStart: CGFloat = 0
        private var dragging = false
        private var modelOpen = false
        private var canOpen = false
        private var drawerRadius: CGFloat = 0
        private var drawerShadow = NativeElevation.drawer(dark: false)
        private var drawerWidth: CGFloat {
            min(360, view.bounds.width * 0.85)
        }

        init(host: NativeHost) {
            self.host = host
            sidebar = UIHostingController(rootView: NativeNavigationSidebar(host: host))
            main = UIHostingController(rootView: NativeMainChrome(host: host))
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .secondarySystemBackground
            view.clipsToBounds = true
            addChild(sidebar)
            view.addSubview(sidebar.view)
            sidebar.didMove(toParent: self)
            view.addSubview(card)
            card.addSubview(cardContent)
            cardContent.clipsToBounds = true
            cardContent.layer.cornerCurve = .continuous
            addChild(main)
            cardContent.addSubview(main.view)
            main.didMove(toParent: self)
            dismissArea.accessibilityLabel = "收起导航"
            dismissArea.addTarget(self, action: #selector(close), for: .touchUpInside)
            cardContent.addSubview(dismissArea)
            edgePan.delegate = self
            closePan.delegate = self
            closePan.require(toFail: edgePan)
            view.addGestureRecognizer(edgePan)
            view.addGestureRecognizer(closePan)
            applyProgress(0)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            sidebar.view.frame = CGRect(x: 0, y: 0, width: drawerWidth, height: view.bounds.height)
            // Keep the main viewport full width. Only its enclosing card moves.
            card.bounds = view.bounds
            card.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
            cardContent.frame = card.bounds
            main.view.frame = card.bounds
            dismissArea.frame = card.bounds
            applyProgress(progress)
        }

        func update(open: Bool, canOpen: Bool, background: [Double]?, cornerRadius: CGFloat, shadow: NativeElevation.Shadow) {
            loadViewIfNeeded()
            if drawerRadius != cornerRadius {
                drawerRadius = cornerRadius
                applyProgress(progress)
            }
            drawerShadow = shadow
            card.layer.shadowColor = IOSSemanticColors.shadow.resolvedColor(with: traitCollection).cgColor
            card.layer.shadowOffset = CGSize(width: shadow.x, height: shadow.y)
            card.layer.shadowRadius = shadow.radius
            card.layer.shadowOpacity = Float(shadow.opacity * progress)
            if let rgba = background, rgba.count == 4 {
                view.backgroundColor = UIColor(red: rgba[0] / 255, green: rgba[1] / 255, blue: rgba[2] / 255, alpha: rgba[3] / 255)
            }
            self.canOpen = canOpen
            if modelOpen != open {
                modelOpen = open
                if !dragging { settle(open: open) }
            }
            updateInteraction()
        }

        private func updateInteraction() {
            // Do not disable a recognizer while it is tracking a finger.
            if !dragging {
                edgePan.isEnabled = canOpen && !modelOpen
                closePan.isEnabled = progress > 0
            }
            dismissArea.isHidden = progress == 0
            sidebar.view.accessibilityElementsHidden = progress == 0
            main.view.accessibilityElementsHidden = progress > 0
        }

        private func applyProgress(_ value: CGFloat) {
            progress = min(1, max(0, value))
            card.transform = CGAffineTransform(translationX: drawerWidth * progress, y: 0)
            cardContent.layer.cornerRadius = drawerRadius * progress
            card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: cardContent.layer.cornerRadius).cgPath
            card.layer.shadowOpacity = Float(drawerShadow.opacity * progress)
            dismissArea.backgroundColor = UIColor.black.withAlphaComponent(0.04 * progress)
            updateInteraction()
        }

        private func stopAnimation() {
            guard let animator else { return }
            let visible = (card.layer.presentation()?.affineTransform().tx ?? card.transform.tx) / max(1, drawerWidth)
            animator.stopAnimation(true)
            self.animator = nil
            applyProgress(visible)
        }

        private func settle(open: Bool) {
            stopAnimation()
            let target: CGFloat = open ? 1 : 0
            guard !UIAccessibility.isReduceMotionEnabled else { applyProgress(target); return }
            let animation = UIViewPropertyAnimator(duration: 0.3, dampingRatio: 1) { self.applyProgress(target) }
            animator = animation
            animation.addCompletion { [weak self] _ in
                self?.animator = nil
                self?.updateInteraction()
            }
            animation.startAnimation()
        }

        private func requestOpen() {
            if let chrome = host.nativeSurfaces["chrome"], chrome.leading?.id == "navigation" { host.nativeAction(chrome, "navigation") }
        }
        @objc private func close() {
            if let surface = host.nativeSurfaces["navigation"] { host.nativeAction(surface, "close") }
            settle(open: false)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            return gestureRecognizer !== edgePan || touch.location(in: view).x <= 24
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: view)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            return gestureRecognizer === edgePan ? canOpen && progress == 0 && velocity.x > 0 : progress > 0
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                dragging = true
                stopAnimation()
                dragStart = progress
                if gesture === edgePan { requestOpen() }
            case .changed:
                applyProgress(dragStart + gesture.translation(in: view).x / max(1, drawerWidth))
            case .ended, .cancelled:
                let projected = progress + gesture.velocity(in: view).x / max(1, drawerWidth) * 0.15
                let open = gesture.state == .cancelled ? dragStart > 0.5 : projected > 0.5
                dragging = false
                if open { settle(open: true) } else { close() }
            default: break
            }
        }
    }
}

private struct NativeMainChrome: View {
    @ObservedObject var host: NativeHost
    @State private var captureOnScreen = false
    @State private var tagSheet: TagSheet?
    @Namespace private var noteTransition
    private enum Destination: Hashable {
        case tag
        case note(IOSLibraryEditorRoute)
        case tagEditor
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var settingsState: NativeSurfaceState
    @ObservedObject private var chromeState: NativeSurfaceState
    @ObservedObject private var presentation: NativeSurfacePresentationState
    #if DEBUG
    private var previewContent: (() -> AnyView)?
    #endif

    init(host: NativeHost) {
        self.host = host
        settingsState = host.nativeSurfaceStore.state(for: "settings")
        chromeState = host.nativeSurfaceStore.state(for: "chrome")
        presentation = host.nativeSurfaceStore.presentation
    }

    #if DEBUG
    init(host: NativeHost, previewContent: @escaping () -> AnyView) {
        self.init(host: host)
        self.previewContent = previewContent
    }
    #endif

    @ViewBuilder private func documentContent() -> some View {
        #if DEBUG
        if host.isPreview { previewContent?() ?? AnyView(Color.clear) }
        else { IOSLibraryView(host: host, noteTransition: noteTransition) }
        #else
        IOSLibraryView(host: host, noteTransition: noteTransition)
        #endif
    }

    private var chrome: NativeSurface? { host.libraryEditor?.libraryChrome ?? chromeState.surface }
    private var extendsUnderBars: Bool { chrome?.leading?.id == "navigation" }
    private var usesBottomNavigation: Bool { UIDevice.current.userInterfaceIdiom == .phone }
    private var tabs: [NativeAction] {
        guard usesBottomNavigation, !presentation.value.webDialogOpen else { return [] }
        return chrome?.sections?.first(where: { $0.id == "tabs" })?.actions ?? []
    }
    private var sheet: NativeSurface? {
        if usesBottomNavigation, presentation.value.navigationOpen { return host.nativeSurfaces["navigation"] }
        return search ?? presentation.value.sheet.flatMap { host.nativeSurfaces[$0.id] }
    }
    private var search: NativeSurface? { host.nativeSurfaces["search"].flatMap { $0.presented == true ? $0 : nil } }
    private var capture: NativeSurface? { host.nativeSurfaces["capture"].flatMap { $0.presented == true ? $0 : nil } }
    private var hidesNavigationFromAccessibility: Bool {
        search != nil || capture != nil || captureOnScreen || presentation.value.navigationOpen
    }
    private var alert: NativeSurface? {
        presentation.value.alert
    }

    private var destinations: [Destination] {
        var path: [Destination] = []
        if host.page == .tags, host.directoryTag != nil { path.append(.tag) }
        if let route = host.libraryEditor { path.append(.note(route)) }
        else if !path.isEmpty && host.editor != nil { path.append(.tagEditor) }
        return path
    }

    var body: some View {
        NavigationStack(path: Binding(get: { destinations }, set: { path in
            guard path.count < destinations.count else { return }
            if destinations.last == .tagEditor {
                host.run { try await host.closeEditor() }
                return
            }
            host.dismissLibraryEditor()
            if path.isEmpty, host.directoryTag != nil { host.navigate(.tags) }
        })) {
            ZStack {
                documentContent()
                    .modifier(NativePhoneBottomScrollEdge(hidden: usesBottomNavigation && extendsUnderBars))
                    .opacity(settingsState.surface == nil ? 1 : 0)
                    .accessibilityHidden(settingsState.surface != nil)
                    .allowsHitTesting(settingsState.surface == nil)
                if let settings = settingsState.surface {
                    NativeSettingsPage(surface: settings) { action, value in
                        host.nativeAction(settings, action, value: value)
                    }
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(pageBackground.ignoresSafeArea())
                .navigationTitle(chrome?.leading?.id == "back" ? "" : (chrome?.title ?? "记忆卡"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if let chrome {
                        if let libraryActions = chrome.sections?.first(where: { $0.id == "library-menu" })?.actions {
                            ToolbarItem(placement: .topBarLeading) {
                                Menu {
                                    ForEach(libraryActions) { item in
                                        if item.id == "settings" { Divider() }
                                        action(item, in: chrome)
                                    }
                                } label: {
                                    Image("MemoCardLogo").renderingMode(.original).resizable()
                                        .scaledToFit().frame(width: 32, height: 32).clipShape(Circle())
                                }
                                .menuOrder(.fixed)
                                .accessibilityLabel("笔记库菜单")
                            }
                        }
                        if let leading = chrome.leading, !usesBottomNavigation || leading.id != "navigation" {
                            ToolbarItem(placement: .topBarLeading) { action(leading, in: chrome, iconOnly: true) }
                        }
                        let titleActions = chrome.titleMenu ?? []
                        let layouts = titleActions.filter { $0.id == "cards" || $0.id == "list" }
                        if usesBottomNavigation, let current = layouts.first(where: { $0.selected == true }) {
                            ToolbarItem(placement: .topBarLeading) {
                                Menu {
                                    Picker("布局", selection: Binding(get: { current.id }, set: { host.nativeAction(chrome, $0) })) {
                                        ForEach(layouts) { item in
                                            Label(item.title, image: "Layout-" + item.id).tag(item.id)
                                        }
                                    }
                                    .pickerStyle(.inline)
                                } label: {
                                    Image("Layout-" + current.id).resizable().scaledToFit().frame(width: 22, height: 22)
                                }
                                .accessibilityLabel("切换布局")
                                .accessibilityValue(current.title)
                            }
                        }
                        let menu = usesBottomNavigation ? titleActions.filter { item in !layouts.contains(item) } : titleActions
                        if !menu.isEmpty {
                            ToolbarItem(placement: .principal) {
                                Menu {
                                    ForEach(menu) { item in action(item, in: chrome) }
                                } label: {
                                    HStack(spacing: 5) { Text(chrome.title).foregroundStyle(host.appearance.primaryText).fontWeight(.semibold).lineLimit(1); Image(systemName: "chevron.down").font(.caption2).foregroundStyle(host.appearance.secondaryIcon) }
                                }
                                .accessibilityLabel("视图选项 \(chrome.title)")
                            }
                        } else if chrome.leading?.id != "back" {
                            ToolbarItem(placement: .principal) {
                                Text(chrome.title).fontWeight(.semibold).foregroundStyle(host.appearance.primaryText)
                                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                            }
                        }
                        if let pin = chrome.pin {
                            ToolbarItem(placement: .topBarTrailing) { action(pin, in: chrome, iconOnly: true) }
                        }
                        if chrome.leading?.id != "back" && host.page != .tags {
                            ToolbarItem(placement: .topBarTrailing) {
                                if host.page == .notes, host.vault != nil {
                                    collectionActions(in: chrome)
                                } else {
                                    NativePageMenu(host: host, chrome: chrome) {
                                        if host.page == .home || host.page == .notes {
                                            NativeCollectionLayoutMenu(host: host, chrome: chrome)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .toolbar(presentation.value.webDialogOpen ? .hidden : .visible, for: .navigationBar)
                .modifier(libraryBottomBarPlacement)
                .navigationDestination(for: Destination.self) { destination in
                    switch destination {
                    case .tag:
                        if host.page == .tags, let tag = host.directoryTag {
                            IOSLibraryView(host: host, noteTransition: noteTransition) { tagSheet = TagSheet(group: false, key: $0) }
                                .background(pageBackground.ignoresSafeArea())
                                .navigationTitle("")
                                .navigationBarTitleDisplayMode(.inline)
                                .tagFormSheet(host: host, item: $tagSheet)
                                .toolbar {
                                    if let chrome {
                                        ToolbarItem(placement: .topBarTrailing) { collectionActions(in: chrome, tag: tag) }
                                    }
                                }
                                .modifier(NativePhoneBottomScrollEdge(hidden: usesBottomNavigation))
                                .modifier(libraryBottomBarPlacement)
                        }
                    case .note(let route):
                        let screen = IOSLibraryEditorScreen(host: host, route: route, background: pageBackground)
                        if #available(iOS 18, *), !reduceMotion {
                            screen.navigationTransition(.zoom(sourceID: route.transitionSource, in: noteTransition))
                        } else {
                            screen
                        }
                    case .tagEditor:
                        if let editor = host.editor {
                            IOSEditor(host: host, session: editor, showsBackButton: true) { EmptyView() }
                                .id(editor.draftKey)
                                .tint(host.appearance.tint)
                                .navigationBarBackButtonHidden()
                                .alert("操作未完成", isPresented: Binding(get: { host.problem != nil }, set: { if !$0 { host.problem = nil } })) {
                                    Button("好") { host.problem = nil }
                                } message: { Text(host.problem ?? "") }
                        }
                    }
                }
        }
        .accessibilityHidden(hidesNavigationFromAccessibility)
        .preferredColorScheme(chrome?.theme == "dark" ? .dark : chrome?.theme == "light" ? .light : nil)
        .overlay { NativeFloatingCaptureOverlay(host: host, surface: capture) { captureOnScreen = $0 } }
        .sheet(item: Binding(get: { sheet }, set: { value in
            if value == nil, let sheet { host.nativeAction(sheet, "close") }
        })) { surface in
            if surface.id == "navigation" {
                NativeMoreNavigation(host: host)
            } else if surface.id == "search" {
                NativeDesignedPanel(host: host, id: surface.id, instance: surface.instance)
            } else if surface.id == "collection-filters" {
                NativeCollectionFilters(host: host, state: host.nativeSurfaceStore.state(for: surface.id), instance: surface.instance)
            } else {
                NativePanel(host: host, id: surface.id, instance: surface.instance)
            }
        }
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil && sheet == nil }, set: { if !$0, let alert { host.nativeAction(alert, "close") } })) {
            if let alert { alertButtons(alert) }
        } message: { Text(alert?.error ?? alert?.message ?? "") }
        .fileImporter(isPresented: Binding(get: { host.showPicker && sheet == nil && capture == nil }, set: { host.showPicker = $0 }), allowedContentTypes: host.pickerTypes) { host.finishPicker($0) }
        .environment(\.iosAppearance, host.appearance)
        .modifier(IOSProductText())
        .scrollIndicators(.never)
        .modifier(IOSSoftTopScrollEdge())
    }

    private func collectionActions(in chrome: NativeSurface, tag: String? = nil) -> some View {
        let tagCount = host.collectionFilters.tags.count
        let filterCount = host.collectionFilters.sheetSelectionCount
        return NativeToolbarButtonPair(appearance: host.appearance) {
            Button { host.present("collection-filters") } label: {
                HStack(spacing: 3) {
                    Image("Collection-filter").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 20, height: 20)
                    if filterCount > 0 {
                        Text("\(filterCount)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .foregroundStyle(filterCount > 0 ? host.appearance.tint : host.appearance.primaryIcon)
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("筛选笔记")
            .accessibilityValue(tagCount > 0 && tagCount == filterCount ? "已选 \(tagCount) 个标签" : "已选 \(filterCount) 项")
            NativePageMenu(host: host, chrome: chrome, hitSize: 44) {
                if let tag {
                    Section {
                        Button("编辑标签", systemImage: "pencil") { tagSheet = TagSheet(group: false, key: tag) }
                    }
                }
                NativeCollectionLayoutMenu(host: host, chrome: chrome)
            }
        }
    }

    private var libraryBottomBarPlacement: some ViewModifier {
        // A floating panel owns its keyboard inset through the end of dismissal.
        let regions: SafeAreaRegions = search != nil || capture != nil || captureOnScreen ? .all : .container
        return NativeBottomBar(ignoredRegions: tabs.isEmpty ? [] : regions) { libraryBottomBar }
    }

    @ViewBuilder private var libraryBottomBar: some View {
        if !presentation.value.webDialogOpen, let chrome {
            let bottom = (chrome.bottom ?? []).filter { action in !tabs.contains { $0.id == action.id } }
            VStack(spacing: 0) {
                if !tabs.isEmpty, let capture = chrome.sections?.first(where: { $0.id == "quick-capture" })?.actions?.first {
                    HStack(alignment: .top, spacing: -8) {
                        NativeTabBar(colors: host.appearance.foreground, tabs: tabs,
                                     destinations: chrome.sections?.first(where: { $0.id == "destinations" })?.actions ?? [],
                                     accessibilityHidden: hidesNavigationFromAccessibility) {
                            host.nativeAction(chrome, $0)
                        }
                        // A glass tab bar captures both tint and accessibility when its controls are installed.
                        .id(tabs.map { $0.disabled == true })
                        captureShortcut(capture, in: chrome)
                    }
                } else if !bottom.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(bottom) { item in
                            bottomAction(item, in: chrome)
                                .frame(width: item.id == "search" ? 48 : nil)
                                .frame(maxWidth: item.id == "capture" ? .infinity : nil)
                        }
                    }
                    .controlSize(.large)
                    .foregroundStyle(host.appearance.primaryText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var pageBackground: Color {
        guard let rgba = chrome?.palette?["background"], rgba.count == 4 else { return host.appearance.background }
        return Color(.sRGB, red: rgba[0] / 255, green: rgba[1] / 255, blue: rgba[2] / 255, opacity: rgba[3] / 255)
    }

    private func captureShortcut(_ item: NativeAction, in chrome: NativeSurface) -> some View {
        let hasDraft = (item.badge ?? 0) > 0
        let button = Button { host.nativeAction(chrome, item.id) } label: {
            Image("Vault-add").renderingMode(.template).resizable().scaledToFit().foregroundStyle(host.appearance.primaryIcon).frame(width: 32, height: 32)
                .frame(width: PhoneTabBarLayout.diameter, height: PhoneTabBarLayout.diameter).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(item.disabled == true)
        .accessibilityIdentifier("quick-capture")
        .accessibilityLabel(item.title)
        .accessibilityValue(hasDraft ? "有未完成的草稿" : "")
        return Group {
            if #available(iOS 26.0, *) {
                button.glassEffect(.regular.interactive(), in: Circle())
            } else {
                button.background(.regularMaterial, in: Circle())
            }
        }
        .padding(.top, PhoneTabBarLayout.topInset)
        .padding(.trailing, PhoneTabBarLayout.sideInset)
    }

    private func action(_ item: NativeAction, in surface: NativeSurface, iconOnly: Bool = false) -> some View {
        var control = item
        if item.id == "capture", let summary = host.nativeSurfaces["capture"]?.summary { control.title = summary }
        return NativeActionButton(action: control, iconOnly: iconOnly, fillsWidth: item.id == "capture") { host.nativeAction(surface, item.id) }.lineLimit(1)
    }
    @ViewBuilder private func bottomAction(_ item: NativeAction, in surface: NativeSurface) -> some View {
        action(item, in: surface, iconOnly: item.id == "search")
            .buttonStyle(NativeBottomActionStyle(isCapture: item.id == "capture"))
    }
    @ViewBuilder private func alertButtons(_ surface: NativeSurface) -> some View {
        ForEach(surface.sections?.flatMap { $0.actions ?? [] } ?? []) { item in action(item, in: surface) }
        Button("取消", role: .cancel) { host.nativeAction(surface, "close") }
    }
}

private struct IOSLibraryEditorScreen: View {
    @ObservedObject var host: NativeHost
    let route: IOSLibraryEditorRoute
    let background: Color
    @State private var attempt = 0
    @State private var failure: String?
    @State private var detailExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let session = host.libraryEditor === route ? host.editor ?? route.session : route.session
        return IOSEditor(host: host, session: detailExpanded ? session : nil, showsBackButton: true) {
            if detailExpanded, let failure {
                VStack(spacing: 12) {
                    Text(failure).foregroundStyle(host.appearance.secondaryText)
                    Button("重试") {
                        self.failure = nil
                        attempt += 1
                    }
                }
                .multilineTextAlignment(.center)
                .padding(24)
            } else {
                IOSNoteOpeningPreview(host: host, route: route, showsBodySkeleton: detailExpanded)
            }
        }
            .environment(\.libraryPhotoRoute, route)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background.ignoresSafeArea())
            .background {
                if !detailExpanded {
                    NoteOpeningAppearance(route: route, reduceMotion: reduceMotion, cardRadius: host.appearance.corners.card) { detailExpanded = true }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .tint(host.appearance.tint)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .alert("操作未完成", isPresented: Binding(get: { host.problem != nil }, set: { if !$0 { host.problem = nil } })) {
                Button("好") { host.problem = nil }
            } message: {
                Text(host.problem ?? "")
            }
            .task(id: [attempt, host.revision]) {
                do { try await host.loadLibraryEditor(route) }
                catch { failure = error.localizedDescription }
            }
    }
}

extension EnvironmentValues {
    @Entry var libraryPhotoRoute: IOSLibraryEditorRoute? = nil
}

extension View {
    @ViewBuilder func detailPhotoTransition(_ route: IOSLibraryEditorRoute?, corners: IOSCornerRadii) -> some View {
        if #available(iOS 18, *), let route, route.photo != nil {
            mask { PhotoZoomMask(route: route, corners: corners) }
                // SwiftUI can remove the detail before UIKit asks for its return frame.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { route.detailPhotoFrame = $0 }
        } else {
            clipShape(RoundedRectangle(cornerRadius: corners.compact))
        }
    }
}

private struct PhotoZoomMask: UIViewControllerRepresentable {
    let route: IOSLibraryEditorRoute
    let corners: IOSCornerRadii

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.route = route
        controller.corners = corners
    }

    final class Controller: UIViewController {
        weak var route: IOSLibraryEditorRoute?
        var corners: IOSCornerRadii? {
            didSet {
                if oldValue?.compact != corners?.compact { view.layer.cornerRadius = corners?.compact ?? 0 }
            }
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .white
            view.layer.cornerCurve = .continuous
            view.clipsToBounds = true
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            coordinateCorners(opening: true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            coordinateCorners(opening: false)
        }

        private func coordinateCorners(opening: Bool) {
            guard !UIAccessibility.isReduceMotionEnabled, let coordinator = transitionCoordinator, coordinator.isAnimated,
                  let controller = coordinator.viewController(forKey: opening ? .to : .from),
                  let navigation = controller.navigationController,
                  coordinator.viewController(forKey: opening ? .from : .to)?.navigationController === navigation,
                  let corners,
                  let scale = route?.sourcePhotoView?.scaleToDetail(width: view.bounds.width) else { return }
            var ancestor = parent
            while let current = ancestor, current !== controller { ancestor = current.parent }
            guard ancestor != nil else { return }

            // The mask is in detail coordinates even while UIKit displays it at card size.
            let collapsedRadius = corners.card * scale
            view.layer.cornerRadius = opening ? collapsedRadius : corners.compact
            let scheduled = coordinator.animate(alongsideTransition: { _ in
                self.view.layer.cornerRadius = opening ? corners.compact : collapsedRadius
            }, completion: { _ in self.view.layer.cornerRadius = self.corners?.compact ?? 0 })
            if !scheduled { view.layer.cornerRadius = corners.compact }
        }
    }
}

// UIKit lays out the destination at full size before the zoom. The source card's
// presentation frame still tracks the visible motion until the list settles.
private struct NoteOpeningAppearance: UIViewControllerRepresentable {
    let route: IOSLibraryEditorRoute
    let reduceMotion: Bool
    let cardRadius: CGFloat
    let onExpanded: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.route = route
        controller.onExpanded = onExpanded
        controller.reduceMotion = reduceMotion
        controller.cardRadius = cardRadius
        controller.configurePhotoZoom()
    }
    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) { controller.stopObserving() }

    final class Controller: UIViewController {
        weak var route: IOSLibraryEditorRoute?
        var reduceMotion = false
        var cardRadius: CGFloat = 0
        private weak var configuredDestination: UIViewController?
        var onExpanded: (() -> Void)?
        private var displayLink: CADisplayLink?
        private var sawMotion = false

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            configurePhotoZoom()
        }

        func configurePhotoZoom() {
            guard #available(iOS 18, *), !reduceMotion, let route, route.sourcePhotoView?.image != nil,
                  var destination = parent else { return }
            while let parent = destination.parent, !(parent is UINavigationController) { destination = parent }
            guard destination.parent is UINavigationController, configuredDestination !== destination else { return }
            let options = UIViewController.Transition.ZoomOptions()
            options.alignmentRectProvider = { context in
                guard let view = context.zoomedViewController.viewIfLoaded, let frame = route.detailPhotoFrame,
                      let source = context.sourceView as? IOSCardPhotoView else { return nil }
                let detail = view.convert(frame, from: view.window)
                guard view.bounds.intersects(detail), !detail.isEmpty, let scale = source.scaleToDetail(width: detail.width) else { return nil }
                let width = source.bounds.width * scale
                let height = source.bounds.height * scale
                return CGRect(x: detail.midX - width / 2, y: detail.midY - height / 2, width: width, height: height)
            }
            destination.preferredTransition = .zoom(options: options) { [cardRadius] _ in
                guard let source = route.sourcePhotoView else { return nil }
                source.setCornerRadius(cardRadius)
                return source
            }
            configuredDestination = destination
        }

        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            configurePhotoZoom()
            guard route?.cardState.displayedCell != nil, displayLink == nil, transitionCoordinator?.isAnimated == true || animated else { return }
            let link = CADisplayLink(target: self, selector: #selector(checkFrame))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }

        @objc private func checkFrame() {
            guard let source = route?.cardState.displayedCell, let window = source.window, let visible = source.layer.presentation(),
                  let screen = window.layer.presentation() else { return }
            let current = visible.convert(visible.bounds, to: screen)
            let target = source.convert(source.bounds, to: window)
            let distance = max(abs(current.minX - target.minX), abs(current.maxX - target.maxX),
                               abs(current.minY - target.minY), abs(current.maxY - target.maxY))
            if distance > 1 { sawMotion = true }
            else if sawMotion { finish() }
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            finish()
        }

        private func finish() {
            stopObserving()
            onExpanded?()
        }

        func stopObserving() {
            displayLink?.invalidate()
            displayLink = nil
        }
    }
}

private enum PhoneTabBarLayout {
    static let diameter: CGFloat = 56
    static let sideInset: CGFloat = 20
    // The floating UITabBar draws a 62 pt capsule inside its safe-area bounds.
    static let systemCapsuleHeight: CGFloat = 62
    static let topInset = (systemCapsuleHeight - diameter) / 2
}

private final class PhoneTabBarContainer: UIView {
    let bar = UITabBar()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(bar)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard #available(iOS 26.0, *) else {
            bar.frame = CGRect(x: bounds.minX, y: PhoneTabBarLayout.topInset,
                               width: bounds.width, height: PhoneTabBarLayout.diameter)
            return
        }
        // Scale uniformly so icons stay proportional. Compensate the width to keep both side margins.
        let scale = PhoneTabBarLayout.diameter / PhoneTabBarLayout.systemCapsuleHeight
        let insets = 2 * PhoneTabBarLayout.sideInset
        bar.bounds.size = CGSize(width: max(0, bounds.width - insets) / scale + insets, height: bounds.height)
        bar.transform = CGAffineTransform(scaleX: scale, y: scale)
        bar.center = CGPoint(x: bounds.midX, y: PhoneTabBarLayout.topInset + bounds.height * scale / 2)
    }
}

private struct NativeTabBar: UIViewRepresentable {
    let colors: IOSForegroundColors
    let tabs: [NativeAction]
    let destinations: [NativeAction]
    let accessibilityHidden: Bool
    let select: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PhoneTabBarContainer {
        let container = PhoneTabBarContainer()
        let bar = container.bar
        bar.delegate = context.coordinator
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.track(_:)))
        hold.minimumPressDuration = 0.24
        hold.delegate = context.coordinator
        bar.addGestureRecognizer(hold)
        // Search presents an overlay. Handle its press before UIKit starts moving the page indicator.
        let searchPress = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pressSearch(_:)))
        searchPress.minimumPressDuration = 0
        searchPress.delegate = context.coordinator
        bar.addGestureRecognizer(searchPress)
        context.coordinator.searchPress = searchPress
        return container
    }

    func updateUIView(_ container: PhoneTabBarContainer, context: Context) {
        let bar = container.bar
        bar.accessibilityElementsHidden = accessibilityHidden || context.coordinator.menu?.superview != nil
        bar.tintColor = colors.icon
        bar.unselectedItemTintColor = colors.secondaryIcon
        let coordinator = context.coordinator
        let old = coordinator.parent.tabs
        let rebuild = bar.items?.count != tabs.count || tabs.map(\.id) != old.map(\.id)
        let items = rebuild ? tabs.indices.map { UITabBarItem(title: nil, image: nil, tag: $0) } : (bar.items ?? [])
        for (index, item) in items.enumerated() {
            let tab = tabs[index]
            if rebuild || old[index].icon != tab.icon {
                let image = UIImage(named: "Sidebar-" + (tab.icon ?? "tag-grid"))
                item.image = tab.id == "destinations" ? Self.menuIcon(image) : image
            }
            item.isEnabled = tab.disabled != true
            item.accessibilityIdentifier = "tab-" + tab.id
            item.accessibilityLabel = tab.id == "destinations" ? tab.title + "，切换页面" : tab.title
        }
        if rebuild { bar.setItems(items, animated: false) }
        coordinator.parent = self
        let selected = tabs.firstIndex { $0.selected == true }.flatMap { bar.items?[$0] }
        if bar.selectedItem !== selected { bar.selectedItem = selected }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PhoneTabBarContainer, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: uiView.bar.sizeThatFits(CGSize(width: width, height: 0)).height)
    }

    fileprivate static func menuIcon(_ image: UIImage?) -> UIImage {
        let iconSize: CGFloat = 24
        let gap: CGFloat = 4
        let arrowWidth: CGFloat = 9
        // Discount the transparent side bearings between the tag and the picker symbol.
        let opticalInset: CGFloat = 1.5
        let arrow = UIImage(systemName: "chevron.up.chevron.down",
                            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        // Match the trailing accessory's space on the leading side so the main glyph stays centered.
        let inset = gap + arrowWidth - opticalInset
        let size = CGSize(width: iconSize + 2 * inset, height: iconSize)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image?.draw(in: CGRect(x: inset, y: 0, width: iconSize, height: iconSize))
            if let arrow {
                let height = arrowWidth * arrow.size.height / arrow.size.width
                let rect = CGRect(x: size.width - arrowWidth, y: (iconSize - height) / 2, width: arrowWidth, height: height)
                arrow.draw(in: rect, blendMode: .normal, alpha: 0.65)
            }
        }.withRenderingMode(.alwaysTemplate)
    }

    static func dismantleUIView(_ container: PhoneTabBarContainer, coordinator: Coordinator) {
        coordinator.menu?.removeFromSuperview()
    }

    final class Coordinator: NSObject, UITabBarDelegate, UIGestureRecognizerDelegate {
        var parent: NativeTabBar
        weak var menu: TabDestinationMenu?
        weak var searchPress: UILongPressGestureRecognizer?
        private var searchImages: (normal: UIImage, pressed: UIImage)?
        private var start: CGPoint = .zero
        private var dragged = false
        init(_ parent: NativeTabBar) { self.parent = parent }

        func tabBar(_ bar: UITabBar, didSelect item: UITabBarItem) {
            let tab = parent.tabs[item.tag]
            if tab.id == "destinations" {
                // Opening the menu doesn't change the current page.
                open(bar)
                // UIKit commits the tap after its delegate returns. Restore the actual
                // page while the system bar is masked, including when the user cancels.
                DispatchQueue.main.async { [weak self, weak bar] in
                    guard let self, let bar, self.menu != nil else { return }
                    bar.selectedItem = self.parent.tabs.firstIndex { $0.selected == true }.flatMap { bar.items?[$0] }
                }
            } else {
                parent.select(tab.id)
            }
        }

        private func open(_ bar: UITabBar) {
            guard menu == nil, let window = bar.window else { return }
            let selectedSlot = parent.tabs.firstIndex { $0.selected == true }
            let panel = TabDestinationMenu(bar: bar, colors: parent.colors, selectedSlot: selectedSlot, destinations: parent.destinations) { [weak self] id in
                self?.parent.select(id)
            }
            menu = panel
            panel.show(in: window)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let bar = gesture.view as? UITabBar, !parent.tabs.isEmpty else { return false }
            if gesture === searchPress {
                return isSearchButton(touch.view, in: bar) && parent.tabs.contains { $0.id == "search" && $0.disabled != true }
            }
            let x = touch.location(in: bar).x
            let fromTrailing = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft ? x : bar.bounds.width - x
            let inset = bar.layoutMargins
            return fromTrailing <= inset.right + (bar.bounds.width - inset.left - inset.right) / CGFloat(parent.tabs.count)
        }

        private func isSearchButton(_ hit: UIView?, in bar: UITabBar) -> Bool {
            var view = hit
            while let candidate = view, candidate !== bar {
                if candidate.accessibilityIdentifier == "tab-search" { return true }
                view = candidate.superview
            }
            return false
        }

        @objc func pressSearch(_ gesture: UILongPressGestureRecognizer) {
            guard let bar = gesture.view as? UITabBar,
                  let item = bar.items?.first(where: { $0.accessibilityIdentifier == "tab-search" }) else { return }
            let inside = isSearchButton(bar.hitTest(gesture.location(in: bar), with: nil), in: bar)
            switch gesture.state {
            case .began:
                guard let image = item.image else { return }
                let tint = parent.colors.secondaryIcon.withAlphaComponent(0.5)
                let pressed = image.withTintColor(tint, renderingMode: .alwaysOriginal)
                searchImages = (image, pressed)
                item.image = pressed
            case .changed:
                if let searchImages { item.image = inside ? searchImages.pressed : searchImages.normal }
            case .ended, .cancelled, .failed:
                if let searchImages { item.image = searchImages.normal }
                searchImages = nil
                if gesture.state == .ended && inside && item.isEnabled { parent.select("search") }
            default: break
            }
        }

        // Give the action gestures priority over UIKit's tab-switch drag.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let bar = gesture.view, let view = other.view else { return false }
            return view.isDescendant(of: bar)
        }

        @objc func track(_ gesture: UILongPressGestureRecognizer) {
            guard let bar = gesture.view as? UITabBar else { return }
            let point = gesture.location(in: bar.window)
            switch gesture.state {
            case .began:
                start = point
                dragged = false
                open(bar)
            case .changed:
                if hypot(point.x - start.x, point.y - start.y) > 8 { dragged = true }
                if dragged { menu?.highlight(at: point) }
            case .ended:
                if dragged { menu?.finish(at: point) }
            case .cancelled, .failed:
                menu?.dismiss()
            default: break
            }
        }
    }
}

private final class TabDestinationMenu: UIView {
    private let bar: UITabBar
    private let panel: UIVisualEffectView
    private let stack = UIStackView()
    private let indicator = UIView()
    private let tabStrip = UIView()
    private let destinations: [NativeAction]
    private let select: (String) -> Void
    private var rows: [UIButton] = []
    private var icons: [UIImageView] = []
    private var selectedSlot: Int?
    private var highlighted: Int?
    private var expanded = false
    private var closing = false
    private let handoffMask = CALayer()

    init(bar: UITabBar, colors: IOSForegroundColors, selectedSlot: Int?, destinations: [NativeAction], select: @escaping (String) -> Void) {
        self.bar = bar
        self.destinations = destinations
        self.select = select
        self.selectedSlot = selectedSlot
        highlighted = destinations.firstIndex { $0.selected == true }
        if #available(iOS 26.0, *) {
            panel = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        } else {
            panel = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        }
        super.init(frame: .zero)
        accessibilityViewIsModal = true
        let backdrop = UIControl()
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.addAction(UIAction { [weak self] _ in self?.dismiss() }, for: .touchUpInside)
        addSubview(backdrop)
        addSubview(panel)
        let radius = PhoneTabBarLayout.diameter / 2
        if #available(iOS 26.0, *) {
            panel.cornerConfiguration = .uniformCorners(radius: .fixed(radius))
        }
        panel.layer.cornerCurve = .continuous
        panel.layer.cornerRadius = radius
        panel.clipsToBounds = true
        indicator.isUserInteractionEnabled = false
        indicator.backgroundColor = .tertiarySystemFill
        indicator.layer.cornerCurve = .continuous
        panel.contentView.addSubview(indicator)
        tabStrip.isUserInteractionEnabled = false
        tabStrip.accessibilityElementsHidden = true
        panel.contentView.addSubview(tabStrip)
        for (index, item) in (bar.items ?? []).enumerated() {
            let icon = UIImageView(image: item.image?.withRenderingMode(.alwaysTemplate))
            icon.contentMode = .scaleAspectFit
            icon.tintColor = item.isEnabled ? (index == selectedSlot ? colors.icon : colors.secondaryIcon) : colors.disabledIcon
            tabStrip.addSubview(icon)
            icons.append(icon)
        }
        panel.contentView.addSubview(stack)
        stack.axis = .vertical
        stack.distribution = .fillEqually
        for (index, tab) in destinations.enumerated() {
            var config = UIButton.Configuration.plain()
            let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: IOSTypography.fontSize), compatibleWith: traitCollection)
            config.attributedTitle = AttributedString(tab.title, attributes: AttributeContainer([.font: font]))
            config.image = UIImage(named: "Sidebar-" + (tab.icon ?? "hash"))?.withRenderingMode(.alwaysTemplate)
            config.imagePadding = 12
            config.baseForegroundColor = colors.text
            config.imageColorTransformer = UIConfigurationColorTransformer { _ in colors.icon }
            let row = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.pick(index) })
            row.contentHorizontalAlignment = .leading
            row.accessibilityIdentifier = "destination-" + tab.id
            if tab.selected == true { row.accessibilityTraits.insert(.selected) }
            row.alpha = 0
            rows.append(row)
            stack.addArrangedSubview(row)
        }
    }

    required init?(coder: NSCoder) { nil }

    private var capsule: CGRect {
        var rect = bar.bounds.insetBy(dx: PhoneTabBarLayout.sideInset, dy: 0)
        if #available(iOS 26.0, *) { rect.size.height = PhoneTabBarLayout.systemCapsuleHeight }
        return bar.convert(rect, to: self)
    }

    private var rowHeight: CGFloat { max(48, UIFont.preferredFont(forTextStyle: .body).lineHeight + 20) }

    // Use the native item's on-screen position when UIKit provides it. Keep the strip
    // bottom-aligned as the glass grows, so its glyphs never stretch with the panel.
    private func slotFrame(_ index: Int) -> CGRect {
        let base = capsule
        let height = base.height - 8
        let width = (base.width - 20) / CGFloat(icons.count)
        let rtl = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let slot = rtl ? icons.count - 1 - index : index
        var center = 10 + (CGFloat(slot) + 0.5) * width
        if let item = bar.items?[index], let window {
            let rect = convert(window.convert(item.accessibilityFrame, from: window.screen.coordinateSpace), from: window)
            if rect.width > 0, base.contains(CGPoint(x: rect.midX, y: rect.midY)) { center = rect.midX - base.minX }
        }
        let pillWidth = min(width + 12, 2 * min(center - 4, base.width - 4 - center))
        return CGRect(x: center - pillWidth / 2, y: 4, width: pillWidth, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutPanel()
    }

    private func layoutPanel() {
        let base = capsule
        let fullHeight = CGFloat(rows.count) * rowHeight + 16
        let height = expanded ? fullHeight : base.height
        panel.frame = CGRect(x: base.minX, y: base.maxY - height, width: base.width, height: height)
        stack.frame = CGRect(x: 8, y: height - fullHeight + 8, width: base.width - 16, height: fullHeight - 16)
        tabStrip.frame = CGRect(x: 0, y: height - base.height, width: base.width, height: base.height)
        for (index, icon) in icons.enumerated() {
            let rect = slotFrame(index)
            let size = icon.image?.size ?? .zero
            icon.bounds.size = CGSize(width: size.width * bar.transform.a, height: size.height * bar.transform.d)
            icon.center = CGPoint(x: rect.midX, y: rect.midY)
        }
        layoutIndicator()
    }

    private func layoutIndicator() {
        if expanded, let highlighted {
            indicator.frame = CGRect(x: stack.frame.minX, y: stack.frame.minY + CGFloat(highlighted) * rowHeight,
                                     width: stack.frame.width, height: rowHeight)
        } else if let selectedSlot {
            indicator.frame = slotFrame(selectedSlot).offsetBy(dx: 0, dy: tabStrip.frame.minY)
        }
        indicator.layer.cornerRadius = indicator.bounds.height / 2
        indicator.alpha = (expanded ? highlighted : selectedSlot) == nil ? 0 : 1
    }

    func show(in window: UIWindow) {
        frame = window.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overrideUserInterfaceStyle = bar.traitCollection.userInterfaceStyle
        window.addSubview(self)
        layoutIfNeeded()

        // Only one glass surface draws the capsule during the handoff. Keep the
        // UITabBar in the hierarchy so a press that started on it can finish.
        bar.superview?.layer.mask = handoffMask
        bar.accessibilityElementsHidden = true
        transition(open: true)
        UIAccessibility.post(notification: .screenChanged, argument: rows.first)
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        if newSuperview == nil, bar.superview?.layer.mask === handoffMask {
            bar.superview?.layer.mask = nil
            bar.accessibilityElementsHidden = false
        }
        super.willMove(toSuperview: newSuperview)
    }

    private func transition(open: Bool) {
        expanded = open
        let reduced = UIAccessibility.isReduceMotionEnabled
        let duration = reduced ? 0 : (open ? 0.36 : 0.30)
        let options: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: open ? 0.84 : 0.94,
                       initialSpringVelocity: 0, options: options) {
            self.layoutPanel()
        } completion: { [weak self] _ in
            guard let self, !open else { return }
            self.removeFromSuperview()
            UIAccessibility.post(notification: .layoutChanged, argument: self.bar)
        }
        UIView.animate(withDuration: reduced ? 0 : 0.14, delay: open || reduced ? 0 : 0.12, options: options) {
            self.tabStrip.alpha = open ? 0 : 1
        }
        for (index, row) in rows.enumerated() {
            if open && !reduced { row.transform = CGAffineTransform(translationX: 0, y: 9) }
            let delay = open && !reduced ? 0.075 + Double(rows.count - 1 - index) * 0.028 : 0
            UIView.animate(withDuration: reduced ? 0 : (open ? 0.17 : 0.10), delay: delay, options: options) {
                row.alpha = open ? 1 : 0
                row.transform = .identity
            }
        }
    }

    private func index(at point: CGPoint) -> Int? {
        guard let window else { return nil }
        let source = window.layer.presentation() ?? window.layer
        return rows.firstIndex { row in
            let layer = row.layer.presentation() ?? row.layer
            return layer.contains(layer.convert(point, from: source))
        }
    }

    func highlight(at point: CGPoint) {
        let index = index(at: point)
        guard !closing, highlighted != index else { return }
        highlighted = index
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.11,
                       delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.layoutIndicator() }
        if index != nil { UISelectionFeedbackGenerator().selectionChanged() }
    }

    func finish(at point: CGPoint) {
        if let index = index(at: point) { pick(index) } else { dismiss() }
    }

    private func pick(_ index: Int) {
        guard !closing, let last = icons.indices.last else { return }
        // Land on the new glyph even when SwiftUI updates the underlying page mid-fold.
        let tab = destinations[index]
        highlighted = index
        layoutIndicator()
        if let previous = selectedSlot { icons[previous].tintColor = bar.unselectedItemTintColor }
        selectedSlot = last
        icons[last].tintColor = bar.tintColor
        icons[last].image = NativeTabBar.menuIcon(UIImage(named: "Sidebar-" + (tab.icon ?? "hash")))
        select(tab.id)
        dismiss()
    }

    func dismiss() {
        guard !closing else { return }
        closing = true
        stack.isUserInteractionEnabled = false
        transition(open: false)
    }

    override func accessibilityPerformEscape() -> Bool { dismiss(); return true }
}

private struct NativeBottomActionStyle: ButtonStyle {
    let isCapture: Bool

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .padding(.horizontal, isCapture ? 20 : 0)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
        if #available(iOS 26.0, *) {
            label.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            label.background(.quaternary, in: Capsule())
        }
    }
}

private struct NativePhoneBottomScrollEdge: ViewModifier {
    let hidden: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(hidden, for: .bottom)
        } else { content }
    }
}

private struct NativeBottomBar<Bar: View>: ViewModifier {
    let ignoredRegions: SafeAreaRegions
    @ViewBuilder let bar: () -> Bar
    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content.safeAreaBar(edge: .bottom, spacing: 0, content: bar)
            } else { content.safeAreaInset(edge: .bottom, spacing: 0, content: bar) }
        }
        .ignoresSafeArea(ignoredRegions, edges: .bottom)
    }
}

private struct NativeFloatingCaptureOverlay: View {
    let host: NativeHost
    let surface: NativeSurface?

    var visibilityChanged: (Bool) -> Void = { _ in }
    @State private var retained: NativeSurface?
    @State private var keyboardHideEnd: TimeInterval?
    @State private var fading = false

    private func finishDismissal() {
        var transaction = Transaction()
        transaction.disablesAnimations = fading
        withTransaction(transaction) {
            retained = nil
            fading = false
            keyboardHideEnd = nil
            visibilityChanged(false)
        }
    }

    private func fade(until end: TimeInterval) {
        withAnimation(.easeOut(duration: max(0, end - CACurrentMediaTime()))) { fading = true }
    }

    var body: some View {
        ZStack {
            if let panel = surface ?? retained {
                Rectangle()
                    .fill(.regularMaterial)
                    .environment(\.colorScheme, .light)
                    .ignoresSafeArea()
                    .opacity(fading ? 0 : 1)
                    .onTapGesture { if let surface, surface.busy != true { host.nativeAction(surface, "close") } }
                    .accessibilityHidden(true).transition(.opacity)
                NativeDesignedPanel(host: host, id: panel.id, instance: panel.instance)
                    .id(panel.instance)
                    .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
                    .accessibilityAddTraits(.isModal)
                    .opacity(fading ? 0 : 1)
                    .allowsHitTesting(surface != nil)
                    .onChange(of: surface?.instance, initial: true) {
                        if let surface {
                            retained = surface
                            fading = false
                            visibilityChanged(true)
                        } else if let end = keyboardHideEnd {
                            fade(until: end)
                        } else {
                            guard let window = host.keyWindow,
                                  window.keyboardLayoutGuide.layoutFrame.height > window.safeAreaInsets.bottom + 1,
                                  window.endEditing(true) else { finishDismissal(); return }
                            // The keyboard notifications below finish this dismissal.
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { notice in
                        // Disabling the editor for a draft write can start hiding the keyboard before the write finishes.
                        let duration = (notice.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0
                        let end = CACurrentMediaTime() + duration
                        keyboardHideEnd = end
                        if surface == nil { fade(until: end) }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                        keyboardHideEnd = nil
                        if surface == nil { finishDismissal() }
                    }
                    .transition(.move(edge: .bottom))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(surface != nil || retained != nil)
        .animation(.easeOut(duration: 0.22), value: (surface ?? retained)?.instance)
    }
}

struct NativeCloseButton: View {
    @Environment(\.iosAppearance) private var theme
    let label: String
    var size: CGFloat = 36
    var disabled = false
    let action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                button.glassEffect(.regular.interactive(), in: Circle())
            } else {
                button.background(.regularMaterial, in: Circle())
            }
        }
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: "xmark").foregroundStyle(theme.primaryIcon).font(.system(size: size == 44 ? 20 : 16))
                .frame(width: size, height: size).contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// Host both controls in one bar item so the toolbar keeps their individual hit regions.
struct NativeToolbarButtonPair<Content: View>: UIViewRepresentable {
    let appearance: IOSAppearance
    @ViewBuilder let content: () -> Content

    private var configuration: some UIContentConfiguration {
        UIHostingConfiguration {
            HStack(spacing: 0, content: content)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .environment(\.iosAppearance, appearance)
        }
        .margins(.all, 0)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: 88, height: 44)
    }

    func makeUIView(context: Context) -> UIView { configuration.makeContentView() }
    func updateUIView(_ view: UIView, context: Context) { (view as? UIContentView)?.configuration = configuration }
}

struct NativeCollectionLayoutMenu: View {
    @ObservedObject var host: NativeHost
    let chrome: NativeSurface

    var body: some View {
        Section("布局") {
            Picker("布局", selection: Binding(get: { host.layout }, set: { host.nativeAction(chrome, $0) })) {
                if host.page == .tags && host.directoryTag == nil {
                    Label("标签布局", systemImage: "tag").tag("cards")
                    Label("列表布局", systemImage: "list.bullet").tag("list")
                } else {
                    Label("网格", systemImage: "square.grid.2x2").tag("cards")
                    Label("列表", systemImage: "list.bullet").tag("list")
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        if (host.page != .tags || host.directoryTag != nil) && host.layout == "cards" {
            Menu("网格列数", systemImage: "rectangle.split.2x1") {
                Picker("网格列数", selection: $host.gridColumns) {
                    Label("1", systemImage: "rectangle").tag(1)
                    Label("2", systemImage: "rectangle.split.2x1").tag(2)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            if host.gridColumns == 2 {
                Menu("尺寸", systemImage: "ruler") {
                    Picker("尺寸", selection: $host.adaptiveGridHeight) {
                        Label("固定高度", systemImage: "square").tag(false)
                        Label("自适应高度", systemImage: "arrow.up.and.down").tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
        }
    }
}

struct NativePageMenu<Content: View>: View {
    let host: NativeHost
    let chrome: NativeSurface
    var hitSize: CGFloat? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        Menu {
            content()
            ForEach(chrome.menu ?? []) { item in
                if let asset = item.assetIcon {
                    Button(role: item.destructive == true ? .destructive : nil) {
                        host.nativeAction(chrome, item.id)
                    } label: {
                        if item.destructive == true, let image = UIImage(named: asset) {
                            let tint: UIColor = item.disabled == true ? .tertiaryLabel : .systemRed
                            Label {
                                Text(item.title)
                            } icon: {
                                Image(uiImage: image.withTintColor(tint, renderingMode: .alwaysOriginal))
                                    .renderingMode(.original)
                            }
                        } else {
                            Label(item.title, image: asset)
                        }
                    }
                    .disabled(item.disabled == true)
                } else {
                    NativeActionButton(action: item) { host.nativeAction(chrome, item.id) }.lineLimit(1)
                }
            }
        } label: {
            Label("页面操作", systemImage: "ellipsis").foregroundStyle(host.appearance.primaryIcon)
                .frame(minWidth: hitSize, minHeight: hitSize).contentShape(Rectangle())
        }
        .tint(host.appearance.primaryIcon)
        .menuOrder(.fixed)
        .accessibilityLabel("页面操作")
    }
}

private struct NativeActionButton: View {
    @Environment(\.iosAppearance) private var theme
    let action: NativeAction
    var iconOnly = false
    var fillsWidth = false
    let perform: () -> Void
    var body: some View {
        Button(role: action.destructive == true ? .destructive : nil, action: perform) {
            if iconOnly {
                Label(action.title, systemImage: action.icon ?? "circle").labelStyle(.iconOnly)
                    .foregroundStyle(action.destructive == true ? theme.errorText : theme.primaryIcon)
            } else {
                HStack {
                    if action.id == "delete", action.destructive == true,
                       let icon = action.icon, let image = UIImage(systemName: icon) {
                        Image(uiImage: image.withTintColor(.systemRed, renderingMode: .alwaysOriginal))
                            .renderingMode(.original).resizable().scaledToFit().frame(width: 20, height: 20)
                    } else if let asset = action.assetIcon {
                        Image(asset).resizable().scaledToFit().frame(width: 20, height: 20).accessibilityHidden(true)
                    } else if let icon = action.icon {
                        if action.id == "capture" {
                            Image(systemName: icon).resizable().scaledToFit().frame(width: 16, height: 16)
                        } else {
                            Image(systemName: icon)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if action.id == "capture" {
                            Text(action.title).foregroundStyle(theme.secondaryText)
                        } else {
                            Text(action.title)
                        }
                        if let subtitle = action.subtitle { Text(subtitle).foregroundStyle(theme.secondaryText).lineLimit(2) }
                    }
                    if action.selected == true { Spacer(); Image(systemName: "checkmark") }
                }
                .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .leading)
            }
        }
        .disabled(action.disabled == true)
        .accessibilityLabel(action.title)
    }
}

private struct LinkedVaultRow: View {
    @Environment(\.iosAppearance) private var theme
    let item: NativeAction
    let open: () -> Void
    let remove: () -> Void
    @State private var confirming = false

    var body: some View {
        HStack {
            Button(action: open) {
                HStack(spacing: 8) {
                    Image(systemName: item.selected == true ? "checkmark.circle.fill" : "circle")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 20)
                        .foregroundStyle(item.selected == true ? theme.primaryIcon : theme.secondaryIcon)
                        .accessibilityHidden(true)
                    Text(item.title).lineLimit(1).foregroundStyle(theme.primaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .tint(theme.primaryText)
            .accessibilityAddTraits(item.selected == true ? .isSelected : [])
            Menu {
                Button("移除", role: .destructive) { confirming = true }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(theme.secondaryIcon)
            .accessibilityLabel("笔记库操作 " + item.title)
        }
        .buttonStyle(.borderless)
        .iosFormRow(verticalPadding: 0)
        .alert("移除「\(item.title)」？", isPresented: $confirming) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive, action: remove)
        } message: {
            Text("仅解除本机关联，文件和笔记会保留。")
        }
    }
}

private struct NativePanel: View {
    @ObservedObject var host: NativeHost
    @ObservedObject private var surfaceState: NativeSurfaceState
    @ObservedObject private var presentation: NativeSurfacePresentationState
    let id: String
    let instance: String
    @State private var values: [String: String] = [:]
    @FocusState private var focusedField: String?
    private var surface: NativeSurface? { surfaceState.surface.flatMap { $0.instance == instance ? $0 : nil } }
    private var alert: NativeSurface? { presentation.value.alert }

    init(host: NativeHost, id: String, instance: String) {
        self.host = host; self.id = id; self.instance = instance
        surfaceState = host.nativeSurfaceStore.state(for: id)
        presentation = host.nativeSurfaceStore.presentation
    }

    var body: some View {
        IOSSheetNavigationStack {
            if let surface {
                panelList(surface)
                    .navigationTitle(surface.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭", systemImage: "xmark") { host.nativeAction(surface, "close") }.labelStyle(.iconOnly).disabled(surface.busy == true)
                        }
                        if let primary = surface.primary {
                            ToolbarItem(placement: .confirmationAction) { NativeActionButton(action: primary) { host.nativeAction(surface, primary.id) } }
                        }
                        ToolbarItemGroup(placement: .keyboard) {
                            Spacer()
                            Button("完成") { focusedField = nil }
                        }
                    }
                    .interactiveDismissDisabled(surface.busy == true)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(host.appearance.corners.page)
        .presentationDragIndicator(.visible)
        .fileImporter(isPresented: $host.showPicker, allowedContentTypes: host.pickerTypes) { host.finishPicker($0) }
        .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0, let alert { host.nativeAction(alert, "close") } })) {
            if let alert {
                ForEach(alert.sections?.flatMap { $0.actions ?? [] } ?? []) { item in
                    NativeActionButton(action: item) { host.nativeAction(alert, item.id) }
                }
                Button("取消", role: .cancel) { host.nativeAction(alert, "close") }
            }
        } message: { Text(alert?.error ?? alert?.message ?? "") }
    }

    private func panelList(_ surface: NativeSurface) -> some View {
        IOSForm {
            if surface.busy == true || surface.loading == true { ProgressView("处理中…") }
            if let message = surface.message, !message.isEmpty { Text(message).foregroundStyle(host.appearance.secondaryText) }
            if let error = surface.error, !error.isEmpty { Text(error).foregroundStyle(host.appearance.errorText).accessibilityAddTraits(.updatesFrequently) }
            ForEach(surface.sections ?? []) { section in
                let fields = section.fields ?? []
                let actions = section.actions ?? []
                if !fields.isEmpty || !actions.isEmpty || section.message?.isEmpty == false {
                    IOSFormSection(heading: section.title) {
                        ForEach(fields) { field in
                            if field.id != fields.first?.id { IOSGroupedDivider() }
                            if field.kind == "multiline" {
                                TextEditor(text: binding(field, in: surface))
                                    .frame(minHeight: 150)
                                    .overlay(alignment: .topLeading) {
                                        if binding(field, in: surface).wrappedValue.isEmpty {
                                            Text(field.title).foregroundStyle(host.appearance.secondaryText).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                                        }
                                    }
                                    .focused($focusedField, equals: field.id)
                                    .accessibilityLabel(field.title)
                                    .disabled(field.disabled == true)
                                    .iosFormRow()
                            } else {
                                TextField(field.title, text: binding(field, in: surface)).focused($focusedField, equals: field.id).disabled(field.disabled == true).accessibilityLabel(field.title)
                                    .iosFormRow()
                            }
                        }
                        ForEach(actions) { item in
                            if !fields.isEmpty || item.id != actions.first?.id { IOSGroupedDivider() }
                            if surface.id == "vault", section.id == "vaults" {
                                LinkedVaultRow(item: item) { host.nativeAction(surface, item.id) } remove: {
                                    host.nativeAction(surface, "remove-vault", value: item.id)
                                }
                                .disabled(host.busy)
                            } else {
                                NativeActionButton(action: item) { host.nativeAction(surface, item.id) }
                                    .buttonStyle(IOSFormActionStyle())
                                    .id(item.id)
                            }
                        }
                        if let message = section.message, !message.isEmpty {
                            if !fields.isEmpty || !actions.isEmpty { IOSGroupedDivider() }
                            Text(message).foregroundStyle(host.appearance.secondaryText).textSelection(.enabled).iosFormRow()
                        }
                    }
                }
            }
        }
        .onChange(of: surface.instance, initial: true) { values = [:] }
        .onChange(of: surface.resetKey) { values = [:] }
        .onChange(of: surface.sections?.flatMap { $0.fields ?? [] }.map { $0.value }) { _, _ in
            // Preserve immediate native typing until Web state acknowledges it.
            for field in surface.sections?.flatMap({ $0.fields ?? [] }) ?? [] where values[field.id] == field.value { values.removeValue(forKey: field.id) }
        }
    }

    private func binding(_ field: NativeField, in surface: NativeSurface) -> Binding<String> {
        Binding(get: { values[field.id] ?? field.value }, set: { value in
            values[field.id] = value
            host.nativeAction(surface, field.id, value: value)
        })
    }
}

#if DEBUG
struct NativeMainChromePreviewCanvas: View {
    @ObservedObject var model: NativeMainChromePreviewModel
    var showControls = true

    var body: some View {
        VStack(spacing: 0) {
            if showControls {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("原生外壳场景", selection: Binding(get: { model.scenario }, set: { model.select($0) })) {
                        ForEach(NativeMainChromePreviewModel.Scenario.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Text("仅预览原生导航与菜单；标题、正文和保存请在 Editor Storybook／实际 App 中验证。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(model.feedback).font(.caption).accessibilityLabel("原生外壳预览反馈")
                }.padding(12)
                Divider()
            }
            NativeMainChrome(host: model.host) { AnyView(document) }
        }
    }

    private var document: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(model.isDetail ? "侧栏布局笔记" : "示例笔记集合").font(.title2.bold())
                Text("隔离示例：不会打开笔记库，也不会加载 WebView。")
                    .font(.caption).foregroundStyle(.secondary)
                if model.isDetail {
                    Text("这里是只读占位正文，用于检查原生返回、固定、页面操作及禁用态。")
                    Text(model.isPinned ? "已固定到主页" : "尚未固定到主页").font(.caption)
                } else {
                    Text("当前布局：\(model.layout == "cards" ? "卡片" : "列表")").font(.caption)
                    Button("打开示例笔记") { model.openNote() }.buttonStyle(.bordered)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding()
        }
    }
}

private struct NativeMainChromeInteractivePreview: View {
    @StateObject private var model: NativeMainChromePreviewModel
    let dark: Bool
    init(_ scenario: NativeMainChromePreviewModel.Scenario, dark: Bool = false) {
        self.dark = dark
        _model = StateObject(wrappedValue: NativeMainChromePreviewModel(scenario: scenario, dark: dark))
    }
    var body: some View {
        NativeMainChromePreviewCanvas(model: model).preferredColorScheme(dark ? .dark : .light)
            .dynamicTypeSize(dark ? .accessibility3 : .large)
    }
}

#Preview("Main Chrome · Collection") { NativeMainChromeInteractivePreview(.collection) }
#Preview("Main Chrome · Detail") { NativeMainChromeInteractivePreview(.detail) }
#Preview("Main Chrome · Busy") { NativeMainChromeInteractivePreview(.busy) }
#Preview("Main Chrome · Dark Large") { NativeMainChromeInteractivePreview(.detail, dark: true) }

struct NativeSurfacePreviewCanvas: View {
    @ObservedObject var model: NativeSurfacePreviewModel
    @ObservedObject private var surfaceState: NativeSurfaceState
    var showControls = true

    init(model: NativeSurfacePreviewModel, showControls: Bool = true) {
        self.model = model; self.showControls = showControls
        surfaceState = model.host.nativeSurfaceStore.state(for: model.kind.rawValue)
    }
    var body: some View {
        VStack(spacing: 0) {
            if showControls {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("预览场景", selection: Binding(get: { model.scenario }, set: { model.select($0) })) {
                        ForEach(model.scenarios) { Text($0.rawValue).tag($0) }
                    }
                    HStack {
                        Button("重新打开") { model.reopen() }
                        Button("重置场景") { model.select(model.scenario) }
                        if model.kind == .capture { Toggle("下次保存失败", isOn: $model.failNextSave) }
                    }.font(.caption)
                    Text(model.feedback).font(.caption).accessibilityLabel("预览操作反馈")
                }.padding(12)
                Divider()
            }
            ZStack {
                Color(uiColor: .systemBackground)
                let surface = surfaceState.surface.flatMap { $0.presented == true ? $0 : nil }
                if model.kind == .search {
                    if let surface {
                        NativeDesignedPanel(host: model.host, id: surface.id, instance: surface.instance)
                    }
                } else {
                    NativeFloatingCaptureOverlay(host: model.host, surface: surface)
                }
            }
        }
        .onAppear { model.resume() }
        .onDisappear { model.dispose() }
    }
}

private struct NativeSurfaceInteractivePreview: View {
    @StateObject private var model: NativeSurfacePreviewModel
    let dark: Bool
    init(_ kind: NativeSurfacePreviewModel.Kind, scenario: NativeSurfacePreviewModel.Scenario? = nil, dark: Bool = false) {
        self.dark = dark
        _model = StateObject(wrappedValue: NativeSurfacePreviewModel(kind: kind, scenario: scenario, dark: dark))
    }
    var body: some View {
        NativeSurfacePreviewCanvas(model: model).preferredColorScheme(dark ? .dark : .light)
            .dynamicTypeSize(dark ? .accessibility3 : .large)
    }
}

#Preview("Search · Recent") { NativeSurfaceInteractivePreview(.search) }
#Preview("Search · Results · Dark Large") { NativeSurfaceInteractivePreview(.search, scenario: .results, dark: true) }
#Preview("Capture · Default") { NativeSurfaceInteractivePreview(.capture) }
#Preview("Capture · Populated · Dark Large") { NativeSurfaceInteractivePreview(.capture, scenario: .populated, dark: true) }
#endif

#endif
