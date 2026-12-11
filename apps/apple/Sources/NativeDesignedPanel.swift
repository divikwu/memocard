#if os(iOS)
import MemoCardCore
import SwiftUI
import ImageIO
import UIKit

/// Native presentation with the same content hierarchy as the shared mobile components.
struct NativeDesignedPanel: View {
    @Environment(\.iosAppearance) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pixelLength) private var pixelLength
    @ObservedObject var host: NativeHost
    @ObservedObject private var surfaceState: NativeSurfaceState
    @ObservedObject private var appearance: NativeSurfaceAppearanceState
    let id: String
    let instance: String
    @State private var snapshot: NativeSurface?
    @State private var values: [String: String] = [:]
    @State private var tagInput = CaptureTagInput()
    @State private var preview: NativeAction?
    @State private var searchPosition: String?
    @State private var searchFocused = false
    @ScaledMetric(relativeTo: .caption) private var searchHeadingSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var recordFontSize = IOSTypography.fontSize
    @State private var captureTextHeight = CaptureTextView.fourLineHeight(forFontSize: IOSTypography.fontSize) + 16
    @State private var captureExtrasHeight: CGFloat = 0
    @State private var captureToolbarHeight: CGFloat = 44
    @State private var captureExpanded = false
    @State private var closingExpandedHeight: CGFloat?
    @State private var releasedCaptureDrag: CGFloat?
    @GestureState private var captureDrag: CGFloat = 0

    init(host: NativeHost, id: String, instance: String) {
        self.host = host; self.id = id; self.instance = instance
        surfaceState = host.nativeSurfaceStore.state(for: id)
        appearance = host.nativeSurfaceStore.appearance
        _snapshot = State(initialValue: host.nativeSurfaces[id])
        _searchPosition = State(initialValue: host.nativeSearchPosition[instance])
    }
    private var surface: NativeSurface? {
        if let current = surfaceState.surface, current.instance == instance, current.presented == true { return current }
        return snapshot
    }
    private func section(_ id: String) -> NativeSection? { surface?.sections?.first { $0.id == id } }
    private func color(_ key: String) -> Color {
        if id == "search", key == "background", appearance.value.palette == nil { return host.appearance.background }
        if appearance.value.palette == nil {
            switch key {
            case "foreground": return host.appearance.primaryText
            case "muted-foreground": return host.appearance.secondaryText
            case "icon-secondary": return host.appearance.secondaryIcon
            case "primary": return Color(uiColor: host.appearance.accent.fill)
            case "primary-foreground": return Color(uiColor: host.appearance.accent.onFill)
            default: break
            }
        }
        let colors = appearance.value.palette ?? (colorScheme == .dark ? SidebarPreviewPalette.dark : SidebarPreviewPalette.light)
        if let rgba = colors[key], rgba.count == 4 {
            return Color(.sRGB, red: rgba[0] / 255, green: rgba[1] / 255, blue: rgba[2] / 255, opacity: rgba[3] / 255)
        }
        switch key {
        case "background": return Color(uiColor: .systemBackground)
        case "primary-foreground": return Color(uiColor: .systemBackground)
        case "muted-foreground", "tag-default-fg": return .secondary
        case "border-subtle": return Color(uiColor: IOSSemanticColors.borderSubtle)
        case "muted", "accent", "tag-default-bg": return Color(uiColor: .secondarySystemBackground)
        default: return .primary
        }
    }
    private func send(_ action: String, _ value: String? = nil) {
        guard let surface else { return }
        host.nativeAction(surface, action, value: value)
    }
    private func binding(_ field: NativeField) -> Binding<String> {
        Binding(get: { values[field.id] ?? field.value }, set: { value in
            // Return and end-editing can resend text whose local override was already acknowledged.
            if value != (values[field.id] ?? field.value) { values[field.id] = value }
            send(field.id, value)
        })
    }
    private func captureBinding(_ field: NativeField) -> Binding<String> {
        guard let session = host.capture else { return binding(field) }
        return Binding(get: { session.body }, set: { value in
            let couldRecord = session.canRecord
            session.body = value
            if couldRecord != session.canRecord { host.render() }
        })
    }
    private var query: String { section("query")?.fields?.first.map { binding($0).wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) } ?? "" }
    private var searchResultQuery: String { surface?.searchResultQuery ?? query }
    private func floatingPanelShadow<Panel: View>(_ panel: Panel) -> some View {
        let shadow = NativeElevation.floatingPanel(dark: colorScheme == .dark)
        return panel.shadow(color: Color(uiColor: IOSSemanticColors.shadow).opacity(shadow.opacity),
                            radius: shadow.radius, x: shadow.x, y: shadow.y)
    }
    var body: some View {
        Group {
            if id == "search" {
                searchContent
                    .foregroundStyle(color("foreground"))
                    .presentationBackground(color("background"))
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                    .overlay(alignment: .top) {
                        Button { if searchFocused { host.keyWindow?.endEditing(true) } else { send("close") } } label: {
                            Capsule().fill(.secondary.opacity(0.4)).frame(width: 36, height: 5)
                                .frame(maxWidth: .infinity).frame(height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(searchFocused ? "收起键盘" : "关闭搜索")
                    }
                    .accessibilityAction(.escape) { send("close") }
            } else {
                GeometryReader { geometry in
                    let drag = releasedCaptureDrag ?? captureDrag
                    let compactHeight = min(20 + captureTextHeight + captureExtrasHeight + captureToolbarHeight + 8, geometry.size.height)
                    let restingHeight = captureExpanded ? min(closingExpandedHeight ?? geometry.size.height, geometry.size.height) : compactHeight
                    let displayedHeight = min(geometry.size.height, max(compactHeight, restingHeight - drag))
                    let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
                    floatingPanelShadow(
                        captureContent(extraTextHeight: displayedHeight - compactHeight)
                            .foregroundStyle(color("foreground"))
                            .background(theme.card)
                            .frame(height: displayedHeight)
                            .clipShape(shape)
                            .overlay(shape.stroke(color("border-subtle"), lineWidth: 1))
                    )
                        .overlay(alignment: .top) {
                            Button { withAnimation(.easeOut(duration: 0.22)) { captureExpanded.toggle() } } label: {
                                Capsule().fill(.secondary.opacity(0.3)).frame(width: 36, height: 5)
                                    .frame(maxWidth: .infinity).frame(height: 20).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(surface?.busy == true)
                            .accessibilityLabel(captureExpanded ? "收起快速记录" : "展开快速记录")
                            .accessibilityValue(captureExpanded ? "已展开" : "紧凑")
                            .accessibilityHint("轻点切换大小，向上拖动展开，向下拖动收起或关闭")
                            .accessibilityAdjustableAction { direction in
                                guard surface?.busy != true else { return }
                                withAnimation(.easeOut(duration: 0.22)) {
                                    if direction == .increment { captureExpanded = true }
                                    else if direction == .decrement { captureExpanded = false }
                                }
                            }
                            .highPriorityGesture(DragGesture(coordinateSpace: .global).updating($captureDrag) { value, state, _ in
                                if surface?.busy != true { state = value.translation.height }
                            }.onEnded { value in
                                guard surface?.busy != true else { return }
                                let distance = value.translation.height
                                let projected = value.predictedEndTranslation.height
                                let shouldClose = captureExpanded ? distance > restingHeight - compactHeight + 80
                                    : distance > 80 || projected > 160
                                if shouldClose {
                                    releasedCaptureDrag = distance
                                    send("close")
                                } else if captureExpanded && (distance > 60 || projected > 120) {
                                    captureExpanded = false
                                } else if !captureExpanded && (distance < -60 || projected < -120) {
                                    captureExpanded = true
                                }
                            })
                        }
                        .offset(y: max(0, drag - (restingHeight - compactHeight)))
                        .animation(.easeOut(duration: 0.22), value: drag == 0)
                        .animation(.easeOut(duration: 0.22), value: captureExpanded)
                        .onChange(of: surface?.busy == true) { _, busy in
                            closingExpandedHeight = busy && captureExpanded ? geometry.size.height : nil
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .overlayPreferenceValue(CaptureCaretAnchor.self) { anchor in
                            if let anchor, let query = tagInput.query, drag == 0, surface?.busy != true, preview == nil {
                                InlineTagSuggestions(host: host, identifier: "capture-tag-suggestions", choose: tagInput.choose,
                                    dismiss: tagInput.dismissSuggestions, tags: captureSuggestions, query: query,
                                    caret: geometry[anchor], size: geometry.size,
                                    cardTop: geometry.size.height - displayedHeight,
                                    toolbarHeight: captureToolbarHeight + 8)
                            }
                        }
                }
                .accessibilityAction(.escape) { if surface?.busy != true { send("close") } }
            }
        }
        .fileImporter(isPresented: $host.showPicker, allowedContentTypes: host.pickerTypes) { host.finishPicker($0) }
        .fullScreenCover(item: $preview) { item in
            if let path = item.imagePath {
                GeometryReader { geometry in
                    ZStack {
                        Color.clear.contentShape(Rectangle()).onTapGesture { preview = nil }
                        NativeAssetImage(host: host, path: path, maxPixels: 2048).scaledToFit()
                            .frame(width: geometry.size.width * 0.85, height: geometry.size.height * 0.8).onTapGesture {}
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        NativeCloseButton(label: "关闭图片", size: 44) { preview = nil }.padding(16)
                    }
                }
                .presentationBackground(.ultraThinMaterial)
            }
        }
        .onAppear { if id == "search" { searchFocused = true } }
        .onReceive(surfaceState.$surface) { surface in
            guard let current = surface, current.instance == instance, current.presented == true else { return }
            snapshot = current
            if current.busy != true { releasedCaptureDrag = nil }
            for field in current.sections?.flatMap({ $0.fields ?? [] }) ?? [] where values[field.id] == field.value { values.removeValue(forKey: field.id) }
        }
        .onChange(of: surface?.resetKey) { values = [:] }
        .onChange(of: searchPosition) { _, value in host.nativeSearchPosition[instance] = value }
    }

    private var selectedSearchResult: String? {
        surface?.sections?.filter { $0.id != "query" && $0.id != "more" }.flatMap { $0.actions ?? [] }
            .first { $0.selected == true }?.id
    }

    private var searchScope: IOSSearchScope? {
        section("query")?.fields?.first(where: { $0.id == "scope" }).flatMap { IOSSearchScope(rawValue: $0.value) }
    }

    private var bottomSearch: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var searchContent: some View {
        let rowInset: CGFloat = 12
        let iconSize: CGFloat = 16
        return VStack(spacing: 16) {
            if !bottomSearch { searchControls.padding(.top, 24) }
            ScrollViewReader { proxy in
                let results = ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: 12).accessibilityHidden(true).id("top")
                        if let message = surface?.message {
                            if surface?.loading == true && surface?.searchResultQuery == nil {
                                VStack(alignment: .leading, spacing: 0) {
                                    Capsule().frame(width: 48, height: 10)
                                        .frame(height: max(14, searchHeadingSize) * 1.2).padding(.bottom, 8)
                                    ForEach([192, 144, 216, 168], id: \.self) { width in
                                        HStack(spacing: 8) {
                                            RoundedRectangle(cornerRadius: 4).frame(width: 16, height: 16)
                                            Capsule().frame(maxWidth: CGFloat(width)).frame(height: 12)
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    }
                                }
                                .foregroundStyle(Color(uiColor: IOSSemanticColors.fillSubtle))
                                .padding(.horizontal, rowInset)
                                .accessibilityElement(children: .ignore).accessibilityLabel("正在搜索笔记")
                            } else {
                                IOSLibraryEmptyState(appearance: host.appearance, art: searchResultQuery.isEmpty ? "EmptyDrawer" : "EmptyLoupe", title: message,
                                    detail: searchResultQuery.isEmpty && searchScope == .tags ? "笔记中的标签会显示在这里。" : searchResultQuery.isEmpty ? "可按标题、正文或标签搜索。" : "试试其他关键词。",
                                    showsBackground: false, verticalPadding: 0)
                            }
                        }
                        ForEach(Array((surface?.sections ?? []).filter { $0.id != "query" && $0.id != "more" }.enumerated()), id: \.element.id) { index, group in
                            if index > 0 { Color.clear.frame(height: 16).accessibilityHidden(true) }
                            if let title = group.title {
                                Text(title).font(.system(size: max(14, searchHeadingSize), weight: .regular)).foregroundStyle(color("muted-foreground"))
                                    .padding(.horizontal, rowInset).padding(.bottom, 8)
                            }
                            ForEach(group.actions ?? []) { item in
                                let isTag = item.id.hasPrefix("tag:")
                                Button { send(item.id) } label: {
                                    HStack(spacing: 8) {
                                        if isTag {
                                            IOSTagIcon(action: item, color: host.tagColors[item.title].map(IOSAppearance.tagColor) ?? color("icon-secondary"), size: iconSize)
                                                .font(.system(size: iconSize)).lineLimit(1).minimumScaleFactor(0.5)
                                                .frame(width: iconSize, height: iconSize)
                                        } else {
                                            NativeSidebarIcon(symbol: "tag-file", size: iconSize).foregroundStyle(color("icon-secondary"))
                                        }
                                        highlighted(item.title).lineLimit(1)
                                        if isTag {
                                            Spacer(minLength: 0)
                                            Text("标签").font(.caption).foregroundStyle(color("muted-foreground"))
                                                .fixedSize()
                                        }
                                    }
                                    .padding(.horizontal, rowInset).padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(IOSRowHighlightStyle(radius: nil, selectedFill: item.selected == true ? color("accent") : .clear))
                                .disabled(item.disabled == true).id(item.id)
                                .accessibilityLabel(isTag ? "标签 \(item.title)" : item.title)
                                .accessibilityAddTraits(item.selected == true ? .isSelected : [])
                            }
                        }
                        if let error = surface?.error, !error.isEmpty {
                            Text(error).foregroundStyle(host.appearance.errorText)
                                .padding(.horizontal, rowInset).padding(.vertical, 12)
                        }
                        ForEach((section("more")?.actions ?? []).filter { $0.id == "more" || $0.id == "retry" }) { item in
                            Button(item.title) { send(item.id) }.disabled(item.disabled == true)
                                .frame(maxWidth: .infinity).padding(.horizontal, rowInset).padding(.vertical, 12)
                        }
                        if let message = section("more")?.message {
                            Text(message).foregroundStyle(color("muted-foreground"))
                                .padding(.horizontal, rowInset).padding(.vertical, 12)
                        }
                    }
                    .scrollTargetLayout().padding(.bottom, 8)
                    .id(searchResultQuery)
                }
                .scrollIndicators(.never)
                Group {
                    if #available(iOS 26, *) {
                        results.scrollEdgeEffectHidden(true, for: .bottom)
                    } else {
                        results
                    }
                }
                .accessibilityIdentifier("search-results")
                .scrollPosition(id: $searchPosition, anchor: .top)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: searchResultQuery) { searchPosition = nil; proxy.scrollTo("top", anchor: .top) }
                .onChange(of: searchScope) { searchPosition = nil; proxy.scrollTo("top", anchor: .top) }
                .onChange(of: selectedSearchResult) { previous, selected in
                    if previous != nil, let selected { proxy.scrollTo(selected, anchor: .center) }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, bottomSearch ? 20 : 0)
        }
        .safeAreaInset(edge: .bottom, spacing: 16) {
            if bottomSearch { searchControls.padding(.bottom, 8) }
        }
    }

    @ViewBuilder private var searchControls: some View {
        if let field = section("query")?.fields?.first {
            HStack(spacing: 12) {
                let text = binding(field)
                let showClear = searchFocused && !text.wrappedValue.isEmpty
                NativeSearchInput(text: text, prompt: field.title, accessibilityName: searchScope?.prompt ?? "搜索笔记", enabled: field.disabled != true,
                    accessoryWidth: searchScope == nil ? 0 : 44 + (showClear ? 44 : 0),
                    focused: $searchFocused,
                    submit: { if query == searchResultQuery, let selectedSearchResult { send(selectedSearchResult) } },
                    move: { send($0 < 0 ? "up" : "down") })
                    .frame(height: 44)
                    .overlay(alignment: .trailing) {
                        if let searchScope {
                            HStack(spacing: 0) {
                                if showClear {
                                    Button { text.wrappedValue = "" } label: {
                                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44).contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("清除搜索")
                                }
                                Menu {
                                    Picker("搜索范围", selection: Binding(get: { searchScope }, set: { send("scope", $0.rawValue) })) {
                                        ForEach(IOSSearchScope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
                                    }
                                } label: {
                                    Image("Collection-filter").renderingMode(.template).resizable().scaledToFit()
                                        .frame(width: 18, height: 18)
                                        .foregroundStyle(searchScope == .all ? theme.secondaryIcon : theme.primaryIcon)
                                        .padding(.trailing, 12)
                                        .frame(width: 44, height: 44, alignment: .trailing)
                                        .contentShape(Rectangle())
                                }
                                .menuOrder(.fixed)
                                .accessibilityLabel("搜索范围")
                                .accessibilityValue(searchScope.rawValue)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(theme.secondaryIcon)
                        }
                    }
                NativeCloseButton(label: "退出搜索", size: 44) { send("close") }
            }
            .padding(.horizontal, 16)
        }
    }

    private func highlighted(_ title: String) -> Text {
        let query = searchResultQuery
        guard !query.isEmpty, let range = title.range(of: query, options: .caseInsensitive) else {
            return Text(verbatim: title).fontWeight(.medium)
        }
        let prefix = Text(verbatim: String(title[..<range.lowerBound])).fontWeight(.medium)
        let match = Text(verbatim: String(title[range])).bold()
        let suffix = Text(verbatim: String(title[range.upperBound...])).fontWeight(.medium)
        return Text("\(prefix)\(match)\(suffix)")
    }

    private func captureContent(extraTextHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let field = section("text")?.fields?.first {
                        CaptureBodyInput(text: captureBinding(field), compactHeight: $captureTextHeight,
                                         prompt: field.title, extraHeight: extraTextHeight,
                                         placeholderColor: color("muted-foreground"), input: tagInput,
                                         tagColors: host.tagColors, enabled: field.disabled != true)
                            .anchorPreference(key: CaptureCaretAnchor.self, value: .rect(tagInput.caret)) { $0 }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        let images = section("images")?.actions?.filter { $0.imagePath != nil } ?? []
                        if let session = host.capture, !session.photos.isEmpty {
                            IOSPhotoOrderGrid(items: session.photos, id: \.id, layout: .capture, canReorder: !host.busy, select: { photo in
                                if let attachment = photo.attachment { previewAttachment(attachment.removeAction(disabled: host.busy)) }
                            }, move: { source, destination in
                                guard host.capture === session, !host.busy else { return }
                                session.movePhoto(source.id, to: destination.id)
                                host.render()
                            }) { photo, _ in
                                capturePhotoTile(photo, session: session).environment(\.iosAppearance, theme)
                            }
                            .padding(.horizontal, 16).padding(.bottom, 12)
                        } else if host.capture == nil, !images.isEmpty {
                            NativeTagFlow(spacing: IOSPhotoGridLayout.capture.spacing) {
                                ForEach(images) { item in captureAttachment(item, thumbnail: nil) }
                            }.padding(.horizontal, 16).padding(.bottom, 12)
                        }
                        if surface?.busy == true, host.capture?.isImportingPhotos == true {
                            Text("正在等待照片导入…").font(.footnote).foregroundStyle(theme.secondaryText).padding(.horizontal, 16)
                        }
                        if let error = surface?.error, !error.isEmpty {
                            Text(error).foregroundStyle(theme.errorText).padding(.horizontal, 16)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captureExtrasHeight = $0 }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .padding(.top, 20)
            HStack(spacing: 4) {
                Button(action: tagInput.insertHash) {
                    Image("Capture-tag").renderingMode(.template).resizable().scaledToFit()
                        .frame(width: 20, height: 20)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("插入标签").accessibilityIdentifier("capture-tag-picker").disabled(surface?.busy == true)
                if let session = host.capture { IOSPhotoButton(session: session, host: host).disabled(host.busy) }
                else if let add = section("images")?.actions?.first(where: { $0.id == "image" }) {
                    Button { tagInput.endEditing(); send(add.id) } label: {
                        NativeSidebarIcon(symbol: "tag-image", size: 20).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                        .accessibilityLabel(add.title).disabled(add.disabled == true)
                }
                if let actions = section("more")?.actions, !actions.isEmpty {
                    Menu {
                        ForEach(actions) { item in
                            Button { tagInput.endEditing(); send(item.id) } label: {
                                Label(item.title, systemImage: item.icon ?? (item.id == "continue" ? "arrow.up.right" : item.id == "drafts" ? "folder" : "arrow.clockwise"))
                            }.disabled(item.disabled == true)
                        }
                    } label: { Image(systemName: "ellipsis").font(.system(size: 20)).frame(width: 44, height: 44) }
                    .accessibilityLabel("更多记录操作").disabled(surface?.busy == true)
                }
                Spacer(minLength: 4)
                if let record = surface?.primary {
                    let disabled = record.disabled == true || tagInput.isComposing
                    let font = UIFont.systemFont(ofSize: recordFontSize, weight: .medium)
                    let title = NSAttributedString(string: record.title, attributes: [.font: font])
                    Button {
                        guard !tagInput.hasMarkedText else { return }
                        send(record.id)
                    } label: {
                        HStack(spacing: 4) {
                            if surface?.busy == true && host.capture?.isImportingPhotos != true { ProgressView() }
                            IOSGlyphCenteredLine(inkCenter: IOSTypography.glyphInkCenter(title)) {
                                Text(record.title).font(.system(size: recordFontSize, weight: .medium))
                            }
                        }
                        .fontWeight(.medium).padding(.horizontal, 12).padding(.vertical, 5)
                        .frame(minWidth: 60, minHeight: 36)
                        .foregroundStyle(disabled ? theme.secondaryText : color("primary-foreground"))
                        .background(disabled ? theme.control : color("primary"), in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }.disabled(disabled).accessibilityLabel(record.title)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .buttonStyle(.plain).foregroundStyle(color("muted-foreground"))
            .padding(.leading, 8).padding(.trailing, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { captureToolbarHeight = $0 }
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder private func capturePhotoTile(_ photo: IOSEditSession.CapturePhoto, session: IOSEditSession) -> some View {
        switch photo {
        case .ready(let attachment):
            captureAttachment(attachment.removeAction(disabled: host.busy), thumbnail: attachment.thumbnail, usesCellSelection: true)
        case .pending(let pending):
            PendingPhotoThumbnail(photo: pending)
                .overlay(alignment: .topTrailing) {
                    removePhotoButton("取消加入照片") { session.cancelPhoto(pending); host.render() }
                }
        }
    }

    private func previewAttachment(_ item: NativeAction) {
        tagInput.endEditing()
        preview = item
    }

    @ViewBuilder private func captureAttachment(_ item: NativeAction, thumbnail: UIImage?, usesCellSelection: Bool = false) -> some View {
        if let path = item.imagePath {
            let shape = RoundedRectangle(cornerRadius: theme.corners.element)
            let image = Color.clear.frame(width: IOSPhotoGridLayout.captureSide, height: IOSPhotoGridLayout.captureSide)
                .overlay { NativeAssetImage(host: host, path: path, maxPixels: 240, suppliedThumbnail: thumbnail).scaledToFill() }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color(uiColor: IOSSemanticColors.border), lineWidth: pixelLength) }
                .contentShape(Rectangle())
            Group {
                if usesCellSelection {
                    image.accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                        .accessibilityAction { previewAttachment(item) }
                } else {
                    Button { previewAttachment(item) } label: { image }.buttonStyle(.plain)
                }
            }
            .accessibilityLabel(item.title.replacingOccurrences(of: "移除", with: "预览"))
            .accessibilityIdentifier("capture-photo-" + path)
            .overlay(alignment: .topTrailing) {
                removePhotoButton(item.title) { send(item.id) }.disabled(item.disabled == true)
            }
        }
    }

    private func removePhotoButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.iosPhotoBadgeFill, in: Circle())
                .padding([.top, .trailing], 4)
                .frame(width: 44, height: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private var captureSuggestions: [IOSTag] {
        if host.capture != nil { return host.tags }
        return (section("tags")?.actions ?? []).filter { $0.id.hasPrefix("tag:") }.map { IOSTag(name: $0.title, count: 0) }
    }
}

private struct PendingPhotoThumbnail: View {
    let photo: PendingCapturePhoto
    @Environment(\.iosAppearance) private var theme
    @Environment(\.pixelLength) private var pixelLength

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.corners.element)
        ZStack {
            if let thumbnail = photo.thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill().accessibilityLabel("待导入照片预览")
            } else {
                theme.control
                ProgressView().accessibilityLabel("正在读取照片")
            }
        }
        .frame(width: IOSPhotoGridLayout.captureSide, height: IOSPhotoGridLayout.captureSide).clipShape(shape)
        .overlay { shape.strokeBorder(Color(uiColor: IOSSemanticColors.border), lineWidth: pixelLength) }
        .overlay(alignment: .bottomLeading) {
            if photo.thumbnail != nil {
                ProgressView().controlSize(.mini).frame(width: 24, height: 24)
                    .background(theme.card, in: RoundedRectangle(cornerRadius: theme.corners.inner))
                    .padding(3).accessibilityHidden(true)
            }
        }
    }
}

private struct CaptureBodyInput: View {
    @Binding var text: String
    @Binding var compactHeight: CGFloat
    let prompt: String
    let extraHeight: CGFloat
    let placeholderColor: Color
    let input: CaptureTagInput
    let tagColors: [String: String]
    let enabled: Bool
    @Environment(\.iosAppearance) private var theme
    @ScaledMetric(relativeTo: .body) private var fontSize = IOSTypography.fontSize

    var body: some View {
        let fourLineHeight = CaptureTextView.fourLineHeight(forFontSize: fontSize)
        sizingText
            .frame(maxWidth: .infinity, minHeight: fourLineHeight, alignment: .topLeading)
            .padding(.horizontal, 16).padding(.vertical, 8)
            // Measure before adding the space controlled by the drag.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { compactHeight = $0 }
            .padding(.bottom, extraHeight)
            .hidden().accessibilityHidden(true)
            .overlay {
                CaptureTextInput(text: $text, input: input, fontSize: fontSize, textColor: theme.foreground.text,
                                 prompt: text.isEmpty && !input.isComposing ? prompt : nil, promptColor: UIColor(placeholderColor),
                                 tagColors: tagColors, enabled: enabled)
            }
            .modifier(IOSProductText())
    }

    @ViewBuilder private var sizingText: some View {
        let lineHeight = IOSTypography.height(forFontSize: fontSize)
        let gap = IOSTypography.tagLineSpacing(forFontSize: fontSize)
        // Include the last empty line when Return is the final character.
        let measurement = Text(verbatim: text + "\u{200B}")
            .lineLimit(5).fixedSize(horizontal: false, vertical: true)
        if #available(iOS 26.0, *) {
            // TextKit adds spacing between lines only.
            measurement.lineHeight(.exact(points: lineHeight + gap)).padding(.bottom, -gap)
        } else {
            let natural = ceil(UIFont.systemFont(ofSize: fontSize).lineHeight)
            measurement.lineSpacing(max(0, lineHeight + gap - natural)).padding(.bottom, max(0, lineHeight - natural))
        }
    }
}

private struct NativeSearchInput: UIViewRepresentable {
    @Environment(\.iosAppearance) private var theme
    @Binding var text: String
    let prompt: String
    let accessibilityName: String
    let enabled: Bool
    @ScaledMetric(relativeTo: .body) private var textSize = IOSTypography.fontSize
    var accessoryWidth: CGFloat = 0
    @Binding var focused: Bool
    let submit: () -> Void
    let move: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> SearchField {
        let field = SearchField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.returnKeyType = .search
        field.clearButtonMode = accessoryWidth > 0 ? .never : .whileEditing
        if accessoryWidth > 0 { field.rightView = UIView(); field.rightViewMode = .always }
        field.accessibilityLabel = accessibilityName
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateUIView(_ field: SearchField, context: Context) {
        context.coordinator.parent = self
        field.font = .systemFont(ofSize: textSize)
        if field.markedTextRange == nil, field.text != text { field.text = text }
        field.textColor = enabled ? theme.foreground.text : theme.foreground.disabledText
        field.leftView?.tintColor = enabled ? theme.foreground.secondaryIcon : theme.foreground.disabledIcon
        field.attributedPlaceholder = NSAttributedString(string: prompt, attributes: [.foregroundColor: theme.foreground.secondary])
        field.accessibilityLabel = accessibilityName
        if accessoryWidth > 0 { field.rightView?.frame.size = CGSize(width: accessoryWidth, height: 44) }
        field.isEnabled = enabled
        field.move = move
        field.wantsFocus = focused && enabled
        if field.window != nil {
            if field.wantsFocus && !field.isFirstResponder { field.requestFocus() }
            else if !field.wantsFocus && field.isFirstResponder { field.resignFirstResponder() }
        }
    }
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: NativeSearchInput
        init(_ parent: NativeSearchInput) { self.parent = parent }
        @objc func changed(_ field: UITextField) {
            if field.markedTextRange == nil { parent.text = field.text ?? "" }
        }
        func textFieldShouldClear(_ textField: UITextField) -> Bool { parent.text = ""; return true }
        func textFieldShouldReturn(_ textField: UITextField) -> Bool { changed(textField); parent.submit(); return false }
        func textFieldDidBeginEditing(_ textField: UITextField) { if !parent.focused { parent.focused = true } }
        func textFieldDidEndEditing(_ textField: UITextField) { changed(textField); if parent.focused { parent.focused = false } }
    }
    final class SearchField: UISearchTextField {
        var wantsFocus = false
        var move: ((Int) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil && wantsFocus { requestFocus() }
        }
        func requestFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.wantsFocus, !self.isFirstResponder else { return }
                self.becomeFirstResponder()
            }
        }
        override var keyCommands: [UIKeyCommand]? {
            (super.keyCommands ?? []) + [
                UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(previousResult)),
                UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(nextResult)),
            ]
        }
        @objc private func previousResult() { if markedTextRange == nil { move?(-1) } }
        @objc private func nextResult() { if markedTextRange == nil { move?(1) } }
    }
}

/// Wraps selected tag pills and attachments at their intrinsic widths, as in the shared UI.
struct NativeTagFlow: Layout {
    var spacing: CGFloat
    var verticalSpacing: CGFloat? = nil
    private func positions(_ width: CGFloat, _ subviews: Subviews) -> ([CGPoint], CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + (verticalSpacing ?? spacing); rowHeight = 0 }
            points.append(CGPoint(x: x, y: y)); x += size.width + spacing; rowHeight = max(rowHeight, size.height)
        }
        return (points, CGSize(width: width, height: y + rowHeight))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { positions(proposal.width ?? 300, subviews).1 }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = positions(bounds.width, subviews).0
        for (index, view) in subviews.enumerated() { view.place(at: CGPoint(x: bounds.minX + points[index].x, y: bounds.minY + points[index].y), proposal: ProposedViewSize(width: bounds.width, height: nil)) }
    }
}

