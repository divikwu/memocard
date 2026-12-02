import SwiftUI
import UIKit

struct IOSFormatMenu: Identifiable {
    struct Choice: Equatable {
        let title: String
        var state = 0
        var enabled = true
        var badge: String?
        var symbol: String?
    }
    let id = UUID()
    let title: String
    let choices: [Choice]
    let anchor: IOSBodyAnchor
    let buttonRect: CGRect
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
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 244
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    var body: some View {
        GeometryReader { area in
            let w = min(width, area.size.width - 16)
            let h = min(max(44, rowHeight) * CGFloat(menu.choices.count) + 16, area.size.height - 8)
            let x = menu.buttonRect.minX - area.frame(in: .global).minX
            ZStack(alignment: .bottomLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss).accessibilityHidden(true)
                FormatChoicesTable(menu: menu, rowHeight: max(44, rowHeight), select: select, dismiss: dismiss)
                    .frame(width: w, height: max(1, h))
                    .editorGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .padding(.leading, min(max(8, x), max(8, area.size.width - w - 8)))
                    .padding(.bottom, 4)
            }
        }
    }
}

private struct FormatChoicesTable: UIViewRepresentable {
    let menu: IOSFormatMenu
    let rowHeight: CGFloat
    let select: (String) -> Void
    let dismiss: () -> Void

    final class Table: UITableView {
        var dismiss: (() -> Void)?
        override func accessibilityPerformEscape() -> Bool { dismiss?(); return true }
        override var keyCommands: [UIKeyCommand]? { [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(close))] }
        @objc private func close() { dismiss?() }
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var owner: FormatChoicesTable
        init(_ owner: FormatChoicesTable) { self.owner = owner }

        func tableView(_ table: UITableView, numberOfRowsInSection section: Int) -> Int { owner.menu.choices.count }

        func tableView(_ table: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
            let cell = table.dequeueReusableCell(withIdentifier: "format", for: path)
            let choice = owner.menu.choices[path.row]
            var content = cell.defaultContentConfiguration()
            content.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: 12)
            content.imageProperties.reservedLayoutSize = CGSize(width: 17, height: 17)
            content.image = choice.state == 0 ? UIImage() : UIImage(systemName: choice.state == 1 ? "checkmark" : "minus")
            content.imageProperties.tintColor = .label
            content.imageToTextPadding = 9
            let font = UIFont.preferredFont(forTextStyle: .body)
            let label = NSMutableAttributedString()
            if let badge = choice.badge {
                let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline)
                let badgeFont = UIFont(descriptor: descriptor.withDesign(.serif) ?? descriptor, size: font.pointSize)
                label.append(NSAttributedString(string: badge + "\t", attributes: [.font: badgeFont]))
            } else if let symbol = choice.symbol, let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: font)) {
                let icon = NSTextAttachment()
                icon.image = image.withTintColor(.label)
                label.append(NSAttributedString(attachment: icon))
                label.append(NSAttributedString(string: "\t"))
            }
            label.append(NSAttributedString(string: choice.title, attributes: [.font: font]))
            let style = NSMutableParagraphStyle()
            style.tabStops = [NSTextTab(textAlignment: .left, location: font.pointSize * 1.85)]
            label.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: label.length))
            content.attributedText = label
            content.textProperties.color = choice.enabled ? .label : .tertiaryLabel
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
            cell.accessibilityLabel = choice.title
            cell.accessibilityIdentifier = "format-choice-" + choice.title
            cell.accessibilityTraits = .button
            if choice.state == 1 { cell.accessibilityTraits.insert(.selected) }
            if choice.state < 0 { cell.accessibilityValue = "混合格式" } else { cell.accessibilityValue = nil }
            if !choice.enabled { cell.accessibilityTraits.insert(.notEnabled) }
            return cell
        }

        func tableView(_ table: UITableView, willSelectRowAt path: IndexPath) -> IndexPath? {
            owner.menu.choices[path.row].enabled ? path : nil
        }
        func tableView(_ table: UITableView, didSelectRowAt path: IndexPath) {
            owner.select(owner.menu.choices[path.row].title)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> Table {
        let table = Table(frame: .zero, style: .plain)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "format")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.separatorStyle = .none
        table.backgroundColor = .clear
        table.contentInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        table.contentInsetAdjustmentBehavior = .never
        table.keyboardDismissMode = .none
        table.alwaysBounceVertical = false
        table.accessibilityViewIsModal = true
        return table
    }
    func updateUIView(_ table: Table, context: Context) {
        let changed = context.coordinator.owner.menu.id != menu.id || context.coordinator.owner.rowHeight != rowHeight
        context.coordinator.owner = self
        table.dismiss = dismiss
        table.accessibilityLabel = menu.title
        table.accessibilityIdentifier = "editor-format-options"
        table.rowHeight = rowHeight
        if changed { table.reloadData(); table.setContentOffset(CGPoint(x: 0, y: -8), animated: false) }
    }
}

