import SwiftUI
import UIKit

enum IOSEditorIcon: String {
    case textFont = "Settings-TextFont"
    case bulletList = "Layout-list"
    case numberedList = "Editor-LeftToRightListNumber"
    case outline = "Editor-LeftToRightListStar"
    case checklist = "Sidebar-tag-checklist"
    case photo = "Sidebar-tag-image"
    case sourceCode = "Editor-CodeXml"
    case quote = "Editor-Quote"
    case atSign = "Editor-AtSign"
    case link = "Sidebar-tag-link"
    case bold = "Editor-TextBold"
    case italic = "Editor-TextItalic"
    case highlighter = "Editor-Highlighter"
    case more = "Editor-MoreHorizontal"
    case copy = "Editor-Copy01"
    case tick = "Editor-Tick02"
    case minus = "Editor-MinusSign"
    case back = "Editor-ArrowLeft01"
    case forward = "Sidebar-right"

    func image(size: CGFloat, traits: UITraitCollection) -> UIImage? {
        guard let asset = UIImage(named: rawValue, in: nil, compatibleWith: traits) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let sized = asset.size == bounds.size ? asset :
            UIGraphicsImageRenderer(bounds: bounds, format: UIGraphicsImageRendererFormat(for: traits)).image { _ in
                asset.draw(in: bounds)
            }
        let image = sized.withRenderingMode(.alwaysTemplate)
        return self == .back || self == .forward ? image.imageFlippedForRightToLeftLayoutDirection() : image
    }
}

struct IOSFormatMenu: Identifiable {
    struct Choice: Equatable {
        enum Destination: Equatable {
            case command
            case submenu([Choice])
            case back
        }

        let title: String
        var state = 0
        var enabled = true
        var headingLevel: Int?
        var icon: IOSEditorIcon?
        var destination = Destination.command

        var opensSubmenu: Bool {
            if case .submenu = destination { return true }
            return false
        }
    }
    let id = UUID()
    let title: String
    let choices: [Choice]
    let anchor: IOSBodyAnchor
    let buttonRect: CGRect
}

private func paragraphBadge(level: Int, font: UIFont) -> NSAttributedString {
    let badge = NSMutableAttributedString(string: level == 0 ? "Aa" : "H", attributes: [.font: font])
    if level > 0 {
        badge.append(NSAttributedString(string: String(level), attributes: [
            .font: font.withSize(font.pointSize * 0.7),
            .baselineOffset: -font.pointSize * 0.06
        ]))
    }
    return badge
}

extension View {
    @ViewBuilder func editorGlass<S: InsettableShape>(in shape: S) -> some View {
        if #available(iOS 26, *) { glassEffect(.regular, in: shape) }
        else { background(.regularMaterial, in: shape).overlay { shape.strokeBorder(.quaternary) } }
    }
}

struct IOSFormatMenuPanel: View {
    let menu: IOSFormatMenu
    let select: (String) -> Void
    let dismiss: () -> Void
    @State private var submenu: (title: String, choices: [IOSFormatMenu.Choice])?
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 244
    @ScaledMetric(relativeTo: .body) private var compactWidth: CGFloat = 220
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    var body: some View {
        GeometryReader { area in
            let compact = menu.choices.contains(where: \.opensSubmenu)
            let choices = submenu.map { [.init(title: $0.title, destination: .back)] + $0.choices } ?? menu.choices
            let table = FormatChoicesTable(title: submenu?.title ?? menu.title, choices: choices,
                                           rowHeight: max(44, rowHeight), compact: compact,
                                           select: choose, escape: goBackOrDismiss)
            let w = min(compact ? compactWidth : width, area.size.width - 16)
            let h = min(table.contentHeight, area.size.height - 8)
            let x = menu.buttonRect.minX - area.frame(in: .global).minX
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            ZStack(alignment: .bottomLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss).accessibilityHidden(true)
                table
                    .frame(width: w, height: max(1, h))
                    .clipShape(shape)
                    .editorGlass(in: shape)
                    .padding(.leading, min(max(8, x), max(8, area.size.width - w - 8)))
                    .padding(.bottom, 4)
            }
        }
    }

    private func choose(_ choice: IOSFormatMenu.Choice) {
        switch choice.destination {
        case .command: select(choice.title)
        case .submenu(let choices): submenu = (choice.title, choices)
        case .back: submenu = nil
        }
    }

    private func goBackOrDismiss() {
        if submenu == nil { dismiss() }
        else { submenu = nil }
    }
}

