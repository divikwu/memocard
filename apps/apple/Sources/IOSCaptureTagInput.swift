import MemoCardCore
import SwiftUI
import UIKit

struct InlineTagInsertion {
    let range: NSRange
    let replacement: String
    let caret: Int

    static func active(in spans: [EditableInlineTag], at selection: NSRange) -> EditableInlineTag? {
        guard selection.length == 0 else { return nil }
        return spans.first { selection.location > $0.range.location && selection.location <= NSMaxRange($0.range) }
    }

    init(in source: NSString, at selection: NSRange, completing tag: EditableInlineTag? = nil, name: String? = nil) {
        range = tag?.range ?? selection
        let prefix = source.substring(to: range.location).last
        let suffix = source.substring(from: NSMaxRange(range)).first
        let needsLeadingSpace = tag == nil && prefix.map { !$0.isWhitespace && $0 != "(" } == true
        let marker = needsLeadingSpace ? " #" : "#"
        if let name {
            let needsSpace = suffix.map { !$0.isWhitespace && (!$0.isPunctuation || "_-/".contains($0)) } ?? true
            replacement = marker + name + (needsSpace ? " " : "")
            caret = range.location + replacement.utf16.count + (suffix == " " ? 1 : 0)
        } else {
            let beforeWord = suffix.map { $0.isLetter || $0.isNumber || "_-/".contains($0) } == true
            replacement = marker + (beforeWord ? " " : "")
            caret = range.location + marker.utf16.count
        }
    }

    static func typedHash(in source: NSString, at range: NSRange) -> Self? {
        let prefix = source.substring(to: range.location).last
        let suffix = source.substring(from: NSMaxRange(range)).first
        let afterHan = prefix?.unicodeScalars.contains(where: { $0.properties.isIdeographic }) == true
        let beforeWord = suffix.map { $0.isLetter || $0.isNumber || "_-/".contains($0) } == true
        guard afterHan || (beforeWord && (prefix == nil || prefix?.isWhitespace == true || prefix == "(")) else { return nil }
        let edit = Self(in: source, at: range)
        let proposed = source.replacingCharacters(in: range, with: edit.replacement)
        return editableInlineTags(in: proposed).contains { $0.range.location == edit.caret - 1 } ? edit : nil
    }
}

/// Both the toolbar and the completion list edit the same first responder.
@MainActor @Observable
final class CaptureTagInput {
    fileprivate weak var editor: CaptureTextView?
    fileprivate(set) var query: String?
    fileprivate(set) var caret: CGRect = .zero
    fileprivate(set) var isComposing = false

    var hasMarkedText: Bool { editor?.markedTextRange != nil }

    func insertHash() {
        guard let editor, editor.isEditable else { return }
        editor.becomeFirstResponder()
        if editor.markedTextRange != nil { editor.unmarkText() }
        if editor.activeTag?.range.length == 1 { editor.updateCompletion(); return }
        editor.insertTag()
    }

    func choose(_ name: String) {
        guard let editor, editor.isFirstResponder, editor.markedTextRange == nil, editor.activeTag != nil else { return }
        editor.insertTag(name)
    }

    func dismissSuggestions() { query = nil }

    func endEditing() { editor?.resignFirstResponder() }
}

struct CaptureTextInput: UIViewRepresentable {
    @Binding var text: String
    let input: CaptureTagInput
    let fontSize: CGFloat
    let textColor: UIColor
    let prompt: String?
    let promptColor: UIColor
    let tagColors: [String: String]
    let enabled: Bool

    func makeUIView(context: Context) -> CaptureTextView {
        let view = CaptureTextView(input: input)
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 8, left: 16, bottom: 8, right: 16)
        view.textContainer.lineFragmentPadding = 0
        view.accessibilityLabel = "快速输入内容"
        view.delegate = view
        input.editor = view
        return view
    }

    func updateUIView(_ view: CaptureTextView, context: Context) {
        view.onEdit = { text = $0 }
        view.isEditable = enabled
        if view.markedTextRange == nil {
            let changed = view.text != text
            if changed { view.text = text }
            view.updateStyle(size: fontSize, color: textColor, tags: tagColors, force: changed)
        }
        view.placeholder = prompt.map { prompt in
            var attributes = view.typingAttributes
            attributes[.foregroundColor] = promptColor
            return NSAttributedString(string: prompt, attributes: attributes)
        }
    }
}