private struct FormatTool: Equatable {
    let title: String
    var symbol: String?
    var badge: String?
    var state = 0
    var enabled = true
    var value: String?
    var choices: [IOSFormatMenu.Choice]?
}

private struct NativeFormatBar: UIViewRepresentable {
    let tools: [FormatTool]
    let invoke: (FormatTool, CGRect) -> Void

    final class Coordinator: NSObject {
        let row = UIStackView()
        var owner: NativeFormatBar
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
        row.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            row.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            row.heightAnchor.constraint(equalTo: bar.heightAnchor)
        ])
        bar.accessibilityIdentifier = "editor-format-toolbar"
        return bar
    }
    func updateUIView(_ bar: UIToolbar, context: Context) {
        let coordinator = context.coordinator
        let previous = coordinator.owner.tools
        coordinator.owner = self
        let row = coordinator.row
        let rebuild = row.arrangedSubviews.count != tools.count
        if rebuild {
            row.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for index in tools.indices {
                let button = UIButton(type: .system)
                button.tag = index
                button.addTarget(coordinator, action: #selector(Coordinator.tap(_:)), for: .primaryActionTriggered)
                row.addArrangedSubview(button)
                if index > 0, tools[index].title == "粗体" {
                    let line = UIView()
                    line.backgroundColor = .separator
                    line.isUserInteractionEnabled = false
                    button.addSubview(line)
                    line.translatesAutoresizingMaskIntoConstraints = false
                    NSLayoutConstraint.activate([
                        line.leadingAnchor.constraint(equalTo: button.leadingAnchor),
                        line.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                        line.widthAnchor.constraint(equalToConstant: 0.5),
                        line.heightAnchor.constraint(equalToConstant: 20)
                    ])
                }
            }
            bar.accessibilityElements = row.arrangedSubviews
        }
        for (index, tool) in tools.enumerated() where rebuild || previous[index] != tool {
            guard let button = row.arrangedSubviews[index] as? UIButton else { continue }
            var config = UIButton.Configuration.plain()
            config.title = tool.badge
            config.image = tool.symbol.flatMap { UIImage(systemName: $0) }
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
            config.baseForegroundColor = .label
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attrs in
                var result = attrs
                let base = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .headline)
                result.font = UIFont(descriptor: tool.badge?.hasPrefix("H") == true ? base.withDesign(.serif) ?? base : base, size: 0)
                return result
            }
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
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 54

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
        let bold = FormatTool(title: "粗体", symbol: "bold", state: state[.bold] ?? 0)
        let italic = FormatTool(title: "斜体", symbol: "italic", state: state[.italic] ?? 0)
        let highlight = FormatTool(title: "高亮", symbol: "highlighter", state: state[.highlight] ?? 0)
        let link = FormatTool(title: "链接", symbol: selected ? "link" : "at")
        let more: [IOSFormatMenu.Choice] = [.init(title: "撤销", enabled: session.bodyHistory.canUndo), .init(title: "重做", enabled: session.bodyHistory.canRedo)]
            + IOSInlineStyle.allCases.filter { !selected || ![.bold, .italic, .highlight].contains($0) }.map { .init(title: $0.rawValue, state: state[$0] ?? 0) }
            + (selected ? [.init(title: "清除文字样式")] : [])
            + (paragraph == nil ? [] : ["引用", "代码块", "提示框", "分隔线", "插入表格", "行内公式", "块公式"].map { .init(title: $0) })
        let moreTool = FormatTool(title: "更多格式", symbol: "ellipsis", choices: more)
        let headings = (["正文"] + IOSNoteBlock.headings).enumerated().map { index, title in
            IOSFormatMenu.Choice(title: title, state: title == paragraph ? 1 : 0, badge: ["Aa", "H₁", "H₂", "H₃", "H₄"][index])
        }
        let lists = zip(IOSNoteBlock.lists, ["list.bullet", "list.number", "checklist"]).map {
            IOSFormatMenu.Choice(title: $0, state: $0 == paragraph ? 1 : 0, symbol: $1)
        }
        let level = document.index(anchor.block).flatMap { document.blocks[$0].level }
        let badge = level.map { "H" + ["₁", "₂", "₃", "₄", "₅", "₆"][$0 - 1] } ?? "Aa"
        let tools: [FormatTool] = selected ? [bold, italic, highlight, link, moreTool] : (paragraph == nil ? [link, moreTool] : [
            .init(title: "段落样式", badge: badge, value: paragraph, choices: headings),
            .init(title: "列表", symbol: lists.first { $0.state == 1 }?.symbol ?? "list.bullet", value: lists.first { $0.state == 1 }?.title, choices: lists),
            .init(title: "添加图片", symbol: "paperclip", enabled: paragraph == "正文" || level != nil),
            .init(title: "代码块", symbol: "chevron.left.forwardslash.chevron.right"),
            .init(title: "引用", symbol: "text.quote"),
            link, bold, italic, highlight, moreTool
        ])
        GeometryReader { area in
            let itemWidth = max(width, (area.size.width - 12) / CGFloat(tools.count))
            ScrollView(.horizontal) {
                NativeFormatBar(tools: tools, invoke: open)
                    .frame(width: itemWidth * CGFloat(tools.count) + 12, height: max(44, width - 10))
            }
            .scrollIndicators(.hidden).scrollDismissesKeyboard(.never)
            .accessibilityIdentifier("editor-format-scroll")
            .id(selected)
        }
        .frame(height: max(44, width - 10))
        .editorGlass(in: Capsule())
        .frame(maxWidth: 680)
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

final class IOSBodyTextView: InlineTagTextView {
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
        guard session?.formatMenu != nil else { return super.keyCommands }
        return (super.keyCommands ?? []) + [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(closeFormatMenu))]
    }
    @objc private func closeFormatMenu() { session?.formatMenu = nil }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, let focus = focusWhenAttached {
            focusWhenAttached = nil
            DispatchQueue.main.async(execute: focus)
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
            if self.markedTextRange == nil { action() } else { self.afterComposition = action }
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
        NavigationStack {
            IOSForm {
                Picker("链接类型", selection: $wiki) {
                    Text("网页链接").tag(false)
                    Text("链接到笔记").tag(true)
                }.pickerStyle(.segmented)
                if wiki {
                    TextField("搜索当前笔记库", text: $query)
                    Section(query.isEmpty ? "最近笔记" : "搜索结果") {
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
                            .accessibilityAddTraits(target == note.relativePath ? .isSelected : [])
                        }
                        if let error { Text(error) }
                        else if notes.isEmpty && !query.isEmpty { Text("没有匹配的笔记") }
                    }
                    if !target.isEmpty { LabeledContent("目标笔记", value: target) }
                } else {
                    TextField("https://", text: $target).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("网页地址")
                }
                if !label.isEmpty { LabeledContent("显示文字", value: label) }
                if existing { Button("移除链接", role: .destructive) { remove(); dismiss() } }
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