private struct FormatChoicesTable: UIViewRepresentable {
    let title: String
    let choices: [IOSFormatMenu.Choice]
    let rowHeight: CGFloat
    let compact: Bool
    let select: (IOSFormatMenu.Choice) -> Void
    let escape: () -> Void

    private static let verticalInset: CGFloat = 8

    var contentHeight: CGFloat { rowHeight * CGFloat(choices.count) + 2 * Self.verticalInset }

    final class Table: UITableView {
        var escape: (() -> Void)?
        override func accessibilityPerformEscape() -> Bool { escape?(); return true }
        override var keyCommands: [UIKeyCommand]? { [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))] }
        @objc private func close() { escape?() }
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var owner: FormatChoicesTable
        init(_ owner: FormatChoicesTable) { self.owner = owner }

        func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { owner.choices.count }

        func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
            let cell = table.dequeueReusableCell(withIdentifier: "format", for: path)
            let choice = owner.choices[path.row]
            let isBack = choice.destination == .back
            var content = cell.defaultContentConfiguration()
            let traits = table.traitCollection
            let markSize = UIFontMetrics(forTextStyle: .caption1).scaledValue(for: 16, compatibleWith: traits)
            let stateIcon: IOSEditorIcon? = switch choice.state {
            case 1: .tick
            case ..<0: .minus
            default: nil
            }
            let accessoryIcon: IOSEditorIcon? = choice.opensSubmenu ? .forward : (owner.compact ? stateIcon : nil)
            cell.accessoryView = nil
            if let image = accessoryIcon?.image(size: markSize, traits: traits) {
                let accessory = UIImageView(image: image)
                accessory.tintColor = .secondaryLabel
                cell.accessoryView = accessory
            }
            let trailing: CGFloat = owner.compact ? 16 : 12
            content.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: trailing)
            if isBack {
                content.image = IOSEditorIcon.back.image(size: markSize, traits: traits)
                content.imageProperties.tintColor = .secondaryLabel
                content.imageToTextPadding = 8
            } else if !owner.compact {
                content.imageProperties.reservedLayoutSize = CGSize(width: max(17, markSize), height: max(17, markSize))
                content.image = stateIcon?.image(size: markSize, traits: traits) ?? UIImage()
                content.imageProperties.tintColor = .label
                content.imageToTextPadding = 9
            }
            let font = UIFont.preferredFont(forTextStyle: isBack ? .headline : .body)
            let label = NSMutableAttributedString()
            if let level = choice.headingLevel {
                let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline)
                let badgeFont = UIFont(descriptor: descriptor.withDesign(.serif) ?? descriptor, size: font.pointSize)
                label.append(paragraphBadge(level: level, font: badgeFont))
                label.append(NSAttributedString(string: "\t"))
            } else if let icon = choice.icon {
                let size = UIFontMetrics(forTextStyle: .body).scaledValue(for: 20, compatibleWith: traits)
                if let image = icon.image(size: size, traits: traits) {
                    let attachment = NSTextAttachment()
                    attachment.image = image.withTintColor(UIColor.label.resolvedColor(with: traits), renderingMode: .alwaysOriginal)
                    attachment.bounds = CGRect(x: 0, y: (font.capHeight - size) / 2, width: size, height: size)
                    label.append(NSAttributedString(attachment: attachment))
                    label.append(NSAttributedString(string: "\t"))
                }
            }
            label.append(NSAttributedString(string: choice.title, attributes: [.font: font]))
            let style = NSMutableParagraphStyle()
            style.tabStops = [NSTextTab(textAlignment: .left, location: font.pointSize * 1.85)]
            label.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: label.length))
            content.attributedText = label
            content.textProperties.color = choice.enabled ? .label : .tertiaryLabel
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
            cell.accessibilityLabel = isBack ? "返回更多格式" : choice.title
            cell.accessibilityIdentifier = isBack ? "editor-format-back" : "format-choice-" + choice.title
            cell.accessibilityTraits = .button
            cell.accessibilityHint = choice.opensSubmenu ? "打开子菜单" : nil
            cell.accessibilityValue = isBack ? choice.title : nil
            if choice.state == 1 { cell.accessibilityTraits.insert(.selected) }
            if choice.state < 0 { cell.accessibilityValue = "混合格式" }
            if !choice.enabled { cell.accessibilityTraits.insert(.notEnabled) }
            return cell
        }

        func tableView(_ table: UITableView, willSelectRowAt path: IndexPath) -> IndexPath? {
            owner.choices[path.row].enabled ? path : nil
        }
        func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) {
            table.deselectRow(at: path, animated: false)
            owner.select(owner.choices[path.row])
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Table {
        let table = Table(frame: .zero, style: .plain)
        table.hideScrollIndicators()
        table.register(UITableViewCell.self, forCellReuseIdentifier: "format")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.separatorStyle = .none
        table.sectionHeaderTopPadding = 0
        table.sectionHeaderHeight = .leastNormalMagnitude
        table.estimatedSectionHeaderHeight = 0
        table.sectionFooterHeight = .leastNormalMagnitude
        table.estimatedSectionFooterHeight = 0
        table.backgroundColor = .clear
        table.contentInset = UIEdgeInsets(top: Self.verticalInset, left: 0, bottom: Self.verticalInset, right: 0)
        table.contentInsetAdjustmentBehavior = .never
        table.keyboardDismissMode = .none
        table.alwaysBounceVertical = false
        table.accessibilityViewIsModal = true
        return table
    }
    func updateUIView(_ table: Table, context: Context) {
        let previous = context.coordinator.owner
        let levelChanged = previous.title != title
        let changed = levelChanged || previous.choices != choices || previous.rowHeight != rowHeight
        context.coordinator.owner = self
        table.escape = escape
        table.accessibilityLabel = title
        table.accessibilityIdentifier = "editor-format-options"
        table.rowHeight = rowHeight
        if changed {
            table.reloadData()
            table.setContentOffset(CGPoint(x: 0, y: -Self.verticalInset), animated: false)
        }
        if levelChanged && UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
    }
}