#if DEBUG
#Preview("快速记录 · 行内标签", traits: .sizeThatFitsLayout) {
    @Previewable @State var text = "#topic1\n#topic0 "
    @Previewable @State var input = CaptureTagInput()
    CaptureTextInput(text: $text, input: input, fontSize: IOSTypography.fontSize,
                     textColor: .label, prompt: nil, promptColor: .secondaryLabel, tagColors: [:], enabled: true)
        .frame(width: 378, height: CaptureTextView.fourLineHeight(forFontSize: IOSTypography.fontSize) + 16)
        .background(Color(uiColor: .systemBackground))
}
#endif

final class InlineTagLayoutManager: NSLayoutManager {
    static let noteFill = NSAttributedString.Key("MemoCard.noteInlineFill")
    static let noteInset = NSAttributedString.Key("MemoCard.noteInlineInset")
    var noteRadius: CGFloat = 0
    static let tagFill = NSAttributedString.Key("MemoCard.captureTagFill")
    let horizontalPadding = IOSTypography.tagHorizontalPadding

    func decorate(_ textStorage: NSMutableAttributedString, spans: [EditableInlineTag],
                  colors: [String: String], dimMarker: Bool = false) {
        let source = textStorage.string as NSString
        let padding = horizontalPadding
        var previousTagEnd: Int?
        for span in spans {
            if let name = span.name {
                let key = colors[name]
                let start = span.range.location
                if start > 0, !(CharacterSet.newlines as NSCharacterSet).characterIsMember(source.character(at: start - 1)) {
                    let separator = NSRange(location: start - 1, length: 1)
                    var kern = padding
                    // Match the pill gap for the ordinary space used between adjacent tags.
                    if previousTagEnd == separator.location, source.character(at: separator.location) == 0x20,
                       let font = textStorage.attribute(.font, at: separator.location, effectiveRange: nil) as? UIFont {
                        let spaceWidth = NSAttributedString(string: " ", attributes: [.font: font]).size().width
                        kern += IOSTypography.tagHorizontalSpacing - spaceWidth
                    }
                    textStorage.addAttribute(.kern, value: kern, range: separator)
                }
                let last = source.rangeOfComposedCharacterSequence(at: NSMaxRange(span.range) - 1)
                textStorage.addAttribute(.kern, value: padding, range: last)
                if let font = textStorage.attribute(.font, at: start, effectiveRange: nil) as? UIFont {
                    let lineHeight = (textStorage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight
                        ?? IOSTypography.height(forFontSize: font.pointSize)
                    let label = NSAttributedString(string: source.substring(with: span.range), attributes: [.font: font])
                    let center = IOSTypography.glyphInkCenter(label)
                    // TextKit places a fixed-height line's baseline one descent above its bottom.
                    textStorage.addAttribute(.baselineOffset, value: lineHeight / 2 + font.descender - center, range: span.range)
                }
                textStorage.addAttribute(.foregroundColor, value: UIColor(IOSAppearance.tagColor(key)), range: span.range)
                textStorage.addAttribute(InlineTagLayoutManager.tagFill, value: UIColor(IOSAppearance.tagFill(key)), range: span.range)
                previousTagEnd = NSMaxRange(span.range)
            } else if dimMarker && span.range.length == 1 {
                textStorage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: span.range)
            }
        }
    }

    override func drawBackground(forGlyphRange visibleGlyphs: NSRange, at origin: CGPoint) {
        if let storage = textStorage, let container = textContainers.first {
            enumerateLineFragments(forGlyphRange: visibleGlyphs) { _, _, _, lineGlyphs, _ in
                let lineText = self.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
                storage.enumerateAttribute(Self.noteFill, in: lineText) { value, range, _ in
                    guard let fill = value as? UIColor, let inset = storage.attribute(Self.noteInset, at: range.location, effectiveRange: nil) as? CGFloat,
                          let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont else { return }
                    let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                    fill.setFill()
                    self.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: container) { rect, _ in
                        let height = min(rect.height, ceil(font.lineHeight) + 2)
                        var box = rect.offsetBy(dx: origin.x - inset, dy: origin.y + (rect.height - height) / 2)
                        box.size = CGSize(width: rect.width + inset, height: height)
                        UIBezierPath(roundedRect: box, cornerRadius: self.noteRadius).fill()
                    }
                }
                storage.enumerateAttribute(Self.tagFill, in: lineText) { value, range, _ in
                    guard let fill = value as? UIColor,
                          let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont else { return }
                    let nominalHeight = IOSTypography.height(forFontSize: font.pointSize)
                    let lineHeight = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight ?? nominalHeight
                    let height = min(nominalHeight, lineHeight)
                    let glyphs = self.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                    let content = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
                    // The trailing kern reserves space in TextKit and is outside the label's content width.
                    content.removeAttribute(.kern, range: NSRange(location: 0, length: content.length))
                    var bounds = CGRect.null
                    self.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                 in: container) { rect, _ in bounds = bounds.union(rect) }
                    guard !bounds.isNull else { return }
                    let padding = self.horizontalPadding
                    // TextKit includes interline spacing below the text in its enclosing rect.
                    let pill = CGRect(x: origin.x + bounds.minX - padding, y: origin.y + bounds.minY + (lineHeight - height) / 2,
                                      width: content.size().width + 2 * padding, height: height)
                    fill.setFill()
                    UIBezierPath(roundedRect: pill, cornerRadius: height / 2).fill()
                }
            }
        }
        super.drawBackground(forGlyphRange: visibleGlyphs, at: origin)
    }
}