struct NativeAssetImage: View {
    @Environment(\.iosAppearance) private var theme
    let host: NativeHost
    let path: String
    let maxPixels: Int
    var suppliedThumbnail: UIImage? = nil
    @State private var thumbnail: UIImage?
    var body: some View {
        Group {
            if let thumbnail = suppliedThumbnail ?? thumbnail { Image(uiImage: thumbnail).resizable() }
            else { Image("Sidebar-tag-image").renderingMode(.template).resizable().scaledToFit().foregroundStyle(theme.secondaryIcon) }
        }
        .task(id: [path, host.vault?.binding.uuidString ?? ""]) {
            thumbnail = nil
            guard suppliedThumbnail == nil else { return }
            #if DEBUG
            var bytes = host.previewAssets[path]
            if bytes == nil, let vault = host.vault { bytes = try? await vault.core.asset(relativePath: path, expectedBinding: vault.binding) }
            guard let data = bytes else { return }
            #else
            guard let vault = host.vault, let data = try? await vault.core.asset(relativePath: path, expectedBinding: vault.binding) else { return }
            #endif
            let cgImage = await Self.thumbnail(from: data, maxPixels: maxPixels)
            if !Task.isCancelled, let cgImage { thumbnail = UIImage(cgImage: cgImage) }
        }
    }

    nonisolated static func thumbnail(from data: Data, maxPixels: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        }.value
    }
}
#endif