private struct FormatTool: Equatable {
    let title: String
    var icon: IOSEditorIcon?
    var state = 0
    var enabled = true
    var value: String?
    var choices: [IOSFormatMenu.Choice]?
}

private struct NativeFormatBar: UIViewRepresentable {
    static let buttonInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
    static let hitAreaSpacing: CGFloat = 12 - buttonInsets.leading - buttonInsets.trailing
    private static let dividerExtraSpacing: CGFloat = 8
    private static let dividerSpacing = hitAreaSpacing + dividerExtraSpacing
    let tools: [FormatTool]
    let invoke: (FormatTool, CGRect) -> Void

    private var dividerIndex: Int? {
        tools.indices.dropFirst().first { tools[$0].title == "粗体" }
    }

    func contentWidth(buttonSize: CGFloat) -> CGFloat {
        buttonSize * CGFloat(tools.count) + Self.hitAreaSpacing * CGFloat(tools.count - 1)
            + (dividerIndex == nil ? 0 : Self.dividerExtraSpacing)
    }

    final class Coordinator: NSObject {
        let row = UIStackView()
        var owner: NativeFormatBar
        var contentSizeCategory: UIContentSizeCategory?
        init(_ owner: NativeFormatBar) { self.owner = owner }
        @objc func tap(_ sender: UIButton) {
            guard owner.tools.indices.contains(sender.tag) else { return }
            owner.invoke(owner.tools[sender.tag], sender.convert(sender.bounds, to: nil))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIToolbar {
        let bar = UIToolbar()
        let appearance = UIToolbarAppearance()
        appearance.configureWithTransparentBackground()
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
        let row = context.coordinator.row
        row.distribution = .fillEqually
        row.spacing = Self.hitAreaSpacing
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            row.heightAnchor.constraint(equalTo: bar.heightAnchor)
        ])
        bar.accessibilityIdentifier = "editor-format-toolbar"
        return bar
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIToolbar, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
    func updateUIView(_ bar: UIToolbar, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.owner
        let category = bar.traitCollection.preferredContentSizeCategory
        let fontSizeChanged = coordinator.contentSizeCategory != category
        let iconSize = UIFontMetrics(forTextStyle: .body).scaledValue(for: 20, compatibleWith: bar.traitCollection)
        coordinator.contentSizeCategory = category
        coordinator.owner = self
        let row = coordinator.row
        let dividerIndex = self.dividerIndex
        let rebuild = row.arrangedSubviews.count != tools.count || previous.dividerIndex != dividerIndex
        if rebuild {
            row.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for index in tools.indices {
                let button = UIButton(type: .system)
                button.tag = index
                button.addTarget(coordinator, action: #selector(Coordinator.tap(_:)), for: .primaryActionTriggered)
                row.addArrangedSubview(button)
                if index == dividerIndex {
                    row.setCustomSpacing(Self.dividerSpacing, after: row.arrangedSubviews[index - 1])
                    let line = UIView()
                    line.backgroundColor = .separator
                    line.isUserInteractionEnabled = false
                    button.addSubview(line)
                    line.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        line.centerXAnchor.constraint(equalTo: button.leadingAnchor, constant: -Self.dividerSpacing / 2),
                        line.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                        line.widthAnchor.constraint(equalToConstant: 0.5),
                        line.heightAnchor.constraint(equalToConstant: 20)
                    ])
                }
            }
            bar.accessibilityElements = row.arrangedSubviews
        }
        for (index, tool) in tools.enumerated() where rebuild || fontSizeChanged || previous.tools[index] != tool {
            guard let button = row.arrangedSubviews[index] as? UIButton else { continue }
            var config = UIButton.Configuration.plain()
            config.contentInsets = .zero
            config.image = tool.icon?.image(size: iconSize, traits: bar.traitCollection)
            config.baseForegroundColor = .label
            config.background.backgroundInsets = Self.buttonInsets
            config.background.backgroundColor = tool.state == 1 ? .tertiarySystemFill : .clear
            if tool.state < 0 {
                config.background.strokeColor = .tertiaryLabel
                config.background.strokeWidth = 1
            }
            config.cornerStyle = .capsule
            button.configuration = config
            button.isEnabled = tool.enabled
            button.accessibilityLabel = tool.title
            button.accessibilityIdentifier = "editor-format-" + tool.title
            button.accessibilityValue = tool.value ?? (tool.state == 1 ? "已应用" : tool.state < 0 ? "混合格式" : nil)
            button.accessibilityTraits = tool.state == 1 ? [.button, .selected] : .button
        }
    }
}