private final class InlineTagTextContainer: NSTextContainer {
    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int,
                                   writingDirection: NSWritingDirection, remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var rect = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex,
                                          writingDirection: writingDirection, remaining: remainingRect)
        guard let layout = layoutManager as? InlineTagLayoutManager,
              let storage = layout.textStorage, characterIndex < storage.length else { return rect }
        let paragraph = (storage.string as NSString).paragraphRange(for: NSRange(location: characterIndex, length: 0))
        let remaining = NSRange(location: characterIndex, length: NSMaxRange(paragraph) - characterIndex)
        var run = NSRange()
        let startsWithTag = storage.attribute(InlineTagLayoutManager.tagFill, at: characterIndex,
                                              longestEffectiveRange: &run, in: remaining) != nil
        let containsTag = startsWithTag || NSMaxRange(run) < NSMaxRange(remaining)
        let noteInset = storage.attribute(InlineTagLayoutManager.noteInset, at: characterIndex, effectiveRange: nil) as? CGFloat ?? 0
        guard containsTag || noteInset > 0 else { return rect }
        // Wrapped fragments need space even when neither tag boundary falls on this line.
        let padding = containsTag ? layout.horizontalPadding : 0
        let leading = startsWithTag ? padding : noteInset
        rect.origin.x += writingDirection == .rightToLeft ? padding : leading
        rect.size.width = max(0, rect.width - leading - padding)
        return rect
    }
}

class InlineTagTextView: UITextView {
    private let storage = NSTextStorage()
    let inlineTagLayoutManager: InlineTagLayoutManager

    init() {
        let layout = InlineTagLayoutManager()
        inlineTagLayoutManager = layout
        let container = InlineTagTextContainer(size: .zero)
        container.widthTracksTextView = true
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        hideScrollIndicators()
    }

    required init?(coder: NSCoder) { nil }
}

final class CaptureTextView: InlineTagTextView, UITextViewDelegate {
    static func fourLineHeight(forFontSize size: CGFloat) -> CGFloat {
        4 * IOSTypography.height(forFontSize: size) + 3 * IOSTypography.tagLineSpacing(forFontSize: size)
    }

    fileprivate weak var input: CaptureTagInput?
    var onEdit: ((String) -> Void)?
    fileprivate var placeholder: NSAttributedString? {
        didSet { if placeholder != oldValue { setNeedsDisplay() } }
    }
    private var initiallyFocused = false
    private var spans: [EditableInlineTag] = []
    private var styledText: String?
    private var bodyColor: UIColor = .label
    private var bodySize: CGFloat = 0
    private var colors: [String: String] = [:]
    private var formatting = false

    init(input: CaptureTagInput) {
        super.init()
        self.input = input
        // Anchor the drawn prompt while the floating panel animates between sizes.
        contentMode = .topLeft
        layer.needsDisplayOnBoundsChange = true
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        guard let placeholder, !hasText else { return }
        placeholder.draw(with: bounds.inset(by: textContainerInset),
                         options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, !initiallyFocused {
            initiallyFocused = true
            DispatchQueue.main.async { [weak self] in
                guard let self, window != nil, isEditable else { return }
                becomeFirstResponder()
            }
        }
    }

    fileprivate var activeTag: EditableInlineTag? {
        InlineTagInsertion.active(in: spans, at: selectedRange)
    }

    fileprivate func updateCompletion() {
        guard !formatting else { return }
        input?.isComposing = markedTextRange != nil
        guard isFirstResponder, markedTextRange == nil, let tag = activeTag, styledText == text,
              let position = selectedTextRange?.end else { input?.query = nil; return }
        let start = tag.range.location + 1
        input?.caret = caretRect(for: position).offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        input?.query = (text as NSString).substring(with: NSRange(location: start, length: selectedRange.location - start))
    }

    func updateStyle(size: CGFloat, color: UIColor, tags: [String: String], force: Bool = false) {
        guard markedTextRange == nil, !formatting else { return }
        let changed = styledText != text
        guard force || changed || bodySize != size || bodyColor != color || colors != tags else { return }
        formatting = true
        defer { formatting = false }
        bodySize = size
        bodyColor = color
        colors = tags
        if changed {
            spans = editableInlineTags(in: text)
            styledText = text
        }
        let font = UIFont.systemFont(ofSize: size)
        let paragraph = IOSTypography.paragraph(for: font)
        let style: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            .baselineOffset: (paragraph.minimumLineHeight - font.lineHeight) / 2,
        ]
        textStorage.beginEditing()
        let fullRange = NSRange(location: 0, length: textStorage.length)
        textStorage.removeAttribute(InlineTagLayoutManager.tagFill, range: fullRange)
        textStorage.removeAttribute(.kern, range: fullRange)
        textStorage.addAttributes(style, range: fullRange)
        inlineTagLayoutManager.decorate(textStorage, spans: spans, colors: tags, dimMarker: true)
        textStorage.endEditing()
        typingAttributes = style
    }

    fileprivate func replaceCharacters(_ range: NSRange, with value: String, caret: Int) {
        guard let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length),
              let target = textRange(from: start, to: end) else { return }
        replace(target, withText: value)
        selectedRange = NSRange(location: caret, length: 0)
        textViewDidChange(self)
    }

    fileprivate func insertTag(_ name: String? = nil) {
        let edit = InlineTagInsertion(in: text as NSString, at: selectedRange, completing: name == nil ? nil : activeTag, name: name)
        replaceCharacters(edit.range, with: edit.replacement, caret: edit.caret)
        if name != nil { input?.dismissSuggestions() }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText value: String) -> Bool {
        guard markedTextRange == nil, range == selectedRange else { return true }
        let source = text as NSString
        let next = source.substring(from: NSMaxRange(range)).first
        if value == " ", next == " ", activeTag != nil {
            selectedRange = NSRange(location: NSMaxRange(range) + 1, length: 0)
            updateCompletion()
            return false
        }
        guard value == "#", let edit = InlineTagInsertion.typedHash(in: source, at: range) else { return true }
        replaceCharacters(edit.range, with: edit.replacement, caret: edit.caret)
        return false
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !formatting else { return }
        if markedTextRange == nil {
            updateStyle(size: bodySize, color: bodyColor, tags: colors)
            onEdit?(text)
        }
        updateCompletion()
    }
    func textViewDidChangeSelection(_ textView: UITextView) { updateCompletion() }
    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        super.setMarkedText(markedText, selectedRange: selectedRange)
        updateCompletion()
    }
    override func unmarkText() {
        super.unmarkText()
        textViewDidChange(self)
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if input?.query != nil { updateCompletion() }
    }
    func textViewDidEndEditing(_ textView: UITextView) {
        input?.query = nil
        input?.isComposing = false
    }
}

struct CaptureCaretAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private func suggestionTitle(_ name: String, matching query: String, font: UIFont) -> NSAttributedString {
    let title = NSMutableAttributedString(string: name, attributes: [.font: font])
    if !query.isEmpty, let match = name.range(of: query, options: .caseInsensitive) {
        title.addAttribute(.font, value: UIFont.systemFont(ofSize: font.pointSize, weight: .semibold),
                           range: NSRange(match, in: name))
    }
    return title
}

struct InlineTagSuggestions: View {
    @Environment(\.iosAppearance) private var theme
    @ScaledMetric(relativeTo: .body) private var fontSize = IOSTypography.fontSize
    let host: NativeHost
    let identifier: String
    let choose: (String) -> Void
    let dismiss: () -> Void
    let tags: [IOSTag]
    let query: String
    let caret: CGRect
    let size: CGSize
    let cardTop: CGFloat
    let toolbarHeight: CGFloat