struct IOSFormatToolbar: View {
    let session: IOSEditSession
    let anchor: IOSBodyAnchor
    let paragraph: String?
    let perform: (String, IOSBodyAnchor) -> Void
    @ScaledMetric(relativeTo: .body) private var buttonSize: CGFloat = 48

    private func open(_ tool: FormatTool, at rect: CGRect) {
        guard let choices = tool.choices else {
            session.formatMenu = nil
            perform(tool.title == "链接" && anchor.selected.length == 0 ? "双链" : tool.title, anchor)
            return
        }
        func show(_ target: IOSBodyAnchor) {
            session.formatMenu = session.formatMenu?.title == tool.title ? nil :
                IOSFormatMenu(title: tool.title, choices: choices, anchor: target, buttonRect: rect)
        }
        if let input = session.bodyInput, input.markedTextRange != nil {
            session.pendingFormatCommand = tool.title
            input.afterComposition = { [weak input] in
                input?.syncSelection?()
                if let target = IOSBodyAnchor(session.document, fallback: anchor.selected) { show(target) }
            }
        } else { show(anchor) }
    }

    var body: some View {
        let markup = session.bodyInput?.markup.flatMap { $0.source as String == anchor.field ? $0 : nil } ?? IOSInlineMarkup(anchor.field)
        let document = session.document
        let pending = document.nextFormat.flatMap { $0.block == anchor.block && $0.location == document.caret.location ? $0 : nil }
        let state = Dictionary(uniqueKeysWithValues: IOSInlineStyle.allCases.map { style in
            (style, pending?.styles[style].map { $0 ? 1 : 0 } ?? markup.state(style, at: anchor.selected))
        })
        let selected = anchor.selected.length > 0
        let bold = FormatTool(title: "粗体", icon: .bold, state: state[.bold] ?? 0)
        let italic = FormatTool(title: "斜体", icon: .italic, state: state[.italic] ?? 0)
        let highlight = FormatTool(title: "高亮", icon: .highlighter, state: state[.highlight] ?? 0)
        let link = FormatTool(title: "链接", icon: selected ? .link : .atSign)
        let headings = (["正文"] + IOSNoteBlock.headings).enumerated().map { index, title in
            IOSFormatMenu.Choice(title: title, state: title == paragraph ? 1 : 0, headingLevel: index)
        }
        let listIcons: [IOSEditorIcon] = [.bulletList, .numberedList, .checklist]
        let lists = zip(IOSNoteBlock.lists, listIcons).map {
            IOSFormatMenu.Choice(title: $0, state: $0 == paragraph ? 1 : 0, icon: $1)
        }
        let level = document.index(anchor.block).flatMap { document.blocks[$0].level }
        let tools: [FormatTool] = selected ? [bold, italic, highlight, link] : (paragraph == nil ? [link] : [
            .init(title: "段落样式", icon: .textFont, value: paragraph, choices: headings),
            .init(title: "列表", icon: lists.first { $0.state == 1 }?.icon ?? .bulletList, value: lists.first { $0.state == 1 }?.title, choices: lists),
            .init(title: "添加图片", icon: .photo, enabled: paragraph == "正文" || level != nil),
            .init(title: "代码块", icon: .sourceCode),
            .init(title: "引用", icon: .quote),
            link, bold, italic, highlight
        ])
        let toolbarTitles = Set(tools.map(\.title))
        var styles: [IOSFormatMenu.Choice] = IOSInlineStyle.allCases.filter { !toolbarTitles.contains($0.rawValue) }.map {
            .init(title: $0.rawValue, state: state[$0] ?? 0)
        }
        if selected { styles.append(.init(title: "清除文字样式")) }
        styles.append(.init(title: "行内公式"))
        var more: [IOSFormatMenu.Choice] = [
            .init(title: "撤销", enabled: session.bodyHistory.canUndo),
            .init(title: "重做", enabled: session.bodyHistory.canRedo),
            .init(title: "选择", destination: .submenu([.init(title: "选择本段"), .init(title: "选择全文")])),
            .init(title: "文字样式", destination: .submenu(styles))
        ]
        if paragraph != nil {
            let inserts = ["引用", "代码块", "提示框", "分隔线", "插入表格", "块公式"]
                .filter { !toolbarTitles.contains($0) }.map { IOSFormatMenu.Choice(title: $0) }
            more.append(.init(title: "段落与插入", destination: .submenu(inserts)))
        } else if let i = document.index(anchor.block), document.blocks[i].convertsToBody {
            more.append(.init(title: "转为正文"))
        }
        let moreTool = FormatTool(title: "更多格式", icon: .more, choices: more)
        let side = max(48, buttonSize)
        let formatBar = NativeFormatBar(tools: tools, invoke: open)
        let contentWidth = formatBar.contentWidth(buttonSize: side)
        let horizontalPadding: CGFloat = 12
        let endInset = horizontalPadding - NativeFormatBar.buttonInsets.leading
        return ScrollView(.horizontal) {
            formatBar
                .frame(width: contentWidth, height: side)
        }
        .contentMargins(.leading, endInset, for: .scrollContent)
        .contentMargins(.trailing, endInset + side + NativeFormatBar.hitAreaSpacing, for: .scrollContent)
        .scrollIndicators(.hidden).scrollDismissesKeyboard(.never)
        .accessibilityIdentifier("editor-format-scroll")
        .id(selected)
        .frame(height: side)
        .frame(maxWidth: min(680, contentWidth + side + NativeFormatBar.hitAreaSpacing + 2 * endInset))
        .mask { Rectangle().padding(.leading, endInset).padding(.trailing, endInset + side + NativeFormatBar.hitAreaSpacing) }
        .overlay(alignment: .trailing) {
            NativeFormatBar(tools: [moreTool], invoke: open)
                .frame(width: side, height: side).padding(.trailing, endInset)
        }
        .editorGlass(in: Capsule())
        .padding(.horizontal, 8).padding(.vertical, 3)
    }
}