    var body: some View {
        let actions = tags.compactMap { tag -> (IOSTag, Int)? in
            if query.isEmpty { return (tag, 0) }
            return tag.searchRank(query, includeLatinAliases: true).map { (tag, $0) }
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.count != rhs.0.count { return lhs.0.count > rhs.0.count }
            return lhs.0.name < rhs.0.name
        }.map { host.tagAction($0.0.name) }
        if !actions.isEmpty {
            let font = UIFont.systemFont(ofSize: fontSize)
            let maximumWidth = min(size.width, 320)
            let rowHeight = max(36, IOSTypography.height(forFontSize: fontSize) + 12)
            let singleMatch = actions.count == 1
            let minimumWidth = singleMatch ? rowHeight + 8 : 44
            let width = actions.reduce(min(maximumWidth, minimumWidth)) { width, action in
                guard width < maximumWidth else { return width }
                let titleWidth = ceil(suggestionTitle(action.title, matching: query, font: font).size().width)
                return min(maximumWidth, max(width, 16 + ceil(font.lineHeight) + 8 + titleWidth + 16))
            }
            let idealHeight = CGFloat(min(8, actions.count)) * rowHeight + 8
            let above = max(0, caret.minY - 4)
            let below = max(0, size.height - toolbarHeight - caret.maxY - 4)
            let useAbove = above >= idealHeight || above >= below
            let height = min(idealHeight, useAbove ? above : below)
            let x = min(max(0, caret.minX), size.width - width)
            let y = useAbove ? above - height : caret.maxY + 4
            let shape = RoundedRectangle(cornerRadius: singleMatch ? height / 2 : theme.corners.card,
                                         style: singleMatch ? .circular : .continuous)
            if height >= rowHeight + 8 {
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(height: max(0, cardTop)).contentShape(Rectangle())
                        .onTapGesture(perform: dismiss).accessibilityHidden(true)
                    CaptureTagTable(identifier: identifier, actions: actions, query: query, rowHeight: rowHeight, font: font,
                                    theme: theme, tagColors: host.tagColors, choose: choose)
                        .frame(width: width, height: height)
                        .clipShape(shape)
                        .background {
                            if #available(iOS 26.0, *) {
                                shape.fill(.clear).glassEffect(.regular, in: shape)
                            } else {
                                shape.fill(.regularMaterial)
                            }
                        }
                        .offset(x: x, y: y)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

private struct CaptureTagTable: UIViewRepresentable {
    let identifier: String
    let actions: [NativeAction]
    let query: String
    let rowHeight: CGFloat
    let font: UIFont
    let theme: IOSAppearance
    let tagColors: [String: String]
    let choose: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITableView {
        let table = UITableView(frame: .zero, style: .plain)
        table.hideScrollIndicators()
        table.backgroundColor = .clear
        table.rowHeight = rowHeight
        table.separatorStyle = .none
        table.keyboardDismissMode = .none
        table.contentInsetAdjustmentBehavior = .never
        table.contentInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "tag")
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.accessibilityIdentifier = identifier
        return table
    }
    func updateUIView(_ table: UITableView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        if table.rowHeight != rowHeight { table.rowHeight = rowHeight }
        if previous.actions != actions || previous.query != query || previous.font != font || previous.theme != theme
            || previous.tagColors != tagColors || previous.rowHeight != rowHeight {
            table.reloadData()
            table.setContentOffset(CGPoint(x: 0, y: -table.contentInset.top), animated: false)
        }
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        var parent: CaptureTagTable
        init(_ parent: CaptureTagTable) { self.parent = parent }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { parent.actions.count }
        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "tag", for: indexPath)
            let action = parent.actions[indexPath.row]
            let font = parent.font
            let title = AttributedString(suggestionTitle(action.title, matching: parent.query, font: font))
            let theme = parent.theme
            let iconColor = parent.tagColors[action.title].map { IOSAppearance.tagColor($0) } ?? theme.secondaryIcon
            cell.contentConfiguration = UIHostingConfiguration {
                HStack(spacing: 8) {
                    IOSTagIcon(action: action, color: iconColor, size: font.pointSize)
                        .lineLimit(1).frame(width: ceil(font.lineHeight))
                    Text(title).foregroundStyle(theme.primaryText).lineLimit(1)
                }
                .font(Font(font))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .margins(.horizontal, 16).margins(.vertical, 0)
            let color = UIColor(theme.controlSelected)
            let hintColor = UIColor(theme.controlSelected.opacity(0.5))
            let radius = parent.rowHeight / 2
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.clear()
                background.backgroundColor = state.isHighlighted ? color : (indexPath.row == 0 ? hintColor : .clear)
                background.cornerRadius = radius
                background.backgroundInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
                cell.backgroundConfiguration = background
            }
            cell.accessibilityTraits = .button
            cell.accessibilityLabel = action.title
            cell.isAccessibilityElement = true
            return cell
        }
        func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
            parent.choose(parent.actions[indexPath.row].title)
        }
    }
}