/// UIKit normally registers typing against a single text storage. Each block has its
/// own storage, while note edits and their inverses are recorded against the document.
private final class BodyUndoResponder: UndoManager {
    weak var history: UndoManager?
    override var canUndo: Bool { history?.canUndo == true }
    override var canRedo: Bool { history?.canRedo == true }
    override func undo() { history?.undo() }
    override func redo() { history?.redo() }
}

class IOSBodyTextView: InlineTagTextView {
    var markup: IOSInlineMarkup?
    var focusWhenAttached: (() -> Void)?
    var syncSelection: (() -> Void)?
    var merge: (() -> Bool)?
    var afterComposition: (() -> Void)?
    weak var session: IOSEditSession? { didSet { responderHistory.history = session?.bodyHistory } }
    private let responderHistory: BodyUndoResponder = {
        let manager = BodyUndoResponder()
        manager.disableUndoRegistration()
        return manager
    }()
    override var undoManager: UndoManager? { responderHistory }
    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if markedTextRange == nil {
            let select = UIKeyCommand(input: "a", modifierFlags: .command, action: #selector(selectAll(_:)))
            select.wantsPriorityOverSystemBehavior = true
            commands.append(select)
        }
        if session?.formatMenu != nil {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeFormatMenu)))
        }
        return commands
    }
    override func selectAll(_ sender: Any?) {
        super.selectAll(sender)
        syncSelection?()
    }
    @objc private func closeFormatMenu() { session?.formatMenu = nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let focus = focusWhenAttached {
            focusWhenAttached = nil
            focus()
        }
    }
    override func unmarkText() {
        super.unmarkText()
        finishComposition()
    }
    func finishComposition() {
        guard markedTextRange == nil, let action = afterComposition else { return }
        afterComposition = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isFirstResponder else { return }
            if self.markedTextRange == nil {
                self.session?.pendingFormatCommand = nil
                action()
            } else { self.afterComposition = action }
        }
    }
    override func deleteBackward() {
        if markedTextRange == nil, selectedRange == NSRange(location: 0, length: 0), merge?() == true { return }
        super.deleteBackward()
    }
}

struct IOSLinkComposer: View {
    let vault: IOSVault
    let existing: Bool
    @State var wiki: Bool
    @State var target: String
    let label: String
    let apply: (String, String, Bool) -> Void
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var chosenTitle: String?
    @State private var notes: [IOSNote] = []
    @State private var error: String?

    private var valid: Bool {
        if wiki { return !target.isEmpty && !target.contains(where: { "[]|\r\n".contains($0) }) && !label.contains(where: { "]|\r\n".contains($0) }) }
        guard !target.contains(where: { $0.isWhitespace || $0.isNewline }), let url = URLComponents(string: target),
              let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "mailto" ? !url.path.isEmpty : ["http", "https"].contains(scheme) && url.host?.isEmpty == false
    }
    var body: some View {
        IOSSheetNavigationStack {
            IOSForm {
                IOSFormSection {
                    Picker("链接类型", selection: $wiki) {
                        Text("网页链接").tag(false)
                        Text("链接到笔记").tag(true)
                    }.pickerStyle(.segmented).iosFormRow(verticalPadding: 4)
                    IOSGroupedDivider()
                    if wiki {
                        TextField("搜索当前笔记库", text: $query).iosFormRow()
                    } else {
                        TextField("https://", text: $target).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("网页地址").iosFormRow()
                    }
                }
                if wiki && (!notes.isEmpty || error != nil || !query.isEmpty) {
                    IOSFormSection(heading: query.isEmpty ? "最近笔记" : "搜索结果") {
                        ForEach(notes) { note in
                            Button {
                                target = note.relativePath
                                chosenTitle = note.title?.isEmpty == false ? note.title : URL(fileURLWithPath: note.relativePath).deletingPathExtension().lastPathComponent
                            } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(note.displayTitle)
                                        Text(note.relativePath).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if target == note.relativePath { Image(systemName: "checkmark") }
                                }
                            }
                            .buttonStyle(IOSFormActionStyle())
                            .overlay(alignment: .top) { if note.id != notes.first?.id { IOSGroupedDivider() } }
                            .accessibilityAddTraits(target == note.relativePath ? .isSelected : [])
                        }
                        if let error { Text(error).iosFormRow() }
                        else if notes.isEmpty && !query.isEmpty { Text("没有匹配的笔记").iosFormRow() }
                    }
                }
                if wiki && !target.isEmpty || !label.isEmpty {
                    IOSFormSection {
                        if wiki && !target.isEmpty { LabeledContent("目标笔记", value: target).iosFormRow() }
                        if !label.isEmpty {
                            if wiki && !target.isEmpty { IOSGroupedDivider() }
                            LabeledContent("显示文字", value: label).iosFormRow()
                        }
                    }
                }
                if existing {
                    IOSFormSection {
                        Button("移除链接", role: .destructive) { remove(); dismiss() }.buttonStyle(IOSFormActionStyle())
                    }
                }
            }
            .navigationTitle("编辑链接")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { apply(target, label.isEmpty ? chosenTitle ?? target : label, wiki); dismiss() }.disabled(!valid)
                }
            }
            .onChange(of: wiki) { _, _ in target = ""; chosenTitle = nil }
            .task(id: wiki ? query : nil) {
                guard wiki else { return }
                do {
                    if !query.isEmpty { try await Task.sleep(for: .milliseconds(180)) }
                    let page: IOSPage = try await vault.read("queryNotes", ["query": query, "sort": query.isEmpty ? "updatedAt" : "relevance", "limit": query.isEmpty ? 4 : 12])
                    try Task.checkCancellation()
                    notes = page.notes
                    error = nil
                } catch { if !Task.isCancelled { self.error = error.localizedDescription; notes = [] } }
            }
        }
    }
}
